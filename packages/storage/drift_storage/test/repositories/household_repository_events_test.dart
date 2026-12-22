import 'package:drift/drift.dart' show Value;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/event_repository_impl.dart';
import 'package:drift_storage/src/repositories/household_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

import '../support/event_fixture.dart';
import '../support/fixed_clock.dart';

// A user who leaves a household's cache takes what its event list showed them
// with them (#779): their `household` access to its events, and the record
// that a detail read showed them a roster. Two users are signed in to the
// server on this device, both members of `household-1`.

const _kA = 'user-a';
const _kB = 'user-b';

final _clock = FixedClockService(DateTime.utc(2026, 10, 26, 12));

void main() {
  late ServerDatabase db;
  late HouseholdRepositoryImpl households;
  late EventRepositoryImpl a;
  late EventRepositoryImpl b;

  EventRepositoryImpl eventsFor(String userId) => EventRepositoryImpl(
    db,
    userId: userId,
    syncQueue: SyncQueueRepositoryImpl(db, _clock, userId: userId),
    clock: _clock,
  );

  setUp(() async {
    db = inMemoryServerDatabase();
    households = HouseholdRepositoryImpl(
      db: db,
      currentUserId: () => _kA,
      syncQueue: SyncQueueRepositoryImpl(db, _clock, userId: _kA),
      clock: _clock,
    );
    a = eventsFor(_kA);
    b = eventsFor(_kB);
    await seedMembership(db, _kA);
    await seedMembership(db, _kB);
    await seedMembership(db, _kA, householdId: 'household-2');
  });

  tearDown(() => db.close());

  Future<void> onHousehold(
    EventRepositoryImpl repo, {
    String id = 'e-1',
    String householdId = 'household-1',
    EventAttendance? attendance,
  }) => repo.cacheEvent(
    testSnapshot(id, householdId: householdId, attendance: attendance),
    source: EventAccessSource.household,
    ticket: repo.readTicket(),
  );

  /// Caches `e-1` for [repo]'s user from a detail read shown [roster].
  Future<void> read(EventRepositoryImpl repo, List<EventAttendee> roster) =>
      repo.cacheEvent(
        testSnapshot('e-1', attendees: roster),
        source: EventAccessSource.read,
        ticket: repo.readTicket(),
      );

  final hostRow = testAttendee('att-host', userId: 'user-host');

  Future<void> leave() => households.removeCachedMember('household-1', _kA);

  Future<List<String>> accessOf(String userId) async => [
    for (final row in await (db.select(
      db.eventAccessTable,
    )..where((t) => t.userId.equals(userId))).get())
      '${row.eventId} ${row.source}',
  ];

  final endings = <String, Future<void> Function()>{
    'a leave or a delete': leave,
    "the hydrate's purge": () async => households.purgeHouseholdsAbsentFrom({
      'household-2',
    }, purgeable: await households.purgeableMemberships()),
  };
  for (final MapEntry(key: ending, value: end) in endings.entries) {
    test("$ending removes the household's events", () async {
      await onHousehold(a);

      await end();

      expect(await a.getEvent('e-1'), isNull);
      expect(await db.select(db.eventsTable).get(), isEmpty);
    });
  }

  test('a roster that drops another user signed in here removes '
      'theirs', () async {
    await onHousehold(a);
    await onHousehold(b);

    await households.cacheHouseholdWithRoster(
      Household(
        id: 'household-1',
        name: 'Den',
        createdAt: kFixtureEventInstant,
        updatedAt: kFixtureEventInstant,
      ),
      [
        HouseholdMember(
          id: 'member-household-1-$_kA',
          userId: _kA,
          householdId: 'household-1',
          role: HouseholdRole.householdMember,
          createdAt: kFixtureEventInstant,
          updatedAt: kFixtureEventInstant,
        ),
      ],
      ticket: households.readTicket(),
    );

    expect(await b.getEvent('e-1'), isNull);
    expect(await a.getEvent('e-1'), isNotNull);
  });

  test('an event the user attends stays, with its answer and roster '
      'row', () async {
    final mine = testAttendee('att-a', userId: _kA);
    final answer = EventAttendance.fromAttendee(mine);
    await a.cacheEvent(
      testSnapshot('e-1', attendance: answer),
      source: EventAccessSource.attending,
      ticket: a.readTicket(),
    );
    await onHousehold(a, attendance: answer);
    await a.cacheEvent(
      testSnapshot('e-1', attendees: [mine, hostRow], attendance: answer),
      source: EventAccessSource.read,
      ticket: a.readTicket(),
    );

    await leave();

    expect(await accessOf(_kA), unorderedEquals(['e-1 attending', 'e-1 read']));
    final item = (await a.watchAttendingEventListItems().first).single;
    expect(item.attendance, answer);
    expect(await a.getCurrentUserAttendance('e-1'), isNotNull);
    // An attendee still sees who is coming.
    expect((await a.getEvent('e-1'))!.attendees, hasLength(2));
  });

  test('an event only opened by its link stays, with the roster '
      'hidden', () async {
    await read(a, [hostRow]);
    expect((await a.getEvent('e-1'))!.attendees, [hostRow]);

    await leave();

    expect(await accessOf(_kA), ['e-1 read']);
    expect((await a.getEvent('e-1'))!.attendees, isEmpty);
  });

  test("another user's access, flag and roster stay", () async {
    await onHousehold(a);
    await onHousehold(b);
    await read(b, [hostRow]);

    await leave();

    expect(await a.getEvent('e-1'), isNull);
    expect(await accessOf(_kB), unorderedEquals(['e-1 household', 'e-1 read']));
    expect((await b.getEvent('e-1'))!.attendees, [hostRow]);
  });

  test("another household's events stay", () async {
    await onHousehold(a);
    await onHousehold(a, id: 'e-2', householdId: 'household-2');

    await leave();

    expect(await accessOf(_kA), ['e-2 household']);
  });

  test('an event the sync queue owns stays', () async {
    await onHousehold(a);
    await db
        .update(db.eventsTable)
        .write(const EventsTableCompanion(isDirty: Value(true)));

    await leave();

    expect(await accessOf(_kA), ['e-1 household']);
  });

  test('a delete that fails takes neither, and its retry takes both '
      '(#1308)', () async {
    await onHousehold(a);
    await db.customStatement(
      'CREATE TRIGGER refuse BEFORE DELETE ON household_members '
      "BEGIN SELECT RAISE(ABORT, 'refused'); END",
    );

    await expectLater(leave(), throwsA(anything));
    expect(await households.getHousehold('household-1'), isNotNull);
    expect(await accessOf(_kA), ['e-1 household']);

    await db.customStatement('DROP TRIGGER refuse');
    await households.applyPendingRemovals();
    expect(await households.getHousehold('household-1'), isNull);
    expect(await accessOf(_kA), isEmpty);
  });
}
