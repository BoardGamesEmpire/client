import 'package:dio_network/src/network/remote_failure.dart';

/// The `live` namespace's names (#1127): the frames a client sends and
/// hears while it follows live topics.
///
/// The subscribe frames are `LiveEvents`, in the backend's
/// `libs/common/live/src/lib/live-events.ts`, with `topic:unavailable` from
/// backend #1724. `exception` and `auth:error` are `WsErrorEvents`, in
/// `libs/common/shared/src/lib/interfaces/ws-error.interface.ts`, on which
/// `WsErrorFilter` answers a refused frame.
///
/// Every other event the namespace sends is a live topic's frame, named by
/// its topic type, with the body `{topic, data}`.
abstract final class LiveWire {
  /// The namespace every live topic rides.
  static const String namespace = 'live';

  // Sent, each with a `correlationId` of its own.

  /// `subscribe {topic, correlationId}`: subscribe to a live topic.
  /// Answered [subscribed], or on [exception] with the same correlation id.
  static const String subscribe = 'subscribe';

  /// `unsubscribe {topic, correlationId}`: unsubscribe from a live topic.
  static const String unsubscribe = 'unsubscribe';

  /// `signal {topic, name, correlationId}`: a short-lived notice to the others
  /// following a live topic the socket follows, such as that its user is
  /// typing (#1438). Answered only when refused, on [exception].
  static const String signal = 'signal';

  // Heard.

  /// `topic:subscribed {topic, correlationId, state}`: the server took a
  /// subscribe.
  static const String subscribed = 'topic:subscribed';

  /// `topic:state {topic, state}`: the follower's state on a live topic
  /// changed without losing access, such as a chat going read-only.
  static const String state = 'topic:state';

  /// `topic:revoked {topic, code}`: the server took the socket out of the
  /// live topic, as access was refused.
  static const String revoked = 'topic:revoked';

  /// `topic:unavailable {topic, code}`: the server took the socket out of the
  /// live topic, as it could not re-check access, for example during a
  /// database outage. Not final.
  static const String unavailable = 'topic:unavailable';

  /// A refused frame, `{statusCode, message, code?, pattern,
  /// correlationId?}`, echoing the refused frame's correlation id. It names
  /// no live topic.
  static const String exception = 'exception';

  /// A frame from a session that has ended, which is a 401. The server
  /// closes the socket right after.
  static const String authError = 'auth:error';

  /// Every name above but [namespace]: an event heard with none of these
  /// names is a live topic's frame.
  static const Set<String> events = {
    subscribe,
    unsubscribe,
    signal,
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
///
/// `isFinal` is whether the refusal stands, read by the rules a refused REST
/// request and a refused search are ([remoteVerdictFor]): the same frame sent
/// again would meet it again. A 401 is the session refused, which may yet be
/// honoured again, and a 408, a 429, a 5xx, a 409 marked `retryable`, or a
/// refusal with no status is worth trying again too.
typedef LiveRefusal = ({
  String correlationId,
  String? pattern,
  int? statusCode,
  String? code,
  bool isFinal,
});

/// Reads [data] as a [LiveRefusal]. Null unless it is a Map with a String
/// `correlationId`, as a refusal without one can't be mapped back to the
/// frame it refused. Any other field that isn't of its type reads as null.
LiveRefusal? parseRefusal(Object? data) {
  if (data is! Map<Object?, Object?>) return null;
  final correlationId = data['correlationId'];
  if (correlationId is! String) return null;
  final statusCode = data['statusCode'];
  return (
    correlationId: correlationId,
    pattern: stringOrNull(data['pattern']),
    statusCode: statusCode is int ? statusCode : null,
    code: stringOrNull(data['code']),
    isFinal:
        statusCode is int &&
        remoteVerdictFor(statusCode, body: data) == RemoteVerdict.refused,
  );
}

/// [value] when it is a String, as a frame's optional text fields are read,
/// and null otherwise.
String? stringOrNull(Object? value) => value is String ? value : null;

/// The live topic a frame's [data] names, with the frame's whole body as
/// `body` for its other fields. Null unless [data] is a Map with a String
/// `topic`.
({String topic, Map<Object?, Object?> body})? topicOf(Object? data) {
  if (data is! Map<Object?, Object?>) return null;
  final topic = data['topic'];
  if (topic is! String) return null;
  return (topic: topic, body: data);
}
