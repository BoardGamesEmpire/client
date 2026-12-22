import 'package:events/src/detail/event_check_in_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// When a check-in is offered, and who runs it for others (#1302).
void main() {
  final start = DateTime.utc(2026, 11, 10, 18);
  final end = DateTime.utc(2026, 11, 10, 22);
  const microsecond = Duration(microseconds: 1);
  const halfDay = Duration(hours: 12);
  const going = EventParticipationStatus.attending;

  final date = confirmed(
    'o-1',
    start,
    end: end,
  ).copyWith(liveState: OccurrenceLiveState.notOpen);
  final undated = date.copyWith(startDate: null, endDate: null);

  bool offered(
    EventOccurrence date,
    DateTime now, {
    bool self = true,
    EventParticipationStatus status = going,
  }) => mayCheckIn(date, self: self, status: status, now: now);

  // The backend's `assert-date-takes-check-in.ts` narrows this to the
  // server's `selfCheckInHoursBeforeStart`, 2 by default and 12 at most. No
  // read of a date carries that setting yet (backend#1876), so the widest
  // window is offered and the server's refusal says when check-in opens.
  test('an attendee is offered check-in from 12 hours before, whatever the '
      "server's setting", () {
    final opens = start.subtract(halfDay);

    expect(offered(date, opens.subtract(microsecond)), isFalse);
    expect(offered(date, opens), isTrue);
    expect(offered(date, start.subtract(const Duration(hours: 11))), isTrue);
  });

  test('an attendee is offered it until 12 hours after the end', () {
    final closes = end.add(halfDay);

    expect(offered(date, closes.subtract(microsecond)), isTrue);
    expect(offered(date, closes), isFalse);
  });

  test('a host is offered it for others over the same window', () {
    final opens = start.subtract(halfDay);
    final closes = end.add(halfDay);

    expect(offered(date, opens.subtract(microsecond), self: false), isFalse);
    expect(offered(date, opens, self: false), isTrue);
    expect(offered(date, closes.subtract(microsecond), self: false), isTrue);
    expect(offered(date, closes, self: false), isFalse);
  });

  test('a live date takes everyone, whatever its window', () {
    // Reopened long after it: live again until a day from then.
    final late = end.add(const Duration(days: 3));
    final live = liveUntil(date, late.add(const Duration(days: 1)));

    for (final self in [true, false]) {
      expect(offered(live, late, self: self), isTrue, reason: 'self: $self');
    }
  });

  test('a date with no start takes your own only while it is live, and a '
      "host's for others at any time", () {
    expect(offered(undated, start), isFalse);
    expect(offered(undated, start, self: false), isTrue);
    expect(offered(liveUntil(undated, end), start), isTrue);
  });

  test('someone not attending is never offered their own, and a host may '
      'still check them in', () {
    const out = EventParticipationStatus.notAttending;

    expect(offered(date, start, status: out), isFalse);
    expect(offered(liveUntil(date, end), start, status: out), isFalse);
    expect(offered(date, start, self: false, status: out), isTrue);
  });

  test('every other answer is offered it', () {
    for (final status in EventParticipationStatus.values) {
      expect(
        offered(date, start, status: status),
        status != EventParticipationStatus.notAttending,
        reason: status.name,
      );
    }
  });

  test('an ended date takes nobody, from the moment of its end', () {
    for (final self in [true, false]) {
      expect(offered(endedAt(date, start), start, self: self), isFalse);

      final live = liveUntil(date, end);
      expect(offered(live, end.subtract(microsecond), self: self), isTrue);
      expect(offered(live, end, self: self), isFalse);
    }
  });

  test('only a confirmed date takes anyone', () {
    for (final status in OccurrenceStatus.values) {
      for (final self in [true, false]) {
        expect(
          offered(date.copyWith(status: status), start, self: self),
          status == OccurrenceStatus.confirmed,
          reason: '${status.name}, self: $self',
        );
      }
    }
  });

  test('a host, a co-host and an organizer check others in, and nobody else '
      'does', () {
    expect(
      EventRole.values.where(runsCheckIn),
      [EventRole.host, EventRole.coHost, EventRole.organizer],
    );
    expect(runsCheckIn(null), isFalse);
  });
}
