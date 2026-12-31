import 'package:equatable/equatable.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:models/domain.dart';

/// How the last read of a date's check-ins ended (#1302). While another is
/// out it stands, and [EventCheckInsState.reading] says so.
enum CheckInsLoad {
  /// No read has ended yet.
  loading,

  /// The whole list was read.
  ready,

  /// The read failed, on any page, or the session check stopped it (#432).
  /// The rows read before it are kept.
  failed,

  /// The server won't show this viewer the list: a 403.
  forbidden,

  /// The date, or its event, is gone: the list's own 404. No write's answer
  /// says this.
  gone,
}

/// Who has arrived at one date of an event (#1302).
final class EventCheckInsState extends Equatable {
  const EventCheckInsState({
    this.rows,
    this.load = CheckInsLoad.loading,
    this.reading = false,
    this.busy = const {},
    this.outcome,
  });

  /// The [busy] entry of the viewer's own check-in, which is sent without
  /// their attendee id.
  static const String self = 'self';

  /// Everyone checked in, in the order they arrived. Null until a whole read
  /// has landed, so nothing is ever judged from part of the list.
  final List<EventCheckIn>? rows;

  final CheckInsLoad load;

  /// Whether a read is out, or another is to follow the one that ended.
  final bool reading;

  /// The ids of the attendees with a write waiting or on its way, and [self]
  /// for the viewer's own check-in.
  final Set<String> busy;

  /// How the last write ended, until it is dismissed or another is asked
  /// for.
  final CheckInOutcome? outcome;

  EventCheckInsState copyWith({
    List<EventCheckIn>? Function()? rows,
    CheckInsLoad? load,
    bool? reading,
    Set<String>? busy,
    CheckInOutcome? Function()? outcome,
  }) => EventCheckInsState(
    rows: rows == null ? this.rows : rows(),
    load: load ?? this.load,
    reading: reading ?? this.reading,
    busy: busy ?? this.busy,
    outcome: outcome == null ? this.outcome : outcome(),
  );

  @override
  List<Object?> get props => [rows, load, reading, busy, outcome];
}

/// Which write a [CheckInOutcome] is about.
enum CheckInWrite {
  /// Recording that someone arrived.
  checkIn,

  /// Deleting such a record.
  undo,
}

/// How a check-in, or an undo of one, ended.
final class CheckInOutcome extends Equatable {
  const CheckInOutcome({
    required this.write,
    required this.result,
    this.error,
    this.name,
    this.dropped = false,
    this.dropReason,
  });

  final CheckInWrite write;

  /// [EventActionResult.done] also where the server says it was so already:
  /// the attendee was checked in, or the check-in was gone.
  /// [EventActionResult.changed] for every other coded refusal, and for a
  /// write that was [dropped]. [EventActionResult.failed] for a plain 404:
  /// it doesn't say whether the date, the event or the person went. Never
  /// [EventActionResult.gone] or [EventActionResult.partlyDone].
  final EventActionResult result;

  /// What the write ended with. Null when it is done, and when it was never
  /// sent.
  final Object? error;

  /// Who it was about: null for the viewer's own check-in, and for an undo of
  /// someone with no name.
  final String? name;

  /// Whether the write was dropped without being sent: by the page, or by its
  /// check once the session was confirmed (#1502).
  final bool dropped;

  /// Why a [dropped] write was, where there are words for it: the date ended,
  /// or the viewer may no longer make it (#722).
  final EventDropReason? dropReason;

  /// Whether the event should be read again. Every write that went out asks
  /// for it: a first check-in makes its date live, a refusal says the date,
  /// the event or the viewer's role isn't what the page shows, and a write
  /// whose answer was lost may have landed.
  bool get rereadsEvent => result == EventActionResult.done || error != null;

  @override
  List<Object?> get props => [write, result, error, name, dropped, dropReason];
}
