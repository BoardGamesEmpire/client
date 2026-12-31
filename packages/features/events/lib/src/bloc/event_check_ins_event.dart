import 'package:equatable/equatable.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/bloc/event_check_ins_state.dart';
import 'package:models/domain.dart';

/// Input to a date's check-ins (#1302).
sealed class EventCheckInsEvent extends Equatable {
  const EventCheckInsEvent();

  @override
  List<Object?> get props => [];
}

/// Read the whole list: when the page opens, when it is refreshed, and to
/// try again after a failed read.
final class CheckInsLoadRequested extends EventCheckInsEvent {
  const CheckInsLoadRequested();
}

/// Check the attendee [attendeeId] in, or the viewer when it is left out.
/// [name] is who the outcome says it was, and null only for the viewer: for
/// someone with no name, it is the words that stand for one.
final class CheckInRequested extends EventCheckInsEvent {
  const CheckInRequested({this.attendeeId, this.name, this.recheck});

  final String? attendeeId;
  final String? name;

  /// Asked in the write's turn, once the session is confirmed: the drop to
  /// say instead of sending it, or null to send it (#1502). Not in [props]:
  /// two closures over the same check aren't equal.
  final CheckInDropped? Function()? recheck;

  @override
  List<Object?> get props => [attendeeId, name];
}

/// Delete [checkIn], which a host asked for.
final class CheckInUndoRequested extends EventCheckInsEvent {
  const CheckInUndoRequested(this.checkIn, {this.recheck});

  final EventCheckIn checkIn;

  /// As [CheckInRequested.recheck].
  final CheckInDropped? Function()? recheck;

  @override
  List<Object?> get props => [checkIn];
}

/// The page dropped a [write] on [name] before it was sent, because its
/// date or the viewer's role no longer offers it. [reason] is why, where
/// there are words for it. Also what [CheckInRequested.recheck] answers for
/// one to drop once the session is confirmed (#1502).
final class CheckInDropped extends EventCheckInsEvent {
  const CheckInDropped(this.write, {this.name, this.reason});

  final CheckInWrite write;
  final String? name;
  final EventDropReason? reason;

  @override
  List<Object?> get props => [write, name, reason];
}

/// The person dismissed what the last write's outcome said.
final class CheckInsOutcomeDismissed extends EventCheckInsEvent {
  const CheckInsOutcomeDismissed();
}
