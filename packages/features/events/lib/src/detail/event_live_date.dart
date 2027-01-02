/// Whether a date of an event is live, and when it may be opened (#1302).
///
/// The server works a date's live state out on every read, and a live date
/// ends at its `endsAt` with no request or notice, so what a read said is
/// read against the clock here.
library;

import 'package:events/src/detail/date_end.dart';
import 'package:models/domain.dart';

/// [date]'s live state as of [now]: a date that was live is ended from its
/// [EventOccurrence.endsAt] on. Every other state is as it was served.
OccurrenceLiveState liveStateAt(EventOccurrence date, DateTime now) {
  final endsAt = date.endsAt;
  if (date.liveState == OccurrenceLiveState.live &&
      endsAt != null &&
      !now.isBefore(endsAt)) {
    return OccurrenceLiveState.ended;
  }
  return date.liveState;
}

/// Whether [date] is going on as of [now]. Only a confirmed date is: one that
/// stops being confirmed ends with that change, which a cached copy may not
/// know yet.
bool isLiveAt(EventOccurrence date, DateTime now) =>
    date.status == OccurrenceStatus.confirmed &&
    liveStateAt(date, now) == OccurrenceLiveState.live;

/// Whether [date] has started as of [now] (#1069): a host has opened it, which
/// can be up to [openWindow] before its start, or its start is at or before
/// [now]. One ended early has started too. A date with no start that nobody
/// has opened hasn't.
bool dateHasStarted(EventOccurrence date, DateTime now) =>
    switch (date.liveState) {
      OccurrenceLiveState.live || OccurrenceLiveState.ended => true,
      OccurrenceLiveState.notOpen || OccurrenceLiveState.unknown =>
        date.startDate != null && !date.startDate!.isAfter(now),
    };

/// How long before its start, and after its end, a host may open a date: the
/// server's fixed window, not a setting of it.
const Duration openWindow = Duration(hours: 12);

/// Whether a host may open [date] as of [now]: it is confirmed, nobody has
/// opened it, and [now] is in `[start - openWindow, end + openWindow)`. A
/// date with no start may be opened at any time.
///
/// The end is where [dateEndOf] has it. A date whose live state isn't known
/// is not offered.
bool mayOpenAt(EventOccurrence date, DateTime now) {
  if (date.status != OccurrenceStatus.confirmed) return false;
  if (liveStateAt(date, now) != OccurrenceLiveState.notOpen) return false;

  final window = openWindowOf(date);
  if (window == null) return true;
  return !now.isBefore(window.opensAt) && now.isBefore(window.closesAt);
}

/// The window [mayOpenAt] judges [date] by, its closing instant excluded, or
/// null for a date with no start, which has none.
({DateTime opensAt, DateTime closesAt})? openWindowOf(EventOccurrence date) {
  final start = date.startDate;
  final end = dateEndOf(date);
  if (start == null || end == null) return null;

  return (
    opensAt: start.subtract(openWindow),
    closesAt: end.add(openWindow),
  );
}
