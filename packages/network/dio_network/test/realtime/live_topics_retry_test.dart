import 'dart:async';
import 'dart:math';

import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/services.dart' show SessionRejectionSignal;
import 'package:network_interface/network_interface.dart';

import '../support/live_topics_support.dart';

/// Keeping live topics followed across reconnects, outages and refusals
/// (#1127): what interrupts a live topic, when it is tried again, and what
/// stops the trying. Time is faked, and every delay is its cap.
void main() {
  group('a namespace that drops', () {
    _testLive(
      'a dropped socket interrupts every topic and re-subscribes on reconnect',
      (t) {
        final one = t.follow('game:1');
        final two = t.follow('game:2');
        t
          ..accept()
          ..answer('game:1', 'c1', state: 1)
          ..answer('game:2', 'c2', state: 2)
          ..drop('transport close');

        expect(one.events, [
          joined(1, resumed: false),
          const LiveTopicInterrupted(),
        ]);
        expect(two.events, [
          joined(2, resumed: false),
          const LiveTopicInterrupted(),
        ]);

        t.accept();

        expect(t.sent(), [
          subscribe('game:1', 'c1'),
          subscribe('game:2', 'c2'),
          subscribe('game:1', 'c3'),
          subscribe('game:2', 'c4'),
        ]);

        t.answer('game:1', 'c3', state: 3);

        expect(one.events.last, joined(3, resumed: true));
        expect(two.events, hasLength(2), reason: 'not before its own answer');

        t.answer('game:2', 'c4', state: 4);

        expect(two.events.last, joined(4, resumed: true));
      },
    );

    _testLive('the same cause is told again in the next gap', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..answer('game:1', 'c1')
        ..drop('transport close')
        ..accept()
        ..answer('game:1', 'c2')
        ..drop('transport close');

      expect(heard.events, [
        joined(null, resumed: false),
        const LiveTopicInterrupted(),
        joined(null, resumed: true),
        const LiveTopicInterrupted(),
      ]);
    });

    _testLive('a reconnect socket.io makes by itself asks for no other', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('transport close')
        ..elapse(const Duration(minutes: 5));

      expect(t.socket.connects, 1, reason: 'socket.io is reconnecting it');
      expect(heard.events, [const LiveTopicInterrupted()]);

      t
        ..accept()
        ..answer('game:1', 'c2')
        ..elapse(const Duration(minutes: 5));

      expect(t.socket.connects, 1);
      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);
    });

    _testLive(
      'a namespace the server disconnected is reconnected with backoff',
      (t) {
        final heard = t.follow('game:1');
        t
          ..accept()
          ..drop('io server disconnect', reconnects: false);

        expect(heard.events, [const LiveTopicInterrupted()]);

        t.elapse(const Duration(milliseconds: 999));

        expect(t.socket.connects, 1);

        t.elapse(const Duration(milliseconds: 1));

        expect(t.socket.connects, 2);

        t.accept();

        expect(t.sent(), [
          subscribe('game:1', 'c1'),
          subscribe('game:1', 'c2'),
        ]);
      },
    );

    _testLive('a failed reconnect backs off 1 s, 2 s, 4 s, up to 30 s', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false);

      var connects = 1;
      for (final seconds in [1, 2, 4, 8, 16, 30, 30]) {
        t.elapse(Duration(seconds: seconds) - const Duration(milliseconds: 1));

        expect(t.socket.connects, connects, reason: 'before $seconds s');

        t.elapse(const Duration(milliseconds: 1));

        expect(t.socket.connects, connects += 1, reason: 'at $seconds s');

        t.refuseHandshake({'statusCode': 503});
      }
    });

    _testLive('a topic joining starts the reconnect backoff over', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 1))
        ..refuseHandshake({'statusCode': 503})
        ..elapse(const Duration(seconds: 2));
      expect(t.socket.connects, 3);

      t
        ..accept()
        ..answer('game:1', 'c2')
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(milliseconds: 999));

      expect(t.socket.connects, 3);

      t.elapse(const Duration(milliseconds: 1));

      expect(t.socket.connects, 4, reason: '1 s after the drop, not 4 s');
    });

    _testLive('a server that takes each connect and drops it is asked ever '
        'more slowly', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false);

      var connects = 1;
      for (final seconds in [1, 2, 4, 8, 16, 30, 30]) {
        t.elapse(Duration(seconds: seconds) - const Duration(milliseconds: 1));

        expect(t.socket.connects, connects, reason: 'before $seconds s');

        t.elapse(const Duration(milliseconds: 1));

        expect(t.socket.connects, connects += 1, reason: 'at $seconds s');

        t
          ..accept()
          ..drop('io server disconnect', reconnects: false);
      }
    });

    _testLive('a reconnect that fails is told only when its cause differs', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 1))
        ..refuseHandshake('down');

      expect(
        heard.events,
        [const LiveTopicInterrupted()],
        reason: 'no code and no status, as the drop had',
      );

      t
        ..elapse(const Duration(seconds: 2))
        ..refuseHandshake({'statusCode': 503});

      expect(heard.events, [
        const LiveTopicInterrupted(),
        const LiveTopicInterrupted(statusCode: 503),
      ]);

      t
        ..elapse(const Duration(seconds: 4))
        ..refuseHandshake({'statusCode': 503});

      expect(heard.events, hasLength(2), reason: 'the same cause again');

      t
        ..elapse(const Duration(seconds: 8))
        ..refuseHandshake('down');

      expect(heard.events.last, const LiveTopicInterrupted());
      expect(heard.events, hasLength(3));
    });
  });

  group('a first connect that fails', () {
    _testLive('a first connect that fails interrupts and retries', (t) {
      final heard = t.follow('game:1');
      t.socket.fail('down');
      t.async.flushMicrotasks();

      expect(heard.events, [const LiveTopicInterrupted()]);

      // socket.io goes on retrying a connect that failed on the way, so each
      // ask fails at once until one of its retries gets through.
      t.elapse(const Duration(seconds: 7));

      expect(heard.events, [const LiveTopicInterrupted()]);

      t.accept();

      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.answer('game:1', 'c1', state: 1);

      expect(heard.events, [
        const LiveTopicInterrupted(),
        joined(1, resumed: true),
      ]);
    });

    _testLive('a refused first connect is told with its status', (t) {
      final heard = t.follow('game:1');
      t.refuseHandshake({'statusCode': 503});

      expect(heard.events, [const LiveTopicInterrupted(statusCode: 503)]);

      t.elapse(const Duration(seconds: 1));

      expect(t.socket.connects, 2);
    });

    test('ready() is asked again on the backoff while it keeps failing', () {
      fakeAsync((async) {
        final lease = _ScriptedLease()
          ..onReady = () => Future.error(
            const RealtimeUnavailableException('down'),
          );
        final live = LiveTopicsImpl(
          _ScriptedConnection(lease),
          random: const AtCap(),
          newCorrelationId: () => 's1',
        );
        final heard = Heard(live.follow('game:1'));
        async.flushMicrotasks();

        expect(lease.readies, 1);

        var readies = 1;
        for (final seconds in [1, 2, 4]) {
          async.elapse(
            Duration(seconds: seconds) - const Duration(milliseconds: 1),
          );

          expect(lease.readies, readies, reason: 'before $seconds s');

          async.elapse(const Duration(milliseconds: 1));

          expect(lease.readies, readies += 1, reason: 'at $seconds s');
        }
        expect(heard.events, [const LiveTopicInterrupted()]);

        // A connect frame arriving first calls the next ask off.
        lease
          ..connected = true
          ..hear((event: RealtimeLease.connectEvent, data: null));
        async.elapse(const Duration(seconds: 9));

        expect(lease.readies, readies);
        expect(lease.sent, [subscribe('game:1', 's1')]);

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });
  });

  test('a ready() that throws outright is a failed ask like any other', () {
    fakeAsync((async) {
      final lease = _ScriptedLease()
        ..onReady = () => throw const RealtimeUnavailableException('down');
      final live = LiveTopicsImpl(
        _ScriptedConnection(lease),
        random: const AtCap(),
      );
      final heard = Heard(live.follow('game:1'));
      async.elapse(const Duration(milliseconds: 999));

      expect(heard.events, [const LiveTopicInterrupted()]);
      expect(lease.readies, 1);

      async.elapse(const Duration(milliseconds: 1));

      expect(lease.readies, 2);

      unawaited(live.close());
      async.flushMicrotasks();
    });
  });

  test('an ask answered by a namespace that is not connected is repeated', () {
    // As when it connected and dropped again before the answer was read.
    fakeAsync((async) {
      final lease = _ScriptedLease();
      final live = LiveTopicsImpl(
        _ScriptedConnection(lease),
        random: const AtCap(),
      )..follow('game:1');
      async.flushMicrotasks();

      // No topic was told it is interrupted, so there is nothing to retry.
      unawaited(live.retry());
      async.elapse(const Duration(milliseconds: 999));

      expect(lease.readies, 1);

      async.elapse(const Duration(milliseconds: 1));

      expect(lease.readies, 2);
      expect(lease.emits, 0);

      unawaited(live.close());
      async.flushMicrotasks();
    });
  });

  test('a drop while the lease is being asked waits for its answer', () {
    // The backoff runs from the ask that failed, not from the drop.
    fakeAsync((async) {
      final ask = Completer<void>();
      final lease = _ScriptedLease()..onReady = () => ask.future;
      final live = LiveTopicsImpl(
        _ScriptedConnection(lease),
        random: const AtCap(),
      )..follow('game:1');
      lease
        ..connected = true
        ..hear((event: RealtimeLease.connectEvent, data: null))
        ..connected = false
        ..hear((event: RealtimeLease.disconnectEvent, data: 'transport close'));
      async.elapse(const Duration(milliseconds: 500));
      ask.completeError(const RealtimeUnavailableException('down'));
      async.elapse(const Duration(milliseconds: 999));

      expect(lease.readies, 1);

      async.elapse(const Duration(milliseconds: 1));

      expect(lease.readies, 2);

      unawaited(live.close());
      async.flushMicrotasks();
    });
  });

  group('while the namespace is down', () {
    _testLive('a new follower of an interrupted topic hears it at once', (t) {
      t
        ..follow('game:1')
        ..refuseHandshake({'statusCode': 503});

      final later = t.follow('game:1');
      t.async.flushMicrotasks();

      expect(later.events, [const LiveTopicInterrupted(statusCode: 503)]);
    });

    _testLive('a topic first followed then hears it at once too', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('transport close');

      final other = t.follow('game:2');
      t.async.flushMicrotasks();

      expect(other.events, [const LiveTopicInterrupted()]);

      t
        ..accept()
        ..answer('game:2', 'c3');

      expect(other.events.last, joined(null, resumed: true));
    });

    _testLive('a topic followed once it is back hears no interruption', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('transport close')
        ..accept();

      final other = t.follow('game:2');
      t.async.flushMicrotasks();

      expect(other.events, isEmpty);
    });
  });

  group('a topic the server can not serve for now', () {
    const almost = Duration(milliseconds: 999);
    const theRest = Duration(milliseconds: 1);

    _testLive('topic:unavailable interrupts and re-subscribes after backoff', (
      t,
    ) {
      final heard = t.follow('game:1');
      final other = t.follow('game:2');
      t
        ..accept()
        ..answer('game:1', 'c1', state: 1)
        ..answer('game:2', 'c2')
        ..hear('topic:unavailable', {
          'topic': 'game:1',
          'code': 'DATABASE_UNAVAILABLE',
        });

      expect(heard.events, [
        joined(1, resumed: false),
        const LiveTopicInterrupted(code: 'DATABASE_UNAVAILABLE'),
      ]);
      expect(other.events, [joined(null, resumed: false)]);

      t.elapse(almost);

      expect(t.sent(), hasLength(2));

      t.elapse(theRest);

      expect(t.sent(), hasLength(3));
      expect(t.sent().last, subscribe('game:1', 'c3'));

      t.answer('game:1', 'c3', state: 2);

      expect(heard.events.last, joined(2, resumed: true));
      expect(other.events, hasLength(1), reason: 'only the topic it names');
    });

    for (final (description, status, code, fields) in [
      ('a 429 refusal retries the subscribe with backoff', 429, null, null),
      ('a 503 refusal retries', 503, 'DATABASE_UNAVAILABLE', null),
      ('a refusal with no status retries', null, null, null),
      ('a 408 refusal retries', 408, null, null),
      (
        'a 409 the server says to retry retries',
        409,
        'DEADLOCK',
        {'retryable': true},
      ),
    ]) {
      _testLive(description, (t) {
        final heard = t.follow('game:1');
        t
          ..accept()
          ..refuse('c1', status: status, code: code, fields: fields ?? {});

        expect(heard.events, [
          LiveTopicInterrupted(code: code, statusCode: status),
        ]);
        expect(heard.done, isFalse);

        t.elapse(almost);

        expect(t.sent(), [subscribe('game:1', 'c1')]);

        t.elapse(theRest);

        expect(t.sent(), [
          subscribe('game:1', 'c1'),
          subscribe('game:1', 'c2'),
        ]);

        t.answer('game:1', 'c2');

        expect(heard.events.last, joined(null, resumed: true));
      });
    }

    _testLive('a topic refused again and again backs off 1 s, 2 s, 4 s', (t) {
      final heard = t.follow('game:1');
      t.accept();

      var subscribes = 1;
      for (final seconds in [1, 2, 4]) {
        t
          ..refuse('c$subscribes', status: 429)
          ..elapse(Duration(seconds: seconds) - theRest);

        expect(t.sent(), hasLength(subscribes), reason: 'before $seconds s');

        t.elapse(theRest);

        expect(t.sent(), hasLength(subscribes += 1), reason: 'at $seconds s');
      }
      expect(
        heard.events,
        [const LiveTopicInterrupted(statusCode: 429)],
        reason: 'one gap, told once',
      );
    });

    _testLive("a topic's backoff resets once it joins", (t) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 429)
        ..elapse(const Duration(seconds: 1))
        ..refuse('c2', status: 429)
        ..elapse(const Duration(seconds: 2))
        ..answer('game:1', 'c3')
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'})
        ..elapse(almost);

      expect(t.sent(), hasLength(3));

      t.elapse(theRest);

      expect(t.sent().last, subscribe('game:1', 'c4'));
    });

    _testLive('each topic keeps a backoff of its own', (t) {
      t
        ..follow('game:1')
        ..follow('game:2')
        ..accept()
        ..answer('game:2', 'c2')
        ..refuse('c1', status: 429)
        ..elapse(const Duration(seconds: 1))
        ..refuse('c3', status: 429)
        // game:1 now waits 2 s. game:2 has never been refused.
        ..hear('topic:unavailable', {'topic': 'game:2', 'code': 'X'})
        ..elapse(const Duration(seconds: 1));

      expect(t.sent().last, subscribe('game:2', 'c4'));

      t.elapse(const Duration(seconds: 1));

      expect(t.sent().last, subscribe('game:1', 'c5'));
    });

    _testLive('a topic told unavailable again is re-subscribed once', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..answer('game:1', 'c1')
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'})
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'})
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'Y'})
        ..elapse(const Duration(seconds: 9));

      expect(heard.events, [
        joined(null, resumed: false),
        const LiveTopicInterrupted(code: 'X'),
        // Only a code or status that differs from the last is told.
        const LiveTopicInterrupted(code: 'Y'),
      ]);
      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:1', 'c2'),
      ]);
    });

    _testLive('an answer that comes after topic:unavailable joins nothing', (
      t,
    ) {
      // The server joined the socket, took it out again, and only then
      // answered the subscribe: the socket is in no room.
      final heard = t.follow('game:1');
      t
        ..accept()
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'})
        ..answer('game:1', 'c1');

      expect(heard.events, [const LiveTopicInterrupted(code: 'X')]);

      t
        ..elapse(const Duration(seconds: 1))
        ..answer('game:1', 'c2');

      expect(heard.events.last, joined(null, resumed: true));
    });

    _testLive('a refusal heard twice is retried once', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 503)
        ..refuse('c1', status: 503)
        ..elapse(const Duration(seconds: 9));

      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:1', 'c2'),
      ]);
    });

    _testLive('a new follower of a topic waiting to retry hears why at once', (
      t,
    ) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 503, code: 'DATABASE_UNAVAILABLE');

      final later = t.follow('game:1');
      t.async.flushMicrotasks();

      expect(later.events, [
        const LiveTopicInterrupted(
          code: 'DATABASE_UNAVAILABLE',
          statusCode: 503,
        ),
      ]);
      expect(t.sent(), hasLength(1), reason: 'it waits with the topic');
    });

    _testLive('a drop while a topic waits subscribes it once on reconnect', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..refuse('c1', status: 429)
        ..drop('transport close')
        ..accept();

      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:1', 'c2'),
      ]);

      t.elapse(const Duration(seconds: 9));

      expect(t.sent(), hasLength(2), reason: 'its own wait was called off');
      expect(heard.events, [
        const LiveTopicInterrupted(statusCode: 429),
        const LiveTopicInterrupted(),
      ]);
    });

    _testLive('a topic unfollowed while it waits is not subscribed again', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:2', 'c2')
        ..refuse('c1', status: 429);

      unawaited(heard.subscription.cancel());
      t.async.flushMicrotasks();

      expect(t.async.pendingTimers, isEmpty, reason: 'its wait is called off');

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:2', 'c2'),
        unsubscribe('game:1', 'c3'),
      ]);
    });

    _testLive('a topic lost while it waits is not subscribed again', (t) {
      final heard = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:1', 'c1')
        ..answer('game:2', 'c2')
        ..hear('topic:unavailable', {'topic': 'game:1', 'code': 'X'})
        ..hear('topic:revoked', {'topic': 'game:1', 'code': 'GONE'});

      expect(heard.events.last, const LiveTopicLost(code: 'GONE'));
      expect(t.async.pendingTimers, isEmpty, reason: 'its wait is called off');

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(2));
    });
  });

  group('a subscribe the server leaves unanswered', () {
    _testLive('interrupts the topic after 10 s, and goes out again', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(milliseconds: 9999));

      expect(heard.events, isEmpty);

      t.elapse(const Duration(milliseconds: 1));

      expect(heard.events, [const LiveTopicInterrupted()]);
      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.elapse(const Duration(seconds: 1));

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);

      // Overdue again, and told once: it is the same gap.
      t.elapse(const Duration(seconds: 12));

      expect(t.sent().last, subscribe('game:1', 'c3'));
      expect(heard.events, hasLength(1));

      t
        ..answer('game:1', 'c3')
        ..elapse(const Duration(minutes: 5));

      expect(heard.events.last, joined(null, resumed: true));
      expect(t.sent(), hasLength(3), reason: 'nothing is left waiting');
    });

    _testLive('joins all the same if the answer comes late', (t) {
      // A slow server's answer is still the latest subscribe's.
      final heard = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(milliseconds: 10500))
        ..answer('game:1', 'c1', state: 1);

      expect(heard.events, [
        const LiveTopicInterrupted(),
        joined(1, resumed: true),
      ]);

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive('is lost all the same if it is refused late', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..elapse(const Duration(milliseconds: 10500))
        ..refuse('c1', status: 404, code: 'LIVE_TOPIC_NOT_FOUND');

      expect(
        heard.events.last,
        const LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404),
      );
    });

    _testLive('goes out again at once on retry()', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..elapse(const Duration(seconds: 10));

      unawaited(t.live.retry());
      t.flush();

      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);
    });

    _testLive('is waited on no more once its topic is unfollowed', (t) {
      final heard = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:2', 'c2');
      unawaited(heard.subscription.cancel());
      t.flush();

      expect(t.async.pendingTimers, isEmpty);
    });

    test('is tried again when the socket could not take it', () {
      fakeAsync((async) {
        final lease = _ScriptedLease()
          ..connected = true
          ..emitThrows = true;
        var ids = 0;
        final live = LiveTopicsImpl(
          _ScriptedConnection(lease),
          random: const AtCap(),
          newCorrelationId: () => 's${++ids}',
        );
        final heard = Heard(live.follow('game:1'));
        async.flushMicrotasks();

        expect(lease.emits, 1);
        expect(heard.events, [const LiveTopicInterrupted()]);

        lease.emitThrows = false;
        async.elapse(const Duration(seconds: 1));

        expect(lease.sent, [subscribe('game:1', 's2')]);

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });
  });

  group('a revoke that crosses a later subscribe', () {
    /// Joins `game:1`, unfollows it and follows it again on one connect,
    /// whose new subscribe goes out as c4. The server's revoke of the first
    /// following then arrives.
    Heard revokeCrossing(_Live t) {
      final first = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:1', 'c1')
        ..answer('game:2', 'c2');
      unawaited(first.subscription.cancel());
      t.flush();
      final again = t.follow('game:1');
      t
        ..flush()
        ..hear('topic:revoked', {'topic': 'game:1', 'code': 'GONE'});

      expect(t.sent().last, subscribe('game:1', 'c4'));
      return again;
    }

    _testLive('does not lose the topic, which is subscribed again', (t) {
      final heard = revokeCrossing(t);

      expect(heard.done, isFalse);
      expect(heard.events, [const LiveTopicInterrupted(code: 'GONE')]);

      t.elapse(const Duration(seconds: 1));

      expect(t.sent().last, subscribe('game:1', 'c5'));

      t.answer('game:1', 'c5');

      expect(heard.events.last, joined(null, resumed: true));
    });

    _testLive('makes the answer it crossed no longer trusted', (t) {
      // The server joins, and may revoke before it answers, so the answer
      // can't say whether the socket is still in the topic.
      final heard = revokeCrossing(t);
      t.answer('game:1', 'c4');

      expect(heard.events, [const LiveTopicInterrupted(code: 'GONE')]);
    });

    _testLive('loses the topic once the next subscribe is refused', (t) {
      final heard = revokeCrossing(t);
      t
        ..elapse(const Duration(seconds: 1))
        ..refuse('c5', status: 404, code: 'LIVE_TOPIC_NOT_FOUND');

      expect(
        heard.events.last,
        const LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404),
      );
      expect(heard.done, isTrue);
    });
  });

  group('a refused unsubscribe', () {
    /// Follows `game:1` (c1) and `game:2` (c2), then unfollows `game:1`,
    /// whose unsubscribe goes out as c3. Returns the follower of `game:2`,
    /// which holds the lease.
    Heard unfollowOne(_Live t) {
      final one = t.follow('game:1');
      final holder = t.follow('game:2');
      t
        ..accept()
        ..answer('game:2', 'c2');
      unawaited(one.subscription.cancel());
      t.async.flushMicrotasks();

      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:2', 'c2'),
        unsubscribe('game:1', 'c3'),
      ]);
      return holder;
    }

    _testLive('a refused unsubscribe is retried after a backoff', (t) {
      unfollowOne(t);

      t
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..elapse(const Duration(milliseconds: 999));

      expect(t.sent(), hasLength(3));

      t.elapse(const Duration(milliseconds: 1));

      expect(t.sent(), hasLength(4));
      expect(t.sent().last, unsubscribe('game:1', 'c4'));

      t
        ..refuse('c4', status: 503, pattern: 'unsubscribe')
        ..elapse(const Duration(milliseconds: 1999));

      expect(t.sent(), hasLength(4));

      t.elapse(const Duration(milliseconds: 1));

      expect(t.sent(), hasLength(5));
      expect(t.sent().last, unsubscribe('game:1', 'c5'));

      // One the server takes is answered with nothing, and that is the end.
      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(5));
    });

    _testLive(
      'a refused unsubscribe is not retried once the topic is followed again',
      (t) {
        unfollowOne(t);
        t.refuse('c3', status: 429, pattern: 'unsubscribe');

        final again = t.follow('game:1');
        t.elapse(const Duration(seconds: 9));

        expect(t.sent(), hasLength(4));
        expect(t.sent().last, subscribe('game:1', 'c4'));

        t.answer('game:1', 'c4');

        expect(again.events, [joined(null, resumed: false)]);
      },
    );

    _testLive(
      'a refused unsubscribe is still retried after a follow cancelled before '
      'its subscribe went out',
      (t) {
        unfollowOne(t);
        t.refuse('c3', status: 429, pattern: 'unsubscribe');

        final again = t.follow('game:1');
        unawaited(again.subscription.cancel());
        t.elapse(const Duration(seconds: 1));

        expect(t.sent(), hasLength(4));
        expect(t.sent().last, unsubscribe('game:1', 'c4'));
      },
    );

    _testLive('a refused unsubscribe outlasts the unsubscribes kept', (t) {
      unfollowOne(t);
      t.refuse('c3', status: 429, pattern: 'unsubscribe');
      for (var i = 0; i < 200; i++) {
        final other = t.follow('other:$i');
        t.flush();
        unawaited(other.subscription.cancel());
        t.flush();
      }
      final sent = t.sent().length;

      t.elapse(const Duration(seconds: 1));

      expect(t.sent(), hasLength(sent + 1));
      expect(t.sent().last, unsubscribe('game:1', 'c404'));
    });

    test('an unsubscribe the socket could not take is tried again', () {
      fakeAsync((async) {
        final lease = _ScriptedLease();
        var ids = 0;
        final live = LiveTopicsImpl(
          _ScriptedConnection(lease),
          random: const AtCap(),
          newCorrelationId: () => 's${++ids}',
        );
        final one = live.follow('game:1');
        live.follow('game:2');
        lease
          ..connected = true
          ..hear((event: RealtimeLease.connectEvent, data: null));
        async.flushMicrotasks();
        lease.emitThrows = true;
        unawaited(one.cancel());
        async.flushMicrotasks();

        expect(lease.emits, 3, reason: 'the unsubscribe was tried');

        lease.emitThrows = false;
        async.elapse(const Duration(milliseconds: 999));

        expect(lease.sent, hasLength(2));

        async.elapse(const Duration(milliseconds: 1));

        expect(lease.sent.last, unsubscribe('game:1', 's4'));

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });

    _testLive(
      'a refusal that comes once the topic is followed again changes nothing',
      (t) {
        unfollowOne(t);

        final again = t.follow('game:1');
        t
          ..refuse('c3', status: 429, pattern: 'unsubscribe')
          ..elapse(const Duration(seconds: 9));

        expect(t.sent(), hasLength(4));
        expect(t.sent().last, subscribe('game:1', 'c4'));
        expect(again.events, isEmpty);
      },
    );

    test('a retried unsubscribe the socket can not take escapes nothing', () {
      fakeAsync((async) {
        final escaped = <Object>[];
        runZonedGuarded(() {
          final lease = _ScriptedLease();
          var ids = 0;
          final live = LiveTopicsImpl(
            _ScriptedConnection(lease),
            random: const AtCap(),
            newCorrelationId: () => 's${++ids}',
          );
          final one = live.follow('game:1');
          live.follow('game:2');
          lease
            ..connected = true
            ..hear((event: RealtimeLease.connectEvent, data: null));
          async.flushMicrotasks();
          unawaited(one.cancel());
          lease.hear((
            event: 'exception',
            data: {
              'statusCode': 429,
              'pattern': 'unsubscribe',
              'correlationId': 's3',
            },
          ));
          async.flushMicrotasks();
          lease.emitThrows = true;

          async.elapse(const Duration(seconds: 1));

          expect(lease.emits, 4, reason: 'it was tried');

          unawaited(live.close());
          async.flushMicrotasks();
        }, (error, _) => escaped.add(error));

        expect(escaped, isEmpty);
      });
    });

    _testLive('a refusal of an unsubscribe heard twice is retried once', (t) {
      unfollowOne(t);

      t
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(4));
      expect(t.sent().last, unsubscribe('game:1', 'c4'));
    });

    _testLive('an unsubscribe refused for good is dropped', (t) {
      unfollowOne(t);

      t
        ..refuse('c3', status: 400, pattern: 'unsubscribe')
        ..elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(3));
    });

    _testLive('a refused unsubscribe is not retried once the namespace drops', (
      t,
    ) {
      // The server forgot every subscription with the connection.
      unfollowOne(t);

      t
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..drop('transport close')
        ..accept()
        ..answer('game:2', 'c4')
        ..elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(4));
      expect(t.sent().last, subscribe('game:2', 'c4'));
    });

    _testLive('a refused unsubscribe is not retried once the lease is gone', (
      t,
    ) {
      final holder = unfollowOne(t);
      t.refuse('c3', status: 429, pattern: 'unsubscribe');

      // The lease goes with the last topic followed.
      unawaited(holder.subscription.cancel());
      t.async.flushMicrotasks();

      expect(t.socket.disposed, isTrue);
      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(4));
      expect(t.sent().last, unsubscribe('game:2', 'c4'));
    });

    _testLive('only the latest 200 unsubscribes of a connect are remembered', (
      t,
    ) {
      // `hold` is c1. Topic n is subscribed as c(2n+2) and unsubscribed as
      // c(2n+3), so the first unsubscribe is c3 and the 201st c403.
      t
        ..follow('hold')
        ..accept()
        ..answer('hold', 'c1');
      for (var n = 0; n <= 200; n++) {
        final heard = t.follow('game:$n');
        t.async.flushMicrotasks();
        unawaited(heard.subscription.cancel());
        t.async.flushMicrotasks();
      }
      expect(t.sent().last, unsubscribe('game:200', 'c403'));
      final sent = t.sent().length;

      t
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(sent), reason: 'the oldest was forgotten');

      t
        ..refuse('c403', status: 429, pattern: 'unsubscribe')
        ..elapse(const Duration(seconds: 1));

      expect(t.sent().last, unsubscribe('game:200', 'c404'));
    });
  });

  group('a session the server refuses', () {
    const almostTheCap = Duration(milliseconds: 29999);
    const theRest = Duration(milliseconds: 1);
    const unauthorized = {'statusCode': 401, 'message': 'Unauthorized'};

    _testLive(
      'auth:error reports the session and keeps retrying at the 30 s cap',
      (t) {
        final heard = t.follow('game:1');
        final unanswered = t.follow('game:2');
        t
          ..accept()
          ..answer('game:1', 'c1', state: 1)
          ..hear('auth:error', unauthorized);

        expect(t.rejections.reports, 1);
        expect(heard.events, [
          joined(1, resumed: false),
          const LiveTopicInterrupted(statusCode: 401),
        ]);
        expect(unanswered.events, [
          const LiveTopicInterrupted(statusCode: 401),
        ]);

        // The server closes the socket right after.
        t.drop('io server disconnect', reconnects: false);

        expect(
          heard.events,
          hasLength(2),
          reason: 'the drop of a connect already over is no new cause',
        );

        t.elapse(almostTheCap);

        expect(t.socket.connects, 1);

        t.elapse(theRest);

        expect(t.socket.connects, 2);

        t
          ..accept()
          ..answer('game:1', 'c3', state: 2);

        expect(heard.events.last, joined(2, resumed: true));
        expect(t.rejections.reports, 1);
      },
    );

    _testLive('auth:error is told to a topic already interrupted', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..refuse('c1', status: 503, code: 'DATABASE_UNAVAILABLE')
        ..hear('auth:error', unauthorized)
        ..elapse(const Duration(seconds: 29));

      expect(heard.events, [
        const LiveTopicInterrupted(
          code: 'DATABASE_UNAVAILABLE',
          statusCode: 503,
        ),
        const LiveTopicInterrupted(statusCode: 401),
      ]);
      expect(
        t.sent(),
        [subscribe('game:1', 'c1')],
        reason: 'its own wait ended with the connect',
      );
    });

    _testLive(
      'a 401 handshake refusal reports the session and retries at the cap',
      (t) {
        final heard = t.follow('game:1');
        t.refuseHandshake(unauthorized);

        expect(t.rejections.reports, 1);
        expect(heard.events, [const LiveTopicInterrupted(statusCode: 401)]);

        t.elapse(almostTheCap);

        expect(t.socket.connects, 1);

        t.elapse(theRest);

        expect(t.socket.connects, 2);
      },
    );

    _testLive('a 401 refusal of a subscribe reports and retries it', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..refuse('c1', status: 401);

      expect(t.rejections.reports, 1);
      expect(heard.events, [const LiveTopicInterrupted(statusCode: 401)]);
      expect(heard.done, isFalse, reason: 'not final');

      t.elapse(const Duration(milliseconds: 999));

      expect(t.sent(), [subscribe('game:1', 'c1')]);

      t.elapse(theRest);

      expect(
        t.sent(),
        [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')],
        reason: "retried on the live topic's own backoff",
      );

      t.refuse('c2', status: 401);

      expect(t.rejections.reports, 1, reason: 'reported once for each hold');
      expect(heard.events, hasLength(1));

      // The namespace's backoff is held at the cap.
      t
        ..drop('io server disconnect', reconnects: false)
        ..elapse(almostTheCap);

      expect(t.socket.connects, 1);

      t.elapse(theRest);

      expect(t.socket.connects, 2);

      t
        ..accept()
        ..answer('game:1', 'c3');

      expect(heard.events.last, joined(null, resumed: true));
    });

    _testLive('a 403 refusal retries at the cap without a report', (t) {
      final heard = t.follow('game:1');
      t.refuseHandshake({'statusCode': 403, 'message': 'Forbidden'});

      expect(t.rejections.reports, 0);
      expect(heard.events, [const LiveTopicInterrupted(statusCode: 403)]);

      t.elapse(almostTheCap);

      expect(t.socket.connects, 1);

      t.elapse(theRest);

      expect(t.socket.connects, 2);
    });

    _testLive('a refusal that stands is reported once, until a topic joins', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..hear('auth:error', unauthorized)
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 30))
        ..refuseHandshake(unauthorized);

      expect(t.rejections.reports, 1, reason: 'the same refusal, held');
      expect(heard.events, [const LiveTopicInterrupted(statusCode: 401)]);

      t.elapse(almostTheCap);

      expect(t.socket.connects, 2, reason: 'it stays at the cap');

      t
        ..elapse(theRest)
        ..refuseHandshake(unauthorized);

      expect(t.socket.connects, 3);
      expect(t.rejections.reports, 1);
      expect(heard.events, hasLength(1));

      // A topic joining ends the hold, so the next refusal is news again.
      t
        ..elapse(const Duration(seconds: 30))
        ..accept()
        ..answer('game:1', 'c2')
        ..hear('auth:error', unauthorized);

      expect(t.rejections.reports, 2);
    });

    _testLive('a connect with no join keeps the hold and makes no report', (t) {
      // The server takes the handshake and still refuses every frame.
      final heard = t.follow('game:1');
      t
        ..accept()
        ..hear('auth:error', unauthorized)
        // It closes the transport, which socket.io reconnects by itself.
        ..drop('transport close')
        ..accept();
      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);

      t
        ..hear('auth:error', unauthorized)
        ..drop('io server disconnect', reconnects: false);

      expect(t.rejections.reports, 1);
      expect(heard.events, [const LiveTopicInterrupted(statusCode: 401)]);

      t.elapse(almostTheCap);

      expect(t.socket.connects, 1, reason: 'still at the cap');

      t.elapse(theRest);

      expect(t.socket.connects, 2);
    });

    _testLive('a hold outlasts a connect that no topic joins on', (t) {
      t
        ..follow('game:1')
        ..refuseHandshake(unauthorized)
        ..elapse(const Duration(seconds: 30))
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(almostTheCap);

      expect(t.socket.connects, 2, reason: 'still at the cap');

      t.elapse(theRest);

      expect(t.socket.connects, 3);
    });

    _testLive('a topic joining ends the hold', (t) {
      t
        ..follow('game:1')
        ..refuseHandshake(unauthorized)
        ..elapse(const Duration(seconds: 30))
        ..accept()
        ..answer('game:1', 'c1')
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(milliseconds: 999));

      expect(t.socket.connects, 2);

      t.elapse(const Duration(milliseconds: 1));

      expect(t.socket.connects, 3, reason: '1 s after the drop, not 30 s');
    });

    _testLive('a 401 after a 403 is reported, once', (t) {
      final heard = t.follow('game:1');
      t
        ..refuseHandshake({'statusCode': 403, 'message': 'Forbidden'})
        ..elapse(const Duration(seconds: 30))
        ..refuseHandshake(unauthorized);

      expect(t.rejections.reports, 1);
      expect(heard.events, [
        const LiveTopicInterrupted(statusCode: 403),
        const LiveTopicInterrupted(statusCode: 401),
      ]);

      t.elapse(almostTheCap);

      expect(t.socket.connects, 2, reason: 'held all along');

      t
        ..elapse(theRest)
        ..refuseHandshake(unauthorized);

      expect(t.socket.connects, 3);
      expect(t.rejections.reports, 1);
    });

    _testLive('a new lease reports a refusal that stands afresh', (t) {
      final first = t.follow('game:1');
      t.refuseHandshake(unauthorized);
      unawaited(first.subscription.cancel());
      t.async.flushMicrotasks();
      expect(t.socket.disposed, isTrue);

      t
        ..follow('game:1')
        ..refuseHandshake(unauthorized);

      expect(t.rejections.reports, 2);
    });

    _testLive('a refused session is told over an outage already told', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 1))
        ..refuseHandshake(unauthorized);

      expect(heard.events, [
        const LiveTopicInterrupted(),
        const LiveTopicInterrupted(statusCode: 401),
      ]);

      t
        ..elapse(const Duration(seconds: 30))
        ..refuseHandshake(unauthorized);

      expect(heard.events, hasLength(2));
      expect(t.rejections.reports, 1);
    });

    _testLive('an outage after a refused session is told, and still held', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..refuseHandshake(unauthorized)
        ..elapse(const Duration(seconds: 30))
        ..refuseHandshake({'statusCode': 503})
        ..elapse(almostTheCap);

      expect(heard.events, [
        const LiveTopicInterrupted(statusCode: 401),
        const LiveTopicInterrupted(statusCode: 503),
      ]);
      expect(t.socket.connects, 2);

      t.elapse(theRest);

      expect(t.socket.connects, 3);
    });

    _testLive('a topic followed after auth:error waits for the reconnect', (t) {
      // Nothing more is sent on a connect the server has refused the
      // session on, even before it closes the socket.
      final first = t.follow('game:1');
      t
        ..accept()
        ..hear('auth:error', unauthorized);

      // game:2 holds the lease, so the cancel below is game:1's last, and
      // nothing but the refused connect keeps its unsubscribe from going out.
      final later = t.follow('game:2');
      unawaited(first.subscription.cancel());
      t.async.flushMicrotasks();

      expect(later.events, [const LiveTopicInterrupted(statusCode: 401)]);
      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive(
      'a socket the server leaves open after auth:error is tried again',
      (
        t,
      ) {
        t
          ..follow('game:1')
          ..accept()
          ..hear('auth:error', unauthorized)
          ..elapse(almostTheCap);

        expect(t.sent(), [subscribe('game:1', 'c1')]);

        t.elapse(theRest);

        expect(t.socket.connects, 1, reason: 'it never dropped');
        expect(t.sent(), [
          subscribe('game:1', 'c1'),
          subscribe('game:1', 'c2'),
        ]);
      },
    );

    test('with nowhere to report, a refused session still retries', () {
      fakeAsync((async) {
        final lease = _ScriptedLease()
          ..onReady = () => Future.error(
            const RealtimeUnavailableException('refused', statusCode: 401),
          );
        final live = LiveTopicsImpl(
          _ScriptedConnection(lease),
          random: const AtCap(),
        );
        final heard = Heard(live.follow('game:1'));
        async.elapse(almostTheCap);

        expect(lease.readies, 1);
        expect(heard.events, [const LiveTopicInterrupted(statusCode: 401)]);

        async.elapse(theRest);

        expect(lease.readies, 2);

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });

    test('a report that fails escapes nothing', () {
      fakeAsync((async) {
        final errors = <Object>[];
        runZonedGuarded(() {
          final t = _Live(async, sessionRejection: _FailingRejections())
            ..follow('game:1')
            ..refuseHandshake(unauthorized)
            ..elapse(const Duration(seconds: 30));

          expect(t.socket.connects, 2);

          t.end();
        }, (error, _) => errors.add(error));

        expect(errors, isEmpty);
      });
    });
  });

  group('retry()', () {
    const unauthorized = {'statusCode': 401, 'message': 'Unauthorized'};

    _testLive('retry() reconnects at once and resets the backoff', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..hear('auth:error', unauthorized)
        ..drop('io server disconnect', reconnects: false);

      unawaited(t.live.retry());
      t.async.flushMicrotasks();

      expect(t.socket.connects, 2, reason: 'with no time passed');

      t
        ..refuseHandshake('down')
        ..elapse(const Duration(milliseconds: 999));

      expect(t.socket.connects, 2);

      t.elapse(const Duration(milliseconds: 1));

      expect(t.socket.connects, 3, reason: '1 s later, not 30 s');
    });

    _testLive(
      'retry() re-subscribes interrupted topics at once while connected',
      (t) {
        final heard = t.follow('game:1');
        t
          ..follow('game:2')
          ..accept()
          ..answer('game:1', 'c1')
          ..answer('game:2', 'c2')
          ..hear('topic:unavailable', {
            'topic': 'game:1',
            'code': 'DATABASE_UNAVAILABLE',
          });

        unawaited(t.live.retry());
        t.async.flushMicrotasks();

        expect(t.sent(), [
          subscribe('game:1', 'c1'),
          subscribe('game:2', 'c2'),
          subscribe('game:1', 'c3'),
        ]);

        t.elapse(const Duration(seconds: 9));

        expect(t.sent(), hasLength(3), reason: 'its own wait was called off');

        t.answer('game:1', 'c3');

        expect(heard.events.last, joined(null, resumed: true));
      },
    );

    _testLive("retry() starts an interrupted topic's backoff over", (t) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 429)
        ..elapse(const Duration(seconds: 1))
        ..refuse('c2', status: 429);

      unawaited(t.live.retry());
      t.async.flushMicrotasks();

      expect(t.sent().last, subscribe('game:1', 'c3'));

      t
        ..refuse('c3', status: 429)
        ..elapse(const Duration(milliseconds: 999));

      expect(t.sent(), hasLength(3));

      t.elapse(const Duration(milliseconds: 1));

      expect(t.sent().last, subscribe('game:1', 'c4'), reason: 'not 4 s');
    });

    _testLive('retry() leaves a subscribe still waiting on its answer alone', (
      t,
    ) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('transport close')
        ..accept();
      expect(heard.events, [const LiveTopicInterrupted()]);

      unawaited(t.live.retry());
      t.elapse(const Duration(seconds: 9));

      expect(t.sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:1', 'c2'),
      ]);

      t.answer('game:1', 'c2');

      expect(heard.events.last, joined(null, resumed: true));
    });

    _testLive('retry() does nothing while nothing is interrupted', (t) {
      unawaited(t.live.retry());
      t.async.flushMicrotasks();

      expect(t.factory.managers, isEmpty, reason: 'nothing is followed');

      // Still connecting for the first time: not interrupted.
      t.follow('game:1');
      unawaited(t.live.retry());
      t
        ..accept()
        ..answer('game:1', 'c1');
      unawaited(t.live.retry());
      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), [subscribe('game:1', 'c1')]);
      expect(t.socket.connects, 1);
    });

    _testLive('retry() after close does nothing', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false);
      unawaited(t.live.close());
      t.async.flushMicrotasks();

      unawaited(t.live.retry());
      t.elapse(const Duration(minutes: 5));

      expect(t.sockets, hasLength(1));
      expect(t.socket.connects, 1);
    });

    _testLive('retry() ends the hold: a refusal met again is reported again', (
      t,
    ) {
      t
        ..follow('game:1')
        ..refuseHandshake(unauthorized);
      expect(t.rejections.reports, 1);

      unawaited(t.live.retry());
      t.async.flushMicrotasks();
      t.refuseHandshake(unauthorized);

      expect(t.socket.connects, 2);
      expect(t.rejections.reports, 2);

      t.elapse(const Duration(milliseconds: 29999));

      expect(t.socket.connects, 2, reason: 'held at the cap again');

      t.elapse(const Duration(milliseconds: 1));

      expect(t.socket.connects, 3);
    });

    _testLive('retry() completes once the namespace has answered', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false);

      var retried = 0;
      unawaited(t.live.retry().then((_) => retried += 1));
      t.async.flushMicrotasks();

      expect(retried, 0);

      t.refuseHandshake('down');

      expect(retried, 1, reason: 'a failed reconnect completes it too');

      unawaited(t.live.retry().then((_) => retried += 1));
      t.async.flushMicrotasks();

      expect(retried, 1);

      t.accept();

      expect(retried, 2);
      expect(t.sent().last, subscribe('game:1', 'c2'));
    });

    _testLive('retry() during an outage connects afresh at once', (t) {
      // socket.io is still on it, on a timer of its own or an attempt that
      // hangs, so the lease alone would only say what it last said.
      final heard = t.follow('game:1');
      t.socket.fail('down');
      t.flush();
      expect(heard.events, [const LiveTopicInterrupted()]);

      var retried = false;
      unawaited(t.live.retry().then((_) => retried = true));
      t.flush();

      expect(t.reconnects, 1);
      expect(retried, isFalse, reason: 'the namespace has yet to answer');

      t.accept();

      expect(retried, isTrue);
      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive('retry() while socket.io waits to reconnect connects now', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('transport close');

      unawaited(t.live.retry());
      t.flush();

      expect(t.reconnects, 1);

      t
        ..accept()
        ..answer('game:1', 'c2')
        ..elapse(const Duration(minutes: 5));

      expect(t.reconnects, 1);
      expect(t.sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);
    });

    _testLive('retry() on a namespace that is up drops nothing', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 429);

      unawaited(t.live.retry());
      t.flush();

      expect(t.reconnects, 0);
    });

    test('retry() takes over an ask still waiting, and only once', () {
      fakeAsync((async) {
        final asks = <Completer<void>>[];
        final lease = _ScriptedLease()
          ..onReady = () {
            final ask = Completer<void>();
            asks.add(ask);
            return ask.future;
          };
        final fresh = Completer<void>();
        lease.onReconnect = () => fresh.future;
        final live = LiveTopicsImpl(
          _ScriptedConnection(lease),
          random: const AtCap(),
          newCorrelationId: () => 's1',
        );
        final heard = Heard(live.follow('game:1'));
        asks.single.completeError(const RealtimeUnavailableException('down'));
        async.elapse(const Duration(seconds: 1));
        expect(lease.readies, 2);

        var retried = 0;
        unawaited(live.retry().then((_) => retried += 1));
        unawaited(live.retry().then((_) => retried += 1));
        async.flushMicrotasks();

        expect(lease.reconnects, 1, reason: 'the second waits with the first');

        // The ask it took over fails with the connection it waited on.
        asks.last.completeError(
          const RealtimeUnavailableException('replaced', statusCode: 503),
        );
        async.elapse(const Duration(seconds: 9));

        expect(lease.readies, 2);
        expect(retried, 0);
        expect(heard.events, [const LiveTopicInterrupted()]);

        lease.connected = true;
        fresh.complete();
        async.flushMicrotasks();

        expect(retried, 2);
        expect(lease.sent, [subscribe('game:1', 's1')]);

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });
  });

  group('closing', () {
    _testLive('closing during a backoff cancels it', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false);
      expect(t.async.pendingTimers, hasLength(1), reason: 'the backoff');

      // The session's scope closes the topics, then the connection.
      unawaited(t.live.close());
      unawaited(t.connection.close());
      t.async.flushMicrotasks();

      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sockets, hasLength(1), reason: 'no new socket');
      expect(t.socket.connects, 1);
    });

    _testLive('closing while the lease is being asked takes no answer', (t) {
      t
        ..follow('game:1')
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 1));
      expect(t.socket.connects, 2, reason: 'connecting again');

      unawaited(t.live.close());
      t.async.flushMicrotasks();

      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sockets, hasLength(1));
      expect(t.socket.connects, 2);
    });

    _testLive('closing while a topic waits to be subscribed again cancels it', (
      t,
    ) {
      t
        ..follow('game:1')
        ..accept()
        ..refuse('c1', status: 429);
      expect(t.async.pendingTimers, hasLength(1));

      unawaited(t.live.close());
      t.async.flushMicrotasks();

      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    _testLive('closing while an unsubscribe waits to go out again cancels it', (
      t,
    ) {
      final one = t.follow('game:1');
      t
        ..follow('game:2')
        ..accept()
        ..answer('game:2', 'c2');
      unawaited(one.subscription.cancel());
      t
        ..refuse('c3', status: 429, pattern: 'unsubscribe')
        ..elapse(const Duration(milliseconds: 500));
      expect(t.async.pendingTimers, hasLength(1));

      unawaited(t.live.close());
      t.async.flushMicrotasks();

      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sent(), hasLength(3));
    });

    _testLive('the last topic going during a backoff cancels it', (t) {
      final heard = t.follow('game:1');
      t
        ..accept()
        ..drop('io server disconnect', reconnects: false)
        ..elapse(const Duration(seconds: 1))
        ..refuseHandshake({'statusCode': 503});
      expect(t.async.pendingTimers, hasLength(1), reason: '2 s to go');

      unawaited(heard.subscription.cancel());
      t.async.flushMicrotasks();

      expect(t.socket.disposed, isTrue);
      expect(t.async.pendingTimers, isEmpty);

      t.elapse(const Duration(minutes: 5));

      expect(t.sockets, hasLength(1));

      // The next lease starts over: connecting, with nothing told yet.
      final again = t.follow('game:1');
      t.async.flushMicrotasks();

      expect(t.sockets, hasLength(2));
      expect(again.events, isEmpty);

      t
        ..refuseHandshake({'statusCode': 503})
        ..elapse(const Duration(seconds: 1));

      expect(t.socket.connects, 2, reason: '1 s, not 4 s');
    });

    _testLive('a lease let go of while it is being asked takes no answer', (t) {
      final first = t.follow('game:1');
      unawaited(first.subscription.cancel());
      t.async.flushMicrotasks();
      expect(t.socket.disposed, isTrue);

      final again = t.follow('game:1');
      t.elapse(const Duration(seconds: 1));

      expect(again.events, isEmpty, reason: 'its own connect is under way');
      expect(t.sockets, hasLength(2));

      t.accept();

      expect(t.sent(), [subscribe('game:1', 'c1')]);
    });

    test('the answer of a lease let go of is not taken for the next one', () {
      fakeAsync((async) {
        final firstAsk = Completer<void>();
        final first = _ScriptedLease()..onReady = () => firstAsk.future;
        final second = _ScriptedLease()
          ..onReady = () => Completer<void>().future;
        final live = LiveTopicsImpl(
          _ScriptedConnection.each([first, second]),
          random: const AtCap(),
        );
        unawaited(live.follow('game:1').cancel());
        async.flushMicrotasks();
        expect(first.releases, 1);

        final heard = Heard(live.follow('game:1'));
        async.flushMicrotasks();
        expect(second.readies, 1);

        firstAsk.completeError(const RealtimeUnavailableException('released'));
        async.elapse(const Duration(minutes: 5));

        expect(heard.events, isEmpty);
        expect(second.readies, 1);
        expect(first.readies, 1);

        unawaited(live.close());
        async.flushMicrotasks();
      });
    });

    group('the connection closing under the topics', () {
      _testLive('ends them, and cancels a backoff', (t) {
        final heard = t.follow('game:1');
        t
          ..accept()
          ..drop('io server disconnect', reconnects: false);

        unawaited(t.connection.close());
        t.async.flushMicrotasks();

        expect(t.async.pendingTimers, isEmpty);
        expect(heard.done, isTrue);
        expect(heard.events, [const LiveTopicInterrupted()]);

        unawaited(t.live.retry());
        t.elapse(const Duration(minutes: 5));

        expect(t.sockets, hasLength(1));
        expect(t.socket.connects, 1);
        expect(() => t.live.follow('game:2'), throwsStateError);
      });

      _testLive('while the lease is asked for, tells nothing more', (t) {
        final first = t.follow('game:1');

        unawaited(t.connection.close());
        t.async.flushMicrotasks();

        expect(first.events, isEmpty, reason: 'the end is no outage');
        expect(first.done, isTrue);

        // A namespace already down hears its interruption once, and no more.
        final t2 = _Live(t.async);
        final second = t2.follow('game:1');
        t2
          ..accept()
          ..drop('io server disconnect', reconnects: false)
          ..elapse(const Duration(seconds: 1));
        expect(t2.socket.connects, 2, reason: 'asked for again');

        unawaited(t2.connection.close());
        t2.async.flushMicrotasks();

        expect(second.events, [const LiveTopicInterrupted()]);
        expect(second.done, isTrue);
        t2.end();
      });

      _testLive('cancels a topic waiting to be subscribed again', (t) {
        t
          ..follow('game:1')
          ..accept()
          ..refuse('c1', status: 429);

        unawaited(t.connection.close());
        t.async.flushMicrotasks();

        expect(t.async.pendingTimers, isEmpty);
      });

      _testLive('cancels an unsubscribe waiting to go out again', (t) {
        final one = t.follow('game:1');
        t
          ..follow('game:2')
          ..accept();
        unawaited(one.subscription.cancel());
        t.refuse('c3', status: 429, pattern: 'unsubscribe');

        unawaited(t.connection.close());
        t.async.flushMicrotasks();

        expect(t.async.pendingTimers, isEmpty);
      });

      test('asks nothing more of a lease whose frames have ended', () {
        fakeAsync((async) {
          final lease = _ScriptedLease()
            ..onReady = () => Future.error(
              const RealtimeUnavailableException('down'),
            );
          final connection = _ScriptedConnection(lease);
          final live = LiveTopicsImpl(connection, random: const AtCap());
          final heard = Heard(live.follow('game:1'));
          async.flushMicrotasks();
          expect(async.pendingTimers, hasLength(1), reason: 'the backoff');

          lease.end();
          async.flushMicrotasks();

          expect(async.pendingTimers, isEmpty);
          expect(heard.done, isTrue);

          unawaited(live.retry());
          unawaited(heard.subscription.cancel());
          async.elapse(const Duration(minutes: 5));

          expect(() => live.follow('game:2'), throwsStateError);
          expect(connection.leases, 1);
          expect(lease.readies, 1);
          expect(lease.emits, 0);
          expect(lease.releases, 0);

          unawaited(live.close());
          async.flushMicrotasks();

          expect(lease.releases, 0, reason: 'there is no lease to let go of');
        });
      });
    });
  });
}

/// Runs [body] over a [_Live]: see [testLive].
void _testLive(String description, void Function(_Live t) body) =>
    testLive(description, _Live.new, body);

/// A [LiveHarness] whose [live] reports a refused session to [rejections],
/// or to the `sessionRejection` given. Every delay is its cap.
final class _Live extends LiveHarness {
  _Live(super.async, {SessionRejectionSignal? sessionRejection}) {
    live = keep(
      LiveTopicsImpl(
        connection,
        sessionRejection: sessionRejection ?? rejections,
        random: const AtCap(),
        newCorrelationId: newCorrelationId,
      ),
    );
  }

  final _Rejections rejections = _Rejections();

  @override
  late final LiveTopicsImpl live;
}

/// Counts the reports of a refused session.
final class _Rejections implements SessionRejectionSignal {
  int reports = 0;

  @override
  Future<void> report() async => reports += 1;
}

/// A signal that breaks its promise never to throw.
final class _FailingRejections implements SessionRejectionSignal {
  @override
  Future<void> report() async => throw StateError('the session re-read broke');
}

/// A connection whose leases the test drives by hand.
final class _ScriptedConnection implements RealtimeConnection {
  /// Every [lease] hands out [onlyLease].
  _ScriptedConnection(_ScriptedLease onlyLease) : _each = [onlyLease];

  /// Each [lease] hands out the next of the list, and the last from then on.
  _ScriptedConnection.each(this._each);

  final List<_ScriptedLease> _each;

  /// How many times [lease] ran.
  int leases = 0;

  @override
  RealtimeLease lease(String namespace) {
    final lease = _each[min(leases, _each.length - 1)];
    leases += 1;
    return lease;
  }

  @override
  Future<void> close() async {}
}

/// A lease that counts what is asked of it, answers each [ready] as the test
/// says, and hears the frames the test sends.
final class _ScriptedLease implements RealtimeLease {
  final StreamController<RealtimeFrame> _frames =
      StreamController<RealtimeFrame>.broadcast();

  /// What each [ready] answers.
  Future<void> Function() onReady = () async {};

  /// How many times [ready] ran.
  int readies = 0;

  /// How many times [emit] ran, connected or not.
  int emits = 0;

  /// Whether [emit] throws, as a socket that can't encode a frame would.
  bool emitThrows = false;

  /// How many times [release] ran.
  int releases = 0;

  /// Every frame sent while [connected], in order.
  final List<RealtimeFrame> sent = [];

  @override
  bool connected = false;

  @override
  String get namespace => '/live';

  @override
  Stream<RealtimeFrame> get frames => _frames.stream;

  @override
  Future<void> ready({Duration timeout = RealtimeConnection.connectTimeout}) {
    readies += 1;
    return onReady();
  }

  /// What each [reconnect] answers.
  Future<void> Function() onReconnect = () async {};

  /// How many times [reconnect] ran.
  int reconnects = 0;

  @override
  Future<void> reconnect({
    Duration timeout = RealtimeConnection.connectTimeout,
  }) {
    reconnects += 1;
    return onReconnect();
  }

  @override
  void emit(String event, Object? data) {
    emits += 1;
    if (emitThrows) throw StateError('the frame could not be sent');
    if (connected) sent.add((event: event, data: data));
  }

  @override
  Future<void> release() async {
    releases += 1;
    connected = false;
    await _frames.close();
  }

  void hear(RealtimeFrame frame) => _frames.add(frame);

  /// The connection closes under the lease: its frames are done.
  void end() {
    connected = false;
    unawaited(_frames.close());
  }
}
