import 'dart:async';

import 'package:network_interface/network_interface.dart';

/// Live topics the test speaks for (#1128).
class FakeLiveTopics implements LiveTopics {
  /// Every follow there has been, in order.
  final List<FakeLiveTopicSubscription> follows = [];
  int retries = 0;
  bool closed = false;

  /// The follow still listened to. Throws when there is none.
  FakeLiveTopicSubscription get current =>
      follows.lastWhere((follow) => !follow.cancelled);

  /// The latest follow of [topic] still listened to. Throws when there is
  /// none.
  FakeLiveTopicSubscription followOf(String topic) => follows.lastWhere(
    (follow) => follow.topic == topic && !follow.cancelled,
  );

  /// Whether anything is followed now.
  bool get isFollowed => follows.any((follow) => !follow.cancelled);

  /// Has the follower of the live topic hear [event].
  void hear(LiveTopicEvent event) => current.hear(event);

  @override
  LiveTopicSubscription follow(String topic) {
    if (closed) throw StateError('closed');
    final follow = FakeLiveTopicSubscription(topic);
    follows.add(follow);
    return follow;
  }

  @override
  Future<void> retry() async => retries++;

  @override
  Future<void> close() async {
    closed = true;
    for (final follow in follows) {
      await follow._events.close();
    }
  }
}

class FakeLiveTopicSubscription implements LiveTopicSubscription {
  FakeLiveTopicSubscription(this.topic);

  late final StreamController<LiveTopicEvent> _events = StreamController(
    onCancel: () => cancelled = true,
  );
  bool cancelled = false;

  /// Every signal sent, in order, one sent after [cancel] included.
  final List<String> signals = [];

  /// Has this follower hear [event].
  void hear(LiveTopicEvent event) => _events.add(event);

  @override
  final String topic;

  @override
  Stream<LiveTopicEvent> get events => _events.stream;

  @override
  void signal(String name) => signals.add(name);

  @override
  Future<void> cancel() async {
    cancelled = true;
    await _events.close();
  }
}
