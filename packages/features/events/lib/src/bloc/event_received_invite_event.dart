import 'package:equatable/equatable.dart';
import 'package:invites/invites.dart' show InviteAnswer;
import 'package:models/domain.dart';

/// Input to the viewer's own invite on an event's screen (#1229).
sealed class EventReceivedInviteEvent extends Equatable {
  const EventReceivedInviteEvent();

  @override
  List<Object?> get props => [];
}

/// Look for the viewer's open invite to the event [eventId]. Ignored while
/// an answer is out, and until the screen has settled one that ended.
final class EventReceivedInviteLookupRequested
    extends EventReceivedInviteEvent {
  const EventReceivedInviteLookupRequested(this.eventId);

  final String eventId;

  @override
  List<Object?> get props => [eventId];
}

/// Send [answer] to [invite]. Ignored while another answer is out.
///
/// Nothing is sent where that is no longer the invite in hand. A decline
/// then ends as already settled: it is asked for in a dialog, which the
/// invite can go under, and someone who confirmed it is told what became of
/// it.
final class EventReceivedInviteAnswerRequested
    extends EventReceivedInviteEvent {
  const EventReceivedInviteAnswerRequested(
    this.answer,
    this.invite, {
    this.stillTakesAccept,
  });

  final InviteAnswer answer;

  /// The invite as it was shown when the answer was asked for.
  final PartyInvite invite;

  /// Whether the event still takes an accept, asked once the session is
  /// confirmed: a sync can cancel the event while the check is out, and the
  /// server would still seat whoever accepted. A no sends nothing, and the
  /// accept ends refused, with no error. Null asks nothing, and a decline
  /// never asks.
  final bool Function()? stillTakesAccept;

  @override
  List<Object?> get props => [answer, invite];
}

/// The event is still there after an answer that may have taken it away, so
/// the answer's outcome shows here.
final class EventReceivedInviteEventStays extends EventReceivedInviteEvent {
  const EventReceivedInviteEventStays();
}

/// The viewer attends, or the event is gone: there is no invite to show.
final class EventReceivedInviteCleared extends EventReceivedInviteEvent {
  const EventReceivedInviteCleared({this.attending = false});

  /// Whether it is because the viewer attends. That retires an answer that
  /// failed too: there is nothing left to try again.
  final bool attending;

  @override
  List<Object?> get props => [attending];
}

/// The person closed the last answer's banner.
final class EventReceivedInviteOutcomeDismissed
    extends EventReceivedInviteEvent {
  const EventReceivedInviteOutcomeDismissed();
}
