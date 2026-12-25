import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

/// Compares payloads by value, as each frame decodes to Maps and Lists of its
/// own.
const DeepCollectionEquality _payloads = DeepCollectionEquality();

/// Follows live topics on the server's `live` namespace, over the session's
/// one socket (#1127).
///
/// A feature *follows* a live topic, and this service *subscribes* to it on
/// the live namespace, once however many follow it.
///
/// There is one per server and signed-in session, beside the session's
/// `RealtimeConnection`, and it ends with the session. Each feature follows
/// the live topics it shows, such as a game's updates or a chat. Followers
/// of one live topic share one subscription on the server, so one feature's
/// unfollowing never ends another's.
///
/// A server with no socket has none, and a feature does without it, as
/// search falls back to REST.
abstract interface class LiveTopics {
  /// Follows the live [topic], such as `game:<id>`. Each call is a follower
  /// of its own, with its own [LiveTopicSubscription], and the live topic
  /// stays followed until its last follower cancels.
  ///
  /// Throws [StateError] once closed.
  LiveTopicSubscription follow(String topic);

  /// Ends every subscription's events (done, with no event of their own) and
  /// lets go of the socket, as the session ends. Later [follow]s throw.
  /// Idempotent.
  Future<void> close();

  /// Tries again now: connects the namespace afresh if it is down, rather
  /// than wait for the next attempt to come due, subscribes again each
  /// interrupted live topic whose subscribe can't still be answered in time,
  /// and starts the namespace's backoff and those live topics' over. Does
  /// nothing while nothing is interrupted.
  ///
  /// An unsubscribe the server refused for now keeps its own backoff: that
  /// live topic is no one's to try again.
  ///
  /// Completes once a namespace that was down has answered, connected or
  /// not, and at once otherwise. It waits on no live topic's join, and never
  /// throws.
  ///
  /// For a pull-to-refresh, or a Try again on a screen that shows a live
  /// topic as not live.
  Future<void> retry();
}

/// One follower's hold on a live topic (#1127).
abstract interface class LiveTopicSubscription {
  /// The live topic followed.
  String get topic;

  /// Everything the follower hears of the live topic, in order.
  ///
  /// Single-subscription: it buffers until listened to. Done after
  /// [LiveTopicLost], after [cancel], or once [LiveTopics.close] runs or the
  /// session's connection closes.
  ///
  /// Cancelling the listen ends the follow, as [cancel] does, since nothing
  /// can listen again. Doing both counts once.
  Stream<LiveTopicEvent> get events;

  /// Sends the signal [name] on the live topic, such as that the user is
  /// typing (#1438): a short-lived notice to the others following it, which
  /// the server keeps nowhere and answers only to refuse.
  ///
  /// Best effort, and once. Dropped without a word unless the live topic is
  /// joined, its namespace is connected and this subscription isn't
  /// cancelled, and, on web, unless the session is confirmed as still this
  /// user's. Never queued, retried or thrown, and a refusal reaches no one.
  /// One sent while the same name's is still waiting on that confirmation is
  /// dropped too.
  void signal(String name);

  /// Stops following: [events] is done. The last follower's cancel
  /// unsubscribes the live topic. Idempotent.
  Future<void> cancel();
}

/// What a follower hears of a live topic (#1127). Payloads arrive as decoded
/// JSON, and each feature reads its own. Two events are equal when what they
/// carry is, payloads compared by value.
@immutable
sealed class LiveTopicEvent {
  const LiveTopicEvent();
}

/// The server took the subscribe, with the follower's [state] on the live
/// topic.
///
/// [resumed] is true when this follower has already heard a
/// [LiveTopicJoined] or a [LiveTopicInterrupted]: the live topic rejoined
/// after a gap, as the socket was down, the server couldn't re-check access,
/// or a refusal was retried. Things may have happened meanwhile, so it is the
/// feature's signal to catch up over REST. A [LiveTopicFrame] or
/// [LiveTopicStateChanged] heard before the first join doesn't count, as
/// nothing was missed: the server can publish to a live topic before it
/// answers the subscribe.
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

/// A frame of the live topic: [event] is the server's event name, and [data]
/// its payload, which [toString] leaves out: a chat's holds a message's text.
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
  String toString() => 'LiveTopicFrame(event: $event)';
}

/// The follower's state on the live topic changed without losing access,
/// such as a chat going read-only.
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

/// The live topic isn't followed right now: the socket is down, the server
/// refused the session or couldn't re-check access, the subscribe was
/// refused for now or not answered in time, or, on web, the session couldn't
/// be confirmed as still this user's. Not final: the next [LiveTopicJoined]
/// ends it, and the layer tries again, as below. A feature with another way
/// to keep up, such as polling, uses it until then.
///
/// [code] is the server's stable error code, and [statusCode] the refusal's
/// status, when there were any. A session not confirmed has the code
/// [sessionNotConfirmed], this client's own, and no status.
///
/// The layer retries every cause by itself, except one: a session the guard
/// found to be another user's. That is the session layer's to act on, and
/// the live topic waits on no backoff of its own, and is asked about again
/// only with another live topic: on the next follow of one, or the next
/// retry of one that is interrupted, as the session is asked about then
/// anyway. A reconnect or [LiveTopics.retry] asks about it too.
///
/// A follower who joins while the live topic is interrupted hears it at
/// once. While it stays interrupted, it is heard again only when [code] or
/// [statusCode] differs from the last one heard: the same failure met on
/// every retry is not repeated. So a feature can tell a session the server
/// refuses, a [statusCode] of 401, from the outage it came during.
final class LiveTopicInterrupted extends LiveTopicEvent {
  const LiveTopicInterrupted({this.code, this.statusCode});

  /// The [code] of a live topic whose session, on web, couldn't be confirmed
  /// as still this user's. This client's own, with no status.
  static const String sessionNotConfirmed = 'SESSION_NOT_CONFIRMED';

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

/// The live topic is gone for good: access was revoked, or the subscribe was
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
