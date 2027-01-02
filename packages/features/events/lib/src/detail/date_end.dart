/// When one of an event's dates ends, and whether it has passed (#654).
///
/// The server's rule, in one place, for everything that asks: what a date
/// offers, the poll, the event's status, the overview's groups, and when each
/// of them has to be worked out again. A second copy of it could differ at
/// the edge, and two screens would disagree on whether a date is over.
library;

import 'package:models/domain.dart';

/// When [date] ends: at its end, or at its start when it has no end or one
/// before the start. Null for a date with no start, which has no time to end
/// at, whatever its end says.
DateTime? dateEndOf(EventOccurrence date) {
  final start = date.startDate;
  if (start == null) return null;

  final end = date.endDate;
  return end == null || end.isBefore(start) ? start : end;
}

/// Whether [date], of any status, has passed: its end ([dateEndOf]) is at or
/// before [now]. A date with no start never passes.
bool dateHasPassed(EventOccurrence date, DateTime now) {
  final end = dateEndOf(date);
  return end != null && !end.isAfter(now);
}

/// Whether [date] is a proposed date whose time has gone by, as of [now]
/// ([dateHasPassed]).
///
/// Worked out here because the status can't say: the server leaves a date
/// Proposed until a host acts on it, however long ago it was.
bool proposalHasPassed(EventOccurrence date, DateTime now) =>
    date.status == OccurrenceStatus.proposed && dateHasPassed(date, now);

/// Whether [date] can still be voted on or confirmed as of [now]: it is
/// Proposed and hasn't passed. The server refuses both once it has.
bool proposalIsOpen(EventOccurrence date, DateTime now) =>
    date.status == OccurrenceStatus.proposed && !dateHasPassed(date, now);
