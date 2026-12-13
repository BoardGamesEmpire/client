import 'dart:async';

import 'package:bge_test_support/session.dart';
import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_socket_manager.dart';
import '../support/live_topics_support.dart';

const _userId = 'user-a';

/// What a live topic the guard didn't confirm hears.
const _notConfirmed = LiveTopicInterrupted(
  code: LiveTopicInterrupted.sessionNotConfirmed,
);

/// On web, the live topics confirm the session is still their user's before
/// each batch of subscribes (#1127): a socket that reconnected on a cookie
/// another tab moved would otherwise follow live topics as someone else. Time
/// is faked, and every delay is its cap.
void main() {
  group('a guard that confirms', () {
    _testLive('subscribes wait for the guard and go out once confirmed', (t) {
      final answer = Completer<SessionConfirmation>();
      final guard = t.guard..next = answer;
      final heard = t.follow('game:1');
      t.accept();

      expect(guard.asked, [_userId]);
      expect(t.sent(), isEmpty, reason: 'nothing before the guard answers');

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.answer('game:1', 'c1', state: 1);

      expect(heard.events, [joined(1, resumed: false)]);
      expect(guard.asked, [_userId], reason: 'asked once');
    });

    _testLive("one ask covers a turn's follows", (t) {
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      t.accept(follows: ['game:1', 'game:2']);

      expect(t.guard.asked, hasLength(1));

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);
    });

    _testLive('a follow while the guard answers is asked for again', (t) {
      final first = Completer<SessionConfirmation>();
      t.guard.next = first;
      t
        ..follow('game:1')
        ..accept();
      final second = Completer<SessionConfirmation>();
      t
        ..guard.next = second
        ..follow('game:2')
        ..flush();

      expect(t.guard.asked, hasLength(2));

      first.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(
        t.sent(),
        [subscribe('game:1', 'c1')],
        reason: 'game:2 was not asked about by the first',
      );

      second.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);
    });

    _testLive('a flush with nothing to send asks nothing', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      final one = t.follow('game:1');
      t
        ..accept()
        ..answer('game:1', 'c1');
      expect(t.guard.asked, hasLength(1));

      // A second follower of a subscribed topic, and a topic followed and
      // cancelled in one turn.
      t.follow('game:1');
      unawaited(t.follow('game:2').subscription.cancel());
      t.flush();

      expect(t.guard.asked, hasLength(1));
      expect(t.sent(), [subscribe('game:1', 'c1')]);
      expect(one.events, [joined(null, resumed: false)]);
    });
  });

  group('a guard that does not confirm', () {
    for (final answer in [
      SessionConfirmation.notThisUser,
      SessionConfirmation.unanswered,
    ]) {
      _testLive('${answer.name} sends nothing and interrupts', (t) {
        t.guard.next = Completer()..complete(answer);
        final one = t.follow('game:1');
        final two = t.follow('game:2');
        t.accept();

        expect(t.sent(), isEmpty);
        expect(one.events, [_notConfirmed]);
        expect(two.events, [_notConfirmed]);
        expect(one.done, isFalse, reason: 'not final');
      });
    }

    _testLive('a guard that throws reads as unanswered', (t) {
      for (final atOnce in [false, true]) {
        final live = t.liveWith(ThrowingSessionGuard(atOnce: atOnce));
        final heard = Heard(live.follow('game:$atOnce'));
        t.accept();

        expect(t.sent(), isEmpty, reason: 'atOnce: $atOnce');
        expect(heard.events, [_notConfirmed], reason: 'atOnce: $atOnce');
        expect(
          t.async.pendingTimers,
          hasLength(1),
          reason: 'atOnce: $atOnce, asked again on its backoff',
        );

        unawaited(live.close());
        t.flush();
      }
    });

    _testLive("unanswered is asked again on the topic's own backoff", (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final heard = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(milliseconds: 999));

      expect(t.guard.asked, hasLength(1));

      t.elapse(const Duration(milliseconds: 1));

      expect(t.guard.asked, hasLength(2), reason: 'after 1 s');
      expect(t.sent(), isEmpty);

      t.elapse(const Duration(milliseconds: 1999));

      expect(t.guard.asked, hasLength(2), reason: 'the backoff grows');

      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t.elapse(const Duration(milliseconds: 1));

      expect(t.guard.asked, hasLength(3), reason: 'after 2 s more');
      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.answer('game:1', 'c1');

      expect(heard.events, [_notConfirmed, joined(null, resumed: true)]);
    });

    _testLive('a topic that joins on another flush is not subscribed again', (
      t,
    ) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final one = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(milliseconds: 500));
      // Within game:1's backoff, a follow of another topic flushes, and
      // game:1, still unsent, goes out with it.
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t
        ..follow('game:2')
        ..flush();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);

      t
        ..answer('game:1', 'c1')
        ..elapse(const Duration(seconds: 30));

      expect(
        t.sent(),
        [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')],
        reason: "game:1's old wait ended when its subscribe went out",
      );
      expect(t.guard.asked, hasLength(2));
      expect(one.events, [_notConfirmed, joined(null, resumed: true)]);
    });

    _testLive('a refused topic is asked for again by the next follow', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.notThisUser);
      final one = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(minutes: 5));

      expect(
        t.guard.asked,
        hasLength(1),
        reason: "another user's session is the session layer's to act on",
      );

      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t
        ..follow('game:2')
        ..flush();

      expect(t.guard.asked, hasLength(2));
      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);

      t.answer('game:1', 'c1');

      expect(one.events, [_notConfirmed, joined(null, resumed: true)]);
    });

    _testLive('retry() asks again for a refused topic', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.notThisUser);
      t
        ..follow('game:1')
        ..accept();
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);

      unawaited(t.live.retry());
      t.flush();

      expect(t.guard.asked, hasLength(2));
      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive('a second retry() while the guard answers asks nothing more', (
      t,
    ) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      t
        ..follow('game:1')
        ..accept();
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;

      unawaited(t.live.retry());
      t.flush();
      unawaited(t.live.retry());
      t.flush();

      expect(t.guard.asked, hasLength(2), reason: 'the first retry asked');

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive('a topic refused again is not told again', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final heard = t.follow('game:1');
      t.accept();
      unawaited(t.live.retry());
      t.flush();

      expect(t.guard.asked, hasLength(2));
      expect(heard.events, [_notConfirmed]);
    });

    _testLive('a topic interrupted by something else is told', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      final heard = t.follow('game:1');
      t
        ..accept()
        ..refuse('c1', status: 503);
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);

      // The topic's own backoff comes due: that flush asks too.
      t.elapse(const Duration(seconds: 1));

      expect(t.guard.asked, hasLength(2));
      expect(t.sent(), [subscribe('game:1', 'c1')]);
      expect(heard.events, [
        const LiveTopicInterrupted(statusCode: 503),
        _notConfirmed,
      ]);

      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      unawaited(t.live.retry());
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);
    });
  });

  group('the connect', () {
    _testLive('a reconnect asks again', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      final heard = t.follow('game:1');
      t
        ..accept()
        ..answer('game:1', 'c1')
        ..drop('transport close');
      final again = Completer<SessionConfirmation>();
      t
        ..guard.next = again
        ..accept();

      expect(t.guard.asked, hasLength(2));
      expect(t.sent(), [subscribe('game:1', 'c1')]);

      again.complete(SessionConfirmation.confirmed);
      t
        ..flush()
        ..answer('game:1', 'c2');

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);
      expect(heard.events.last, joined(null, resumed: true));
    });

    _testLive('an answer that outlives its connect sends nothing', (t) {
      final first = Completer<SessionConfirmation>();
      t.guard.next = first;
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('transport close');
      final second = Completer<SessionConfirmation>();
      t
        ..guard.next = second
        ..accept();

      expect(t.guard.asked, hasLength(2), reason: 'the new connect asks');

      first.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), isEmpty);

      second.complete(SessionConfirmation.notThisUser);
      t.flush();

      expect(t.sent(), isEmpty);
      expect(heard.events, [const LiveTopicInterrupted(), _notConfirmed]);
    });

    _testLive('a refusal that outlives its connect tells nothing', (t) {
      final first = Completer<SessionConfirmation>();
      t.guard.next = first;
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('transport close');

      first.complete(SessionConfirmation.unanswered);
      t.flush();

      expect(heard.events, [const LiveTopicInterrupted()]);
    });
  });

  group('while the guard answers', () {
    _testLive('a topic cancelled while the guard answers is not subscribed', (
      t,
    ) {
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      final heard = t.follow('game:1');
      t.accept();

      unawaited(heard.subscription.cancel());
      t.flush();

      expect(t.socket.disposed, isTrue, reason: 'nothing else is followed');

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), isEmpty);
      expect(heard.events, isEmpty);
    });

    _testLive('the rest of the batch is subscribed, on the lease kept', (t) {
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      final one = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept();

      unawaited(one.subscription.cancel());
      t.flush();
      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.socket.disposed, isFalse);
      expect(t.sent(), [subscribe('game:2', 'c1')]);
    });

    _testLive('a topic cancelled and followed again is asked for again', (t) {
      final first = Completer<SessionConfirmation>();
      t.guard.next = first;
      final one = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept();
      unawaited(one.subscription.cancel());
      final second = Completer<SessionConfirmation>();
      t
        ..guard.next = second
        ..follow('game:1')
        ..flush();

      first.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:2', 'c1')]);

      second.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), [subscribe('game:2', 'c1'), subscribe('game:1', 'c2')]);
    });

    _testLive('closing sends nothing after', (t) {
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      final heard = t.follow('game:1');
      t.accept();

      unawaited(t.live.close());
      t.flush();
      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent(), isEmpty);
      expect(heard.events, isEmpty);
      expect(heard.done, isTrue);
    });

    _testLive('the connection closing tells nothing more', (t) {
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      final heard = t.follow('game:1');
      t.accept();

      unawaited(t.connection.close());
      t.flush();
      answer.complete(SessionConfirmation.notThisUser);
      t.flush();

      expect(heard.events, isEmpty);
      expect(heard.done, isTrue);
    });
  });

  group('without a guard', () {
    _testLive('without a guard nothing is asked', (t) {
      final live = t.liveWith(null);
      final heard = Heard(live.follow('game:1'));
      t.accept();

      expect(t.sent(), [subscribe('game:1', 'c1')]);
      expect(heard.events, isEmpty);
      expect(t.guard.asked, isEmpty);

      unawaited(live.close());
      t.flush();
    });

    test('a guard needs the user it asks about', () {
      final connection = RealtimeConnectionImpl(
        endpoint: RealtimeEndpoint(server: Uri.parse('https://h.test')),
        managerFactory: FakeSocketManagerFactory().call,
      );

      expect(
        () => LiveTopicsImpl(connection, guard: _HeldGuard()),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => LiveTopicsImpl(connection, userId: _userId),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}

/// Runs [body] over a [_Live] in a fake-async zone, and then closes it. An
/// error escaping [body], its timers or its microtasks fails the test, as
/// does a timer still waiting once everything is closed.
void _testLive(String description, void Function(_Live t) body) {
  test(description, () {
    fakeAsync((async) {
      final escaped = <Object>[];
      runZonedGuarded(() {
        final t = _Live(async);
        body(t);
        t.end();
      }, (error, _) => escaped.add(error));
      async.flushMicrotasks();

      expect(escaped, isEmpty, reason: 'nothing escapes');
    });
  });
}

/// A [LiveTopicsImpl] that asks [guard] for [_userId], over a real
/// [RealtimeConnectionImpl] and a fake socket.io, in a fake-async zone.
final class _Live {
  _Live(this.async) {
    connection = RealtimeConnectionImpl(
      endpoint: RealtimeEndpoint(server: Uri.parse('https://h.test')),
      managerFactory: factory.call,
    );
    live = liveWith(guard);
  }

  final FakeAsync async;
  final FakeSocketManagerFactory factory = FakeSocketManagerFactory();
  final _HeldGuard guard = _HeldGuard();
  late final RealtimeConnectionImpl connection;
  late final LiveTopicsImpl live;
  final List<LiveTopicsImpl> _made = [];
  int _ids = 0;

  /// Another [LiveTopicsImpl] on the same connection, asking [guard], or
  /// nothing where it is null. The ids it mints carry on from the others'.
  LiveTopicsImpl liveWith(SessionIdentityGuard? guard) {
    final made = LiveTopicsImpl(
      connection,
      guard: guard,
      userId: guard == null ? null : _userId,
      random: const AtCap(),
      newCorrelationId: () => 'c${++_ids}',
    );
    _made.add(made);
    return made;
  }

  /// The latest socket opened for the `live` namespace.
  FakeNamespaceSocket get socket => [
    for (final manager in factory.managers)
      for (final socket in manager.sockets)
        if (socket.namespace == '/live') socket,
  ].last;

  /// Every frame sent on the latest `live` socket.
  List<RealtimeFrame> sent() => socket.sent;

  /// Follows [topic] on [live], hearing everything its subscription carries.
  Heard follow(String topic) => Heard(live.follow(topic));

  void flush() => async.flushMicrotasks();

  void elapse(Duration duration) => async.elapse(duration);

  /// The server accepts the `live` namespace. [follows] are followed first,
  /// in the same turn.
  void accept({List<String> follows = const []}) {
    follows.forEach(follow);
    socket.accept();
    flush();
  }

  void drop(Object? reason) {
    socket.drop(reason);
    flush();
  }

  void hear(String event, Object? data) {
    socket.hear(event, data);
    flush();
  }

  /// The server takes the subscribe of [topic] sent with [id].
  void answer(String topic, String id, {Object? state}) => hear(
    'topic:subscribed',
    {'topic': topic, 'correlationId': id, 'state': state},
  );

  /// The server refuses the subscribe sent with [id].
  void refuse(String id, {required int status}) => hear('exception', {
    'statusCode': status,
    'message': 'refused',
    'pattern': 'subscribe',
    'correlationId': id,
  });

  /// Closes everything, as the session's scope does, and checks that no
  /// timer is left waiting.
  void end() {
    for (final made in _made) {
      unawaited(made.close());
    }
    unawaited(connection.close());
    flush();
    expect(async.pendingTimers, isEmpty, reason: 'closing cancels every timer');
  }
}

/// A guard whose every question waits on [next], a [Completer] the test makes
/// and completes.
final class _HeldGuard implements SessionIdentityGuard {
  /// What the next question waits on. A test sets it before the ask.
  Completer<SessionConfirmation>? next;

  /// The user each question named, in the order asked.
  final List<String> asked = [];

  @override
  Future<SessionConfirmation> confirm(String userId) {
    asked.add(userId);
    final answer = next;
    if (answer == null) {
      throw StateError('the test set no answer for this question');
    }
    return answer.future;
  }
}
