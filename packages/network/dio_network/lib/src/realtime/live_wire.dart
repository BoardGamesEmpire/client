/// The `live` namespace's names (#1127): the frames a client sends and
/// hears while it follows live topics.
///
/// The subscribe frames are `LiveEvents`, in the backend's
/// `libs/common/live/src/lib/live-events.ts`, with `topic:unavailable` from
/// backend #1724. `exception` and `auth:error` are `WsErrorEvents`, in
/// `libs/common/shared/src/lib/interfaces/ws-error.interface.ts`, on which
/// `WsErrorFilter` answers a refused frame.
///
/// Every other event the namespace sends is a topic frame, named by its
/// topic type, with the body `{topic, data}`.
abstract final class LiveWire {
  /// The namespace every live topic rides.
  static const String namespace = 'live';

  // Sent, each with a `correlationId` of its own.

  /// `subscribe {topic, correlationId}`: follow a topic. Answered
  /// [subscribed], or on [exception] with the same correlation id.
  static const String subscribe = 'subscribe';

  /// `unsubscribe {topic, correlationId}`: stop following a topic.
  static const String unsubscribe = 'unsubscribe';

  // Heard.

  /// `topic:subscribed {topic, correlationId, state}`: the server took a
  /// subscribe.
  static const String subscribed = 'topic:subscribed';

  /// `topic:state {topic, state}`: the follower's state on a topic changed
  /// without losing access, such as a chat going read-only.
  static const String state = 'topic:state';

  /// `topic:revoked {topic, code}`: the server took the socket out of the
  /// topic, as access was refused.
  static const String revoked = 'topic:revoked';

  /// `topic:unavailable {topic, code}`: the server took the socket out of the
  /// topic, as it could not re-check access, for example during a database
  /// outage. Not final.
  static const String unavailable = 'topic:unavailable';

  /// A refused frame, `{statusCode, message, code?, pattern,
  /// correlationId?}`, echoing the refused frame's correlation id. It names
  /// no topic.
  static const String exception = 'exception';

  /// A frame from a session that has ended, which is a 401. The server
  /// closes the socket right after.
  static const String authError = 'auth:error';

  /// Every name above but [namespace]: an event heard with none of these
  /// names is a topic frame.
  static const Set<String> events = {
    subscribe,
    unsubscribe,
    subscribed,
    state,
    revoked,
    unavailable,
    exception,
    authError,
  };
}

/// A refused frame, as [LiveWire.exception] carries it: the refused frame's
/// correlation id, the pattern (the refused frame's event), the status, and
/// the stable error code when the server sent one.
typedef LiveRefusal = ({
  String correlationId,
  String? pattern,
  int? statusCode,
  String? code,
});

/// Reads [data] as a [LiveRefusal]. Null unless it is a Map with a String
/// `correlationId`, as a refusal without one can't be mapped back to the
/// frame it refused. Any other field that isn't of its type reads as null.
LiveRefusal? parseRefusal(Object? data) {
  if (data is! Map<Object?, Object?>) return null;
  final correlationId = data['correlationId'];
  if (correlationId is! String) return null;
  final pattern = data['pattern'];
  final statusCode = data['statusCode'];
  final code = data['code'];
  return (
    correlationId: correlationId,
    pattern: pattern is String ? pattern : null,
    statusCode: statusCode is int ? statusCode : null,
    code: code is String ? code : null,
  );
}

/// Whether a refusal with [statusCode] stands: any 4xx but 429. A 429, a
/// 5xx, or a refusal with no status is worth trying again.
bool isFinalRefusal(int? statusCode) =>
    statusCode != null &&
    statusCode >= 400 &&
    statusCode < 500 &&
    statusCode != 429;

/// The topic a frame's [data] names, with the frame's whole body as `rest`
/// for its other fields. Null unless [data] is a Map with a String `topic`.
({String topic, Map<Object?, Object?> rest})? topicOf(Object? data) {
  if (data is! Map<Object?, Object?>) return null;
  final topic = data['topic'];
  if (topic is! String) return null;
  return (topic: topic, rest: data);
}
