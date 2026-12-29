import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/bloc/event_check_ins_state.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/widgets.dart';
import 'package:network_interface/network_interface.dart';

/// What is said of how a check-in, or an undo of one, ended (#1302). The
/// times a refusal names are on the device's clock, as [eventWhenLabel] says
/// them at [now].
///
/// A failure never says the write didn't land, since its answer may only
/// have been lost, and points at the list, which is read again after it.
String checkInOutcomeMessage(
  BuildContext context,
  CheckInOutcome outcome, {
  required DateTime now,
}) {
  final l10n = EventsLocalizations.of(context);
  final name = outcome.name;
  return switch (outcome.result) {
    EventActionResult.done => switch (outcome.write) {
      CheckInWrite.checkIn =>
        name == null ? l10n.eventsCheckInDone : l10n.eventsCheckInDoneFor(name),
      CheckInWrite.undo =>
        name == null
            ? l10n.eventsCheckInUndone
            : l10n.eventsCheckInUndoneFor(name),
    },
    EventActionResult.refused => _notAllowed(l10n, outcome),
    EventActionResult.changed => switch (outcome.dropReason) {
      EventDropReason.dateEnded => l10n.eventsDateAlreadyEnded,
      EventDropReason.notAllowed => _notAllowed(l10n, outcome),
      null =>
        _refusal(context, l10n, outcome, now: now) ?? l10n.eventsCheckInChanged,
    },
    // The last two never come from a check-in's bloc.
    EventActionResult.failed ||
    EventActionResult.gone ||
    EventActionResult.partlyDone => switch (outcome.error) {
      EventRemoteNotFoundException() => l10n.eventsCheckInMissing,
      EventRemoteTransientException() => l10n.eventsCheckInFailed,
      _ => l10n.eventsCheckInFailedUnexpected,
    },
  };
}

/// That the viewer may not make [outcome]'s write, whether the server refused
/// it or the page dropped it for a role they lost (#722).
String _notAllowed(EventsLocalizations l10n, CheckInOutcome outcome) =>
    switch (outcome.write) {
      CheckInWrite.checkIn =>
        outcome.name == null
            ? l10n.eventsCheckInRefusedSelf
            : l10n.eventsCheckInRefusedOther,
      CheckInWrite.undo => l10n.eventsCheckInUndoRefused,
    };

/// The words for the server's code for turning [outcome]'s write down, or
/// null where it gave none this client has words for.
String? _refusal(
  BuildContext context,
  EventsLocalizations l10n,
  CheckInOutcome outcome, {
  required DateTime now,
}) {
  final error = outcome.error;
  if (error is! EventWriteConflictException) return null;

  String when(DateTime instant) => eventWhenLabel(context, instant, now: now);
  final name = outcome.name;
  final opensAt = error.opensAt;
  final closesAt = error.closesAt;

  return switch (error.code) {
    // Only the viewer's own check-in waits for a host, on a date with no
    // start. A host may check anybody else in to one at any time.
    EventWriteConflictException.checkInNotOpenYet =>
      opensAt != null
          ? l10n.eventsCheckInOpensFrom(when(opensAt))
          : name == null
          ? l10n.eventsCheckInWaitsForHost
          : l10n.eventsCheckInTooEarly,
    EventWriteConflictException.checkInTooLate =>
      closesAt == null
          ? l10n.eventsCheckInTooLate
          : l10n.eventsCheckInClosedAt(when(closesAt)),
    EventWriteConflictException.checkInAttendeeRemoved =>
      name == null
          ? l10n.eventsCheckInRemovedSelf
          : l10n.eventsCheckInRemovedOther(name),
    EventWriteConflictException.checkInNotAttending =>
      l10n.eventsCheckInNotAttending,
    EventWriteConflictException.occurrenceEnded => l10n.eventsDateAlreadyEnded,
    EventWriteConflictException.occurrenceNotConfirmed =>
      l10n.eventsCheckInNotConfirmed,
    EventWriteConflictException.eventArchived =>
      l10n.eventsCheckInEventArchived,
    _ => null,
  };
}
