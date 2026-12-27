import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What the create form shows of its submit (#499).
sealed class CreateEventState extends Equatable {
  const CreateEventState();

  @override
  List<Object?> get props => [];
}

/// Nothing submitted yet, or a refusal or failure the user has edited the
/// form past.
final class CreateEventInitial extends CreateEventState {
  const CreateEventInitial();
}

/// A submit is on its way.
final class CreateEventSubmitting extends CreateEventState {
  const CreateEventSubmitting();
}

/// What became of a create's first send.
enum CreateEventSync {
  /// The server confirmed it, and the cache holds its event.
  synced,

  /// It stays queued, and the event `isLocalOnly`, until a later sync
  /// confirms it.
  queued,
}

/// The first send was parked: the server refused the create as it stands.
/// The form stays open (#499).
///
/// The refused create stays parked, with its local-only event, until the
/// next submit replaces both.
final class CreateEventRefused extends CreateEventState {
  const CreateEventRefused({this.statusCode, this.inviteeId, this.quota});

  /// The HTTP status of the refusal, or null for one with none, such as a
  /// draft the send itself refused.
  final int? statusCode;

  /// The invitee the refusal names: one of the draft's `inviteUserIds`, found
  /// in the server's own text of a 404, which the remote keeps as
  /// `EventCreateRefusedException.apiMessage`. The exception's `message` is
  /// this client's own and never names anyone. Null when the refusal names
  /// no one, as a 403 never does.
  final String? inviteeId;

  /// The limit that refused the create, or null when none did (#1498). The
  /// cap on event invites counts every invitee sent, and names no one
  /// (#1119).
  final QuotaRefusal? quota;

  @override
  List<Object?> get props => [statusCode, inviteeId, quota];
}

/// The form is done.
///
/// Usually the event was created locally, and [eventId] is the server's id
/// when [sync] is [CreateEventSync.synced], and the local id otherwise.
///
/// The exception is [earlierStands]: a submit whose parked create turned out
/// to stand (#499), retried or changed in another tab or settled by a hydrate
/// since it was refused. That submit creates nothing and its draft is
/// dropped, so [eventId] is that event's: a local id while the server has yet
/// to confirm it, else the server's. [sync] says whether the server has it yet.
final class CreateEventSuccess extends CreateEventState {
  const CreateEventSuccess({
    required this.eventId,
    required this.sync,
    this.earlierStands = false,
  });

  final String eventId;
  final CreateEventSync sync;

  /// Whether this is the parked create's event, and not one this submit's
  /// draft made: what was submitted is not saved.
  final bool earlierStands;

  @override
  List<Object?> get props => [eventId, sync, earlierStands];
}

/// The local create threw: a draft the repository refuses, or a fault.
/// Nothing was created.
///
/// Also the submit after a refusal that couldn't replace the parked create.
/// That create is still parked, with its event, so the next submit tries again
/// to replace it.
final class CreateEventFailure extends CreateEventState {
  const CreateEventFailure();
}
