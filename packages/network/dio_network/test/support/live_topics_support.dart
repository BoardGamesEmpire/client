import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

/// One live-topic subscription, and everything its events carried.
final class Heard {
  Heard(this.subscription) {
    _listening = subscription.events.listen(
      events.add,
      onDone: () => done = true,
    );
  }

  final LiveTopicSubscription subscription;
  late final StreamSubscription<LiveTopicEvent> _listening;

  final List<LiveTopicEvent> events = [];
  bool done = false;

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
