import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/household_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

import '../support/fixed_clock.dart';

// A hydrate that brings the server's copy of a household whose create is
// still queued settles that create (#599). Over the real queue, so the op
// closing with the household is asserted end to end.

const _kUserId = 'user-abc';
const _kOtherUserId = 'user-other';
const _kServerId = 'hh_server';
final _t = DateTime.utc(2026, 12, 17, 12);

typedef _Created = ({
  Household household,
  String syncQueueId,
  CreateHouseholdOperation operation,
});

Household _server({String id = _kServerId, String name = 'HQ'}) =>
    Household(id: id, name: name, createdAt: _t, updatedAt: _t);

HouseholdMember _member(
  String userId, {
  String householdId = _kServerId,
  HouseholdRole role = HouseholdRole.householdMember,
}) => HouseholdMember(
  id: 'm-$householdId-$userId',
  userId: userId,
  householdId: householdId,
  role: role,
  username: 'name-$userId',
  createdAt: _t,
  updatedAt: _t,
);

/// The server's roster of the household: the creator, and someone who
/// joined since.
final List<HouseholdMember> _roster = [
  _member(_kUserId, role: HouseholdRole.householdOwner),
  _member(_kOtherUserId),
];

void main() {
  late ServerDatabase db;
  late FixedClockService clock;
  late _Queue queue;
  late HouseholdRepositoryImpl repo;

  setUp(() {
    db = inMemoryServerDatabase();
    clock = FixedClockService(_t);
    queue = _Queue(db, clock, userId: _kUserId);
    repo = HouseholdRepositoryImpl(
      db: db,
      currentUserId: () => _kUserId,
      syncQueue: queue,
      clock: clock,
    );
  });

  tearDown(() async => db.close());

  Future<String> statusOf(_Created created) async =>
      (await queue.getEntry(created.syncQueueId))!.status.name;

  Future<List<String>> cachedIds() async => [
    for (final row in await db.select(db.householdsTable).get()) row.id,
  ];

  /// The moves the database holds, which another tab or a reload reads.
  Future<Map<String, String>> storedMoves() async => {
    for (final move in await db.select(db.householdMovesTable).get())
      move.localId: move.serverId,
  };

  CreateKey keyOf(_Created created, {String by = _kUserId}) =>
      (clientRequestId: created.household.id, createdById: by);

  /// A page row of the server's copy of [created], written at [ticket].
  Future<HouseholdRosterWrite> hydrate(
    CreateKey? key, {
    int? ticket,
    Household? server,
    List<HouseholdMember>? roster,
  }) => repo.cacheHouseholdWithRoster(
    server ?? _server(),
    roster ?? _roster,
    ticket: ticket ?? repo.readTicket(),
    createKey: key,
  );

  /// Nothing of [created]'s create has moved: its household, its op and no
  /// recorded move.
  Future<void> expectUnsettled(
    _Created created, {
    String status = 'pending',
  }) async {
    final localId = created.household.id;
    expect((await repo.getHousehold(localId))?.isLocalOnly, isTrue);
    expect(
      (await repo.getMembers(localId)).map((m) => m.userId),
      [_kUserId],
    );
    expect(await statusOf(created), status);
    expect(repo.reconciledHouseholdId(localId), isNull);
    expect(await db.select(db.householdMovesTable).get(), isEmpty);
  }

  group('a hydrate that brings the copy of a queued create leaves one '
      'household (#599)', () {
    final states = <String, Future<void> Function(String id)>{
      'a pending op': (_) async {},
      'an op being sent': (id) async => queue.claim(id),
      'an op counted for a retry': (id) =>
          queue.markFailed(id, error: 'timeout'),
      'a stuck op': (id) => queue.park(id, error: 'timeout'),
    };
    for (final MapEntry(key: name, value: reach) in states.entries) {
      test(name, () async {
        final created = await repo.create(name: 'HQ');
        await reach(created.syncQueueId);

        final write = await hydrate(keyOf(created));

        expect(write, HouseholdRosterWrite.replaced);
        expect(await cachedIds(), [_kServerId]);
        expect((await repo.getHouseholds()).single.isLocalOnly, isFalse);
        expect(await statusOf(created), 'completed');
        expect(await queue.getOutstandingEntries(), isEmpty);
        expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
        expect(await storedMoves(), {created.household.id: _kServerId});
        // The server's roster, not the owner row the create made up.
        final members = await repo.getMembers(_kServerId);
        expect(
          members.map((m) => m.id),
          unorderedEquals(_roster.map((m) => m.id)),
        );
        expect(
          await db.select(db.householdMembersTable).get(),
          hasLength(_roster.length),
        );
      });
    }
  });

  test('a copy an earlier hydrate cached beside the local one settles on '
      'the next', () async {
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    expect(await cachedIds(), hasLength(2));

    await hydrate(keyOf(created));

    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
  });

  test(
    "another creator's household with the same key settles nothing",
    () async {
      final created = await repo.create(name: 'HQ');

      await hydrate(keyOf(created, by: _kOtherUserId));

      await expectUnsettled(created);
      expect(
        await cachedIds(),
        unorderedEquals([created.household.id, _kServerId]),
      );
    },
  );

  group('a key with no outstanding create settles nothing', () {
    test('the op completed', () async {
      final created = await repo.create(name: 'HQ');
      await queue.markCompleted(created.syncQueueId);

      await hydrate(keyOf(created));

      await expectUnsettled(created, status: 'completed');
      expect(
        await cachedIds(),
        unorderedEquals([created.household.id, _kServerId]),
      );
    });

    test('the create discarded while the page was read', () async {
      final created = await repo.create(name: 'HQ');
      await queue.park(created.syncQueueId, error: 'timeout');
      final ticket = repo.readTicket();
      await repo.discardQueuedOp(created.syncQueueId);

      await hydrate(keyOf(created), ticket: ticket);

      expect(await cachedIds(), [_kServerId]);
      expect(repo.reconciledHouseholdId(created.household.id), isNull);
      expect(await db.select(db.householdMovesTable).get(), isEmpty);
    });
  });

  test('an op this build cannot read is passed over', () async {
    await db
        .into(db.syncQueueTable)
        .insert(
          SyncQueueTableCompanion.insert(
            id: 'newer',
            userId: _kUserId,
            payload: '{"type":"fromANewerBuild"}',
            createdAt: _t,
          ),
        );
    final created = await repo.create(name: 'HQ');

    await hydrate(keyOf(created));

    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
    expect((await queue.getEntry('newer'))!.status, SyncStatus.pending);
  });

  test('a create this build cannot read settles by the local id it still '
      'names', () async {
    // Queued by a newer build, in another tab or before a downgrade: this one
    // can't send it, so nothing else would end the duplicate.
    final created = await repo.create(name: 'HQ');
    await db.customStatement(
      'UPDATE sync_queue SET payload = ? WHERE id = ?',
      [
        jsonEncode({...created.operation.toJson(), 'name': 7}),
        created.syncQueueId,
      ],
    );
    final unreadable = await queue.getEntry(created.syncQueueId);
    expect(() => unreadable!.operation, throwsA(anything));

    await hydrate(keyOf(created));

    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
    expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
  });

  test("the create's own answer afterwards changes nothing", () async {
    final created = await repo.create(name: 'HQ');
    await queue.claim(created.syncQueueId);
    await hydrate(keyOf(created));

    await repo.reconcileCreatedHousehold(
      _server(),
      localId: created.household.id,
      completedSyncQueueId: created.syncQueueId,
    );
    await queue.markFailed(created.syncQueueId, error: 'timeout');

    expect(await cachedIds(), [_kServerId]);
    expect(
      (await repo.getMembers(_kServerId)).map((m) => m.id),
      unorderedEquals(_roster.map((m) => m.id)),
    );
    expect(await statusOf(created), 'completed');
    expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
  });

  group("the create's own answer, after a hydrate settled it", () {
    Future<void> answer(_Created created, {DateTime? deletedAt}) =>
        repo.reconcileCreatedHousehold(
          _server().copyWith(deletedAt: deletedAt),
          localId: created.household.id,
          completedSyncQueueId: created.syncQueueId,
        );

    test('leaves a rename made since', () async {
      final created = await repo.create(name: 'HQ');
      await queue.claim(created.syncQueueId);
      await hydrate(keyOf(created));
      await repo.cacheHousehold(_server(name: 'Renamed'));

      await answer(created);

      expect((await repo.getHouseholds()).single.name, 'Renamed');
      expect(await cachedIds(), [_kServerId]);
      expect(await statusOf(created), 'completed');
      expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
    });

    test('leaves a rename where another repository settled it, and completes '
        'the op', () async {
      // Another tab over the same database: this one hears of the move from
      // the table alone.
      final created = await repo.create(name: 'HQ');
      final other = HouseholdRepositoryImpl(
        db: db,
        currentUserId: () => _kUserId,
        syncQueue: SyncQueueRepositoryImpl(db, clock, userId: _kUserId),
        clock: clock,
      );
      await other.cacheHouseholdWithRoster(
        _server(),
        _roster,
        ticket: other.readTicket(),
        createKey: keyOf(created),
      );
      await other.cacheHousehold(_server(name: 'Renamed'));
      expect(repo.reconciledHouseholdId(created.household.id), isNull);
      // Open again, so that completing it is this answer's doing.
      await (db.update(
        db.syncQueueTable,
      )..where((t) => t.id.equals(created.syncQueueId))).write(
        SyncQueueTableCompanion(status: Value(SyncStatus.inProgress.name)),
      );

      await answer(created);

      expect((await repo.getHouseholds()).single.name, 'Renamed');
      expect(await statusOf(created), 'completed');
      expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
    });

    test('still removes the household when it reports a deletion', () async {
      final created = await repo.create(name: 'HQ');
      await queue.claim(created.syncQueueId);
      await hydrate(keyOf(created));

      await answer(created, deletedAt: _t);

      expect(await repo.getHouseholds(), isEmpty);
      expect(await statusOf(created), 'completed');
    });
  });

  test('an answer that leaves nothing to move the local household onto '
      'throws, and its create stays queued', () async {
    final created = await repo.create(name: 'HQ');
    await queue.claim(created.syncQueueId);

    // While the answer waits for the database, a newer copy is written and
    // then goes, so the answer's older one is refused with none cached.
    final gate = Completer<void>();
    final holding = Completer<void>();
    final newer = db.transaction(() async {
      holding.complete();
      await gate.future;
      await repo.cacheHousehold(_server());
      await (db.delete(
        db.householdsTable,
      )..where((t) => t.id.equals(_kServerId))).go();
    });
    await holding.future;
    final answered = expectLater(
      repo.reconcileCreatedHousehold(
        _server(),
        localId: created.household.id,
        completedSyncQueueId: created.syncQueueId,
      ),
      throwsStateError,
    );
    gate.complete();
    await newer;
    await answered;

    await expectUnsettled(created, status: 'inProgress');
    expect(await cachedIds(), [created.household.id]);
  });

  test('a watcher on the local id finds the move when the local row '
      'goes', () async {
    final created = await repo.create(name: 'HQ');
    final localId = created.household.id;
    final seen = <({List<String> ids, String? answer})>[];
    final sub = repo.watchHouseholds().listen(
      (households) => seen.add((
        ids: [for (final h in households) h.id],
        answer: repo.reconciledHouseholdId(localId),
      )),
    );
    addTearDown(sub.cancel);
    final rosters = <({int members, String? answer})>[];
    final roster = repo
        .watchMembers(localId)
        .listen(
          (members) => rosters.add((
            members: members.length,
            answer: repo.reconciledHouseholdId(localId),
          )),
        );
    addTearDown(roster.cancel);
    await pumpEventQueue();

    await hydrate(keyOf(created));
    await pumpEventQueue();

    // Never both copies, nor neither.
    expect(seen.map((s) => s.ids), everyElement(hasLength(1)));
    expect(seen.first.ids, [localId]);
    expect(seen.last.ids, [_kServerId]);
    expect(
      seen.where((s) => s.ids.single != localId).map((s) => s.answer),
      everyElement(_kServerId),
    );
    expect(rosters.last, (members: 0, answer: _kServerId));
  });

  group('a write that fails rolls all of it back', () {
    test('the op that will not close', () async {
      final created = await repo.create(name: 'HQ');
      final olderRosterTicket = repo.readTicket();
      queue.failsToComplete = true;

      await expectLater(hydrate(keyOf(created)), throwsStateError);

      await expectUnsettled(created);
      expect(await cachedIds(), [created.household.id]);

      // An older roster write still inserts the household and its members,
      // because the rolled-back settle did not leave tickets advanced.
      await hydrate(null, ticket: olderRosterTicket);
      expect(
        await cachedIds(),
        unorderedEquals([created.household.id, _kServerId]),
      );
    });

    test('the roster written after it', () async {
      final created = await repo.create(name: 'HQ');

      await expectLater(
        // A member of a household that isn't cached breaks its foreign key.
        hydrate(
          keyOf(created),
          roster: [
            ..._roster,
            _member('user-3', householdId: 'hh_none'),
          ],
        ),
        throwsA(anything),
      );

      await expectUnsettled(created);
      expect(await cachedIds(), [created.household.id]);

      // And the next page settles it.
      await hydrate(keyOf(created));
      expect(await cachedIds(), [_kServerId]);
      expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
    });
  });

  test('a settle that fails keeps a leave recorded while it ran', () async {
    // The leave is recorded as it is called, not in the settle's transaction,
    // so that transaction rolling back must not take it along.
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    final ticket = repo.readTicket();
    final hold = (reached: Completer<void>(), release: Completer<void>());
    queue
      ..failsToComplete = true
      ..hold = hold;
    final settling = expectLater(
      hydrate(keyOf(created), ticket: ticket),
      throwsStateError,
    );
    await hold.reached.future;
    final leaving = repo.removeCachedMember(_kServerId, _kUserId);
    hold.release.complete();
    await settling;
    await leaving;
    queue
      ..failsToComplete = false
      ..hold = null;

    // A page read before the leave does not bring the household back.
    await hydrate(keyOf(created), ticket: ticket);

    expect(
      (await repo.getHouseholds()).map((h) => h.id),
      [created.household.id],
    );
    await expectUnsettled(created);
  });

  test('a keyed page whose roster omits the caller does not settle the '
      'create', () async {
    final created = await repo.create(name: 'HQ');

    await hydrate(keyOf(created), roster: const []);

    await expectUnsettled(created);
    expect(await repo.getMembers(_kServerId), isEmpty);
    expect(
      (await repo.getHouseholds()).map((h) => h.id),
      [created.household.id],
    );
  });

  test("a page older than an edit of the server's copy settles the create "
      'and keeps the edit', () async {
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    final ticket = repo.readTicket();
    await repo.cacheHousehold(_server(name: 'Renamed'));

    await hydrate(keyOf(created), ticket: ticket);

    expect((await repo.getHouseholds()).single.name, 'Renamed');
    expect(await cachedIds(), [_kServerId]);
    expect(await statusOf(created), 'completed');
  });

  test("a page older than leaving the server's copy does not bring it back, "
      'and its create stays queued', () async {
    // Leaving and deleting both remove the user's own member row. Settling
    // would move the local copy's owner row onto the household they left.
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    final ticket = repo.readTicket();
    await repo.removeCachedMember(_kServerId, _kUserId);

    await hydrate(keyOf(created), ticket: ticket);

    expect(
      (await repo.getHouseholds()).map((h) => h.id),
      [created.household.id],
    );
    await expectUnsettled(created);
  });

  test("a retry answered after the user left the server's copy ends the "
      'create without bringing it back', () async {
    // The server answers a repeat with the household it made, and says nothing
    // of who is still in it.
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    await repo.removeCachedMember(_kServerId, _kUserId);
    await queue.claim(created.syncQueueId);
    final stale = repo.readTicket();

    await repo.reconcileCreatedHousehold(
      _server(),
      localId: created.household.id,
      completedSyncQueueId: created.syncQueueId,
    );

    expect(await repo.getHouseholds(), isEmpty);
    expect(await cachedIds(), [_kServerId]);
    expect(
      (await db.select(db.householdMembersTable).get()).map((m) => m.userId),
      [_kOtherUserId],
    );
    expect(await statusOf(created), 'completed');
    expect(repo.reconciledHouseholdId(created.household.id), _kServerId);
    expect(await storedMoves(), {created.household.id: _kServerId});

    // Joined again: the next page that lists it brings it back.
    await hydrate(keyOf(created), ticket: stale);
    expect((await repo.getHouseholds()).map((h) => h.id), [_kServerId]);
  });

  test("a server's copy with local changes waiting keeps them", () async {
    final created = await repo.create(name: 'HQ');
    await hydrate(null);
    await (db.update(
      db.householdsTable,
    )..where((t) => t.id.equals(_kServerId))).write(
      const HouseholdsTableCompanion(
        name: Value('Local edit'),
        isDirty: Value(true),
      ),
    );

    final write = await hydrate(keyOf(created));

    expect(write, HouseholdRosterWrite.held);
    expect((await repo.getHouseholds()).single.name, 'Local edit');
    expect(await statusOf(created), 'completed');
  });
}

/// The real queue, which can be made to fail as the create's op closes: the
/// last step of a settle.
class _Queue extends SyncQueueRepositoryImpl {
  _Queue(super._db, super._clock, {required super.userId});

  bool failsToComplete = false;

  /// Holds the close open: `reached` completes once the settle gets there,
  /// and it goes on when `release` does.
  ({Completer<void> reached, Completer<void> release})? hold;

  @override
  Future<void> markCompleted(String id) async {
    if (hold case (:final reached, :final release)) {
      reached.complete();
      await release.future;
    }
    if (failsToComplete) throw StateError('cannot complete $id');
    return super.markCompleted(id);
  }
}
