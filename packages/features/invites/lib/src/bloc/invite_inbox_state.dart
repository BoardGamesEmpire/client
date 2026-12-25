import 'package:equatable/equatable.dart';
import 'package:invites/src/invite_answer_outcome.dart';
import 'package:models/domain.dart';

/// What the invite inbox is showing (#455, #511).
sealed class InviteInboxState extends Equatable {
  const InviteInboxState();

  @override
  List<Object?> get props => [];
}

/// The inbox is being read from the server.
final class InviteInboxLoading extends InviteInboxState {
  const InviteInboxLoading();
}

/// The read failed. Retryable.
final class InviteInboxFailed extends InviteInboxState {
  const InviteInboxFailed();
}

/// The open invites sent to the user, of every kind, newest first. May be
/// empty.
final class InviteInboxReady extends InviteInboxState {
  const InviteInboxReady({
    required this.invites,
    required this.hasMore,
    required this.loadingMore,
    this.busy = const {},
    this.outcome,
  });

  final List<PartyInvite> invites;
  final bool hasMore;
  final bool loadingMore;

  /// Ids of the invites with an answer in flight.
  final Set<String> busy;

  /// How the last answer went, until dismissed or replaced.
  final InviteAnswerOutcome? outcome;

  @override
  List<Object?> get props => [invites, hasMore, loadingMore, busy, outcome];
}
