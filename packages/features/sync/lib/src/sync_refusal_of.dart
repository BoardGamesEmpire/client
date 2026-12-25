import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What the queue keeps of [error] with the change it parks, so a screen can
/// say why (#1498). Null for an error no server answered, such as a request
/// this build would not send: nothing was refused.
///
/// The server's message and URLs are not kept. [operation] is the change that
/// was sent, or null where it is not known; an event create's names the
/// invitee the server refused (#590). [firstSend] is kept as
/// [SyncRefusal.firstSend].
SyncRefusal? syncRefusalOf(
  Object error,
  SyncOperation? operation, {
  bool firstSend = false,
}) {
  if (error is! RemoteFailure) return null;
  final quota = quotaRefusalOf(error);
  return SyncRefusal(
    status: error.statusCode,
    // A limit is stored under its code, which is what reads it back as one
    // when it named nothing.
    code: quota != null
        ? QuotaRefusal.code
        : switch (error) {
            HouseholdRemotePermanentException(:final code?) => code.wire,
            GameCollectionRemotePermanentException(:final code?) => code.wire,
            _ => null,
          },
    quota: quota,
    inviteeId: switch ((error, operation)) {
      (
        final EventCreateRefusedException refused,
        CreateEventOperation(:final draft),
      ) =>
        refused.refusedInvitee(draft.inviteUserIds),
      _ => null,
    },
    firstSend: firstSend,
  );
}
