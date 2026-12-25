import 'package:equatable/equatable.dart';
import 'package:invites/invites.dart' show InviteAnswer, InviteAnswerOutcome;
import 'package:models/domain.dart';

/// Where an answer to the viewer's invite stands (#1229).
enum EventReceivedInvitePhase {
  /// Nothing out.
  idle,

  /// An answer is on its way.
  sending,

  /// The answer is over, and the event is being read again to see whether the
  /// viewer still reads it: the server took a decline, or refused an answer
  /// because the invite is out of date. Stays so where they don't: the screen
  /// leaves.
  ended,
}

/// The viewer's own open invite to an event, on its screen (#1229), and how
/// their last answer went.
final class EventReceivedInviteState extends Equatable {
  const EventReceivedInviteState({
    this.invite,
    this.answering,
    this.phase = EventReceivedInvitePhase.idle,
    this.held,
    this.outcome,
  });

  /// The invite, or null where none is known of.
  final PartyInvite? invite;

  /// The answer pressed, from sending until idle again.
  final InviteAnswer? answering;
  final EventReceivedInvitePhase phase;

  /// How the answer went, while [phase] is [EventReceivedInvitePhase.ended]:
  /// for the screen to say as it leaves, and [outcome] once it stays.
  final InviteAnswerOutcome? held;

  /// How the last answer ended, until dismissed or another is sent. An answer
  /// that failed goes once the viewer attends.
  final InviteAnswerOutcome? outcome;

  @override
  List<Object?> get props => [invite, answering, phase, held, outcome];
}
