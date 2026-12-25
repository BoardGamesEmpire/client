import 'package:invites/src/invite_answer.dart';
import 'package:invites/src/invite_answer_outcome.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// How [sendInviteAnswer] ended.
final class SentInviteAnswer {
  const SentInviteAnswer({
    required this.outcome,
    this.joined,
    this.alreadyAccepted = false,
    this.outOfDate = false,
  });

  final InviteAnswerOutcome outcome;

  /// What to bring onto the device: what a done accept joined, or what an
  /// accept that may have gone through would have. Null otherwise.
  final InviteAcceptance? joined;

  /// The accept was refused 409 as already accepted, and counts as done.
  final bool alreadyAccepted;

  /// The invite as read is out of date: [alreadyAccepted], or a refusal
  /// of 404, 409 or 410.
  final bool outOfDate;
}

/// Sends [answer] to [invite], and says how it ended. Never throws.
///
/// An accept may have gone through without saying so (#560): one refused
/// 409, one that got no answer, or one answered 2xx with a body the client
/// can't read, since its answer may have been lost or unusable. Such an
/// accept names what it would have joined in [SentInviteAnswer.joined], for
/// the caller to bring onto the device. One the server never processed, such
/// as a throttled one or one a proxy stopped, names nothing, since bringing
/// something in reads every page of a list again. The outcome keeps its
/// refusal or failure. Bringing it in is safe when the user didn't join:
/// that finds nothing new. A 409 coded as already accepted settles as a done
/// accept instead, built from the row, since the refusal carries no
/// acceptance. A decline names nothing.
///
/// Whether the caller offers [answer] for this kind of invite is the
/// caller's to check (`inviteAnswersFor`).
Future<SentInviteAnswer> sendInviteAnswer({
  required PartyInviteRemoteDataSource remote,
  required PartyInvite invite,
  required InviteAnswer answer,
  required BgeLogger logger,
}) async {
  InviteAcceptance? accepted;
  InviteAnswerResult result;
  Object? failure;
  var alreadyAccepted = false;
  try {
    switch (answer) {
      case InviteAnswer.accept:
        accepted = await remote.accept(invite.id);
      case InviteAnswer.decline:
        await remote.decline(invite.id, context: invite.context);
    }
    result = InviteAnswerResult.done;
  } on InviteRefusedException catch (error) {
    final settled = answer == InviteAnswer.accept && _alreadyAccepted(error)
        ? _acceptanceOf(invite)
        : null;
    if (settled != null) {
      accepted = settled;
      result = InviteAnswerResult.done;
      alreadyAccepted = true;
    } else {
      result = InviteAnswerResult.refused;
      failure = error;
    }
  } on Object catch (error, stackTrace) {
    logger.warn(
      'Invite ${answer.name} failed',
      error: error,
      stackTrace: stackTrace,
    );
    result = InviteAnswerResult.failed;
    failure = error;
  }

  return SentInviteAnswer(
    outcome: InviteAnswerOutcome(
      action: answer,
      result: result,
      context: invite.context,
      accepted: accepted,
      error: failure,
    ),
    joined:
        accepted ??
        (answer == InviteAnswer.accept && _mayHaveGoneThrough(failure)
            ? _acceptanceOf(invite)
            : null),
    alreadyAccepted: alreadyAccepted,
    outOfDate:
        alreadyAccepted ||
        failure is InviteRefusedException &&
            const {404, 409, 410}.contains(failure.statusCode),
  );
}

/// A 409 saying the invite is no longer outstanding because it was
/// accepted.
bool _alreadyAccepted(InviteRefusedException error) =>
    error.statusCode == 409 &&
    error.code == InviteRefusedException.inviteNotOutstanding &&
    error.state == 'Accepted';

/// Whether an accept that ended in [failure] may have created the
/// membership: any 409, no answer from the server, a 5xx, or a 2xx whose
/// body couldn't be read. A refused session, a throttle and an answer from
/// something in front of the API each say the accept was not processed.
bool _mayHaveGoneThrough(Object? failure) => switch (failure) {
  InviteRefusedException(:final statusCode) => statusCode == 409,
  InviteTransientException(:final statusCode) => switch (remoteFailureKind(
    statusCode: statusCode,
    transient: true,
  )) {
    RemoteFailureKind.sessionRejected ||
    RemoteFailureKind.throttled ||
    RemoteFailureKind.notTheApi ||
    RemoteFailureKind.refused => false,
    RemoteFailureKind.noAnswer ||
    RemoteFailureKind.serverError ||
    RemoteFailureKind.retryableConflict ||
    RemoteFailureKind.unreadableSuccess => true,
  },
  InvitePermanentException(:final statusCode?) =>
    statusCode >= 200 && statusCode < 300,
  _ => false,
};

/// What accepting [row] joins, from the row alone, with the invite as an
/// accept leaves it. Null when the row doesn't say.
InviteAcceptance? _acceptanceOf(PartyInvite row) {
  final invite = row.copyWith(status: HouseholdInviteStatus.accepted);
  return switch (row.context) {
    HouseholdInviteContext(:final householdId?) => JoinedHousehold(
      invite,
      householdId,
    ),
    EventInviteContext(:final eventId) => JoinedEvent(invite, eventId),
    _ => null,
  };
}
