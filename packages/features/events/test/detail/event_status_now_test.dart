import 'package:events/src/detail/event_status_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// An event's status as of an instant, and when it next changes (#502, #655).
void main() {
  final start = DateTime.utc(2026, 11, 10, 18);
  final end = DateTime.utc(2026, 11, 10, 22);

  Event eventWith([EventStatus status = EventStatus.planning]) =>
      item('e').event.copyWith(status: status);

  EventOccurrence date(
    DateTime start, {
    DateTime? end,
    OccurrenceStatus status = OccurrenceStatus.confirmed,
    int sortOrder = 0,
  }) => confirmed(
    'o-$sortOrder',
    start,
    end: end,
    sortOrder: sortOrder,
  ).copyWith(status: status);

  group('eventStatusAt', () {
    EventStatus at(
      List<EventOccurrence> dates,
      DateTime now, [
      EventStatus cached = EventStatus.planning,
    ]) => eventStatusAt(eventWith(cached), dates, now: now);

    test('planning with no confirmed date', () {
      expect(at(const [], start), EventStatus.planning);
      expect(
        at([
          date(start, end: end, status: OccurrenceStatus.proposed),
          date(
            start,
            end: end,
            status: OccurrenceStatus.cancelled,
            sortOrder: 1,
          ),
        ], start),
        EventStatus.planning,
      );
    });

    test('scheduled before the first start', () {
      final dates = [date(start, end: end)];
      expect(
        at(dates, start.subtract(const Duration(microseconds: 1))),
        EventStatus.scheduled,
      );
    });

    test('ongoing at the first start', () {
      expect(at([date(start, end: end)], start), EventStatus.ongoing);
    });

    test('ongoing between the days of a multi-day event', () {
      final dates = [
        date(start, end: end),
        date(
          start.add(const Duration(days: 2)),
          end: end.add(const Duration(days: 2)),
          sortOrder: 1,
        ),
      ];
      expect(
        at(dates, start.add(const Duration(days: 1))),
        EventStatus.ongoing,
      );
    });

    test('completed at the last end', () {
      expect(at([date(start, end: end)], end), EventStatus.completed);
    });

    test('a date with no end is completed the moment it starts', () {
      expect(at([date(start)], start), EventStatus.completed);
    });

    test('an end before its start is clamped to the start', () {
      final dates = [
        date(start, end: start.subtract(const Duration(hours: 1))),
      ];
      expect(at(dates, start), EventStatus.completed);
    });

    test('instants compare as instants, whatever their zone', () {
      final local = start.toLocal();
      expect(at([date(local, end: end)], start), EventStatus.ongoing);
    });

    test('cancelled, archived and unknown come from the cached status', () {
      final dates = [date(start, end: end)];
      for (final cached in [
        EventStatus.cancelled,
        EventStatus.archived,
        EventStatus.unknown,
      ]) {
        expect(at(dates, start, cached), cached);
        expect(at(const [], start, cached), cached);
      }
    });
  });

  group('with live dates (#1302)', () {
    const microsecond = Duration(microseconds: 1);
    final muchLater = end.add(const Duration(days: 3));

    EventStatus at(
      List<EventOccurrence> dates,
      DateTime now, [
      EventStatus cached = EventStatus.planning,
    ]) => eventStatusAt(eventWith(cached), dates, now: now);

    test('an event with a live date is ongoing, before its start and past '
        'its end', () {
      final early = [liveUntil(date(start, end: end), end)];
      expect(
        at(early, start.subtract(const Duration(hours: 6))),
        EventStatus.ongoing,
      );
      final late = [liveUntil(date(start, end: end), muchLater)];
      expect(
        at(late, end.add(const Duration(days: 1))),
        EventStatus.ongoing,
      );
      expect(at(late, muchLater), EventStatus.completed);

      // A live date with no start is all an event needs.
      final undated = [
        liveUntil(date(start).copyWith(startDate: null), end),
      ];
      expect(at(undated, start), EventStatus.ongoing);
      expect(at(undated, end), EventStatus.planning);

      // Cancelled, archived and unknown still come from the cached status.
      for (final cached in [
        EventStatus.cancelled,
        EventStatus.archived,
        EventStatus.unknown,
      ]) {
        expect(at(late, end, cached), cached);
      }
    });

    test("a date a host ended early leaves the event's status to its "
        'times', () {
      final closed = [
        endedAt(date(start, end: end), start.add(const Duration(hours: 1))),
      ];

      expect(
        at(closed, end.subtract(microsecond)),
        EventStatus.ongoing,
      );
      expect(at(closed, end), EventStatus.completed);
    });

    test("the page wakes at a live date's end", () {
      final live = [liveUntil(date(start, end: end), muchLater)];

      expect(
        nextDetailBoundary(eventWith(), live, now: end),
        muchLater,
      );
      expect(
        nextDetailBoundary(eventWith(), live, now: muchLater),
        isNull,
      );
      // The end comes first where a host's open set it before the end.
      final short = [liveUntil(date(start, end: end), start)];
      expect(
        nextDetailBoundary(
          eventWith(),
          short,
          now: start.subtract(microsecond),
        ),
        start,
      );
    });

    test('the page wakes at both edges of the window a date opens in', () {
      const halfDay = Duration(hours: 12);
      final waiting = [
        date(start, end: end).copyWith(liveState: OccurrenceLiveState.notOpen),
      ];
      DateTime? next(
        DateTime now, [
        EventStatus cached = EventStatus.planning,
      ]) => nextDetailBoundary(eventWith(cached), waiting, now: now);

      final opensAt = start.subtract(halfDay);
      final closesAt = end.add(halfDay);
      expect(next(opensAt.subtract(const Duration(days: 1))), opensAt);
      expect(next(opensAt), start);
      expect(next(start), end);
      expect(next(end), closesAt);
      expect(next(closesAt), isNull);
      // A cancelled event offers no Open, so it waits for neither edge.
      expect(next(opensAt, EventStatus.cancelled), isNull);
    });
  });

  group('wasCancelled', () {
    final at = DateTime.utc(2026, 11);

    test('a cancelled event was', () {
      expect(wasCancelled(eventWith(EventStatus.cancelled)), isTrue);
    });

    test('an archived event was when the archive kept a cancel', () {
      final archived = eventWith(EventStatus.archived);
      expect(wasCancelled(archived.copyWith(cancelledAt: at)), isTrue);
      expect(wasCancelled(archived), isFalse);
    });

    test('no other status was, whatever the event carries', () {
      for (final status in EventStatus.values) {
        if (status == EventStatus.cancelled || status == EventStatus.archived) {
          continue;
        }
        expect(
          wasCancelled(eventWith(status).copyWith(cancelledAt: at)),
          isFalse,
          reason: status.name,
        );
      }
    });
  });

  group('nextDetailBoundary', () {
    DateTime? next(
      List<EventOccurrence> dates,
      DateTime now, [
      EventStatus cached = EventStatus.planning,
    ]) => nextDetailBoundary(eventWith(cached), dates, now: now);

    final before = start.subtract(const Duration(hours: 1));

    test('scheduled: the earliest start', () {
      expect(next([date(start, end: end)], before), start);
    });

    test('ongoing: the latest end', () {
      expect(next([date(start, end: end)], start), end);
    });

    test('completed: none', () {
      expect(next([date(start, end: end)], end), isNull);
    });

    test('planning with nothing to wait for: none', () {
      expect(next(const [], start), isNull);
    });

    test('a proposed date: its start, then its end', () {
      final dates = [date(start, end: end, status: OccurrenceStatus.proposed)];
      expect(next(dates, before), start);
      expect(next(dates, start), end);
    });

    test('a second confirmed date: its start, then its end, within the '
        "event's own (#1069)", () {
      const day = Duration(days: 1);
      final dates = [
        date(start, end: end),
        date(start.add(day), end: end.add(day), sortOrder: 1),
        date(start.add(day * 2), end: end.add(day * 2), sortOrder: 2),
      ];
      expect(next(dates, start), end);
      expect(next(dates, end), start.add(day));
      expect(next(dates, start.add(day)), end.add(day));
      expect(next(dates, end.add(day)), start.add(day * 2));
    });

    test('a declined or cancelled date: none', () {
      for (final status in [
        OccurrenceStatus.declined,
        OccurrenceStatus.cancelled,
      ]) {
        expect(
          next([date(start, end: end, status: status)], before),
          isNull,
          reason: status.name,
        );
      }
    });

    test('a proposed date ending now has passed, and is no boundary', () {
      final dates = [date(start, end: end, status: OccurrenceStatus.proposed)];
      expect(next(dates, end), isNull);
    });

    test('the earliest of the confirmed and proposed boundaries', () {
      final dates = [
        date(start, end: end),
        date(
          start.subtract(const Duration(days: 1)),
          end: start.subtract(const Duration(hours: 20)),
          status: OccurrenceStatus.proposed,
          sortOrder: 1,
        ),
      ];
      final first = start.subtract(const Duration(days: 1));
      final passes = start.subtract(const Duration(hours: 20));
      expect(next(dates, start.subtract(const Duration(days: 2))), first);
      expect(next(dates, first), passes);
      expect(next(dates, passes), start);
    });

    test('a cancelled or archived event with a pending proposed date: only '
        "that date's end", () {
      final dates = [
        date(start, end: end),
        date(start, end: end, status: OccurrenceStatus.proposed, sortOrder: 1),
      ];
      for (final cached in [EventStatus.cancelled, EventStatus.archived]) {
        expect(next(dates, before, cached), end, reason: cached.name);
      }
    });
  });

  group('anyDateNoLongerAhead (#1069)', () {
    const microsecond = Duration(microseconds: 1);
    final before = start.subtract(const Duration(hours: 1));

    /// Whether one of [dates] stopped being ahead from [since] to [now],
    /// [was] being the dates as last looked at where they have changed.
    bool passed(
      List<EventOccurrence> dates, {
      required DateTime since,
      required DateTime now,
      List<EventOccurrence>? was,
      EventStatus cached = EventStatus.planning,
    }) => anyDateNoLongerAhead(
      eventWith(cached),
      before: was ?? dates,
      since: since,
      after: dates,
      now: now,
    );

    test('a start after the last look, up to and at this one', () {
      for (final status in [
        OccurrenceStatus.proposed,
        OccurrenceStatus.confirmed,
      ]) {
        final dates = [date(start, end: end, status: status)];

        expect(passed(dates, since: before, now: start), isTrue);
        expect(passed(dates, since: before, now: end), isTrue);
        expect(
          passed(dates, since: start.subtract(microsecond), now: start),
          isTrue,
        );
        // Ahead still, or already seen to.
        expect(
          passed(dates, since: before, now: start.subtract(microsecond)),
          isFalse,
        );
        expect(passed(dates, since: start, now: end), isFalse);
      }
    });

    test('any one of the dates, and not one with no start', () {
      final undated = date(
        start,
        sortOrder: 1,
      ).copyWith(id: 'undated', startDate: null);

      expect(passed([undated], since: before, now: end), isFalse);
      expect(
        passed([undated, date(start)], since: before, now: end),
        isTrue,
      );
    });

    test('a change that ends its time ahead, before its start', () {
      final was = date(start, end: end);
      for (final (reason, after) in [
        ('opened', was.copyWith(liveState: OccurrenceLiveState.live)),
        ('ended', was.copyWith(liveState: OccurrenceLiveState.ended)),
        ('declined', was.copyWith(status: OccurrenceStatus.declined)),
        ('cancelled', was.copyWith(status: OccurrenceStatus.cancelled)),
        ('moved back', was.copyWith(startDate: before)),
      ]) {
        expect(
          passed([after], was: [was], since: before, now: before),
          isTrue,
          reason: reason,
        );
        // Seen to, its start passing says nothing new.
        expect(
          passed([after], since: before, now: end),
          isFalse,
          reason: reason,
        );
      }
      expect(passed([], was: [was], since: before, now: before), isTrue);
    });

    test('not a change that leaves it ahead, or puts it ahead again', () {
      final was = date(start, end: end);

      expect(
        passed(
          [was.copyWith(startDate: end)],
          was: [was],
          since: before,
          now: start,
        ),
        isFalse,
      );
      expect(
        passed([was], was: [date(before)], since: before, now: before),
        isFalse,
      );
    });

    test('a date the last look did not have, by its own start', () {
      expect(
        passed([date(start)], was: [], since: before, now: start),
        isTrue,
      );
      expect(
        passed([date(before)], was: [], since: before, now: start),
        isFalse,
      );
    });

    test('not one declined, cancelled or of unknown status', () {
      for (final status in [
        OccurrenceStatus.declined,
        OccurrenceStatus.cancelled,
        OccurrenceStatus.unknown,
      ]) {
        expect(
          passed(
            [date(start, status: status)],
            since: before,
            now: end,
          ),
          isFalse,
          reason: status.name,
        );
      }
    });

    test('none on an event that takes no writes', () {
      for (final cached in [
        EventStatus.cancelled,
        EventStatus.archived,
        EventStatus.unknown,
      ]) {
        expect(
          passed([date(start)], since: before, now: end, cached: cached),
          isFalse,
          reason: cached.name,
        );
      }
    });
  });
}
