import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What is said of how a date write ended (#506), open, end and reopen
/// included (#1302). The times a refusal names are on the device's clock, as
/// [eventWhenLabel] says them at [now].
///
/// A failure never says the change didn't happen: a write whose answer was
/// lost may have landed. An add that went out is read again before Add can be
/// pressed twice, since a second add is a second date (backend#902), so it
/// asks the user to look first. Any other failure that was transient may be
/// pressed again. One that wasn't, or that sent nothing, would end the same
/// way.
///
/// [outcome] must be a date write's, or a write dropped or not done on a date.
String dateOutcomeMessage(
  BuildContext context,
  EventActionOutcome outcome, {
  required DateTime now,
}) {
  final l10n = EventsLocalizations.of(context);
  return switch (outcome.result) {
    EventActionResult.done => _done(l10n, outcome.action),
    EventActionResult.gone => l10n.eventsDateGone,
    EventActionResult.refused => l10n.eventsDateRefused,
    EventActionResult.changed => switch (outcome.dropReason) {
      EventDropReason.dateEnded => l10n.eventsDateAlreadyEnded,
      EventDropReason.notAllowed => l10n.eventsDateRefused,
      null => _refusal(context, outcome, now: now) ?? l10n.eventsDateChanged,
    },
    // A confirm whose declines didn't all land (#507), or a cancel whose
    // remove didn't (#446).
    EventActionResult.partlyDone =>
      outcome.action == EventAction.confirmDate
          ? l10n.eventsDateConfirmedNotAllDeclined
          : l10n.eventsDateCancelledRemoveUnconfirmed,
    EventActionResult.failed =>
      outcome.action == EventAction.addDate && outcome.error != null
          ? l10n.eventsDateAddFailed
          : outcome.error is EventRemoteTransientException
          ? l10n.eventsDateFailed
          : l10n.eventsDateFailedUnexpected,
  };
}

/// Why a write on [occurrence], which it no longer offers at [now], is
/// dropped: that it has ended, where it is still Confirmed and reads ended, and
/// otherwise nothing more than that it changed (#1302).
///
/// Only for a write the viewer may still make on an event that still takes
/// it: a role lost is [EventDropReason.notAllowed] (#722), and an event
/// cancelled or archived has changed, whatever became of the date.
EventDropReason? dropReasonOf(EventOccurrence occurrence, DateTime now) =>
    occurrence.status == OccurrenceStatus.confirmed &&
        liveStateAt(occurrence, now) == OccurrenceLiveState.ended
    ? EventDropReason.dateEnded
    : null;

String _done(EventsLocalizations l10n, EventAction action) => switch (action) {
  EventAction.addDate => l10n.eventsDateAdded,
  EventAction.editDate => l10n.eventsDateSaved,
  EventAction.confirmDate => l10n.eventsDateConfirmed,
  EventAction.declineDate => l10n.eventsDateDeclined,
  EventAction.cancelDate => l10n.eventsDateCancelled,
  EventAction.removeDate => l10n.eventsDateRemoved,
  EventAction.openDate => l10n.eventsDateOpened,
  EventAction.endLiveDate => l10n.eventsDateEnded,
  EventAction.reopenDate => l10n.eventsDateReopened,
  _ => throw ArgumentError.value(action, 'action', 'not a date write'),
};

/// The words for the server's code for turning [outcome]'s write down, or null
/// where it gave none this client has words for: the date changed, then, or
/// the write was never sent.
String? _refusal(
  BuildContext context,
  EventActionOutcome outcome, {
  required DateTime now,
}) {
  final error = outcome.error;
  if (error is! EventWriteConflictException) return null;

  final l10n = EventsLocalizations.of(context);
  String when(DateTime instant) => eventWhenLabel(context, instant, now: now);
  final opensAt = error.opensAt;
  final closesAt = error.closesAt;

  return switch (error.code) {
    EventWriteConflictException.eventArchived => l10n.eventsDateEventArchived,
    EventWriteConflictException.occurrenceNotConfirmed =>
      l10n.eventsDateNotConfirmed,
    EventWriteConflictException.occurrenceOpenTooEarly =>
      opensAt == null
          ? l10n.eventsDateOpenTooEarly
          : l10n.eventsDateOpensFrom(when(opensAt)),
    EventWriteConflictException.occurrenceOpenTooLate =>
      closesAt == null
          ? l10n.eventsDateOpenTooLate
          : l10n.eventsDateOpenedUntil(when(closesAt)),
    EventWriteConflictException.occurrenceAlreadyLive =>
      l10n.eventsDateAlreadyLive,
    // An edit is refused only for moving the start or end.
    EventWriteConflictException.occurrenceEnded =>
      outcome.action == EventAction.editDate
          ? l10n.eventsDateEditEnded
          : l10n.eventsDateAlreadyEnded,
    EventWriteConflictException.occurrenceNotLive => l10n.eventsDateNotLive,
    EventWriteConflictException.occurrenceNotEnded => l10n.eventsDateNotEnded,
    // Sent for a vote too, which has words of its own (#654).
    EventWriteConflictException.occurrenceDatePassed =>
      outcome.action == EventAction.confirmDate
          ? l10n.eventsDateConfirmPassed
          : null,
    _ => null,
  };
}
