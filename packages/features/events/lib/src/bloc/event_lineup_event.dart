import 'package:equatable/equatable.dart';
import 'package:events/src/bloc/event_lineup_state.dart';
import 'package:models/domain.dart';

/// Input to an event's lineup (#519).
///
/// Each names the event by the id the screen shows, which a reconcile can
/// move while it is open (#499), so the id travels with the request rather
/// than with the bloc.
///
/// A write carries the screen's re-check along (`stillOffered`), which the
/// bloc asks again once the session is confirmed, since a sync can change the
/// event while it is (#1502), and whether it `waited` for another write to
/// end (#1071). Both are how it goes, not what it is, so they are left out of
/// [props].
sealed class EventLineupEvent extends Equatable {
  const EventLineupEvent();

  @override
  List<Object?> get props => [];
}

/// Read the lineup of the event [eventId]: when the screen opens, and after
/// each detail read. A retry is [EventLineupRetryRequested].
final class EventLineupRequested extends EventLineupEvent {
  const EventLineupRequested(this.eventId);

  final String eventId;

  @override
  List<Object?> get props => [eventId];
}

/// The person asked to read the lineup again, after a read failed. Read as
/// [EventLineupRequested] is, and the state says so while it runs
/// (`EventLineupState.refreshing`).
final class EventLineupRetryRequested extends EventLineupEvent {
  const EventLineupRetryRequested(this.eventId);

  final String eventId;

  @override
  List<Object?> get props => [eventId];
}

/// A host adds [game], a row of the event [eventId]'s pool, straight to the
/// lineup, with no nomination (#519): to the whole event, or with
/// [occurrenceId] to one date, in [role], with [notes]. [maxPlayTime] is for a
/// filler: the remote drops it from any other role.
final class LineupGameAdded extends EventLineupEvent {
  const LineupGameAdded(
    this.eventId,
    this.game, {
    this.occurrenceId,
    this.role = ScheduledGameRole.primary,
    this.notes,
    this.maxPlayTime,
    this.stillOffered,
    this.waited = false,
  });

  final String eventId;
  final OfferedGame game;
  final String? occurrenceId;
  final ScheduledGameRole role;
  final String? notes;
  final int? maxPlayTime;

  /// Whether the event still takes it, asked again once the session is
  /// confirmed (#1502). Null asks nothing.
  final bool Function()? stillOffered;

  /// Whether it waited for another write to end, whose outcome it then keeps
  /// (`EventLineupState.earlier`).
  final bool waited;

  @override
  List<Object?> get props => [
    eventId,
    game,
    occurrenceId,
    role,
    notes,
    maxPlayTime,
  ];
}

/// A host takes [game] out of the lineup of the event [eventId] (#520).
final class LineupGameRemoved extends EventLineupEvent {
  const LineupGameRemoved(
    this.eventId,
    this.game, {
    this.stillOffered,
    this.waited = false,
  });

  final String eventId;
  final LineupGame game;

  /// Whether the event still takes it, asked again once the session is
  /// confirmed (#1502). Null asks nothing.
  final bool Function()? stillOffered;

  /// As [LineupGameAdded.waited].
  final bool waited;

  @override
  List<Object?> get props => [eventId, game];
}

/// A [write] the screen's own re-check stopped before it was sent, of the
/// game titled [title]. Nothing is sent: the outcome says so, since a screen
/// reader hears nothing happen when a press sends nothing. The last outcome
/// is cleared first, so a drop like the one before it is still a new one.
final class LineupWriteDropped extends EventLineupEvent {
  const LineupWriteDropped(
    this.write, {
    required this.title,
    this.subtitle,
    this.waited = false,
    this.claimed = true,
  });

  final LineupWrite write;
  final String title;

  /// The game's subtitle, where it has one (#920).
  final String? subtitle;

  /// As [LineupGameAdded.waited].
  final bool waited;

  /// Whether the press holds the lineup's claim, which this gives up. False
  /// for one dropped before it took one, so it can't give up another's.
  final bool claimed;

  @override
  List<Object?> get props => [write, title, subtitle];
}

/// The person closed a write's banner: that of [outcome], or with none the
/// last write's.
final class EventLineupOutcomeDismissed extends EventLineupEvent {
  const EventLineupOutcomeDismissed([this.outcome]);

  final EventLineupOutcome? outcome;

  @override
  List<Object?> get props => [outcome];
}
