import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// What a request to an event's chat fails with when the session can't be
/// confirmed to be the same user's (#432).
const EventChatException chatSessionNotConfirmed = EventChatTransientException(
  'The session could not be confirmed',
);

/// Whether the server may have done what was asked all the same, though the
/// request ended in [failure]: its answer was lost, or can't be read.
bool chatMayBeDone(EventChatException failure) => switch (failure.kind) {
  RemoteFailureKind.noAnswer ||
  RemoteFailureKind.serverError ||
  RemoteFailureKind.retryableConflict ||
  RemoteFailureKind.unreadableSuccess => true,
  RemoteFailureKind.sessionRejected ||
  RemoteFailureKind.throttled ||
  RemoteFailureKind.notTheApi ||
  RemoteFailureKind.refused => false,
};

/// Logs [error], which a request to an event's chat ended in, and answers it
/// as a failure to show (#1128). [what] says what didn't happen.
EventChatException chatFailureOf(
  Object error,
  StackTrace stackTrace, {
  required BgeLogger logger,
  required String what,
}) {
  if (identical(error, chatSessionNotConfirmed)) return chatSessionNotConfirmed;
  if (error is EventChatRefusedException) {
    logger.info(what, error: error, context: {'code': error.code});
    return error;
  }
  if (error is EventChatException) {
    logger.warn(what, error: error, stackTrace: stackTrace);
    return error;
  }
  // Not the error: one the source doesn't document could print a message.
  logger.warn('$what: an unexpected error', stackTrace: stackTrace);
  return EventChatPermanentException(what);
}
