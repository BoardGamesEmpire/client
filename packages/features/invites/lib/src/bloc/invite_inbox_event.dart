import 'package:equatable/equatable.dart';

import 'package:invites/src/invite_answer.dart';

/// Input to the invite inbox (#455, #511).
sealed class InviteInboxEvent extends Equatable {
  const InviteInboxEvent();

  @override
  List<Object?> get props => [];
}

/// Read the inbox again. The rows on screen stay while it runs.
final class InviteInboxLoadRequested extends InviteInboxEvent {
  const InviteInboxLoadRequested({this.keepsRows = false});

  /// Whether the rows stay on screen when the read can't reach the server
  /// too. For the reads the person didn't ask for (#1229), as the inbox is
  /// uncovered and as an answer ends on an event's screen: offline, the first
  /// would take the list away on the way back from any page.
  final bool keepsRows;

  @override
  List<Object?> get props => [keepsRows];
}

/// Read the next page and add it below the rows on screen.
final class InviteInboxMoreRequested extends InviteInboxEvent {
  const InviteInboxMoreRequested();
}

/// Answer the invite [inviteId] with [action]. An answer its invite doesn't
/// take (see `inviteAnswersFor`) is ignored.
final class InviteInboxAnswerRequested extends InviteInboxEvent {
  const InviteInboxAnswerRequested(this.action, this.inviteId);

  final InviteAnswer action;
  final String inviteId;

  @override
  List<Object?> get props => [action, inviteId];
}

/// The person closed the last answer's banner.
final class InviteInboxOutcomeDismissed extends InviteInboxEvent {
  const InviteInboxOutcomeDismissed();
}
