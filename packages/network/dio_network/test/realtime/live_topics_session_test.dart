import 'dart:async';

import 'package:bge_test_support/session.dart';
import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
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

      t
        ..accept()
        ..answer('game:1', 'c1');

      expect(heard.events, [_notConfirmed, joined(null, resumed: true)]);
    });

    _testLive('a topic that joins on another flush is not subscribed again', (
      t,
    ) {
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t
        ..follow('hold')
        ..accept()
        ..answer('hold', 'c1');
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final one = t.follow('game:1');
      t
        ..flush()
        ..elapse(const Duration(milliseconds: 500));
      // Within game:1's backoff, a follow of another topic flushes, and
      // game:1, still unsent, goes out with it.
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t
        ..follow('game:2')
        ..flush();

      final sent = [
        subscribe('hold', 'c1'),
        subscribe('game:1', 'c2'),
        subscribe('game:2', 'c3'),
      ];
      expect(t.sent(), sent);

      t
        ..answer('game:1', 'c2')
        ..answer('game:2', 'c3')
        ..elapse(const Duration(seconds: 30));

      expect(
        t.sent(),
        sent,
        reason: "game:1's old wait ended when its subscribe went out",
      );
      expect(t.guard.asked, hasLength(3));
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

      t.accept();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);

      t.answer('game:1', 'c1');

      expect(one.events, [_notConfirmed, joined(null, resumed: true)]);
    });

    _testLive("another user's session ends a backoff left from before", (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      t
        ..follow('game:1')
        ..accept()
        ..elapse(const Duration(milliseconds: 500));
      // Within game:1's backoff, a follow of another topic asks for both.
      t.guard.next = Completer()..complete(SessionConfirmation.notThisUser);
      t
        ..follow('game:2')
        ..flush();

      expect(t.guard.asked, hasLength(2));

      t.elapse(const Duration(minutes: 5));

      expect(
        t.guard.asked,
        hasLength(2),
        reason: "another user's session waits on no backoff",
      );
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

      t.accept();

      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    for (final first in [
      SessionConfirmation.notThisUser,
      SessionConfirmation.unanswered,
    ]) {
      _testLive('a socket first met with ${first.name} is never subscribed on, '
          'and a later yes connects afresh', (t) {
        // The guard says whose the cookie is now. The socket keeps the user
        // whose cookie it connected with, who may have been another.
        t.guard.next = Completer()..complete(first);
        final heard = t.follow('game:1');
        t.accept();

        t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
        unawaited(t.live.retry());
        t.flush();

        expect(t.sent(), isEmpty);
        expect(t.reconnects, 1);
        expect(heard.events, [_notConfirmed], reason: 'the gap it is in');

        t.accept();

        expect(t.guard.asked, hasLength(3), reason: 'the new socket is asked');
        expect(t.sent(), [subscribe('game:1', 'c1')]);

        t.answer('game:1', 'c1');

        expect(heard.events.last, joined(null, resumed: true));
        expect(t.reconnects, 1);
      });
    }

    _testLive('a socket once confirmed is kept, whatever is said later', (t) {
      // A cookie that moves while it is connected doesn't move its session.
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      final one = t.follow('game:1');
      t
        ..accept()
        ..answer('game:1', 'c1');
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final two = t.follow('game:2');
      t.flush();
      expect(two.events, [_notConfirmed]);

      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t.elapse(const Duration(seconds: 1));

      expect(t.reconnects, 0);
      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);
      expect(one.events, [joined(null, resumed: false)]);
    });

    _testLive('a fresh connect that fails is an outage like any other', (t) {
      t.guard.next = Completer()..complete(SessionConfirmation.unanswered);
      final heard = t.follow('game:1');
      t.accept();
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      t.elapse(const Duration(seconds: 1));
      expect(t.reconnects, 1);

      t.socket.fail('down');
      t.flush();

      expect(heard.events, [_notConfirmed, const LiveTopicInterrupted()]);

      t
        ..accept()
        ..answer('game:1', 'c1');

      expect(heard.events.last, joined(null, resumed: true));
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

      expect(t.reconnects, 1);

      t.accept();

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

    _testLive('a revoke of an earlier following loses nothing', (t) {
      // The topic's own subscribe is still to go out, and decides.
      t.guard.next = Completer()..complete(SessionConfirmation.confirmed);
      final first = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:1', 'c1');
      unawaited(first.subscription.cancel());
      t.flush();
      final answer = Completer<SessionConfirmation>();
      t.guard.next = answer;
      final again = t.follow('game:1');
      t
        ..flush()
        ..hear('topic:revoked', {'topic': 'game:1', 'code': 'GONE'});

      expect(again.events, isEmpty);
      expect(again.done, isFalse);

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sent().last, subscribe('game:1', 'c4'));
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

/// Runs [body] over a [_Live]: see [testLive].
void _testLive(String description, void Function(_Live t) body) =>
    testLive(description, _Live.new, body);

/// A [LiveHarness] whose [live] asks [guard] for [_userId].
final class _Live extends LiveHarness {
  _Live(super.async) {
    live = liveWith(guard);
  }

  final _HeldGuard guard = _HeldGuard();

  @override
  late final LiveTopicsImpl live;

  /// Another [LiveTopicsImpl] on the same connection, asking [guard], or
  /// nothing where it is null. The ids it mints carry on from the others'.
  LiveTopicsImpl liveWith(SessionIdentityGuard? guard) => keep(
    LiveTopicsImpl(
      connection,
      guard: guard,
      userId: guard == null ? null : _userId,
      random: const AtCap(),
      newCorrelationId: newCorrelationId,
    ),
  );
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
