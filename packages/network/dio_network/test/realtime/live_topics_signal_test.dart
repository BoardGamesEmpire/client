import 'dart:async';

import 'package:bge_test_support/session.dart';
import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:network_interface/network_interface.dart';

import '../support/live_topics_support.dart';

const _userId = 'user-a';

/// A `signal` of [name] on [topic], sent with the correlation id [id].
Matcher _signal(String topic, String name, String id) =>
    sentFrame('signal', {'topic': topic, 'name': name, 'correlationId': id});

/// Signals on a followed live topic (#1438): a short-lived notice, sent once
/// or not at all. Time is faked.
void main() {
  group('a signal', () {
    _testLive('goes out once, with an id of its own, while joined', (t) {
      final heard = t.joinedTo('game:1');

      heard.subscription.signal('typing');
      t.flush();
      heard.subscription.signal('typing');
      t
        ..flush()
        ..elapse(const Duration(minutes: 1));

      expect(t.sentSince(), [
        _signal('game:1', 'typing', 'c2'),
        _signal('game:1', 'typing', 'c3'),
      ]);
    });

    _testLive('is not sent before the join, nor later for one then', (t) {
      final heard = t.follow('game:1');
      heard.subscription.signal('typing');
      t.accept();
      heard.subscription.signal('typing');
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.answer('game:1', 'c1');

      expect(t.sent(), [subscribe('game:1', 'c1')], reason: 'not queued');
    });

    _testLive('is not sent while the live topic is interrupted', (t) {
      final heard = t.joinedTo('game:1');

      t.hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'});
      heard.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), isEmpty);
    });

    _testLive('is not sent while the namespace is down, nor queued', (t) {
      final heard = t.joinedTo('game:1');

      t.drop('transport close');
      heard.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), isEmpty);

      // Connected again, and not yet joined again.
      t.accept();
      heard.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), [subscribe('game:1', 'c2')]);
    });

    _testLive('is not sent for a follower that cancelled', (t) {
      final one = t.joinedTo('game:1');
      final two = t.follow('game:1');
      t.flush();

      unawaited(one.subscription.cancel());
      one.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), isEmpty);

      two.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), [_signal('game:1', 'typing', 'c2')]);
    });

    _testLive('is not sent once the live topic is lost, or all is closed', (t) {
      final lost = t.joinedTo('game:1');
      t.hear('topic:revoked', {'topic': 'game:1', 'code': 'X'});
      lost.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), isEmpty);

      // Nothing was followed, so the next follow takes a new lease.
      t.flush();
      final closed = t.follow('game:2');
      t
        ..accept()
        ..answer('game:2', 'c2');
      unawaited(t.live.close());
      closed.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), [subscribe('game:2', 'c2')]);
    });

    _testLive('refused changes no live topic and reaches no follower', (t) {
      final heard = t.joinedTo('game:1');
      heard.subscription.signal('typing');
      t.flush();
      final before = [...heard.events];

      for (final status in [400, 401, 403, 404, 429, 500]) {
        t.refuse('c2', status: status, code: 'NO', pattern: 'signal');
      }
      t.elapse(const Duration(minutes: 1));

      expect(heard.events, before);
      expect(heard.done, isFalse);
      expect(t.sentSince(), [_signal('game:1', 'typing', 'c2')]);
    });

    _testLive('the socket can not take changes nothing', (t) {
      final heard = t.joinedTo('game:1');
      final before = [...heard.events];
      t.socket.emitThrows = true;

      heard.subscription.signal('typing');
      t
        ..flush()
        ..elapse(const Duration(minutes: 1));

      expect(heard.events, before);
      expect(t.sentSince(), isEmpty, reason: 'not tried again');

      t.socket.emitThrows = false;
      t.elapse(const Duration(minutes: 1));

      expect(t.sentSince(), isEmpty, reason: 'nor kept for later');
    });

    _testLive('heard from the server is no frame of a live topic', (t) {
      final heard = t.joinedTo('game:1');
      final before = [...heard.events];

      t.hear('signal', {'topic': 'game:1', 'data': null});

      expect(heard.events, before);
    });
  });

  group('a signal on web', () {
    _testLive('waits for the guard, as a subscribe does', (t) {
      final heard = t.guardedJoinedTo('game:1');
      final answer = t.hold();

      heard.subscription.signal('typing');
      t.flush();

      expect(t.guard.asked, [_userId, _userId]);
      expect(t.sentSince(), isEmpty);

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sentSince(), [_signal('game:1', 'typing', 'c2')]);
    });

    for (final answer in [
      SessionConfirmation.notThisUser,
      SessionConfirmation.unanswered,
    ]) {
      _testLive('is not sent when the guard says ${answer.name}', (t) {
        final heard = t.guardedJoinedTo('game:1');
        final before = [...heard.events];
        t.hold().complete(answer);

        heard.subscription.signal('typing');
        t
          ..flush()
          ..elapse(const Duration(minutes: 1));

        expect(t.sentSince(), isEmpty);
        expect(heard.events, before);
        expect(t.guard.asked, hasLength(2), reason: 'not asked again');
      });
    }

    _testLive('is not sent when the guard throws', (t) {
      final live = t.liveWith(ThrowingSessionGuard(confirmFirst: 1));
      final heard = Heard(live.follow('game:1'));
      t
        ..accept()
        ..answer('game:1', 'c1');
      expect(t.sent(), [subscribe('game:1', 'c1')]);

      heard.subscription.signal('typing');
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1')]);
      unawaited(live.close());
    });

    _testLive('asks once while an ask is out, so none pile up', (t) {
      final heard = t.guardedJoinedTo('game:1');
      final answer = t.hold();

      heard.subscription.signal('typing');
      t.flush();
      heard.subscription.signal('typing');
      t.flush();

      expect(t.guard.asked, hasLength(2));

      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sentSince(), [_signal('game:1', 'typing', 'c2')]);

      t.hold().complete(SessionConfirmation.confirmed);
      heard.subscription.signal('typing');
      t.flush();

      expect(t.sentSince(), hasLength(2), reason: 'the next one asks');
    });

    _testLive('is dropped if its follower cancels before the answer', (t) {
      final heard = t.guardedJoinedTo('game:1');
      t.follow('game:1');
      final answer = t.hold();

      heard.subscription.signal('typing');
      t.flush();
      unawaited(heard.subscription.cancel());
      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sentSince(), isEmpty);
    });

    _testLive('is dropped if the connect ends before the answer', (t) {
      final heard = t.guardedJoinedTo('game:1');
      final answer = t.hold();
      heard.subscription.signal('typing');

      t
        ..flush()
        ..drop('transport close')
        ..hold().complete(SessionConfirmation.confirmed)
        ..accept()
        ..answer('game:1', 'c2');
      answer.complete(SessionConfirmation.confirmed);
      t.flush();

      expect(t.sentSince(), [subscribe('game:1', 'c2')]);
    });
  });
}

/// Runs [body] over a [_Live]: see [testLive].
void _testLive(String description, void Function(_Live t) body) =>
    testLive(description, _Live.new, body);

/// A [LiveHarness] with no guard, as on native, until [_Live.guardedJoinedTo]
/// swaps in one that asks [_Live.guard].
final class _Live extends LiveHarness {
  _Live(super.async) {
    live = liveWith(null);
  }

  final _HeldGuard guard = _HeldGuard();

  @override
  late LiveTopicsImpl live;

  /// How many frames had gone out on the first socket at [joinedTo]'s end.
  int _joinedAt = 0;

  LiveTopicsImpl liveWith(SessionIdentityGuard? guard) => keep(
    LiveTopicsImpl(
      connection,
      guard: guard,
      userId: guard == null ? null : _userId,
      random: const AtCap(),
      newCorrelationId: newCorrelationId,
    ),
  );

  /// Follows [topic], with the server's answer to it, whose subscribe has the
  /// id `c1`.
  Heard joinedTo(String topic) {
    final heard = follow(topic);
    accept();
    answer(topic, 'c1');
    _joinedAt = sent().length;
    return heard;
  }

  /// As [joinedTo], behind [guard], which confirms the subscribe.
  Heard guardedJoinedTo(String topic) {
    live = liveWith(guard);
    hold().complete(SessionConfirmation.confirmed);
    return joinedTo(topic);
  }

  /// Makes the guard's next question wait on what is returned.
  Completer<SessionConfirmation> hold() =>
      guard.next = Completer<SessionConfirmation>();

  /// What went out since [joinedTo], over every socket.
  List<RealtimeFrame> sentSince() => [
    for (final socket in sockets) ...socket.sent,
  ].sublist(_joinedAt);
}

/// A guard whose every question waits on [next].
final class _HeldGuard implements SessionIdentityGuard {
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
