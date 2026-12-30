import 'package:drift/drift.dart' show Value;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/event_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

import '../support/event_fixture.dart';
import '../support/fixed_clock.dart';

// One date written or removed on its own (#506): the cache after a date write
// the server answered, which reads no event.

const _kUser = 'user-a';

final _clock = FixedClockService(DateTime.utc(2026, 10, 28, 12));

void main() {
  late ServerDatabase db;
  late EventRepositoryImpl repo;

  setUp(() {
    db = inMemoryServerDatabase();
    repo = EventRepositoryImpl(
      db,
      userId: _kUser,
      syncQueue: SyncQueueRepositoryImpl(db, _clock, userId: _kUser),
      clock: _clock,
    );
  });

  tearDown(() => db.close());

  Future<void> cache(EventSnapshot snapshot) => repo.cacheEvent(
    snapshot,
    source: EventAccessSource.attending,
    ticket: repo.readTicket(),
  );

  Future<void> markLocalOnly(String id) =>
      (db.update(db.eventsTable)..where((t) => t.id.equals(id))).write(
        const EventsTableCompanion(isLocalOnly: Value(true)),
      );

  Future<List<EventOccurrence>> cachedDates(String eventId) async =>
      (await repo.getEvent(eventId))!.occurrences;

  group('cacheOccurrence', () {
    test('replaces the cached date and a watcher sees it', () async {
      await cache(testSnapshot('e1'));
      final emitted = <List<OccurrenceStatus>>[];
      final sub = repo
          .watchEvent('e1')
          .listen(
            (d) => emitted.add([
              for (final o in d!.snapshot.occurrences) o.status,
            ]),
          );
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(emitted.last, [OccurrenceStatus.confirmed]);

      final written = testOccurrence(
        'e1-o1',
        eventId: 'e1',
      ).copyWith(status: OccurrenceStatus.cancelled, cancelReason: 'Rain');
      expect(await repo.cacheOccurrence(written), isTrue);
      await pumpEventQueue();

      expect(emitted.last, [OccurrenceStatus.cancelled]);
      expect(await cachedDates('e1'), [written]);
    });

    test('adds a date not yet cached', () async {
      await cache(testSnapshot('e1'));
      final added = testOccurrence('e1-o2', eventId: 'e1', sortOrder: 1);

      expect(await repo.cacheOccurrence(added), isTrue);

      expect((await cachedDates('e1')).map((o) => o.id), ['e1-o1', 'e1-o2']);
    });

    test('writes nothing for an uncached event', () async {
      final orphan = testOccurrence('o9', eventId: 'gone');

      expect(await repo.cacheOccurrence(orphan), isFalse);

      expect(await db.select(db.eventOccurrencesTable).get(), isEmpty);
    });

    test('leaves a queue-owned event alone', () async {
      await cache(testSnapshot('e1'));
      await markLocalOnly('e1');
      final before = await cachedDates('e1');

      final written = before.single.copyWith(status: OccurrenceStatus.declined);
      expect(await repo.cacheOccurrence(written), isFalse);

      expect(await cachedDates('e1'), before);
    });

    test('moves lastWrite', () async {
      await cache(testSnapshot('e1'));
      final before = await repo.lastWrite('e1');

      await repo.cacheOccurrence(testOccurrence('e1-o1', eventId: 'e1'));

      expect(await repo.lastWrite('e1'), greaterThan(before!));
    });
  });

  group('cacheEventRow', () {
    final cancelledAt = DateTime.utc(2026, 11, 4, 9);

    Event cancelled(Event e) => e.copyWith(
      status: EventStatus.cancelled,
      cancelReason: 'Rain',
      cancelledAt: cancelledAt,
    );

    // A date as it is before anyone cancels it: confirmed, or proposed.
    EventOccurrence confirmedDate(String id, {int sortOrder = 0}) =>
        testOccurrence(id, eventId: 'e1', sortOrder: sortOrder).copyWith(
          declinedAt: null,
          cancelledAt: null,
          cancelReason: null,
          liveState: OccurrenceLiveState.notOpen,
          endsAt: null,
        );
    EventOccurrence proposedDate(String id, {int sortOrder = 0}) =>
        confirmedDate(
          id,
          sortOrder: sortOrder,
        ).copyWith(status: OccurrenceStatus.proposed, confirmedAt: null);
    EventOccurrence liveDate({DateTime? endsAt}) => confirmedDate(
      'o1',
    ).copyWith(liveState: OccurrenceLiveState.live, endsAt: endsAt);

    /// [date] as the cache holds it once its event's cancel is written.
    Future<EventOccurrence> afterCancel(EventOccurrence date) async {
      await cache(testSnapshot('e1', occurrences: [date]));
      final event = (await repo.getEvent('e1'))!.event;
      expect(await repo.cacheEventRow(cancelled(event)), isTrue);
      return (await repo.getEvent('e1'))!.occurrences.single;
    }

    test(
      'writes the status and cancel fields, and leaves the roster',
      () async {
        await cache(
          testSnapshot(
            'e1',
            attendees: [testAttendee('a1', userId: _kUser, eventId: 'e1')],
          ),
        );
        final before = (await repo.getEvent('e1'))!;

        expect(await repo.cacheEventRow(cancelled(before.event)), isTrue);

        final after = (await repo.getEvent('e1'))!;
        expect(after.event.status, EventStatus.cancelled);
        expect(after.event.cancelReason, 'Rain');
        expect(after.event.cancelledAt, cancelledAt);
        expect(after.attendees, before.attendees);
        expect(after.attendees, isNotEmpty);
      },
    );

    test("a cancel turns a confirmed date cancelled, with the event's reason "
        'and time (#724)', () async {
      final date = confirmedDate('o1');

      expect(
        await afterCancel(date),
        date.copyWith(
          status: OccurrenceStatus.cancelled,
          cancelReason: 'Rain',
          cancelledAt: cancelledAt,
        ),
      );
    });

    test('a cancel turns a proposed date declined (#724)', () async {
      final date = proposedDate('o1');

      expect(
        await afterCancel(date),
        date.copyWith(
          status: OccurrenceStatus.declined,
          declinedAt: cancelledAt,
        ),
      );
    });

    test('a cancel ends a live date at the cancel (#724)', () async {
      final date = await afterCancel(
        liveDate(endsAt: cancelledAt.add(const Duration(hours: 2))),
      );

      expect(date.status, OccurrenceStatus.cancelled);
      expect(date.liveState, OccurrenceLiveState.ended);
      expect(date.endsAt, cancelledAt);
    });

    test('a cancel ends a live date with no known end at the cancel '
        '(#724)', () async {
      final date = await afterCancel(liveDate());

      expect(date.status, OccurrenceStatus.cancelled);
      expect(date.liveState, OccurrenceLiveState.ended);
      expect(date.endsAt, cancelledAt);
    });

    test('a cancel leaves the end of a live date that had already passed it '
        '(#724)', () async {
      final endsAt = cancelledAt.subtract(const Duration(hours: 1));
      final date = await afterCancel(liveDate(endsAt: endsAt));

      expect(date.status, OccurrenceStatus.cancelled);
      expect(date.liveState, OccurrenceLiveState.ended);
      expect(date.endsAt, endsAt);
    });

    test('a cancel leaves a date cancelled before it, or declined, as it was '
        '(#724)', () async {
      final earlier = cancelledAt.subtract(const Duration(days: 1));
      for (final date in [
        confirmedDate('o1').copyWith(
          status: OccurrenceStatus.cancelled,
          cancelReason: 'Flu',
          cancelledAt: earlier,
        ),
        proposedDate(
          'o1',
        ).copyWith(status: OccurrenceStatus.declined, declinedAt: earlier),
      ]) {
        expect(await afterCancel(date), date);
      }
    });

    test('a cancel leaves the dates of other events (#724)', () async {
      final other = testOccurrence('other', eventId: 'e2');
      await cache(testSnapshot('e2', occurrences: [other]));

      await afterCancel(confirmedDate('o1'));

      expect(await cachedDates('e2'), [other]);
    });

    test('a cancel then a reopen leaves the dates cancelled and declined '
        '(#724)', () async {
      await cache(
        testSnapshot(
          'e1',
          occurrences: [
            confirmedDate('o1'),
            proposedDate('o2', sortOrder: 1),
          ],
        ),
      );
      final event = (await repo.getEvent(
        'e1',
      ))!.event.copyWith(cancelReason: null, cancelledAt: null);
      await repo.cacheEventRow(cancelled(event));

      await repo.cacheEventRow(event);

      expect(
        [for (final date in await cachedDates('e1')) date.status],
        [
          OccurrenceStatus.cancelled,
          OccurrenceStatus.declined,
        ],
      );
    });

    test('an event row with no cancel leaves the dates (#724)', () async {
      await cache(
        testSnapshot(
          'e1',
          occurrences: [
            confirmedDate('o1'),
            proposedDate('o2', sortOrder: 1),
          ],
        ),
      );
      final before = (await repo.getEvent('e1'))!;

      expect(
        await repo.cacheEventRow(
          before.event.copyWith(
            title: 'Renamed',
            cancelReason: null,
            cancelledAt: null,
          ),
        ),
        isTrue,
      );

      expect(await cachedDates('e1'), before.occurrences);
    });

    test('a reopen clears a cached reason', () async {
      await cache(testSnapshot('e1'));
      final event = (await repo.getEvent('e1'))!.event;
      await repo.cacheEventRow(cancelled(event));

      await repo.cacheEventRow(
        event.copyWith(
          status: EventStatus.planning,
          cancelReason: null,
          cancelledAt: null,
        ),
      );

      final after = (await repo.getEvent('e1'))!.event;
      expect(after.status, EventStatus.planning);
      expect(after.cancelReason, isNull);
      expect(after.cancelledAt, isNull);
    });

    test("returns false for an event that isn't cached", () async {
      expect(await repo.cacheEventRow(testEvent('gone')), isFalse);

      expect(await db.select(db.eventsTable).get(), isEmpty);
    });

    test('returns false and writes nothing for a dirty event', () async {
      await cache(testSnapshot('e1'));
      await (db.update(db.eventsTable)..where((t) => t.id.equals('e1'))).write(
        const EventsTableCompanion(isDirty: Value(true)),
      );
      final before = (await repo.getEvent('e1'))!;

      expect(await repo.cacheEventRow(cancelled(before.event)), isFalse);

      expect((await repo.getEvent('e1'))!.event.status, before.event.status);
    });

    test('returns false and writes nothing for a local-only event', () async {
      await cache(testSnapshot('e1'));
      await markLocalOnly('e1');
      final before = (await repo.getEvent('e1'))!;

      expect(await repo.cacheEventRow(cancelled(before.event)), isFalse);

      expect((await repo.getEvent('e1'))!.event.status, before.event.status);
    });

    test('watchEvent emits once for the write', () async {
      await cache(testSnapshot('e1'));
      final event = (await repo.getEvent('e1'))!.event;
      final emitted = <EventStatus>[];
      final sub = repo
          .watchEvent('e1')
          .listen((d) => emitted.add(d!.snapshot.event.status));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      emitted.clear();
      final before = await repo.lastWrite('e1');

      await repo.cacheEventRow(cancelled(event));
      await pumpEventQueue();

      expect(emitted, [EventStatus.cancelled]);
      expect(await repo.lastWrite('e1'), greaterThan(before!));
    });
  });

  group('cacheEventPolicy', () {
    // The cached rules differ from the written ones in both fields the
    // assertions read, so an unwritten policy can't pass.
    final cached = testPolicy(eventId: 'e1').copyWith(votingWindowHours: 24);
    final edited = cached.copyWith(
      gameAdditionMode: GameAdditionMode.requiresVote,
      votingWindowHours: 48,
    );

    test('writes the rules and watchEvent emits them', () async {
      await cache(testSnapshot('e1', policy: cached));
      final emitted = <EventPolicy?>[];
      final sub = repo
          .watchEvent('e1')
          .listen((d) => emitted.add(d!.snapshot.policy));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      emitted.clear();
      final before = await repo.lastWrite('e1');

      expect(await repo.cacheEventPolicy(edited), isTrue);
      await pumpEventQueue();

      expect(emitted, isNotEmpty);
      expect(
        emitted.last?.gameAdditionMode,
        GameAdditionMode.requiresVote,
      );
      expect(emitted.last?.votingWindowHours, 48);
      expect(await repo.lastWrite('e1'), greaterThan(before!));
    });

    test('cacheEventPolicy writes the lists its answer carries', () async {
      // Cached from the list, which carries none of the lists, and then
      // edited: `PATCH /events/:id/policy` answers with all three, and the
      // scope, so the edit's answer is the first news of them (#1009).
      await cache(testSnapshot('e1', policy: listedPolicy(cached)));
      final answer = edited.copyWith(
        occurrenceOverrideScope: OccurrenceOverrideScope.none,
        allowedPlatformTypes: const [PlatformType.mobile],
        allowedPlatformIds: const [],
        allowedCategoryIds: const ['category-9'],
      );

      expect(await repo.cacheEventPolicy(answer), isTrue);

      expect((await repo.getEvent('e1'))!.policy, answer);

      // And an answer without them, as from a server that doesn't serve
      // them, leaves the cached lists as they were.
      expect(await repo.cacheEventPolicy(listedPolicy(edited)), isTrue);

      final policy = (await repo.getEvent('e1'))!.policy!;
      expect(policy.allowedPlatformTypes, [PlatformType.mobile]);
      expect(policy.allowedPlatformIds, isEmpty);
      expect(policy.allowedCategoryIds, ['category-9']);
    });

    test(
      "an edit's answer leaves the dates' rules as known as they were",
      () async {
        // Cached from the list: no read has carried the dates' rules (#1009).
        await cache(testSnapshot('e1', policy: listedPolicy(cached)));

        // The answer carries the lists, but not the dates' rules, so they are
        // still not known.
        expect(await repo.cacheEventPolicy(edited), isTrue);
        var event = (await repo.getEvent('e1'))!;
        expect(event.policy!.allowedPlatformIds, isNotNull);
        expect(event.occurrencePolicies, isNull);

        // A detail read carries them, none here, and an edit after it keeps
        // them known.
        await cache(
          testSnapshot(
            'e1',
            occurrences: [testOccurrence('e1-o1', eventId: 'e1')],
            policy: edited,
            occurrencePolicies: const [],
          ),
        );
        expect(await repo.cacheEventPolicy(cached), isTrue);
        event = (await repo.getEvent('e1'))!;
        expect(event.occurrencePolicies, isNotNull);
        expect(event.occurrencePolicies, isEmpty);
      },
    );

    test("returns false for an event that isn't cached", () async {
      expect(await repo.cacheEventPolicy(edited), isFalse);

      expect(await db.select(db.eventPoliciesTable).get(), isEmpty);
    });

    test('returns false and keeps the rules of a local-only event', () async {
      await cache(testSnapshot('e1', policy: cached));
      await markLocalOnly('e1');

      expect(await repo.cacheEventPolicy(edited), isFalse);

      final policy = (await repo.getEvent('e1'))!.policy!;
      expect(policy.gameAdditionMode, cached.gameAdditionMode);
      expect(policy.votingWindowHours, 24);
    });

    test('returns false and keeps the rules of a dirty event', () async {
      await cache(testSnapshot('e1', policy: cached));
      await (db.update(db.eventsTable)..where((t) => t.id.equals('e1'))).write(
        const EventsTableCompanion(isDirty: Value(true)),
      );

      expect(await repo.cacheEventPolicy(edited), isFalse);

      final policy = (await repo.getEvent('e1'))!.policy!;
      expect(policy.gameAdditionMode, cached.gameAdditionMode);
      expect(policy.votingWindowHours, 24);
    });
  });

  group('cacheOccurrencePolicy', () {
    // A detail read of an event with one date, `e1-o1`, that has no rules of
    // its own yet.
    final detail = testSnapshot(
      'e1',
      policy: testPolicy(eventId: 'e1'),
      occurrencePolicies: const [],
    );
    final rules = testOccurrencePolicy('e1-o1');

    Future<bool> write([EventOccurrencePolicy? policy]) =>
        repo.cacheOccurrencePolicy(eventId: 'e1', policy: policy ?? rules);

    Future<bool?> readFlag() async =>
        (await (db.select(
              db.eventPoliciesTable,
            )..where((t) => t.eventId.equals('e1'))).getSingleOrNull())
            ?.occurrencePoliciesRead;

    test("writes the date's rules, and getEvent serves them", () async {
      await cache(detail);
      expect((await repo.getEvent('e1'))!.occurrencePolicies, isEmpty);

      expect(await write(), isTrue);

      expect((await repo.getEvent('e1'))!.occurrencePolicies, [rules]);
    });

    test("replaces the date's earlier rules", () async {
      await cache(
        testSnapshot(
          'e1',
          policy: testPolicy(eventId: 'e1'),
          occurrencePolicies: [rules],
        ),
      );
      final edited = rules.copyWith(
        votingWindowHours: null,
        gameAdditionMode: GameAdditionMode.hostOnly,
        updatedAt: rules.updatedAt.add(const Duration(hours: 1)),
      );

      expect(await write(edited), isTrue);

      expect((await repo.getEvent('e1'))!.occurrencePolicies, [edited]);
      expect(
        await db.select(db.eventOccurrencePoliciesTable).get(),
        hasLength(1),
      );
    });

    test('keeps occurrence_policies_read as it found it', () async {
      // Cached from a list read: no read has carried the dates' rules.
      await cache(testSnapshot('e1', policy: testPolicy(eventId: 'e1')));
      expect(await readFlag(), isFalse);

      expect(await write(), isTrue);

      expect(await readFlag(), isFalse);
      expect((await repo.getEvent('e1'))!.occurrencePolicies, isNull);

      // Cached from a detail read: known, and it stays known.
      await cache(detail);
      expect(await readFlag(), isTrue);

      expect(await write(), isTrue);

      expect(await readFlag(), isTrue);
      expect((await repo.getEvent('e1'))!.occurrencePolicies, [rules]);
    });

    test('declines an event the sync queue owns', () async {
      await cache(detail);
      await markLocalOnly('e1');

      expect(await write(), isFalse);

      expect(await db.select(db.eventOccurrencePoliciesTable).get(), isEmpty);

      await (db.update(db.eventsTable)..where((t) => t.id.equals('e1'))).write(
        const EventsTableCompanion(
          isLocalOnly: Value(false),
          isDirty: Value(true),
        ),
      );

      expect(await write(), isFalse);

      expect(await db.select(db.eventOccurrencePoliciesTable).get(), isEmpty);
    });

    test('declines an event that is not cached', () async {
      expect(await write(), isFalse);

      expect(await db.select(db.eventOccurrencePoliciesTable).get(), isEmpty);
    });

    test("declines a date the event doesn't hold", () async {
      await cache(detail);

      expect(await write(testOccurrencePolicy('o-9')), isFalse);

      expect(await db.select(db.eventOccurrencePoliciesTable).get(), isEmpty);
    });

    test('declines a date that another event holds', () async {
      await cache(detail);
      await cache(testSnapshot('e2', policy: testPolicy(eventId: 'e2')));

      expect(
        await repo.cacheOccurrencePolicy(
          eventId: 'e1',
          policy: testOccurrencePolicy('e2-o1'),
        ),
        isFalse,
      );

      expect(await db.select(db.eventOccurrencePoliciesTable).get(), isEmpty);
    });

    test("stamps the event's generation, and watchEvent emits", () async {
      await cache(detail);
      final emitted = <List<EventOccurrencePolicy>?>[];
      final sub = repo
          .watchEvent('e1')
          .listen((d) => emitted.add(d!.snapshot.occurrencePolicies));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      emitted.clear();
      final before = await repo.lastWrite('e1');

      expect(await write(), isTrue);
      await pumpEventQueue();

      expect(emitted.last, [rules]);
      expect(await repo.lastWrite('e1'), greaterThan(before!));
    });
  });

  group('removeCachedOccurrence', () {
    test('removes it and keeps the others', () async {
      await cache(
        testSnapshot(
          'e1',
          occurrences: [
            testOccurrence('o1', eventId: 'e1'),
            testOccurrence('o2', eventId: 'e1', sortOrder: 1),
          ],
        ),
      );
      final before = await repo.lastWrite('e1');

      final removed = await repo.removeCachedOccurrence(
        eventId: 'e1',
        occurrenceId: 'o1',
      );

      expect(removed, isTrue);
      expect((await cachedDates('e1')).map((o) => o.id), ['o2']);
      expect(await repo.lastWrite('e1'), greaterThan(before!));
    });

    test('removing a cached date removes its rules', () async {
      await cache(
        testSnapshot(
          'e1',
          occurrences: [
            testOccurrence('o1', eventId: 'e1'),
            testOccurrence('o2', eventId: 'e1', sortOrder: 1),
          ],
          policy: testPolicy(eventId: 'e1'),
          occurrencePolicies: [
            testOccurrencePolicy('o1'),
            testOccurrencePolicy('o2'),
          ],
        ),
      );

      expect(
        await repo.removeCachedOccurrence(eventId: 'e1', occurrenceId: 'o1'),
        isTrue,
      );

      expect((await repo.getEvent('e1'))!.occurrencePolicies, [
        testOccurrencePolicy('o2'),
      ]);
      final rows = await db.select(db.eventOccurrencePoliciesTable).get();
      expect(rows.map((r) => r.occurrenceId), ['o2']);
    });

    test('is false for one not cached', () async {
      await cache(testSnapshot('e1'));
      final before = await repo.lastWrite('e1');

      final removed = await repo.removeCachedOccurrence(
        eventId: 'e1',
        occurrenceId: 'nope',
      );

      expect(removed, isFalse);
      expect(await cachedDates('e1'), hasLength(1));
      expect(await repo.lastWrite('e1'), before);
    });

    test('is false for a queue-owned event', () async {
      await cache(testSnapshot('e1'));
      await markLocalOnly('e1');

      final removed = await repo.removeCachedOccurrence(
        eventId: 'e1',
        occurrenceId: 'e1-o1',
      );

      expect(removed, isFalse);
      expect(await cachedDates('e1'), hasLength(1));
    });
  });

  test('a cancel reason round-trips through cacheEvent', () async {
    await cache(testSnapshot('e1'));

    final date = (await cachedDates('e1')).single;

    expect(date.cancelReason, 'Venue flooded');
  });

  test('a cached date keeps its live state and end (#1302)', () async {
    final endsAt = DateTime.utc(2026, 11, 8, 7, 30);
    await cache(testSnapshot('e1'));
    final date = testOccurrence('e1-o1', eventId: 'e1');

    for (final state in OccurrenceLiveState.values) {
      final written = date.copyWith(
        liveState: state,
        endsAt: state == OccurrenceLiveState.live ? endsAt : null,
      );
      expect(await repo.cacheOccurrence(written), isTrue);

      final cached = (await cachedDates('e1')).single;
      expect(cached.liveState, state);
      expect(cached.endsAt?.toUtc(), written.endsAt);
    }
  });
}
