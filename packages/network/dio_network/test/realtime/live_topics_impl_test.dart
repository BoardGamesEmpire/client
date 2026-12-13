import 'dart:async';

import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_socket_manager.dart';
import '../support/live_topics_support.dart';

/// Following live topics over the session's socket (#1127): the lease, the
/// subscribe protocol, and what each follower hears. A real
/// [RealtimeConnectionImpl] runs over a fake socket.io.
void main() {
  late FakeSocketManagerFactory factory;
  late RealtimeConnectionImpl connection;
  late LiveTopicsImpl live;

  setUp(() {
    factory = FakeSocketManagerFactory();
    connection = RealtimeConnectionImpl(
      endpoint: RealtimeEndpoint(server: Uri.parse('https://h.test')),
      managerFactory: factory.call,
    );
    var ids = 0;
    live = LiveTopicsImpl(
      connection,
      // No retry comes due within a test: each waits a second or more.
      random: const AtCap(),
      newCorrelationId: () => 'c${++ids}',
    );
  });

  tearDown(() async {
    await live.close();
    await connection.close();
  });

  /// Every socket opened for the `live` namespace, in order.
  List<FakeNamespaceSocket> liveSockets() => [
    for (final manager in factory.managers)
      for (final socket in manager.sockets)
        if (socket.namespace == '/live') socket,
  ];

  /// The latest socket opened for the `live` namespace.
  FakeNamespaceSocket liveSocket() => liveSockets().last;

  /// Every frame sent on the latest `live` socket.
  List<RealtimeFrame> sent() => liveSocket().sent;

  /// Follows [topic], hearing everything its subscription carries.
  Heard follow(String topic) => Heard(live.follow(topic));

  /// The server accepts the `live` namespace.
  Future<void> accept() async {
    liveSocket().accept();
    await pumpEventQueue();
  }

  /// The server sends [event] with [data] on the `live` namespace.
  Future<void> hear(String event, Object? data) async {
    liveSocket().hear(event, data);
    await pumpEventQueue();
  }

  /// Hears a refusal of the subscribe with [id].
  Future<void> refuse(String id, {required int status, String? code}) =>
      hear('exception', {
        'statusCode': status,
        'code': ?code,
        'error': 'Refused',
        'message': 'refused',
        'pattern': 'subscribe',
        'correlationId': id,
      });

  test('nothing connects until a topic is followed', () async {
    await pumpEventQueue();

    expect(factory.managers, isEmpty);

    follow('game:1');

    expect(liveSockets(), hasLength(1));
    expect(liveSocket().connects, 1);
  });

  group('subscribing', () {
    test('following sends one subscribe once connected', () async {
      follow('game:1');
      await pumpEventQueue();

      expect(sent(), isEmpty, reason: 'nothing goes out before the connect');

      await accept();

      expect(sent(), [subscribe('game:1', 'c1')]);
    });

    test(
      'the connect frame and ready() of one connect subscribe once',
      () async {
        // The lease's ready() and its connect frame both report this connect.
        follow('game:1');
        follow('game:2');
        await accept();
        await pumpEventQueue();

        expect(sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);
      },
    );

    test('the follows of one turn go out together once connected', () async {
      follow('game:1');
      await accept();

      follow('game:2');
      follow('game:3');
      expect(sent(), hasLength(1), reason: 'they wait for the turn to end');
      await pumpEventQueue();

      expect(sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:2', 'c2'),
        subscribe('game:3', 'c3'),
      ]);
    });

    group('with a lease that reports a connect twice, a flush apart', () {
      // The real connection settles ready() just before it sends the connect
      // frame, so both land before the flush. A lease is free to report them
      // further apart, and ready() can complete while already connected.
      late _StubLease lease;
      late LiveTopicsImpl stubbed;
      late Completer<void> ready;

      void setUpStub() {
        ready = Completer<void>();
        lease = _StubLease(ready.future);
        var ids = 0;
        stubbed = LiveTopicsImpl(
          _StubConnection(lease),
          newCorrelationId: () => 's${++ids}',
        );
        addTearDown(stubbed.close);
      }

      test('a connect frame, then ready(), subscribes once', () async {
        setUpStub();
        stubbed.follow('game:1');
        lease
          ..connected = true
          ..hear((event: RealtimeLease.connectEvent, data: null));
        await pumpEventQueue();

        expect(lease.sent, [subscribe('game:1', 's1')]);

        ready.complete();
        await pumpEventQueue();

        expect(lease.sent, [subscribe('game:1', 's1')]);
      });

      test('ready(), then a connect frame, subscribes once', () async {
        setUpStub();
        stubbed.follow('game:1');
        lease.connected = true;
        ready.complete();
        await pumpEventQueue();

        expect(lease.sent, [subscribe('game:1', 's1')]);

        lease.hear((event: RealtimeLease.connectEvent, data: null));
        await pumpEventQueue();

        expect(lease.sent, [subscribe('game:1', 's1')]);
      });
    });

    test('topic:subscribed joins every follower with its state', () async {
      final first = follow('game:1');
      final second = follow('game:1');
      await accept();

      expect(sent(), [subscribe('game:1', 'c1')]);

      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': {'canPost': true},
      });

      expect(first.events, [
        joined({'canPost': true}, resumed: false),
      ]);
      expect(second.events, [
        joined({'canPost': true}, resumed: false),
      ]);
    });

    test('an answer heard twice joins once', () async {
      final heard = follow('game:1');
      await accept();
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': 1,
      });

      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': 2,
      });

      expect(heard.events, [joined(1, resumed: false)]);

      final later = follow('game:1');
      await pumpEventQueue();

      expect(later.events, [joined(1, resumed: false)]);
    });

    test('a later follower of a joined topic gets its state at once', () async {
      final first = follow('game:1');
      await accept();
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': {'canPost': true},
      });

      final later = follow('game:1');
      await pumpEventQueue();

      expect(later.events, [
        joined({'canPost': true}, resumed: false),
      ]);
      expect(first.events, hasLength(1), reason: 'the first hears no more');
      expect(sent(), [subscribe('game:1', 'c1')], reason: 'no new subscribe');
    });

    test(
      'a reconnect subscribes each topic again, once, and its join is resumed',
      () async {
        final heard = follow('game:1');
        await accept();
        await hear('topic:subscribed', {
          'topic': 'game:1',
          'correlationId': 'c1',
          'state': 1,
        });

        liveSocket().drop('transport close');
        await pumpEventQueue();
        await accept();
        await pumpEventQueue();

        expect(sent(), [subscribe('game:1', 'c1'), subscribe('game:1', 'c2')]);

        // An answer from before the drop is out of date.
        await hear('topic:subscribed', {
          'topic': 'game:1',
          'correlationId': 'c1',
          'state': 1,
        });
        expect(heard.events, [
          joined(1, resumed: false),
          const LiveTopicInterrupted(),
        ]);

        await hear('topic:subscribed', {
          'topic': 'game:1',
          'correlationId': 'c2',
          'state': 2,
        });

        expect(heard.events, [
          joined(1, resumed: false),
          const LiveTopicInterrupted(),
          joined(2, resumed: true),
        ]);
      },
    );
  });

  group('frames', () {
    test('topic frames reach the followers of their topic only', () async {
      final one = follow('game:1');
      final alsoOne = follow('game:1');
      final two = follow('game:2');
      await accept();

      await hear('game:updated', {'topic': 'game:1', 'data': 7});

      const frame = LiveTopicFrame(event: 'game:updated', data: 7);
      expect(one.events, [frame]);
      expect(alsoOne.events, [frame]);
      expect(two.events, isEmpty);
    });

    test('a frame for a topic nobody follows is dropped', () async {
      final one = follow('game:1');
      await accept();

      await hear('game:updated', {'topic': 'game:9', 'data': 7});

      expect(one.events, isEmpty);
    });

    test('a frame before topic:subscribed is delivered', () async {
      // The server joins the room, publishes, then answers the subscribe.
      final heard = follow('game:1');
      await accept();

      await hear('game:updated', {'topic': 'game:1', 'data': 7});
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': null,
      });

      expect(heard.events, [
        const LiveTopicFrame(event: 'game:updated', data: 7),
        // Nothing was missed: this is the first join, not a rejoin.
        joined(null, resumed: false),
      ]);
    });

    test('a state change before topic:subscribed is no gap', () async {
      final heard = follow('game:1');
      await accept();

      await hear('topic:state', {'topic': 'game:1', 'state': 1});
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': 2,
      });

      expect(heard.events, [stateChanged(1), joined(2, resumed: false)]);
    });

    test('topic:state changes the state, and later followers get it', () async {
      final first = follow('game:1');
      await accept();
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': {'canPost': true},
      });

      await hear('topic:state', {
        'topic': 'game:1',
        'state': {'canPost': false},
      });

      expect(first.events, [
        joined({'canPost': true}, resumed: false),
        stateChanged({'canPost': false}),
      ]);

      final later = follow('game:1');
      await pumpEventQueue();

      expect(later.events, [
        joined({'canPost': false}, resumed: false),
      ]);
    });
  });

  group('losing a topic', () {
    test('topic:revoked loses the topic and ends its events', () async {
      final heard = follow('game:1');
      follow('game:2'); // holds the lease
      await accept();
      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': null,
      });

      await hear('topic:revoked', {
        'topic': 'game:1',
        'code': 'EVENT_CHAT_ACCESS_REVOKED',
      });

      expect(heard.events, [
        joined(null, resumed: false),
        const LiveTopicLost(code: 'EVENT_CHAT_ACCESS_REVOKED'),
      ]);
      expect(heard.done, isTrue);

      final again = follow('game:1');
      await pumpEventQueue();

      expect(sent().last, subscribe('game:1', 'c3'));
      expect(again.events, isEmpty, reason: 'a fresh follow, not yet joined');
    });

    for (final (status, code) in [
      (404, 'LIVE_TOPIC_NOT_FOUND'),
      (400, 'LIVE_TOPIC_INVALID'),
      (409, 'LIVE_TOPIC_LIMIT_REACHED'),
    ]) {
      test('a final refusal loses the topic: $status $code', () async {
        final heard = follow('game:1');
        final other = follow('game:2');
        await accept();

        await refuse('c1', status: status, code: code);

        expect(heard.events, [LiveTopicLost(code: code, statusCode: status)]);
        expect(heard.done, isTrue);
        expect(other.events, isEmpty);
        expect(other.done, isFalse);
        expect(
          sent(),
          [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')],
          reason: 'a refused topic needs no unsubscribe',
        );
      });
    }

    test('a retried refusal does not lose the topic', () async {
      final heard = follow('game:1');
      await accept();

      await refuse('c1', status: 429);

      expect(heard.events, [const LiveTopicInterrupted(statusCode: 429)]);
      expect(heard.done, isFalse);
    });

    test('a topic lost before its events are listened to buffers', () async {
      final subscription = live.follow('game:1');
      await accept();
      await refuse('c1', status: 404, code: 'LIVE_TOPIC_NOT_FOUND');

      await expectLater(
        subscription.events,
        emitsInOrder([
          const LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404),
          emitsDone,
        ]),
      );
    });
  });

  group('overtaken subscribes', () {
    /// Subscribes `game:1` (c1) and `game:2` (c2), then in one turn cancels
    /// `game:1` (unsubscribe c3) and follows it again (subscribe c4), before
    /// any answer. `game:2` stays followed, so the lease is held.
    Future<({Heard second, Heard other})> followCancelFollow() async {
      final first = follow('game:1');
      final other = follow('game:2');
      await accept();
      expect(sent(), [subscribe('game:1', 'c1'), subscribe('game:2', 'c2')]);

      unawaited(first.subscription.cancel());
      final second = follow('game:1');
      await pumpEventQueue();

      expect(sent(), [
        subscribe('game:1', 'c1'),
        subscribe('game:2', 'c2'),
        unsubscribe('game:1', 'c3'),
        subscribe('game:1', 'c4'),
      ]);
      expect(first.done, isTrue);
      return (second: second, other: other);
    }

    test('an answer to an overtaken subscribe is ignored', () async {
      final (:second, :other) = await followCancelFollow();

      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c1',
        'state': 'old',
      });

      expect(second.events, isEmpty);

      await hear('topic:subscribed', {
        'topic': 'game:1',
        'correlationId': 'c4',
        'state': 'new',
      });

      expect(second.events, [joined('new', resumed: false)]);
      expect(other.events, isEmpty);
    });

    test('a refusal of an overtaken subscribe is ignored', () async {
      final (:second, :other) = await followCancelFollow();

      await refuse('c1', status: 404, code: 'LIVE_TOPIC_NOT_FOUND');

      expect(second.events, isEmpty);
      expect(second.done, isFalse);
      expect(other.events, isEmpty, reason: 'no other topic takes it');
      expect(other.done, isFalse);

      await refuse('c4', status: 404, code: 'LIVE_TOPIC_NOT_FOUND');

      expect(second.events, [
        const LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404),
      ]);
      expect(second.done, isTrue);
    });
  });

  group('unfollowing', () {
    test(
      'the last cancel sends an unsubscribe with its own id and releases '
      'the lease',
      () async {
        final heard = follow('game:1');
        await accept();

        await heard.subscription.cancel();

        expect(sent().last, unsubscribe('game:1', 'c2'));
        expect(heard.done, isTrue);

        await pumpEventQueue();

        expect(liveSocket().disposed, isTrue);
      },
    );

    test(
      'cancelling the listen on events ends the follow, as cancel() does',
      () async {
        final heard = follow('game:1');
        await accept();

        await heard.cancelListen();
        await pumpEventQueue();

        expect(sent(), [
          subscribe('game:1', 'c1'),
          unsubscribe('game:1', 'c2'),
        ]);
        expect(liveSocket().disposed, isTrue);
      },
    );

    test(
      'a cancelled listen and a cancel() of one follower unfollow once',
      () async {
        final first = follow('game:1');
        final second = follow('game:1');
        await accept();

        await first.cancelListen();
        await first.subscription.cancel();
        await pumpEventQueue();

        expect(sent(), [subscribe('game:1', 'c1')], reason: 'still followed');

        await hear('game:updated', {'topic': 'game:1', 'data': 7});

        expect(second.events, [
          const LiveTopicFrame(event: 'game:updated', data: 7),
        ]);

        await second.subscription.cancel();
        await second.cancelListen();
        await pumpEventQueue();

        expect(sent(), [
          subscribe('game:1', 'c1'),
          unsubscribe('game:1', 'c2'),
        ]);
      },
    );

    test('a cancel that is not the last sends nothing', () async {
      final first = follow('game:1');
      final second = follow('game:1');
      await accept();

      await first.subscription.cancel();
      await pumpEventQueue();

      expect(sent(), [subscribe('game:1', 'c1')]);
      expect(first.done, isTrue);
      expect(liveSocket().disposed, isFalse);

      await hear('game:updated', {'topic': 'game:1', 'data': 7});

      expect(first.events, isEmpty);
      expect(second.events, [
        const LiveTopicFrame(event: 'game:updated', data: 7),
      ]);
    });

    test('a second cancel changes nothing', () async {
      final first = follow('game:1');
      follow('game:1');
      await accept();

      await first.subscription.cancel();
      await first.subscription.cancel();
      await pumpEventQueue();

      expect(sent(), [subscribe('game:1', 'c1')], reason: 'still followed');
    });

    test(
      'a topic cancelled before its subscribe went out sends nothing',
      () async {
        follow('game:1');
        await accept();

        final heard = follow('game:2');
        unawaited(heard.subscription.cancel());
        await pumpEventQueue();

        expect(sent(), [subscribe('game:1', 'c1')]);
        expect(heard.done, isTrue);
      },
    );

    test('a topic cancelled before the connect sends nothing', () async {
      final heard = follow('game:1');
      await heard.subscription.cancel();
      await pumpEventQueue();

      expect(liveSocket().sent, isEmpty);
      expect(liveSocket().disposed, isTrue);
    });

    test('a last cancel while the socket is down sends nothing', () async {
      final heard = follow('game:1');
      await accept();
      liveSocket().drop('transport close');
      await pumpEventQueue();

      await heard.subscription.cancel();
      await pumpEventQueue();

      expect(sent(), [subscribe('game:1', 'c1')]);
      expect(liveSocket().disposed, isTrue);
    });

    test('swapping topics in one turn keeps the socket', () async {
      // A widget that moves to another topic cancels one and follows the
      // other in one turn.
      final first = follow('game:1');
      await accept();

      unawaited(first.subscription.cancel());
      follow('game:2');
      await pumpEventQueue();

      expect(liveSockets(), hasLength(1));
      expect(liveSocket().disposed, isFalse);
      expect(sent(), [
        subscribe('game:1', 'c1'),
        unsubscribe('game:1', 'c2'),
        subscribe('game:2', 'c3'),
      ]);
    });

    test('a follow after the lease was released connects again', () async {
      final first = follow('game:1');
      await accept();
      await first.subscription.cancel();
      await pumpEventQueue();
      expect(liveSocket().disposed, isTrue);

      follow('game:2');
      await accept();

      expect(liveSockets(), hasLength(2));
      expect(sent(), [subscribe('game:2', 'c3')]);
    });
  });

  group('errors', () {
    /// Runs [body] in a zone that records every error escaping it.
    Future<List<Object>> errorsEscaping(Future<void> Function() body) async {
      final errors = <Object>[];
      final finished = Completer<void>();
      unawaited(
        runZonedGuarded(
          () async {
            await body();
            await pumpEventQueue();
            finished.complete();
          },
          (error, _) {
            errors.add(error);
            if (!finished.isCompleted) finished.complete();
          },
        ),
      );
      await finished.future;
      return errors;
    }

    test('malformed frames are ignored', () async {
      late Heard heard;
      final errors = await errorsEscaping(() async {
        heard = follow('game:1');
        await accept();

        await hear('topic:subscribed', 'x');
        await hear('topic:subscribed', {'topic': 'game:1'});
        await hear('topic:state', {'topic': 1});
        await hear('topic:revoked', ['game:1']);
        await hear('exception', {'statusCode': 404});
        await hear('exception', {'statusCode': 404, 'correlationId': 'zzz'});
        await hear('exception', 'x');
        await hear('game:updated', 'x');
        await hear('game:updated', {'data': 7});
      });

      expect(errors, isEmpty);
      expect(heard.events, isEmpty);
      expect(heard.done, isFalse);
    });

    test('a connect that fails escapes nothing', () async {
      late Heard heard;
      final errors = await errorsEscaping(() async {
        heard = follow('game:1');
        liveSocket().refuse({'statusCode': 401});
        await pumpEventQueue();
      });

      expect(errors, isEmpty);
      expect(heard.done, isFalse);
    });

    test('a cancel that fails escapes nothing', () async {
      final lease = _StubLease(Completer<void>().future);
      var mintsIds = true;
      final stubbed = LiveTopicsImpl(
        _StubConnection(lease),
        newCorrelationId: () =>
            mintsIds ? 'id' : throw StateError('no id could be minted'),
      );
      addTearDown(stubbed.close);

      final errors = await errorsEscaping(() async {
        final first = Heard(stubbed.follow('game:1'));
        final second = Heard(stubbed.follow('game:2'));
        lease
          ..connected = true
          ..hear((event: RealtimeLease.connectEvent, data: null));
        await pumpEventQueue();
        mintsIds = false;

        // Whichever way a follower goes.
        await first.cancelListen();
        await second.subscription.cancel();
        await pumpEventQueue();
      });

      expect(errors, isEmpty);
      expect(lease.released, isTrue, reason: 'the lease is let go of anyway');
    });

    test('a frame the socket can not take escapes nothing', () async {
      final lease = _StubLease(Completer<void>().future)..emitThrows = true;
      final stubbed = LiveTopicsImpl(
        _StubConnection(lease),
        random: const AtCap(),
      );
      addTearDown(stubbed.close);

      final errors = await errorsEscaping(() async {
        final heard = Heard(stubbed.follow('game:1'));
        lease
          ..connected = true
          ..hear((event: RealtimeLease.connectEvent, data: null));
        await pumpEventQueue();

        await heard.subscription.cancel();
        await pumpEventQueue();
      });

      expect(errors, isEmpty);
      expect(
        lease.emits,
        1,
        reason: 'the subscribe, and no unsubscribe of one that never went out',
      );
      expect(lease.released, isTrue);
    });

    test(
      'close() in the turn of the last cancel lets go of the lease once',
      () async {
        // The cancel has the lease let go of at the end of the turn, and
        // close() lets go of it at once.
        final errors = await errorsEscaping(() async {
          final heard = follow('game:1');
          await accept();

          unawaited(heard.subscription.cancel());
          await live.close();
          await pumpEventQueue();
        });

        expect(errors, isEmpty);
        expect(liveSocket().disposals, 1);
      },
    );

    for (final frameFirst in [true, false]) {
      test('a frame in the turn of the last cancel is dropped: '
          '${frameFirst ? 'before' : 'after'} it', () async {
        // The lease is still held, and listened to, until the turn ends.
        late Heard heard;
        final errors = await errorsEscaping(() async {
          heard = follow('game:1');
          await accept();

          if (frameFirst) {
            liveSocket().hear('game:updated', {'topic': 'game:1', 'data': 7});
          }
          unawaited(heard.subscription.cancel());
          if (!frameFirst) {
            liveSocket().hear('game:updated', {'topic': 'game:1', 'data': 7});
          }
          await pumpEventQueue();
        });

        expect(errors, isEmpty);
        expect(heard.events, isEmpty);
        expect(heard.done, isTrue);
        expect(liveSocket().disposed, isTrue);
      });
    }

    test('the connection closing under a follow escapes nothing', () async {
      final errors = await errorsEscaping(() async {
        follow('game:1');
        await accept();
        await connection.close();
        await pumpEventQueue();
        await live.close();
      });

      expect(errors, isEmpty);
    });
  });

  group('closing', () {
    test('close ends every subscription and releases the lease', () async {
      final one = follow('game:1');
      final two = follow('game:2');
      await accept();

      await live.close();
      await pumpEventQueue();

      expect(one.done, isTrue);
      expect(two.done, isTrue);
      expect(one.events, isEmpty);
      expect(two.events, isEmpty);
      expect(liveSocket().disposed, isTrue);
    });

    test('close is idempotent', () async {
      follow('game:1');
      await live.close();
      await live.close();

      expect(liveSocket().disposals, 1);
    });

    test('follow after close throws StateError', () async {
      await live.close();

      expect(() => live.follow('game:1'), throwsStateError);
      expect(factory.managers, isEmpty);
    });

    test('a cancel after close changes nothing', () async {
      final heard = follow('game:1');
      await accept();
      await live.close();

      await heard.subscription.cancel();

      expect(sent(), [subscribe('game:1', 'c1')]);
    });
  });
}

/// A connection whose one lease the test drives by hand.
final class _StubConnection implements RealtimeConnection {
  _StubConnection(this.onlyLease);

  final _StubLease onlyLease;

  @override
  RealtimeLease lease(String namespace) => onlyLease;

  @override
  Future<void> close() async {}
}

/// A lease whose [ready] answers when the test says, and whose frames the
/// test sends.
final class _StubLease implements RealtimeLease {
  _StubLease(this._ready);

  final Future<void> _ready;
  final StreamController<RealtimeFrame> _frames =
      StreamController<RealtimeFrame>.broadcast();

  /// Every frame sent while [connected], in order.
  final List<RealtimeFrame> sent = [];

  /// Whether [emit] throws, as a socket that can't encode a frame would.
  bool emitThrows = false;

  /// How many times [emit] ran.
  int emits = 0;

  /// Whether [release] ran.
  bool released = false;

  @override
  bool connected = false;

  @override
  String get namespace => '/live';

  @override
  Stream<RealtimeFrame> get frames => _frames.stream;

  @override
  Future<void> ready({Duration timeout = RealtimeConnection.connectTimeout}) =>
      _ready;

  @override
  Future<void> reconnect({
    Duration timeout = RealtimeConnection.connectTimeout,
  }) => _ready;

  @override
  void emit(String event, Object? data) {
    emits += 1;
    if (emitThrows) throw StateError('the frame could not be sent');
    if (connected) sent.add((event: event, data: data));
  }

  @override
  Future<void> release() async {
    released = true;
    connected = false;
    await _frames.close();
  }

  void hear(RealtimeFrame frame) => _frames.add(frame);
}
