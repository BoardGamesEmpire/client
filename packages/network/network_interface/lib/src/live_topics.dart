import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

/// Compares payloads by value, as each frame decodes to Maps and Lists of its
/// own.
const DeepCollectionEquality _payloads = DeepCollectionEquality();

/// Follows live topics on the server's `live` namespace, over the session's
/// one socket (#1127).
///
/// There is one per server and signed-in session, beside the session's
/// `RealtimeConnection`, and it ends with the session. Each feature follows
/// the topics it shows, such as a game's updates or a chat. Followers of one
/// topic share one subscription on the server, so one feature's unfollowing
/// never ends another's.
///
/// A server with no socket has none, and a feature does without it, as
/// search falls back to REST.
abstract interface class LiveTopics {
  /// Follows [topic], such as `game:<id>`. Each call is a follower of its
  /// own, with its own [LiveTopicSubscription], and the topic stays followed
  /// until its last follower cancels.
  ///
  /// Throws [StateError] once closed.
  LiveTopicSubscription follow(String topic);

  /// Ends every subscription's events (done, with no event of their own) and
  /// lets go of the socket, as the session ends. Later [follow]s throw.
  /// Idempotent.
  Future<void> close();

  /// Tries again now: reconnects the namespace if it is down, subscribes
  /// every interrupted topic again, and starts every backoff over. Does
  /// nothing while nothing is interrupted.
  ///
  /// Completes once a namespace that was down has answered, connected or
  /// not, and at once otherwise. It waits on no topic's join, and never
  /// throws.
  ///
  /// For a pull-to-refresh, or a Try again on a screen that shows a live
  /// topic as not live.
  Future<void> retry();
}

/// One follower's hold on a live topic (#1127).
abstract interface class LiveTopicSubscription {
  /// The topic followed.
  String get topic;

  /// Everything the follower hears of the topic, in order.
  ///
  /// Single-subscription: it buffers until listened to. Done after
  /// [LiveTopicLost], after [cancel], or once [LiveTopics.close] runs or the
  /// session's connection closes.
  ///
  /// Cancelling the listen ends the follow, as [cancel] does, since nothing
  /// can listen again. Doing both counts once.
  Stream<LiveTopicEvent> get events;

  /// Stops following: [events] is done. The last follower's cancel
  /// unsubscribes the topic. Idempotent.
  Future<void> cancel();
}

/// What a follower hears of a live topic (#1127). Payloads arrive as decoded
/// JSON, and each feature reads its own. Two events are equal when what they
/// carry is, payloads compared by value.
@immutable
sealed class LiveTopicEvent {
  const LiveTopicEvent();
}

/// The server took the subscribe, with the follower's [state] on the topic.
///
/// [resumed] is true when this follower has already heard a
/// [LiveTopicJoined] or a [LiveTopicInterrupted]: the topic rejoined after a
/// gap, as the socket was down, the server couldn't re-check access, or a
/// refusal was retried. Things may have happened meanwhile, so it is the
/// feature's signal to catch up over REST. A [LiveTopicFrame] or
/// [LiveTopicStateChanged] heard before the first join doesn't count, as
/// nothing was missed: the server can publish to a topic before it answers
/// the subscribe.
final class LiveTopicJoined extends LiveTopicEvent {
  const LiveTopicJoined({required this.state, required this.resumed});

  final Object? state;
  final bool resumed;

  @override
  bool operator ==(Object other) =>
      other is LiveTopicJoined &&
      _payloads.equals(other.state, state) &&
      other.resumed == resumed;

  @override
  int get hashCode =>
      Object.hash(LiveTopicJoined, _payloads.hash(state), resumed);

  @override
  String toString() => 'LiveTopicJoined(state: $state, resumed: $resumed)';
}

/// A frame of the topic: [event] is the server's event name, and [data] its
/// payload.
final class LiveTopicFrame extends LiveTopicEvent {
  const LiveTopicFrame({required this.event, required this.data});

  final String event;
  final Object? data;

  @override
  bool operator ==(Object other) =>
      other is LiveTopicFrame &&
      other.event == event &&
      _payloads.equals(other.data, data);

  @override
  int get hashCode => Object.hash(LiveTopicFrame, event, _payloads.hash(data));

  @override
  String toString() => 'LiveTopicFrame(event: $event, data: $data)';
}

/// The follower's state on the topic changed without losing access, such as
/// a chat going read-only.
final class LiveTopicStateChanged extends LiveTopicEvent {
  const LiveTopicStateChanged({required this.state});

  final Object? state;

  @override
  bool operator ==(Object other) =>
      other is LiveTopicStateChanged && _payloads.equals(other.state, state);

  @override
  int get hashCode => Object.hash(LiveTopicStateChanged, _payloads.hash(state));

  @override
  String toString() => 'LiveTopicStateChanged(state: $state)';
}

/// The topic isn't followed right now: the socket is down, the server
/// couldn't re-check access, or the subscribe was refused for now. Not
/// final, as it is being retried, and the next [LiveTopicJoined] ends it. A
/// feature with another way to keep up, such as polling, uses it until then.
///
/// [code] is the server's stable error code, and [statusCode] the refusal's
/// status, when there were any.
///
/// A follower who joins while the topic is interrupted hears it at once.
/// While the topic stays interrupted, it is heard again only when [code] or
/// [statusCode] differs from the last one heard: the same failure met on
/// every retry is not repeated. So a feature can tell a session the server
/// refuses, a [statusCode] of 401, from the outage it came during.
final class LiveTopicInterrupted extends LiveTopicEvent {
  const LiveTopicInterrupted({this.code, this.statusCode});

  final String? code;
  final int? statusCode;

  @override
  bool operator ==(Object other) =>
      other is LiveTopicInterrupted &&
      other.code == code &&
      other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(LiveTopicInterrupted, code, statusCode);

  @override
  String toString() =>
      'LiveTopicInterrupted(code: $code, statusCode: $statusCode)';
}

/// The topic is gone for good: access was revoked, or the subscribe was
/// refused as not found, invalid or over the limit. The last event of its
/// subscription.
///
/// [code] is the server's stable error code, and [statusCode] the refusal's
/// status, when there were any.
final class LiveTopicLost extends LiveTopicEvent {
  const LiveTopicLost({this.code, this.statusCode});

  final String? code;
  final int? statusCode;

  @override
  bool operator ==(Object other) =>
      other is LiveTopicLost &&
      other.code == code &&
      other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(LiveTopicLost, code, statusCode);

  @override
  String toString() => 'LiveTopicLost(code: $code, statusCode: $statusCode)';
}
