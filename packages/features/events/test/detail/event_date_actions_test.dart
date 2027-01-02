import 'package:events/events.dart';
import 'package:events/src/detail/date_end.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// Which date actions a status offers (#506), on top of the role table.
void main() {
  final now = DateTime.utc(2026, 10, 30);

  const all = {
    EventAction.editDate,
    EventAction.confirmDate,
    EventAction.declineDate,
    EventAction.cancelDate,
    EventAction.removeDate,
  };

  Event eventWith({
    EventStatus status = EventStatus.planning,
    EventSchedulingMode mode = EventSchedulingMode.fixed,
  }) => item('e').event.copyWith(status: status, schedulingMode: mode);

  EventOccurrence date(OccurrenceStatus status, {int sortOrder = 0}) =>
      confirmed(
        'o-$sortOrder',
        DateTime.utc(2026, 11),
        sortOrder: sortOrder,
      ).copyWith(status: status);

  group('dateActionsFor', () {
    final event = eventWith();

    Set<EventAction> forStatus(OccurrenceStatus status) =>
        dateActionsFor(event, date(status), all, now: now);

    test('a proposed date can be edited, confirmed, declined or removed', () {
      expect(forStatus(OccurrenceStatus.proposed), {
        EventAction.editDate,
        EventAction.confirmDate,
        EventAction.declineDate,
        EventAction.removeDate,
      });
    });

    test('a confirmed date can be edited, cancelled or removed', () {
      expect(forStatus(OccurrenceStatus.confirmed), {
        EventAction.editDate,
        EventAction.cancelDate,
        EventAction.removeDate,
      });
    });

    test('a declined date can be edited or removed', () {
      expect(forStatus(OccurrenceStatus.declined), {
        EventAction.editDate,
        EventAction.removeDate,
      });
    });

    test('a cancelled date can be edited or removed', () {
      expect(forStatus(OccurrenceStatus.cancelled), {
        EventAction.editDate,
        EventAction.removeDate,
      });
    });

    group('once a proposed date has passed', () {
      const closed = {EventAction.editDate, EventAction.removeDate};

      EventOccurrence proposed(DateTime? start, {DateTime? end}) =>
          date(OccurrenceStatus.proposed)
              .copyWith(startDate: start, endDate: end);

      Set<EventAction> actions(EventOccurrence date) =>
          dateActionsFor(event, date, all, now: now);

      test('it can no longer be confirmed or declined', () {
        expect(
          actions(proposed(now.subtract(const Duration(days: 1)))),
          closed,
        );
      });

      test('its end decides, not its start', () {
        final yesterday = now.subtract(const Duration(days: 1));

        expect(
          actions(proposed(yesterday, end: now.add(const Duration(hours: 1)))),
          contains(EventAction.confirmDate),
        );
        expect(
          actions(
            proposed(yesterday, end: now.subtract(const Duration(hours: 1))),
          ),
          closed,
        );
      });

      test('a date ending now has passed', () {
        expect(actions(proposed(now)), closed);
        expect(
          actions(
            proposed(now.subtract(const Duration(hours: 1)), end: now),
          ),
          closed,
        );
      });

      test('a date with no start stays open, whatever its end', () {
        expect(actions(proposed(null)), contains(EventAction.confirmDate));
        expect(
          actions(proposed(null, end: now.subtract(const Duration(days: 1)))),
          contains(EventAction.confirmDate),
        );
      });

      test('a past confirmed date keeps its actions', () {
        final past = date(OccurrenceStatus.confirmed)
            .copyWith(startDate: now.subtract(const Duration(days: 1)));

        expect(actions(past), contains(EventAction.cancelDate));
      });
    });

    test('a date of unknown status offers nothing', () {
      expect(forStatus(OccurrenceStatus.unknown), isEmpty);
    });

    for (final status in [
      EventStatus.cancelled,
      EventStatus.archived,
      EventStatus.unknown,
    ]) {
      test('a ${status.name} event offers no date write', () {
        for (final s in OccurrenceStatus.values) {
          expect(
            dateActionsFor(eventWith(status: status), date(s), all, now: now),
            isEmpty,
          );
        }
      });
    }

    test('never exceeds what the role allows', () {
      expect(
        dateActionsFor(event, date(OccurrenceStatus.confirmed), {
          EventAction.editDate,
          EventAction.cancelDate,
        }, now: now),
        {EventAction.editDate, EventAction.cancelDate},
      );
    });

    test('ignores allowed actions that are not date actions', () {
      expect(
        dateActionsFor(event, date(OccurrenceStatus.proposed), {
          EventAction.edit,
          EventAction.addDate,
        }, now: now),
        isEmpty,
      );
    });

    test('answers a set nothing can change', () {
      final actions = forStatus(OccurrenceStatus.proposed);

      expect(actions.clear, throwsUnsupportedError);
    });
  });

  group('the live actions (#1302)', () {
    const live = {
      EventAction.openDate,
      EventAction.endLiveDate,
      EventAction.reopenDate,
    };
    final event = eventWith(status: EventStatus.scheduled);

    /// A Confirmed date, not open yet, starting [fromNow], an hour long.
    EventOccurrence starting(Duration fromNow) =>
        date(OccurrenceStatus.confirmed).copyWith(
          liveState: OccurrenceLiveState.notOpen,
          startDate: now.add(fromNow),
          endDate: now.add(fromNow + const Duration(hours: 1)),
        );

    Set<EventAction> actions(EventOccurrence date, {Event? on}) =>
        dateActionsFor(on ?? event, date, live, now: now);

    test('a date offers Open inside its window, End while live, Reopen once '
        'ended, and one of them at most', () {
      const open = {EventAction.openDate};
      const end = {EventAction.endLiveDate};
      const reopen = {EventAction.reopenDate};
      final tonight = starting(const Duration(hours: 1));

      expect(actions(tonight), open);
      expect(actions(starting(const Duration(hours: 11))), open);
      // Outside the window on either side.
      expect(actions(starting(const Duration(hours: 13))), isEmpty);
      expect(actions(starting(const Duration(hours: -14))), isEmpty);
      expect(
        actions(liveUntil(tonight, now.add(const Duration(hours: 1)))),
        end,
      );
      // Its end passed, so it reads as ended.
      expect(actions(liveUntil(tonight, now)), reopen);
      expect(actions(endedAt(tonight, now)), reopen);
      // A state this client can't read offers none of them.
      expect(
        actions(tonight.copyWith(liveState: OccurrenceLiveState.unknown)),
        isEmpty,
      );
    });

    test('none on a date that isn\u{2019}t confirmed, or on a cancelled '
        'event', () {
      final tonight = starting(const Duration(hours: 1));
      final dates = [
        tonight,
        liveUntil(tonight, now.add(const Duration(hours: 1))),
        endedAt(tonight, now),
      ];
      for (final date in dates) {
        for (final status in OccurrenceStatus.values) {
          if (status == OccurrenceStatus.confirmed) continue;
          expect(
            actions(date.copyWith(status: status)),
            isEmpty,
            reason: '$status ${date.liveState}',
          );
        }
        expect(
          actions(date, on: eventWith(status: EventStatus.cancelled)),
          isEmpty,
          reason: '${date.liveState}',
        );
      }
    });

    test('never exceeds what the role allows', () {
      expect(
        dateActionsFor(event, starting(Duration.zero), {
          EventAction.editDate,
        }, now: now),
        {EventAction.editDate},
      );
    });
  });

  group('a date\u{2019}s own rules (#1010)', () {
    final event = eventWith();
    const holder = {EventAction.editRules};
    const organizer = {EventAction.editDate, EventAction.addDate};

    Set<EventAction> actions(
      EventOccurrence occurrence, {
      Set<EventAction> allowed = holder,
      Event? on,
    }) => dateActionsFor(on ?? event, occurrence, allowed, now: now);

    EventOccurrence at(
      OccurrenceStatus status,
      DateTime? start, {
      DateTime? end,
    }) => date(status).copyWith(startDate: start, endDate: end);

    final tomorrow = now.add(const Duration(days: 1));
    final yesterday = now.subtract(const Duration(days: 1));

    test('offers editDateRules on a live proposed or confirmed date to an '
        'editRules holder', () {
      expect(
        actions(at(OccurrenceStatus.proposed, tomorrow)),
        {EventAction.editDateRules},
      );
      expect(
        actions(at(OccurrenceStatus.confirmed, tomorrow)),
        {EventAction.editDateRules},
      );
      expect(
        actions(
          at(OccurrenceStatus.confirmed, tomorrow),
          allowed: all.union(holder),
        ),
        contains(EventAction.editDateRules),
      );
    });

    test('a date with no start has no time to pass', () {
      expect(
        actions(at(OccurrenceStatus.proposed, null)),
        contains(EventAction.editDateRules),
      );
    });

    test('a date ending now has passed', () {
      expect(
        actions(at(OccurrenceStatus.confirmed, yesterday, end: now)),
        isEmpty,
      );
    });

    test('not on a date that has passed, of either status', () {
      for (final status in [
        OccurrenceStatus.proposed,
        OccurrenceStatus.confirmed,
      ]) {
        expect(actions(at(status, yesterday)), isEmpty);
        expect(
          actions(at(status, yesterday, end: tomorrow)),
          contains(EventAction.editDateRules),
        );
      }
    });

    test('not on a declined, cancelled or unknown date', () {
      for (final status in [
        OccurrenceStatus.declined,
        OccurrenceStatus.cancelled,
        OccurrenceStatus.unknown,
      ]) {
        expect(
          actions(at(status, tomorrow), allowed: all.union(holder)),
          isNot(contains(EventAction.editDateRules)),
        );
      }
    });

    test('not without editRules, which an organizer lacks', () {
      expect(
        actions(at(OccurrenceStatus.confirmed, tomorrow), allowed: organizer),
        {EventAction.editDate},
      );
      expect(
        actions(at(OccurrenceStatus.confirmed, tomorrow), allowed: all),
        isNot(contains(EventAction.editDateRules)),
      );
    });

    test('not on an event that takes no date write', () {
      expect(
        actions(
          at(OccurrenceStatus.confirmed, tomorrow),
          on: eventWith(status: EventStatus.cancelled),
        ),
        isEmpty,
      );
    });

    test(
      'dateHasPassed judges any status by the date\u{2019}s end or start',
      () {
        for (final status in OccurrenceStatus.values) {
          expect(dateHasPassed(at(status, yesterday), now), isTrue);
          expect(dateHasPassed(at(status, tomorrow), now), isFalse);
          expect(dateHasPassed(at(status, now), now), isTrue);
          expect(dateHasPassed(at(status, null), now), isFalse);
          expect(
            dateHasPassed(at(status, yesterday, end: tomorrow), now),
            isFalse,
          );
        }
      },
    );
  });

  group('canAddDate', () {
    const allowed = {EventAction.addDate};

    test('is false without the addDate action', () {
      expect(canAddDate(eventWith(), const [], {EventAction.editDate}), false);
    });

    for (final status in [
      EventStatus.cancelled,
      EventStatus.archived,
      EventStatus.unknown,
    ]) {
      test('is false on a ${status.name} event', () {
        expect(canAddDate(eventWith(status: status), const [], allowed), false);
      });
    }

    test('is false on an unknown scheduling mode', () {
      final event = eventWith(mode: EventSchedulingMode.unknown);

      expect(canAddDate(event, const [], allowed), false);
    });

    test('is true on a fixed event with no date', () {
      expect(canAddDate(eventWith(), const [], allowed), true);
    });

    test('is false on a fixed event with a date', () {
      expect(
        canAddDate(eventWith(), [date(OccurrenceStatus.confirmed)], allowed),
        false,
      );
    });

    test('is false on a fixed event whose one date is cancelled', () {
      // The server counts a cancelled date too (backend#966).
      expect(
        canAddDate(eventWith(), [date(OccurrenceStatus.cancelled)], allowed),
        false,
      );
    });

    test('is true on a poll and a multi-day event that hold dates', () {
      for (final mode in [
        EventSchedulingMode.poll,
        EventSchedulingMode.multiDay,
      ]) {
        expect(
          canAddDate(eventWith(mode: mode), [
            date(OccurrenceStatus.proposed),
          ], allowed),
          true,
        );
      }
    });
  });

  group('nextSortOrder', () {
    test('is 0 with no dates', () {
      expect(nextSortOrder(const []), 0);
    });

    test('is one past the highest', () {
      expect(
        nextSortOrder([
          date(OccurrenceStatus.proposed),
          date(OccurrenceStatus.proposed, sortOrder: 5),
          date(OccurrenceStatus.proposed, sortOrder: 2),
        ]),
        6,
      );
    });
  });
}
