import 'package:events/events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// The overview's date rules (#497), against a fixed clock: which group each
/// event lands in, which of its dates it shows, and the row's other parts.
void main() {
  final now = DateTime.utc(2026, 10, 23, 18);

  DateTime at(int day, [int hour = 0, int minute = 0]) =>
      DateTime.utc(2026, 10, day, hour, minute);

  EventRow only(List<EventListItem> items) {
    final groups = groupEvents(items, now: now);
    return [...groups.upcoming, ...groups.planning, ...groups.past].single;
  }

  test("a row carries its chat's unread count, none without a standing "
      '(#1439)', () {
    final groups = groupEvents([
      item('e-1', attendance: unreadAttendance(3)),
      item('e-2'),
      item(
        'e-3',
        attendance: listAttendance(EventParticipationStatus.attending),
      ),
    ], now: now);

    expect(groups.planning.map((row) => row.unread), [3, 0, 0]);
  });

  group('a confirmed date', () {
    test('not yet ended is upcoming, showing the soonest', () {
      final row = only([
        item(
          'e-1',
          occurrences: [
            confirmed('o-30', at(30, 19)),
            confirmed('o-25', at(25, 19)),
          ],
        ),
      ]);

      expect(row.group, EventGroup.upcoming);
      expect(row.date?.id, 'o-25');
    });

    test('that started but has not ended is still upcoming', () {
      final row = only([
        item(
          'e-1',
          occurrences: [confirmed('o-1', at(23, 17), end: at(23, 21))],
        ),
      ]);

      expect(row.group, EventGroup.upcoming);
      expect(row.date?.id, 'o-1');
    });

    test('with no end is past once it starts', () {
      final row = only([
        item('e-1', occurrences: [confirmed('o-1', at(23, 17, 59))]),
      ]);

      expect(row.group, EventGroup.past);
    });

    test('ending exactly now is past', () {
      // At or before now has ended, as the server has it (#654).
      final row = only([
        item('e-1', occurrences: [confirmed('o-1', at(23, 15), end: now)]),
      ]);

      expect(row.group, EventGroup.past);
    });

    test('whose end is before its start is upcoming until it starts', () {
      final items = [
        item(
          'e-1',
          occurrences: [confirmed('o-1', at(23, 19), end: at(23, 17))],
        ),
      ];

      expect(only(items).group, EventGroup.upcoming);
      expect(nextRegroupAt(items, now: now), at(23, 19));
      expect(groupEvents(items, now: at(23, 19)).past, hasLength(1));
    });

    test('with no start date does not count', () {
      // Confirmed but not yet set: nothing to place the event by.
      final row = only([
        item(
          'e-1',
          occurrences: [
            confirmed('o-1', at(25)).copyWith(startDate: null, endDate: null),
          ],
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
    });
  });

  test('every date ended is past, showing the latest', () {
    // A multi-day event whose days are all behind it.
    final row = only([
      item(
        'e-1',
        schedulingMode: EventSchedulingMode.multiDay,
        occurrences: [
          confirmed('o-day1', at(10, 9), end: at(10, 17)),
          confirmed('o-day3', at(12, 9), end: at(12, 17), sortOrder: 2),
          confirmed('o-day2', at(11, 9), end: at(11, 17), sortOrder: 1),
        ],
      ),
    ]);

    expect(row.group, EventGroup.past);
    expect(row.date?.id, 'o-day3');
  });

  test('a multi-day event part way through shows its next day', () {
    final row = only([
      item(
        'e-1',
        schedulingMode: EventSchedulingMode.multiDay,
        occurrences: [
          confirmed('o-day1', at(22, 9), end: at(22, 17)),
          confirmed('o-day2', at(24, 9), end: at(24, 17), sortOrder: 1),
        ],
      ),
    ]);

    expect(row.group, EventGroup.upcoming);
    expect(row.date?.id, 'o-day2');
  });

  test('dates on the same instant are told apart by sortOrder, then id', () {
    List<EventOccurrence> sameInstant(DateTime start) => [
      confirmed('o-b', start, sortOrder: 1),
      confirmed('o-c', start, sortOrder: 2),
      confirmed('o-a', start, sortOrder: 1),
    ];

    final groups = groupEvents([
      item('e-up', occurrences: sameInstant(at(25, 19))),
      item('e-past', occurrences: sameInstant(at(20, 19))),
    ], now: now);

    expect(groups.upcoming.single.date?.id, 'o-a');
    expect(groups.past.single.date?.id, 'o-a');
  });

  test('upcoming sorts soonest first, past most recent first, planning keeps '
      'the input order', () {
    // The input is the list's order, newest created first.
    final groups = groupEvents([
      item('e-plan-new', schedulingMode: EventSchedulingMode.poll),
      item('e-up-late', occurrences: [confirmed('o', at(30))]),
      item('e-past-old', occurrences: [confirmed('o', at(1))]),
      item('e-plan-old'),
      item('e-up-soon', occurrences: [confirmed('o', at(24))]),
      item('e-past-recent', occurrences: [confirmed('o', at(20))]),
      item('e-up-tie-b', occurrences: [confirmed('o', at(27))]),
      item('e-up-tie-a', occurrences: [confirmed('o', at(27))]),
    ], now: now);

    expect(groups.upcoming.map((r) => r.event.id), [
      'e-up-soon',
      'e-up-tie-a',
      'e-up-tie-b',
      'e-up-late',
    ]);
    expect(groups.past.map((r) => r.event.id), ['e-past-recent', 'e-past-old']);
    expect(groups.planning.map((r) => r.event.id), [
      'e-plan-new',
      'e-plan-old',
    ]);
  });

  group('planning', () {
    test('a poll with no confirmed date is planning, date being chosen', () {
      final row = only([
        item(
          'e-1',
          schedulingMode: EventSchedulingMode.poll,
          occurrences: [
            confirmed(
              'o-1',
              at(25),
            ).copyWith(status: OccurrenceStatus.proposed),
          ],
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
      expect(row.dateBeingChosen, isTrue);
    });

    test('a poll with a confirmed date is upcoming', () {
      // Event.status stays planning: nothing on the server changes it once
      // a date is confirmed (backend#795), so the dates decide.
      final poll = item(
        'e-1',
        schedulingMode: EventSchedulingMode.poll,
        occurrences: [confirmed('o-1', at(25))],
      );
      expect(poll.event.status, EventStatus.planning);

      final row = only([poll]);

      expect(row.group, EventGroup.upcoming);
      expect(row.dateBeingChosen, isFalse);
    });

    test('a fixed event with no dates is planning, no date yet', () {
      // Nobody is choosing a date, so "being chosen" would be untrue.
      final row = only([item('e-1')]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
      expect(row.dateBeingChosen, isFalse);
    });

    test('cancelled and declined dates do not count', () {
      final row = only([
        item(
          'e-1',
          schedulingMode: EventSchedulingMode.poll,
          occurrences: [
            confirmed(
              'o-1',
              at(25),
            ).copyWith(status: OccurrenceStatus.cancelled),
            confirmed(
              'o-2',
              at(26),
            ).copyWith(status: OccurrenceStatus.declined),
          ],
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
    });

    test('an unknown scheduling mode reads no date yet', () {
      // A mode a newer server adds: not known to be a poll.
      final row = only([
        item('e-1', schedulingMode: EventSchedulingMode.unknown),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.dateBeingChosen, isFalse);
    });

    test('an unknown occurrence status is not a confirmed date', () {
      final row = only([
        item(
          'e-1',
          occurrences: [
            confirmed('o-1', at(25)).copyWith(status: OccurrenceStatus.unknown),
          ],
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
    });
  });

  group('a poll with no date left to choose (#656)', () {
    const microsecond = Duration(microseconds: 1);
    final gone = at(22, 19);
    final ahead = at(25, 19);

    EventOccurrence on(
      String id,
      OccurrenceStatus status,
      DateTime? start, {
      DateTime? end,
    }) => confirmed(id, at(1)).copyWith(
      startDate: start,
      endDate: end,
      status: status,
    );

    EventOccurrence proposed(String id, DateTime? start, {DateTime? end}) =>
        on(id, OccurrenceStatus.proposed, start, end: end);

    EventListItem poll(
      List<EventOccurrence> dates, {
      EventStatus status = EventStatus.planning,
      EventSchedulingMode mode = EventSchedulingMode.poll,
      String id = 'e-1',
    }) {
      final listed = item(id, schedulingMode: mode, occurrences: dates);
      return listed.copyWith(event: listed.event.copyWith(status: status));
    }

    final declined = on('o-d', OccurrenceStatus.declined, ahead);
    final cancelled = on('o-c', OccurrenceStatus.cancelled, ahead);

    for (final (what, dates) in <(String, List<EventOccurrence>)>[
      ('no dates', const []),
      (
        'one date passed and one ahead',
        [proposed('o-1', gone), proposed('o-2', ahead)],
      ),
      (
        'one date passed and one with no start',
        [proposed('o-1', gone), proposed('o-2', null)],
      ),
      (
        'one date passed and one of unknown status',
        [proposed('o-1', gone), on('o-2', OccurrenceStatus.unknown, gone)],
      ),
      (
        'a Confirmed date with no start',
        [on('o-1', OccurrenceStatus.confirmed, null)],
      ),
    ]) {
      test('with $what has its date being chosen', () {
        final row = only([poll(dates)]);

        expect(row.group, EventGroup.planning);
        expect(row.dateBeingChosen, isTrue);
        expect(row.needsNewDate, isFalse);
      });
    }

    for (final (what, dates) in <(String, List<EventOccurrence>)>[
      (
        'every date passed',
        [proposed('o-1', gone), proposed('o-2', at(23, 15), end: now)],
      ),
      (
        'every date declined',
        [declined, on('o-2', OccurrenceStatus.declined, null)],
      ),
      (
        'one date declined, one cancelled and one passed',
        [declined, cancelled, proposed('o-1', gone)],
      ),
    ]) {
      test('with $what needs a new date', () {
        final row = only([poll(dates)]);

        expect(row.group, EventGroup.planning);
        expect(row.needsNewDate, isTrue);
        expect(row.dateBeingChosen, isFalse);
      });
    }

    test('says neither of a cancelled poll, or of an event that is no '
        'poll', () {
      final dates = [proposed('o-1', gone)];
      for (final each in [
        poll(dates, status: EventStatus.cancelled),
        poll(dates, mode: EventSchedulingMode.fixed),
      ]) {
        final row = only([each]);

        expect(row.group, EventGroup.planning);
        expect(row.needsNewDate, isFalse);
        expect(row.dateBeingChosen, isFalse);
      }
    });

    test('regroups as the last open date passes', () {
      final items = [
        poll([
          proposed('o-1', at(24, 19), end: at(24, 22)),
          proposed('o-2', ahead, end: at(25, 23)),
          proposed('o-3', gone),
          declined,
        ]),
      ];

      final next = nextRegroupAt(items, now: now)!;

      expect(next, at(25, 23));
      final before = groupEvents(items, now: next.subtract(microsecond));
      expect(before.planning.single.dateBeingChosen, isTrue);
      final after = groupEvents(items, now: next);
      expect(after.planning.single.needsNewDate, isTrue);
      expect(nextRegroupAt(items, now: next), isNull);
    });

    for (final (what, event) in <(String, EventListItem)>[
      (
        'an open date has no start',
        poll([proposed('o-1', ahead), proposed('o-2', null)]),
      ),
      (
        "a date's status is unknown",
        poll([
          proposed('o-1', ahead),
          on('o-2', OccurrenceStatus.unknown, gone),
        ]),
      ),
      (
        'a Confirmed date has no start',
        poll([
          proposed('o-1', ahead),
          on('o-2', OccurrenceStatus.confirmed, null),
        ]),
      ),
      (
        'the event is cancelled',
        poll([proposed('o-1', ahead)], status: EventStatus.cancelled),
      ),
      (
        'the event is archived',
        poll([proposed('o-1', ahead)], status: EventStatus.archived),
      ),
      (
        'the event is no poll',
        poll([proposed('o-1', ahead)], mode: EventSchedulingMode.fixed),
      ),
    ]) {
      test('has nothing to regroup for where $what', () {
        expect(nextRegroupAt([event], now: now), isNull);
      });
    }

    test("the earliest of it and another event's end wins", () {
      final stalls = poll([proposed('o-1', ahead)]);
      EventListItem ends(DateTime at) =>
          item('e-2', occurrences: [confirmed('o-2', at)]);

      expect(
        nextRegroupAt([stalls, ends(at(24, 19))], now: now),
        at(24, 19),
      );
      expect(nextRegroupAt([stalls, ends(at(30, 19))], now: now), ahead);
    });
  });

  group('the venue', () {
    test("is the shown date's location", () {
      final row = only([
        item(
          'e-1',
          location: 'Kitchen table',
          occurrences: [confirmed('o-1', at(25), location: 'Back room')],
        ),
      ]);

      expect(row.venue, 'Back room');
    });

    test("falls back to the event's location, and a blank one is none", () {
      final groups = groupEvents([
        item(
          'e-fallback',
          location: 'Kitchen table',
          occurrences: [confirmed('o-1', at(25))],
        ),
        item(
          'e-blank-date',
          location: 'Kitchen table',
          occurrences: [confirmed('o-1', at(26), location: '  ')],
        ),
        item('e-planning', location: 'Kitchen table'),
        item('e-blank', location: ' '),
        item('e-none'),
      ], now: now);

      String? venueOf(String id) => [
        ...groups.upcoming,
        ...groups.planning,
      ].singleWhere((r) => r.event.id == id).venue;

      expect(venueOf('e-fallback'), 'Kitchen table');
      expect(venueOf('e-blank-date'), 'Kitchen table');
      expect(venueOf('e-planning'), 'Kitchen table');
      expect(venueOf('e-blank'), isNull);
      expect(venueOf('e-none'), isNull);
    });
  });

  test('the household name comes from the map, and is null when absent', () {
    final groups = groupEvents(
      [
        item('e-mine', householdId: 'h-1'),
        item('e-elsewhere', householdId: 'h-other'),
        item('e-none'),
      ],
      now: now,
      householdNames: const {'h-1': 'The Smiths'},
    );

    expect(groups.planning.map((r) => r.householdName), [
      'The Smiths',
      null,
      null,
    ]);
  });

  test('rsvp is the attendance status, and null when unknown or absent', () {
    final groups = groupEvents([
      for (final status in EventParticipationStatus.values)
        item('e-${status.name}', attendance: listAttendance(status)),
      item('e-not-known'),
    ], now: now);

    expect(groups.planning.map((r) => r.rsvp), [
      EventParticipationStatus.attending,
      EventParticipationStatus.invited,
      EventParticipationStatus.maybe,
      EventParticipationStatus.notAttending,
      null,
      null,
    ]);
  });

  test('a declined event stays in its group with Not going', () {
    final row = only([
      item(
        'e-1',
        occurrences: [confirmed('o-1', at(30, 19))],
        attendance: listAttendance(EventParticipationStatus.notAttending),
      ),
    ]);

    expect(row.group, EventGroup.upcoming);
    expect(row.rsvp, EventParticipationStatus.notAttending);
  });

  group('the groups', () {
    test('are empty for no events', () {
      final groups = groupEvents(const [], now: now);

      expect(groups.isEmpty, isTrue);
      expect(groups, const EventGroups());
    });

    test('are not empty while any group holds a row', () {
      expect(groupEvents([item('e-1')], now: now).isEmpty, isFalse);
    });

    test('of names each group', () {
      final groups = groupEvents([
        item('e-up', occurrences: [confirmed('o', at(25))]),
        item('e-plan'),
        item('e-past', occurrences: [confirmed('o', at(20))]),
      ], now: now);

      expect(groups.of(EventGroup.upcoming), groups.upcoming);
      expect(groups.of(EventGroup.planning), groups.planning);
      expect(groups.of(EventGroup.past), groups.past);
    });

    test('compare by value', () {
      // A bloc drops an emit equal to its current state, so regrouping the
      // same cache against a clock that moved nothing rebuilds nothing.
      final items = [
        item('e-1', occurrences: [confirmed('o', at(25))]),
      ];

      expect(groupEvents(items, now: now), groupEvents(items, now: now));
    });
  });

  group('a cancelled or archived event (#502)', () {
    final cancelledAt = DateTime.utc(2026, 10, 20, 9);

    EventListItem withStatus(
      EventListItem base,
      EventStatus status, {
      DateTime? cancelledAt,
    }) => base.copyWith(
      event: base.event.copyWith(status: status, cancelledAt: cancelledAt),
    );

    EventOccurrence lost(String id, DateTime start, {DateTime? when}) =>
        confirmed(id, start).copyWith(
          status: OccurrenceStatus.cancelled,
          cancelledAt: when ?? cancelledAt,
        );

    test('a cancelled event with lost dates ahead is upcoming, marked '
        'cancelled', () {
      final row = only([
        withStatus(
          item('e-1', occurrences: [lost('o-1', at(30, 19))]),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ]);

      expect(row.group, EventGroup.upcoming);
      expect(row.date?.id, 'o-1');
      expect(row.cancelled, isTrue);
    });

    test('a cancelled event whose lost dates have ended is past', () {
      final row = only([
        withStatus(
          item('e-1', occurrences: [lost('o-1', at(21, 19))]),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ]);

      expect(row.group, EventGroup.past);
      expect(row.cancelled, isTrue);
    });

    test("a date cancelled on its own before the event's cancel doesn't place "
        'it', () {
      final row = only([
        withStatus(
          item(
            'e-1',
            occurrences: [
              lost('o-1', at(30, 19), when: DateTime.utc(2026, 10, 10)),
            ],
          ),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.cancelled, isTrue);
    });

    test('cancelled, reopened and cancelled again with no confirmed date: '
        'planning, marked', () {
      final row = only([
        withStatus(
          item(
            'e-1',
            occurrences: [
              lost('o-old', at(30, 19), when: DateTime.utc(2026, 10, 5)),
            ],
          ),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.date, isNull);
      expect(row.cancelled, isTrue);
    });

    test('a cancelled poll is not having a date chosen', () {
      // Cancelled before any date was confirmed: the cancel declined every
      // proposed date, so nobody is choosing one.
      final row = only([
        withStatus(
          item(
            'e-1',
            schedulingMode: EventSchedulingMode.poll,
            occurrences: [
              confirmed(
                'o-1',
                at(25),
              ).copyWith(status: OccurrenceStatus.declined),
            ],
          ),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ]);

      expect(row.group, EventGroup.planning);
      expect(row.cancelled, isTrue);
      expect(row.dateBeingChosen, isFalse);
    });

    test('a cancelled event whose dates are still cached as confirmed stays '
        'where they put it', () {
      // The cancel's answer carries the event alone, so until the re-read
      // lands, or for good if it fails, its dates are cached as they were.
      final items = [
        withStatus(
          item('e-ahead', occurrences: [confirmed('o-1', at(30, 19))]),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
        withStatus(
          item('e-ended', occurrences: [confirmed('o-2', at(21, 19))]),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ];

      final groups = groupEvents(items, now: now);

      expect(groups.upcoming.single.event.id, 'e-ahead');
      expect(groups.upcoming.single.date?.id, 'o-1');
      expect(groups.upcoming.single.cancelled, isTrue);
      expect(groups.past.single.event.id, 'e-ended');
      expect(groups.past.single.cancelled, isTrue);
      expect(groups.planning, isEmpty);
      expect(nextRegroupAt(items, now: now), at(30, 19));
    });

    test('an archived event is in archived only', () {
      final groups = groupEvents([
        withStatus(
          item('e-1', occurrences: [confirmed('o-1', at(30, 19))]),
          EventStatus.archived,
        ),
      ], now: now);

      expect(groups.archived.map((r) => r.event.id), ['e-1']);
      expect(groups.archived.single.group, EventGroup.archived);
      expect(groups.archived.single.cancelled, isFalse);
      expect(groups.upcoming, isEmpty);
      expect(groups.planning, isEmpty);
      expect(groups.past, isEmpty);
      expect(groups.of(EventGroup.archived), groups.archived);
      expect(groups.isEmpty, isFalse);
    });

    test('archived orders latest date first, then dateless', () {
      EventListItem archived(String id, [DateTime? start]) => withStatus(
        item(id, occurrences: [if (start != null) confirmed('o-$id', start)]),
        EventStatus.archived,
      );

      final groups = groupEvents([
        archived('e-none-a'),
        archived('e-old', at(10)),
        archived('e-new', at(28)),
        archived('e-none-b'),
      ], now: now);

      expect(groups.archived.map((r) => r.event.id), [
        'e-new',
        'e-old',
        'e-none-a',
        'e-none-b',
      ]);
    });

    test('a cancelled-then-archived event orders by the dates it lost', () {
      final groups = groupEvents([
        withStatus(item('e-none'), EventStatus.archived),
        withStatus(
          item('e-lost', occurrences: [lost('o-1', at(30, 19))]),
          EventStatus.archived,
          cancelledAt: cancelledAt,
        ),
      ], now: now);

      expect(groups.archived.map((r) => r.event.id), ['e-lost', 'e-none']);
      expect(groups.archived.first.date?.id, 'o-1');
      // The archive kept its cancelledAt, so its row says it was cancelled,
      // as its detail does; one archived without a cancel says nothing.
      expect(groups.archived.map((r) => r.cancelled), [isTrue, isFalse]);
    });

    test("nextRegroupAt counts a cancelled event's lost dates", () {
      final items = [
        withStatus(
          item('e-1', occurrences: [lost('o-1', at(24, 19))]),
          EventStatus.cancelled,
          cancelledAt: cancelledAt,
        ),
      ];

      expect(nextRegroupAt(items, now: now), at(24, 19));
    });

    test('nextRegroupAt skips an archived event', () {
      expect(
        nextRegroupAt([
          withStatus(
            item('e-1', occurrences: [confirmed('o-1', at(30))]),
            EventStatus.archived,
          ),
        ], now: now),
        isNull,
      );
    });
  });

  group('the next regroup', () {
    test('is the earliest end that lies ahead', () {
      final items = [
        item(
          'e-1',
          occurrences: [
            confirmed('o-a', at(23, 17), end: at(23, 21)),
            confirmed('o-b', at(30, 19)),
          ],
        ),
        item(
          'e-2',
          occurrences: [confirmed('o-c', at(23, 19), end: at(23, 20))],
        ),
        item('e-past', occurrences: [confirmed('o-d', at(20))]),
        item('e-plan'),
      ];

      final next = nextRegroupAt(items, now: now)!;

      expect(next, at(23, 20));
      // At it, the event that ended has moved; just before, nothing has.
      expect(groupEvents(items, now: next).past.map((r) => r.event.id), [
        'e-2',
        'e-past',
      ]);
      expect(
        groupEvents(items, now: next.subtract(const Duration(microseconds: 1))),
        groupEvents(items, now: now),
      );
    });

    test('counts a date ending exactly now as over', () {
      // Answering now, the overview would regroup over and over.
      final items = [
        item('e-1', occurrences: [confirmed('o-1', at(23, 15), end: now)]),
      ];

      expect(nextRegroupAt(items, now: now), isNull);
    });

    test('is null when no end lies ahead', () {
      expect(
        nextRegroupAt([
          item('e-past', occurrences: [confirmed('o-1', at(20))]),
          item('e-plan'),
          item(
            'e-cancelled',
            occurrences: [
              confirmed(
                'o-2',
                at(30),
              ).copyWith(status: OccurrenceStatus.cancelled),
            ],
          ),
        ], now: now),
        isNull,
      );
    });
  });

  group('a live date (#1302)', () {
    const microsecond = Duration(microseconds: 1);

    test('an event whose date runs late, or was reopened, stays upcoming '
        'until it ends', () {
      final until = at(23, 23);
      final items = [
        item(
          'e-1',
          occurrences: [
            // Over since yesterday by its times, and live until tonight.
            liveUntil(confirmed('o-1', at(22, 19), end: at(22, 23)), until),
          ],
        ),
      ];

      final live = groupEvents(items, now: now);
      expect(live.upcoming.single.date?.id, 'o-1');
      expect(live.past, isEmpty);
      expect(
        groupEvents(items, now: until.subtract(microsecond)).upcoming,
        hasLength(1),
      );
      expect(groupEvents(items, now: until).past, hasLength(1));
    });

    test('a date ended early keeps its event upcoming until its times have '
        'gone by', () {
      final items = [
        item(
          'e-1',
          occurrences: [
            endedAt(confirmed('o-1', at(23, 17), end: at(23, 21)), at(23, 17)),
          ],
        ),
      ];

      expect(groupEvents(items, now: now).upcoming, hasLength(1));
      expect(groupEvents(items, now: at(23, 22)).past, hasLength(1));
    });

    test('a live date with no start puts its event in upcoming, not '
        'planning', () {
      final until = at(23, 23);
      final items = [
        item(
          'e-1',
          occurrences: [
            liveUntil(
              confirmed('o-1', at(23)).copyWith(startDate: null),
              until,
            ),
          ],
        ),
        item('e-2', occurrences: [confirmed('o-2', at(23, 17), end: at(24))]),
        item('e-3', occurrences: [confirmed('o-3', at(25))]),
      ];

      final live = groupEvents(items, now: now);
      // It sorts as starting now: after what has started, before what hasn't.
      expect(live.upcoming.map((r) => r.event.id), ['e-2', 'e-1', 'e-3']);
      expect(live.upcoming[1].date?.id, 'o-1');
      expect(live.planning, isEmpty);

      // Ended, it has nothing to be placed by again.
      final over = groupEvents(items, now: until);
      expect(over.planning.single.event.id, 'e-1');
      expect(over.planning.single.date, isNull);
    });

    test('a row shows its live date before its other dates', () {
      final row = only([
        item(
          'e-1',
          schedulingMode: EventSchedulingMode.multiDay,
          occurrences: [
            confirmed('o-soon', at(23, 19), end: at(23, 22)),
            liveUntil(confirmed('o-live', at(24, 5)), at(24, 9)),
          ],
        ),
      ]);

      expect(row.date?.id, 'o-live');
    });

    test('the soonest of two live dates is the one a row shows', () {
      final row = only([
        item(
          'e-1',
          schedulingMode: EventSchedulingMode.multiDay,
          occurrences: [
            liveUntil(confirmed('o-b', at(23, 16), end: at(23, 20)), at(24)),
            liveUntil(confirmed('o-a', at(23, 12), end: at(23, 14)), at(24)),
          ],
        ),
      ]);

      expect(row.date?.id, 'o-a');
    });

    test('a cancelled event keeps its place by its times, live or not', () {
      final dated = item(
        'e-1',
        occurrences: [
          // Still cached as confirmed and live: the cancel's answer carries
          // the event alone.
          liveUntil(confirmed('o-1', at(22), end: at(22, 2)), at(24)),
        ],
      );
      final items = [
        dated.copyWith(
          event: dated.event.copyWith(
            status: EventStatus.cancelled,
            cancelledAt: at(23),
          ),
        ),
      ];

      expect(groupEvents(items, now: now).past, hasLength(1));
    });

    test("the overview wakes at a live date's end", () {
      // Past its scheduled end, so the end a host's open gave it is what
      // moves it.
      final late = [
        item(
          'e-1',
          occurrences: [
            liveUntil(
              confirmed('o-1', at(22, 19), end: at(22, 23)),
              at(23, 23),
            ),
          ],
        ),
      ];
      expect(nextRegroupAt(late, now: now), at(23, 23));
      expect(nextRegroupAt(late, now: at(23, 23)), isNull);

      // With its scheduled end still ahead, the next wake after the live end
      // is that one.
      final early = [
        item(
          'e-1',
          occurrences: [
            liveUntil(
              confirmed('o-1', at(23, 17), end: at(23, 22)),
              at(23, 19),
            ),
          ],
        ),
      ];
      expect(nextRegroupAt(early, now: now), at(23, 19));
      expect(nextRegroupAt(early, now: at(23, 19)), at(23, 22));

      // And with no start at all.
      final undated = [
        item(
          'e-1',
          occurrences: [
            liveUntil(
              confirmed('o-1', at(23)).copyWith(startDate: null),
              at(24),
            ),
          ],
        ),
      ];
      expect(nextRegroupAt(undated, now: now), at(24));
    });
  });
}
