import 'package:events/src/detail/event_live_date.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// A date's live state against the clock, and when a date may be opened
/// (#1302).
void main() {
  final start = DateTime.utc(2026, 11, 10, 18);
  final end = DateTime.utc(2026, 11, 10, 22);
  const microsecond = Duration(microseconds: 1);
  const halfDay = Duration(hours: 12);

  EventOccurrence date({
    DateTime? startsAt,
    DateTime? endsOn,
    OccurrenceStatus status = OccurrenceStatus.confirmed,
    OccurrenceLiveState liveState = OccurrenceLiveState.notOpen,
    DateTime? endsAt,
  }) => confirmed('o-1', start).copyWith(
    startDate: startsAt,
    endDate: endsOn,
    status: status,
    liveState: liveState,
    endsAt: endsAt,
  );

  test('a live date reads as ended from the moment of its end', () {
    final live = date(
      startsAt: start,
      endsOn: end,
      liveState: OccurrenceLiveState.live,
      endsAt: end,
    );

    expect(
      liveStateAt(live, end.subtract(microsecond)),
      OccurrenceLiveState.live,
    );
    expect(liveStateAt(live, end), OccurrenceLiveState.ended);
    expect(liveStateAt(live, end.add(halfDay)), OccurrenceLiveState.ended);
    // The same instant in another zone.
    expect(liveStateAt(live, end.toLocal()), OccurrenceLiveState.ended);
  });

  test('every other state is read as it was served, whatever the end', () {
    for (final state in [
      OccurrenceLiveState.notOpen,
      OccurrenceLiveState.ended,
      OccurrenceLiveState.unknown,
    ]) {
      expect(liveStateAt(date(liveState: state, endsAt: end), start), state);
      expect(liveStateAt(date(liveState: state, endsAt: start), end), state);
    }
  });

  test('a date is live only while it is confirmed', () {
    for (final status in OccurrenceStatus.values) {
      expect(
        isLiveAt(
          date(
            status: status,
            liveState: OccurrenceLiveState.live,
            endsAt: end,
          ),
          start,
        ),
        status == OccurrenceStatus.confirmed,
        reason: status.name,
      );
    }
    expect(
      isLiveAt(date(liveState: OccurrenceLiveState.live, endsAt: end), end),
      isFalse,
    );
  });

  test('a date opens from 12 hours before its start until 12 hours after '
      'its end', () {
    final dated = date(startsAt: start, endsOn: end);
    final opensAt = start.subtract(halfDay);
    final closesAt = end.add(halfDay);

    expect(mayOpenAt(dated, opensAt.subtract(microsecond)), isFalse);
    expect(mayOpenAt(dated, opensAt), isTrue);
    expect(mayOpenAt(dated, closesAt.subtract(microsecond)), isTrue);
    expect(mayOpenAt(dated, closesAt), isFalse);

    // With no end, or one before the start, the start is the end.
    for (final endsOn in [null, start.subtract(const Duration(days: 1))]) {
      final open = date(startsAt: start, endsOn: endsOn);
      expect(mayOpenAt(open, start.add(halfDay - microsecond)), isTrue);
      expect(mayOpenAt(open, start.add(halfDay)), isFalse);
    }

    // No start: at any time.
    expect(mayOpenAt(date(), start), isTrue);
    expect(mayOpenAt(date(), DateTime.utc(2040)), isTrue);

    // Only a confirmed date nobody has opened.
    for (final status in OccurrenceStatus.values) {
      expect(
        mayOpenAt(date(startsAt: start, status: status), start),
        status == OccurrenceStatus.confirmed,
        reason: status.name,
      );
    }
    for (final state in OccurrenceLiveState.values) {
      expect(
        mayOpenAt(
          date(startsAt: start, liveState: state, endsAt: end),
          start,
        ),
        state == OccurrenceLiveState.notOpen,
        reason: state.name,
      );
    }
    // A live date past its end has ended, so it is not opened again.
    expect(
      mayOpenAt(
        date(
          startsAt: start,
          liveState: OccurrenceLiveState.live,
          endsAt: start,
        ),
        start,
      ),
      isFalse,
    );
  });
}
