import 'package:events/src/detail/date_end.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:models/domain.dart';

/// [event]'s status as of [now], worked out from its cached dates (#502).
///
/// Archived, cancelled and unknown come from `Event.status` as cached: only a
/// write changes them, and the detail reads again after every write. Any other
/// status is worked out as the server works it out. A live date ([isLiveAt])
/// makes the event ongoing, whatever its times (#1302). Otherwise only a
/// confirmed date with a start counts, and a date ends where [dateEndOf] has
/// it. With no such date the event is planning. Before the earliest start it
/// is scheduled, from then until the latest end it is ongoing, and from the
/// latest end on it is completed, so a date ending at [now] has ended.
///
/// Worked out here rather than read from the cache because the status moves
/// as time passes without any write: an event that ends while its screen is
/// open, or while the device is offline, must stop saying scheduled. Instants
/// compare as instants, whatever zone they were read in. [nextDetailBoundary]
/// says when to ask again.
EventStatus eventStatusAt(
  Event event,
  List<EventOccurrence> occurrences, {
  required DateTime now,
}) {
  if (!_isDerived(event)) return event.status;
  if (occurrences.any((o) => isLiveAt(o, now))) return EventStatus.ongoing;

  final span = _confirmedSpan(occurrences);
  if (span == null) return EventStatus.planning;
  if (now.isBefore(span.start)) return EventStatus.scheduled;
  return now.isBefore(span.end) ? EventStatus.ongoing : EventStatus.completed;
}

/// Whether [event] says it was cancelled (#502): it is, or it was cancelled
/// before it was archived. The server's archive keeps the cancel's time and
/// reason, so the overview's row and the detail's header both say so of an
/// archived event that has them.
bool wasCancelled(Event event) => switch (event.status) {
  EventStatus.cancelled => true,
  EventStatus.archived => event.cancelledAt != null,
  _ => false,
};

/// The first instant after [now] at which the detail has to be built again
/// (#502, #655). When [eventStatusAt] is worked out from the dates, that is
/// the earliest of the start and the end ([dateEndOf]) of each proposed or
/// confirmed one, and of the edges of the window each may be opened in
/// ([mayOpenAt], #1302). Each date's start counts, not the event's first
/// alone: the lineup for that date has started then (#1069). Each live
/// date's end counts too, whatever the event's status. Null when none of them
/// lies ahead, so nothing will change.
///
/// A cancelled or archived event has no start, confirmed end or window to
/// wait for, but a proposed date on it still passes, so its end stays.
DateTime? nextDetailBoundary(
  Event event,
  List<EventOccurrence> occurrences, {
  required DateTime now,
}) {
  DateTime? earliest;
  void consider(DateTime at) {
    if (!at.isAfter(now)) return;
    if (earliest == null || at.isBefore(earliest!)) earliest = at;
  }

  if (_isDerived(event)) {
    for (final o in occurrences) {
      if (!_inPlay(o)) continue;
      if (o.startDate case final start?) consider(start);
      if (dateEndOf(o) case final end?) consider(end);
    }
    for (final o in occurrences) {
      if (o.status != OccurrenceStatus.confirmed ||
          o.liveState != OccurrenceLiveState.notOpen) {
        continue;
      }
      if (openWindowOf(o) case final window?) {
        consider(window.opensAt);
        consider(window.closesAt);
      }
    }
  }

  for (final o in occurrences) {
    // A date's row says it is live whatever the event reads.
    if (o.liveState == OccurrenceLiveState.live) {
      if (o.endsAt case final endsAt?) consider(endsAt);
    }
    if (o.status != OccurrenceStatus.proposed) continue;
    if (dateEndOf(o) case final end?) consider(end);
  }
  return earliest;
}

/// Whether one of [dates] has started by the clock since it was last looked at
/// (#1069): a proposed or confirmed one whose start falls after [since] and at
/// or before [now]. The games in its lineup can come off their owners' games
/// from then on.
///
/// Never on an event that takes no writes ([takesDateWrites]): it offers no
/// Take back to free.
bool anyDateStarted(
  Event event,
  List<EventOccurrence> dates, {
  required DateTime since,
  required DateTime now,
}) =>
    takesDateWrites(event) &&
    dates.any((date) {
      final start = date.startDate;
      return _inPlay(date) &&
          start != null &&
          start.isAfter(since) &&
          !start.isAfter(now);
    });

/// Whether [date] is one the event may still be held on: proposed or
/// confirmed.
bool _inPlay(EventOccurrence date) => switch (date.status) {
  OccurrenceStatus.proposed || OccurrenceStatus.confirmed => true,
  OccurrenceStatus.declined ||
  OccurrenceStatus.cancelled ||
  OccurrenceStatus.unknown => false,
};

/// Whether [event]'s status is worked out from its dates, not read as cached.
///
/// No wildcard, so a status the server adds has to be placed here, as it
/// has to be in `takesDateWrites`.
bool _isDerived(Event event) => switch (event.status) {
  EventStatus.archived || EventStatus.cancelled || EventStatus.unknown => false,
  EventStatus.planning ||
  EventStatus.scheduled ||
  EventStatus.ongoing ||
  EventStatus.completed => true,
};

/// The earliest start and the latest end ([dateEndOf]) among the confirmed
/// dates that have a start. Null when no date counts.
({DateTime start, DateTime end})? _confirmedSpan(
  List<EventOccurrence> occurrences,
) {
  DateTime? earliestStart;
  DateTime? latestEnd;
  for (final o in occurrences) {
    final start = o.startDate;
    final end = dateEndOf(o);
    if (o.status != OccurrenceStatus.confirmed) continue;
    if (start == null || end == null) continue;
    if (earliestStart == null || start.isBefore(earliestStart)) {
      earliestStart = start;
    }
    if (latestEnd == null || end.isAfter(latestEnd)) latestEnd = end;
  }
  if (earliestStart == null || latestEnd == null) return null;
  return (start: earliestStart, end: latestEnd);
}
