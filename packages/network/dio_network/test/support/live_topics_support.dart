import 'dart:async';
import 'dart:math';

import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

import 'fake_socket_manager.dart';

/// One live-topic subscription, and everything its events carried.
final class Heard {
  Heard(this.subscription) {
    _listening = subscription.events.listen(
      (event) {
        events.add(event);
        _changed();
      },
      onDone: () {
        done = true;
        _changed();
      },
    );
  }

  final LiveTopicSubscription subscription;
  late final StreamSubscription<LiveTopicEvent> _listening;

  final List<LiveTopicEvent> events = [];
  bool done = false;

  final StreamController<void> _changes = StreamController.broadcast();

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Completes once [ready] holds of [events], looking again each time an
  /// event or the end arrives, and fails once [timeout] has passed in all,
  /// rather than hang.
  Future<void> until(
    bool Function(List<LiveTopicEvent> events) ready, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (ready(events)) return;
    final held = Completer<void>();
    final looking = _changes.stream.listen((_) {
      if (!held.isCompleted && ready(events)) held.complete();
    });
    try {
      await held.future.timeout(timeout);
    } on TimeoutException {
      fail('timed out; heard $events');
    } finally {
      await looking.cancel();
    }
  }

  /// Cancels the listen on the subscription's events, as a widget or bloc
  /// does as it goes.
  Future<void> cancelListen() => _listening.cancel();
}

/// A [Random] whose every draw is the top of its range, so that each of the
/// live layer's delays is its cap: 1 s at the least.
final class AtCap implements Random {
  const AtCap();

  @override
  double nextDouble() => 1;

  @override
  bool nextBool() => throw UnimplementedError();

  @override
  int nextInt(int max) => throw UnimplementedError();
}

/// A sent frame. Its data is a Map, which a record compares by identity, so
/// it is matched field by field.
Matcher sentFrame(String event, Map<String, Object?> data) =>
    isA<RealtimeFrame>()
        .having((f) => f.event, 'event', event)
        .having((f) => f.data, 'data', data);

/// A `subscribe` of [topic] sent with the correlation id [id].
Matcher subscribe(String topic, String id) =>
    sentFrame('subscribe', {'topic': topic, 'correlationId': id});

/// An `unsubscribe` of [topic] sent with the correlation id [id].
Matcher unsubscribe(String topic, String id) =>
    sentFrame('unsubscribe', {'topic': topic, 'correlationId': id});

/// A [LiveTopicJoined] whose state equals [state], which may be a Map.
Matcher joined(Object? state, {required bool resumed}) => isA<LiveTopicJoined>()
    .having((e) => e.state, 'state', state)
    .having((e) => e.resumed, 'resumed', resumed);

/// A [LiveTopicStateChanged] whose state equals [state], which may be a Map.
Matcher stateChanged(Object? state) =>
    isA<LiveTopicStateChanged>().having((e) => e.state, 'state', state);

/// Runs [body] over the harness [make] builds, in a fake-async zone, and then
/// ends it. An error escaping [body], its timers or its microtasks fails the
/// test, as does a timer still waiting once everything is closed.
void testLive<T extends LiveHarness>(
  String description,
  T Function(FakeAsync async) make,
  void Function(T t) body,
) {
  test(description, () {
    fakeAsync((async) {
      final escaped = <Object>[];
      runZonedGuarded(() {
        final t = make(async);
        body(t);
        t.end();
      }, (error, _) => escaped.add(error));
      async.flushMicrotasks();

      expect(escaped, isEmpty, reason: 'nothing escapes');
    });
  });
}

/// [LiveTopicsImpl]s over a real [RealtimeConnectionImpl] and a fake
/// socket.io, in a fake-async zone: what a live-topics test drives the
/// server with, and reads the sockets by. Each test file builds its own
/// [live] on [connection], and [keep]s every one it makes.
abstract class LiveHarness {
  LiveHarness(this.async) {
    connection = RealtimeConnectionImpl(
      endpoint: RealtimeEndpoint(server: Uri.parse('https://h.test')),
      managerFactory: factory.call,
    );
  }

  final FakeAsync async;
  final FakeSocketManagerFactory factory = FakeSocketManagerFactory();
  late final RealtimeConnectionImpl connection;

  /// The live topics a test follows on.
  LiveTopicsImpl get live;

  final List<LiveTopicsImpl> _kept = [];
  int _ids = 0;

  /// Keeps [made], to be closed by [end], and returns it.
  LiveTopicsImpl keep(LiveTopicsImpl made) {
    _kept.add(made);
    return made;
  }

  /// Mints correlation ids `c1`, `c2` and on, counted across every
  /// [LiveTopicsImpl] that uses it.
  String newCorrelationId() => 'c${++_ids}';

  /// Every socket opened for the `live` namespace, in order.
  List<FakeNamespaceSocket> get sockets => [
    for (final manager in factory.managers)
      for (final socket in manager.sockets)
        if (socket.namespace == '/live') socket,
  ];

  /// The latest socket opened for the `live` namespace.
  FakeNamespaceSocket get socket => sockets.last;

  /// How many times the latest manager was made to connect afresh.
  int get reconnects => factory.managers.last.reconnects;

  /// Every frame sent on the latest `live` socket.
  List<RealtimeFrame> sent() => socket.sent;

  /// Follows [topic] on [live], hearing everything its subscription carries.
  Heard follow(String topic) => Heard(live.follow(topic));

  void flush() => async.flushMicrotasks();

  /// Lets [duration] pass.
  void elapse(Duration duration) => async.elapse(duration);

  /// The server accepts the `live` namespace. [follows] are followed first,
  /// in the same turn.
  void accept({List<String> follows = const []}) {
    follows.forEach(follow);
    socket.accept();
    flush();
  }

  /// The server refuses the namespace's handshake with [error], and
  /// socket.io gives up on it.
  void refuseHandshake(Object? error) {
    socket.refuse(error);
    flush();
  }

  /// The namespace drops, for [reason]. socket.io reconnects it by itself
  /// unless [reconnects] is false, as after the server disconnected it.
  void drop(Object? reason, {bool reconnects = true}) {
    socket.drop(reason, reconnects: reconnects);
    flush();
  }

  /// The server sends [event] with [data].
  void hear(String event, Object? data) {
    socket.hear(event, data);
    flush();
  }

  /// The server takes the subscribe of [topic] sent with [id].
  void answer(String topic, String id, {Object? state}) => hear(
    'topic:subscribed',
    {'topic': topic, 'correlationId': id, 'state': state},
  );

  /// The server refuses the frame sent with [id], with the error envelope
  /// `WsErrorFilter` sends and [fields] beside it.
  void refuse(
    String id, {
    required int? status,
    String? code,
    String pattern = 'subscribe',
    Map<String, Object?> fields = const {},
  }) => hear('exception', {
    ...fields,
    'statusCode': ?status,
    'code': ?code,
    'error': 'Refused',
    'message': 'refused',
    'pattern': pattern,
    'correlationId': id,
  });

  /// Closes everything, as the session's scope does, and checks that no
  /// timer is left waiting.
  void end() {
    for (final made in _kept) {
      unawaited(made.close());
    }
    unawaited(connection.close());
    flush();
    expect(async.pendingTimers, isEmpty, reason: 'closing cancels every timer');
  }
}
