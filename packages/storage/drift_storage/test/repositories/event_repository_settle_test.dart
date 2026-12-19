import 'dart:convert';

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

// A hydrate page that brings the server's copy of an event whose create is
// still queued settles that create (#599). Over the real queue, so the op
// closing with the event is asserted end to end.

const _kUserId = 'user-a';
const _kOtherUserId = 'user-b';
const _kServerId = 'ev-server';
final _now = DateTime.utc(2026, 12, 17, 12);

typedef _Created = ({
  Event event,
  String syncQueueId,
  CreateEventOperation operation,
});

void main() {
  late ServerDatabase db;
  late FixedClockService clock;
  late _Queue queue;
  late EventRepositoryImpl repo;

  setUp(() {
    db = inMemoryServerDatabase();
    clock = FixedClockService(_now);
    queue = _Queue(db, clock, userId: _kUserId);
    repo = EventRepositoryImpl(
      db,
      userId: _kUserId,
      syncQueue: queue,
      clock: clock,
    );
  });

  tearDown(() => db.close());

  Future<_Created> create({String title = 'Game night'}) => repo.create(
    EventDraft(
      title: title,
      occurrences: [
        EventOccurrenceDraft(startDate: DateTime.utc(2027, 1, 8, 18)),
      ],
    ),
  );

  /// A row of `GET /events`: the event [id] with its creator's own answer,
  /// created with [key] by [createdBy], and no roster.
  EventSnapshot row(
    String? key, {
    String id = _kServerId,
    String title = 'Game night',
    String createdBy = _kUserId,
  }) {
    final snapshot = testSnapshot(
      id,
      title: title,
      policy: listedPolicy(testPolicy(id: 'pol-$id', eventId: id)),
      attendance: EventAttendance(
        attendeeId: 'att-$id',
        status: EventParticipationStatus.attending,
        role: EventRole.host,
      ),
    );
    return snapshot.copyWith(
      event: snapshot.event.copyWith(createdById: createdBy),
      clientRequestId: key,
    );
  }

  /// The create's answer, or a detail read: [row] with its roster.
  EventSnapshot withRoster(EventSnapshot snapshot) => snapshot.copyWith(
    clientRequestId: null,
    attendees: [
      testAttendee(
        'att-$_kServerId',
        userId: _kUserId,
        eventId: _kServerId,
      ).copyWith(role: EventRole.host),
      testAttendee('att-b', userId: _kOtherUserId, eventId: _kServerId),
    ],
  );

  Future<void> hydrate(List<EventSnapshot> page, {int? ticket}) =>
      repo.cacheEvents(
        page,
        source: EventAccessSource.attending,
        ticket: ticket ?? repo.readTicket(),
      );

  Future<String> statusOf(_Created created) async =>
      (await queue.getEntry(created.syncQueueId))!.status.name;

  Future<List<String>> cachedIds() async => [
    for (final row in await db.select(db.eventsTable).get()) row.id,
  ];

  /// The moves the database holds, which another tab or a reload reads.
  Future<Map<String, String>> storedMoves() async => {
    for (final move in await db.select(db.eventMovesTable).get())
      move.localId: move.serverId,
  };

  Future<List<String>> listedIds() async => [
    for (final e in await repo.watchAttendingEvents().first) e.id,
  ];

  /// Nothing of [created]'s create has moved: its event, its op and no
  /// recorded move.
  Future<void> expectUnsettled(
    _Created created, {
    String status = 'pending',
  }) async {
    final localId = created.event.id;
    final local = await repo.getEvent(localId);
    expect(local?.event.isLocalOnly, isTrue);
    expect(local?.attendees?.map((a) => a.userId), [_kUserId]);
    expect(await statusOf(created), status);
    expect(repo.reconciledEventId(localId), isNull);
    expect(await db.select(db.eventMovesTable).get(), isEmpty);
  }

  group('a hydrate that brings the copy of a queued create leaves one '
      'event (#599)', () {
    final states = <String, Future<void> Function(String id)>{
      'a pending op': (_) async {},
      'an op being sent': (id) async => queue.claim(id),
      'an op counted for a retry': (id) =>
          queue.markFailed(id, error: 'timeout'),
      'a stuck op': (id) => queue.park(id, error: 'timeout'),
    };
    for (final MapEntry(key: name, value: reach) in states.entries) {
      test(name, () async {
        final created = await create();
        await reach(created.syncQueueId);

        await hydrate([row(created.event.id)]);

        expect(await cachedIds(), [_kServerId]);
        expect(await listedIds(), [_kServerId]);
        expect(await statusOf(created), 'completed');
        expect(await queue.getOutstandingEntries(), isEmpty);
        expect(repo.reconciledEventId(created.event.id), _kServerId);
        expect(await storedMoves(), {created.event.id: _kServerId});
        // Nothing of the local event is left beside it.
        expect(
          {
            for (final r in await db.select(db.eventOccurrencesTable).get())
              r.eventId,
            for (final r in await db.select(db.eventAccessTable).get())
              r.eventId,
          },
          {_kServerId},
        );
        expect(await db.select(db.eventAttendeesTable).get(), isEmpty);
      });
    }
  });

  test('a copy an earlier hydrate cached beside the local one settles on '
      'the next', () async {
    final created = await create();
    await hydrate([row(null)]);
    expect(await cachedIds(), hasLength(2));

    await hydrate([row(created.event.id)]);

    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
  });

  test("another creator's event with the same key settles nothing", () async {
    final created = await create();

    await hydrate([row(created.event.id, createdBy: _kOtherUserId)]);

    await expectUnsettled(created);
    expect(
      await listedIds(),
      unorderedEquals([created.event.id, _kServerId]),
    );
  });

  group('a key with no outstanding create settles nothing', () {
    test('the op completed', () async {
      final created = await create();
      await queue.markCompleted(created.syncQueueId);

      await hydrate([row(created.event.id)]);

      await expectUnsettled(created, status: 'completed');
      expect(
        await listedIds(),
        unorderedEquals([created.event.id, _kServerId]),
      );
    });

    test('the create discarded while the page was read', () async {
      final created = await create();
      await queue.park(created.syncQueueId, error: 'timeout');
      final ticket = repo.readTicket();
      await repo.discardQueuedOp(created.syncQueueId);

      await hydrate([row(created.event.id)], ticket: ticket);

      expect(await listedIds(), [_kServerId]);
      expect(repo.reconciledEventId(created.event.id), isNull);
      expect(await db.select(db.eventMovesTable).get(), isEmpty);
    });
  });

  test('a create this build cannot read settles by the local id it still '
      'names', () async {
    // Queued by a newer build, in another tab or before a downgrade: this one
    // can't send it, so nothing else would end the duplicate.
    final created = await create();
    await db.customStatement(
      'UPDATE sync_queue SET payload = ? WHERE id = ?',
      [
        jsonEncode({...created.operation.toJson(), 'title': 7}),
        created.syncQueueId,
      ],
    );
    final unreadable = await queue.getEntry(created.syncQueueId);
    expect(() => unreadable!.operation, throwsA(anything));

    await hydrate([row(created.event.id)]);

    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
    expect(repo.reconciledEventId(created.event.id), _kServerId);
  });

  test("the create's own answer afterwards changes nothing", () async {
    final created = await create();
    await queue.claim(created.syncQueueId);
    await hydrate([row(created.event.id)]);

    await repo.reconcileCreatedEvent(
      withRoster(row(null)),
      localId: created.event.id,
      deleted: false,
      completedSyncQueueId: created.syncQueueId,
    );
    await queue.markFailed(created.syncQueueId, error: 'timeout');

    expect(await cachedIds(), [_kServerId]);
    expect(await listedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
    expect(repo.reconciledEventId(created.event.id), _kServerId);
  });

  group("the create's own answer, after a hydrate settled it", () {
    Future<void> answer(_Created created, {bool deleted = false}) =>
        repo.reconcileCreatedEvent(
          withRoster(row(null)).copyWith(attendance: null),
          localId: created.event.id,
          deleted: deleted,
          completedSyncQueueId: created.syncQueueId,
        );

    Future<_Created> settled() async {
      final created = await create();
      await queue.claim(created.syncQueueId);
      await hydrate([row(created.event.id)]);
      return created;
    }

    test('leaves an edit made since', () async {
      final created = await settled();
      expect(
        await repo.cacheEventRow(row(null, title: 'Renamed').event),
        isTrue,
      );

      await answer(created);

      expect((await repo.getEvent(_kServerId))!.event.title, 'Renamed');
      expect(await statusOf(created), 'completed');
      expect(repo.reconciledEventId(created.event.id), _kServerId);
    });

    test('does not bring back an event deleted since', () async {
      final created = await settled();
      expect(await repo.removeDeletedEvent(_kServerId), isTrue);

      await answer(created);

      expect(await cachedIds(), isEmpty);
      expect(await statusOf(created), 'completed');
      expect(repo.reconciledEventId(created.event.id), _kServerId);
    });

    test('leaves an RSVP changed since', () async {
      final created = await settled();
      expect(
        await repo.cacheAttendee(
          testAttendee(
            'att-$_kServerId',
            userId: _kUserId,
            eventId: _kServerId,
          ).copyWith(
            role: EventRole.host,
            status: EventParticipationStatus.notAttending,
          ),
        ),
        isTrue,
      );

      await answer(created);

      expect(
        (await repo.watchAttendingEventListItems().first)
            .single
            .attendance
            ?.status,
        EventParticipationStatus.notAttending,
      );
      expect(await statusOf(created), 'completed');
    });

    test('leaves an edit where another repository settled it, and completes '
        'the op', () async {
      // Another tab over the same database: this one hears of the move from
      // the table alone.
      final created = await create();
      final other = EventRepositoryImpl(
        db,
        userId: _kUserId,
        syncQueue: SyncQueueRepositoryImpl(db, clock, userId: _kUserId),
        clock: clock,
      );
      await other.cacheEvents(
        [row(created.event.id)],
        source: EventAccessSource.attending,
        ticket: other.readTicket(),
      );
      await other.cacheEventRow(row(null, title: 'Renamed').event);
      expect(repo.reconciledEventId(created.event.id), isNull);
      // Open again, so that completing it is this answer's doing.
      await (db.update(
        db.syncQueueTable,
      )..where((t) => t.id.equals(created.syncQueueId))).write(
        SyncQueueTableCompanion(status: Value(SyncStatus.inProgress.name)),
      );

      await answer(created);

      expect((await repo.getEvent(_kServerId))!.event.title, 'Renamed');
      expect(await statusOf(created), 'completed');
      expect(repo.reconciledEventId(created.event.id), _kServerId);
    });

    test('still removes the event when it reports a deletion', () async {
      final created = await settled();

      await answer(created, deleted: true);

      expect(await cachedIds(), isEmpty);
      expect(await statusOf(created), 'completed');
    });
  });

  test('a watcher on the local id finds the move when the local event '
      'goes', () async {
    final created = await create();
    final localId = created.event.id;
    final seen = <({bool found, String? answer})>[];
    final detail = repo
        .watchEvent(localId)
        .listen(
          (event) => seen.add((
            found: event != null,
            answer: repo.reconciledEventId(localId),
          )),
        );
    addTearDown(detail.cancel);
    final lists = <List<String>>[];
    final list = repo.watchAttendingEvents().listen(
      (events) => lists.add([for (final e in events) e.id]),
    );
    addTearDown(list.cancel);
    await pumpEventQueue();

    await hydrate([row(localId)]);
    await pumpEventQueue();

    expect(seen.first, (found: true, answer: null));
    expect(seen.last, (found: false, answer: _kServerId));
    expect(
      seen.where((s) => !s.found).map((s) => s.answer),
      everyElement(_kServerId),
    );
    // Never both copies, nor neither.
    expect(lists, everyElement(hasLength(1)));
    expect(lists.first, [localId]);
    expect(lists.last, [_kServerId]);
  });

  test('a write that fails rolls all of it back', () async {
    final created = await create();
    final olderDetailTicket = repo.readTicket();
    queue.failsToComplete = true;

    await expectLater(hydrate([row(created.event.id)]), throwsStateError);

    await expectUnsettled(created);
    expect(await cachedIds(), [created.event.id]);

    // An older detail response still writes, because the rolled-back settle
    // did not leave tickets advanced.
    expect(
      await repo.cacheEvent(
        withRoster(row(null, title: 'From older detail')),
        source: EventAccessSource.read,
        ticket: olderDetailTicket,
      ),
      isTrue,
    );
    expect((await repo.getEvent(_kServerId))!.event.title, 'From older detail');

    // And the next page settles it.
    queue.failsToComplete = false;
    await hydrate([row(created.event.id)]);
    expect(await cachedIds(), [_kServerId]);
    expect(repo.reconciledEventId(created.event.id), _kServerId);
  });

  test("a page older than an edit of the server's copy settles the create "
      'and keeps the edit', () async {
    final created = await create();
    await hydrate([row(null)]);
    final ticket = repo.readTicket();
    await repo.cacheEvent(
      withRoster(row(null, title: 'Renamed')),
      source: EventAccessSource.read,
      ticket: repo.readTicket(),
    );

    await hydrate([row(created.event.id)], ticket: ticket);

    expect((await repo.getEvent(_kServerId))!.event.title, 'Renamed');
    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
  });

  group('settling from a list row leaves the roster as not asked', () {
    test('none cached', () async {
      final created = await create();

      await hydrate([row(created.event.id)]);

      expect((await repo.getEvent(_kServerId))!.attendees, isNull);
    });

    test("one already cached under the server's id stays", () async {
      final created = await create();
      final detail = withRoster(row(null));
      await repo.cacheEvent(
        detail,
        source: EventAccessSource.read,
        ticket: repo.readTicket(),
      );

      await hydrate([row(created.event.id)]);

      expect(
        (await repo.getEvent(_kServerId))!.attendees!.map((a) => a.id),
        unorderedEquals(detail.attendees!.map((a) => a.id)),
      );
      expect(await statusOf(created), 'completed');
    });
  });

  test('a page with two matches and other events settles both and writes '
      'the rest', () async {
    final first = await create(title: 'First');
    final second = await create(title: 'Second');
    final waiting = await create(title: 'Waiting');
    final readsBefore = queue.outstandingReads;

    await hydrate([
      row(first.event.id, id: 'ev-1'),
      row(null, id: 'ev-2'),
      row(second.event.id, id: 'ev-3'),
      // Another user's event, and one of this user's from another device.
      row('theirs', id: 'ev-4', createdBy: _kOtherUserId),
      row('elsewhere', id: 'ev-5'),
    ]);

    expect(
      await listedIds(),
      unorderedEquals([
        'ev-1',
        'ev-2',
        'ev-3',
        'ev-4',
        'ev-5',
        waiting.event.id,
      ]),
    );
    expect(repo.reconciledEventId(first.event.id), 'ev-1');
    expect(repo.reconciledEventId(second.event.id), 'ev-3');
    expect(await statusOf(first), 'completed');
    expect(await statusOf(second), 'completed');
    expect(await statusOf(waiting), 'pending');
    expect(queue.outstandingReads - readsBefore, 1);
  });

  test('a page with nothing to settle reads no queue', () async {
    await create();

    await hydrate([row(null), row('elsewhere', id: 'ev-2')]);

    expect(queue.outstandingReads, 0);
  });

  group('an event removed after the page was read is not brought back, and '
      'its create stays queued', () {
    test('deleted on this device', () async {
      final created = await create();
      await hydrate([row(null)]);
      final ticket = repo.readTicket();
      await repo.removeDeletedEvent(_kServerId);

      await hydrate([row(created.event.id)], ticket: ticket);

      expect(await listedIds(), [created.event.id]);
      expect(await cachedIds(), [created.event.id]);
      await expectUnsettled(created);
    });

    test('forgotten, with a copy another user of this device still '
        'reads', () async {
      final created = await create();
      await hydrate([row(null)]);
      final other = EventRepositoryImpl(
        db,
        userId: _kOtherUserId,
        syncQueue: SyncQueueRepositoryImpl(db, clock, userId: _kOtherUserId),
        clock: clock,
      );
      await other.cacheEvents(
        [row(null)],
        source: EventAccessSource.attending,
        ticket: other.readTicket(),
      );
      final ticket = repo.readTicket();
      await repo.forgetEvent(
        _kServerId,
        lastWrite: await repo.lastWrite(_kServerId),
        ticket: repo.readTicket(),
      );

      await hydrate([row(created.event.id)], ticket: ticket);

      // The event is cached, but not for this user.
      expect(await cachedIds(), contains(_kServerId));
      expect(await listedIds(), [created.event.id]);
      await expectUnsettled(created);
    });
  });
}

/// The real queue, which counts the reads of its outstanding entries, and
/// can be made to fail as the create's op closes.
class _Queue extends SyncQueueRepositoryImpl {
  _Queue(super._db, super._clock, {required super.userId});

  bool failsToComplete = false;
  int outstandingReads = 0;

  @override
  Future<List<SyncQueueEntry>> getOutstandingEntries() {
    outstandingReads++;
    return super.getOutstandingEntries();
  }

  @override
  Future<void> markCompleted(String id) {
    if (failsToComplete) throw StateError('cannot complete $id');
    return super.markCompleted(id);
  }
}
