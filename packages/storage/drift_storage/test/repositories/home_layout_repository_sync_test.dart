import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/home_layout_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

import '../support/fixed_clock.dart';

/// What the device keeps of a home layout and of the server's word on it
/// (#1371): one unsent change, and rules for which of the two stands.
void main() {
  late ServerDatabase db;
  late FixedClockService clock;
  late SyncQueueRepositoryImpl queue;
  late HomeLayoutRepositoryImpl layouts;

  /// A layout of one section, so that each letter is a different one.
  HomeLayout only(String name) => HomeLayout([HomeLayoutEntry('core.$name')]);
  final a = only('a');
  final b = only('b');
  final c = only('c');
  final d = only('d');
  final standard = only('standard');

  VersionedHomeLayout at(int version, HomeLayout? layout) =>
      VersionedHomeLayout(layout: layout, version: version);

  SyncQueueRepositoryImpl queueOf(String userId) => SyncQueueRepositoryImpl(
    db,
    clock,
    userId: userId,
    localNowUtc: clock.nowUtc,
  );

  HomeLayoutRepositoryImpl layoutsOf(
    String userId,
    SyncQueueRepositoryImpl queue,
  ) => HomeLayoutRepositoryImpl(
    db,
    userId: userId,
    syncQueue: queue,
    localNowUtc: clock.nowUtc,
  );

  setUp(() {
    db = inMemoryServerDatabase();
    clock = FixedClockService(DateTime.utc(2027, 1, 2, 12));
    queue = queueOf('a');
    layouts = layoutsOf('a', queue);
  });

  tearDown(() async {
    await layouts.onDispose();
    await queue.onDispose();
    await db.close();
  });

  Future<HomeLayouts> known() => layouts.watch().first;

  /// Saves [layout] over what the device holds now.
  Future<QueuedHomeLayout> save(HomeLayout? layout) async =>
      (await layouts.save(layout, adoption: (await known()).adoption))!;

  /// A layout saved on this device before home layouts were synced: its row
  /// alone, with nothing queued.
  Future<void> saveBeforeSync(HomeLayout layout) => db
      .into(db.homeLayoutsTable)
      .insert(
        HomeLayoutsTableCompanion.insert(
          userId: 'a',
          entries: jsonEncode(encodeHomeLayout(layout)),
        ),
      );

  Future<QueuedHomeLayout?> read({
    VersionedHomeLayout? own,
    VersionedHomeLayout? serverDefault,
    bool ownWithheld = false,
  }) async => layouts.recordRead(
    HomeLayoutRead(
      own: own,
      serverDefault: serverDefault,
      ownWithheld: ownWithheld,
    ),
    mark: await layouts.readMark(),
  );

  /// Each of the user's queued changes, in order: what it asks for, and how
  /// it stands.
  Future<List<(HomeLayout?, SyncStatus)>> changes() async => [
    for (final entry in await queue.getAllEntries())
      ((entry.operation as SaveHomeLayoutOperation).layout, entry.status),
  ];

  /// Claims and notes the attempt, as a sender does, and gives the version
  /// it would send.
  Future<int?> send(QueuedHomeLayout queued) async {
    expect(await queue.claim(queued.entryId), isTrue);
    return layouts.beginSend(queued.operation);
  }

  /// A send whose answer never came.
  Future<void> sendUnanswered(QueuedHomeLayout queued) async {
    await send(queued);
    await queue.release(queued.entryId);
  }

  /// Saves [layout], and the server takes it as [version].
  Future<void> saveAndLand(HomeLayout layout, int version) async {
    final queued = await save(layout);
    await send(queued);
    await layouts.settleSaved(queued.entryId, at(version, layout));
  }

  Future<void> park(QueuedHomeLayout queued) =>
      queue.park(queued.entryId, error: 'refused');

  Future<HomeLayoutSyncTableData?> syncRow([String userId = 'a']) => (db.select(
    db.homeLayoutSyncTable,
  )..where((t) => t.userId.equals(userId))).getSingleOrNull();

  /// All there is to know of the user's home layout here, to compare.
  Future<List<Object?>> everything() async => [
    await known(),
    await syncRow(),
    ...await changes(),
  ];

  group('watch', () {
    test('says nothing is known, then each thing as it is learned', () async {
      final seen = <HomeLayouts>[];
      final sub = layouts.watch().listen(seen.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();

      await read(serverDefault: at(3, standard));
      await pumpEventQueue();
      await save(a);
      await pumpEventQueue();

      expect(seen, [
        const HomeLayouts(),
        HomeLayouts(serverDefault: standard, everRead: true),
        HomeLayouts(own: a, serverDefault: standard, everRead: true),
      ]);
    });

    test('a layout saved before sync is known though nothing was ever read '
        '', () async {
      await saveBeforeSync(a);

      expect(await known(), HomeLayouts(own: a));
    });

    test('a read that changes nothing says nothing', () async {
      await read(own: at(1, a), serverDefault: at(2, standard));
      final seen = <HomeLayouts>[];
      final sub = layouts.watch().listen(seen.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();

      await read(own: at(1, a), serverDefault: at(2, standard));
      await pumpEventQueue();

      expect(seen, hasLength(1));
    });

    test('closes when disposed, and every other call throws', () async {
      final queued = await save(a);
      final done = expectLater(
        layouts.watch(),
        emitsInOrder([anything, emitsDone]),
      );
      await pumpEventQueue();

      await layouts.onDispose();

      await done;
      expect(await layouts.watch().toList(), isEmpty);
      for (final call in <Future<void> Function()>[
        () => layouts.save(b, adoption: 0),
        layouts.readMark,
        () => layouts.recordRead(const HomeLayoutRead(), mark: 0),
        () => layouts.beginSend(queued.operation),
        () => layouts.settleSaved(queued.entryId, null),
        () => layouts.settleChanged(queued.entryId, null, mayResend: true),
        () => layouts.settleOvertaken(queued.entryId),
        () => layouts.discardQueuedOp(queued.entryId),
      ]) {
        await expectLater(call, throwsStateError);
      }
    });
  });

  group('a save', () {
    test('writes the device copy and queues it', () async {
      final queued = await save(a);

      expect((await known()).own, a);
      expect(await changes(), [(a, SyncStatus.pending)]);
      final entry = (await queue.getAllEntries()).single;
      expect(queued.entryId, entry.id);
      expect(queued.operation.layout, a);
    });

    test('of none, or of a layout with no entries, is to use the default '
        '', () async {
      for (final none in [null, HomeLayout(const [])]) {
        await save(a);

        final queued = await save(none);

        expect(queued.operation.layout, isNull, reason: '$none');
        expect((await known()).own, isNull, reason: '$none');
        expect((await changes()).last, (null, SyncStatus.pending));
      }
    });

    test('of a layout that would not read back is refused, and nothing is '
        'written or queued', () async {
      await save(a);
      final before = await syncRow();

      await expectLater(
        save(
          HomeLayout(const [HomeLayoutEntry('core.b'), HomeLayoutEntry(' ')]),
        ),
        throwsArgumentError,
      );

      expect((await known()).own, a);
      expect(await changes(), [(a, SyncStatus.pending)]);
      expect(await syncRow(), before);
    });

    test('two saves before any send leave one op, holding the second '
        '', () async {
      await save(a);
      await save(b);

      expect(await changes(), [
        (a, SyncStatus.completed),
        (b, SyncStatus.pending),
      ]);
      expect((await known()).own, b);
    });

    test('a save while one is in flight waits behind it', () async {
      final first = await save(a);
      await send(first);

      final second = await save(b);

      expect(await changes(), [
        (a, SyncStatus.inProgress),
        (b, SyncStatus.pending),
      ]);
      expect(await queue.claim(second.entryId), isFalse);

      await layouts.settleSaved(first.entryId, at(4, a));

      // What the first one landed is not what the device holds now.
      expect((await known()).own, b);
      expect(await send(second), 4);
    });

    test('a save over a stuck one replaces it', () async {
      await park(await save(a));

      await save(b);

      expect(await changes(), [
        (a, SyncStatus.completed),
        (b, SyncStatus.pending),
      ]);
    });

    test('a save replaces one whose claim ran out, and not one whose claim '
        'still holds', () async {
      await send(await save(a));
      clock.current = clock.current.add(SyncQueueEntry.claimLease);
      await save(b);
      expect((await changes()).first, (a, SyncStatus.inProgress));

      clock.current = clock.current.add(const Duration(seconds: 1));
      await save(c);

      expect(await changes(), [
        (a, SyncStatus.completed),
        (b, SyncStatus.completed),
        (c, SyncStatus.pending),
      ]);
    });

    test('a save made on rows a layout from elsewhere has replaced is '
        'refused, and changes nothing', () async {
      await save(a).then((queued) async {
        await send(queued);
        await layouts.settleSaved(queued.entryId, at(1, a));
      });
      final before = (await known()).adoption;
      await read(own: at(2, b));
      final row = await syncRow();

      expect(await layouts.save(c, adoption: before), isNull);

      expect((await known()).own, b);
      expect(await changes(), [(a, SyncStatus.completed)]);
      expect(await syncRow(), row);
    });
  });

  group('a read', () {
    test("brings the user's layout and the default", () async {
      await read(own: at(5, a), serverDefault: at(6, standard));

      expect(
        await known(),
        HomeLayouts(
          own: a,
          serverDefault: standard,
          everRead: true,
          adoption: 1,
        ),
      );
    });

    test('of a server with neither says only that it was read', () async {
      await read();

      expect(await known(), const HomeLayouts(everRead: true));
      expect(await changes(), isEmpty);
    });

    test('a default that is gone is forgotten', () async {
      await read(serverDefault: at(6, standard));

      await read();

      expect((await known()).serverDefault, isNull);
    });

    test('a layout taken back on another device goes here too', () async {
      await saveAndLand(a, 1);

      await read();

      expect((await known()).own, isNull);
      expect((await known()).adoption, 1);
      expect((await known()).dropped, 0);
      expect(await changes(), [(a, SyncStatus.completed)]);
    });

    test('a read that started before a save and lands after it settled '
        'changes nothing', () async {
      await saveAndLand(a, 1);
      final mark = await layouts.readMark();
      await saveAndLand(b, 2);

      await layouts.recordRead(HomeLayoutRead(own: at(1, a)), mark: mark);

      expect((await known()).own, b);
      expect((await known()).adoption, 0);
      expect(await send(await save(c)), 2);
    });

    test('a read that started before a save changes nothing, whatever became '
        'of the change', () async {
      await saveAndLand(a, 1);
      final mark = await layouts.readMark();
      final queued = await save(b);
      await queue.discard(queued.entryId);

      await layouts.recordRead(HomeLayoutRead(own: at(1, a)), mark: mark);

      expect((await known()).own, b);
    });

    test('two reads from two tabs: the one that started first and lands '
        'last changes nothing', () async {
      final first = await layouts.readMark();
      final second = await layouts.readMark();

      await layouts.recordRead(HomeLayoutRead(own: at(2, b)), mark: second);
      await layouts.recordRead(HomeLayoutRead(own: at(1, a)), mark: first);

      expect((await known()).own, b);
      expect((await known()).adoption, 1);
      expect(await send(await save(c)), 2);
    });

    final unsent = <String, Future<void> Function(QueuedHomeLayout)>{
      'waiting': (_) async {},
      'on its way': send,
      'stuck': park,
    };
    for (final MapEntry(key: how, value: become) in unsent.entries) {
      test('a read never replaces a layout with an unsent change, one $how, '
          'but its default still lands', () async {
        await become(await save(a));
        final before = await changes();

        await read(own: at(7, b), serverDefault: at(8, standard));

        expect(
          await known(),
          HomeLayouts(own: a, serverDefault: standard, everRead: true),
        );
        expect(await changes(), before);
      });
    }

    test('the same layout with its keys reordered is not adopted', () async {
      HomeLayout shelf(String settings) =>
          HomeLayout([HomeLayoutEntry('core.shelf_1', settings: settings)]);
      await saveAndLand(shelf('{"count":5,"sort":{"by":"title"}}'), 1);

      await read(own: at(2, shelf('{"sort":{"by":"title"},"count":5}')));

      expect((await known()).adoption, 0);
      expect(
        (await known()).own!.entries.single.settings,
        '{"count":5,"sort":{"by":"title"}}',
      );
      expect(await send(await save(b)), 2);
    });

    test('a server layout with no valid entry leaves none here, and its '
        'version is the next base', () async {
      await saveAndLand(a, 1);

      await read(own: at(9, null));

      expect((await known()).own, isNull);
      expect((await known()).adoption, 1);
      expect(await send(await save(b)), 9);
    });

    test('a user whose own layout was withheld keeps the device copy, and '
        'the default lands', () async {
      await saveAndLand(a, 1);

      await read(ownWithheld: true, serverDefault: at(3, standard));

      expect(
        await known(),
        HomeLayouts(own: a, serverDefault: standard, everRead: true),
      );
      expect(await send(await save(b)), 1);
    });
  });

  group('a layout saved before sync', () {
    test('is queued when the server has none', () async {
      await saveBeforeSync(a);

      final queued = await read(serverDefault: at(3, standard));

      expect(queued!.operation.layout, a);
      expect((await queue.getAllEntries()).single.id, queued.entryId);
      expect(await changes(), [(a, SyncStatus.pending)]);
      expect(
        await known(),
        HomeLayouts(own: a, serverDefault: standard, everRead: true),
      );
      expect(await send(queued), isNull);

      // Another read, before it lands, doesn't queue it again.
      expect(await read(), isNull);
      expect(await changes(), hasLength(1));
    });

    test('is replaced when the server has one, which counts as a change '
        'dropped', () async {
      await saveBeforeSync(a);

      expect(await read(own: at(4, b)), isNull);

      expect(
        await known(),
        HomeLayouts(own: b, everRead: true, adoption: 1, dropped: 1),
      );
      expect(await changes(), isEmpty);
    });

    test('is kept, and nothing counts as dropped, when the server has the '
        'same', () async {
      await saveBeforeSync(a);

      expect(await read(own: at(4, a)), isNull);

      expect(await known(), HomeLayouts(own: a, everRead: true));
      expect(await changes(), isEmpty);
      expect(await send(await save(b)), 4);
    });

    test('waits while the server withholds whether there is one', () async {
      await saveBeforeSync(a);

      expect(await read(ownWithheld: true), isNull);

      expect((await known()).own, a);
      expect(await changes(), isEmpty);
    });

    test('that can not be read is none, and is not sent', () async {
      await db
          .into(db.homeLayoutsTable)
          .insert(
            HomeLayoutsTableCompanion.insert(userId: 'a', entries: '{oops'),
          );

      expect(await read(), isNull);

      expect(await known(), const HomeLayouts(everRead: true));
      expect(await changes(), isEmpty);
    });
  });

  group('a send', () {
    test('is made from the version the server last gave', () async {
      expect(await send(await save(a)), isNull);
      final [sent] = await queue.getAllEntries();
      await layouts.settleSaved(sent.id, at(7, a));

      final gone = await save(null);
      expect(await send(gone), 7);
      await layouts.settleSaved(gone.entryId, null);

      expect(await send(await save(b)), isNull);
    });

    test('that landed leaves the device copy, and the next base is its '
        'version', () async {
      await saveAndLand(a, 7);

      expect(await known(), HomeLayouts(own: a));
      expect(await changes(), [(a, SyncStatus.completed)]);
      expect(await send(await save(b)), 7);
    });

    test('that failed with a newer one behind it gives way, and what it sent '
        'is still known as ours', () async {
      await saveAndLand(c, 1);
      final first = await save(a);
      await send(first);
      final second = await save(b);

      expect(await layouts.settleOvertaken(first.entryId), isTrue);

      expect(await changes(), [
        (c, SyncStatus.completed),
        (a, SyncStatus.completed),
        (b, SyncStatus.pending),
      ]);
      expect(await known(), HomeLayouts(own: b));
      // The server may have taken it all the same, and its answer been lost.
      expect(await send(second), 1);
      expect(
        await layouts.settleChanged(second.entryId, at(2, a), mayResend: true),
        isTrue,
      );
    });

    test('that failed with none behind it is left to be recorded, and so is '
        'one settled already', () async {
      final first = await save(a);
      await send(first);
      final before = await everything();

      expect(await layouts.settleOvertaken(first.entryId), isFalse);
      expect(await layouts.settleOvertaken('no-such-entry'), isFalse);
      expect(await everything(), before);

      // Another tab's save, once the claim ran out.
      clock.current = clock.current.add(const Duration(hours: 1));
      await save(b);
      expect(await layouts.settleOvertaken(first.entryId), isFalse);
      expect((await changes()).last, (b, SyncStatus.pending));
    });

    test('an op parked while a newer one waited is completed when the newer '
        'one lands, and a read then adopts again', () async {
      final first = await save(a);
      await send(first);
      final second = await save(b);
      await park(first);
      await send(second);

      await layouts.settleSaved(second.entryId, at(2, b));

      expect(await changes(), [
        (a, SyncStatus.completed),
        (b, SyncStatus.completed),
      ]);
      await read(own: at(3, c));
      expect((await known()).own, c);
    });
  });

  group('a 409', () {
    test('from another device gives its layout, and the change is dropped '
        '', () async {
      final queued = await save(a);
      await send(queued);

      expect(
        await layouts.settleChanged(
          queued.entryId,
          at(5, b),
          mayResend: true,
        ),
        isFalse,
      );

      expect(await known(), HomeLayouts(own: b, adoption: 1, dropped: 1));
      expect(await changes(), [(a, SyncStatus.completed)]);
      expect(await send(await save(c)), 5);
    });

    test('from another device that took its layout back leaves none here '
        '', () async {
      await saveAndLand(a, 1);
      final queued = await save(b);
      await send(queued);

      expect(
        await layouts.settleChanged(queued.entryId, null, mayResend: true),
        isFalse,
      );

      expect((await known()).own, isNull);
      expect(await send(await save(c)), isNull);
    });

    test('also drops the change waiting behind', () async {
      final first = await save(a);
      await send(first);
      await save(b);

      await layouts.settleChanged(first.entryId, at(5, c), mayResend: true);

      expect(await known(), HomeLayouts(own: c, adoption: 1, dropped: 1));
      expect(await changes(), [
        (a, SyncStatus.completed),
        (b, SyncStatus.completed),
      ]);
    });

    test('after three unanswered sends, a 409 with any of them is ours '
        '', () async {
      for (final landed in [a, b, c]) {
        for (final layout in [a, b, c]) {
          await sendUnanswered(await save(layout));
        }
        final queued = await save(d);
        await send(queued);

        expect(
          await layouts.settleChanged(
            queued.entryId,
            at(5, landed),
            mayResend: true,
          ),
          isTrue,
          reason: '$landed',
        );

        // Nothing is settled, and what goes again goes over what landed.
        expect((await known()).own, d);
        expect((await known()).adoption, 0);
        expect((await changes()).last, (d, SyncStatus.inProgress));
        expect(await layouts.beginSend(queued.operation), 5);
        await layouts.settleSaved(queued.entryId, at(6, d));
      }
    });

    test('with no layout is ours after an unanswered use of the default '
        '', () async {
      await saveAndLand(a, 1);
      await sendUnanswered(await save(null));
      final queued = await save(b);
      expect(await send(queued), 1);

      expect(
        await layouts.settleChanged(queued.entryId, null, mayResend: true),
        isTrue,
      );

      expect(await layouts.beginSend(queued.operation), isNull);
    });

    test('whose layout has no valid entry does not match an unanswered use '
        'of the default', () async {
      await saveAndLand(a, 1);
      await sendUnanswered(await save(null));
      final queued = await save(b);
      await send(queued);

      expect(
        await layouts.settleChanged(
          queued.entryId,
          at(5, null),
          mayResend: true,
        ),
        isFalse,
      );
      expect((await known()).own, isNull);
      expect(await send(await save(c)), 5);
    });

    test('with no layout is not ours when none was asked for', () async {
      await sendUnanswered(await save(a));
      final queued = await save(b);
      await send(queued);

      expect(
        await layouts.settleChanged(queued.entryId, null, mayResend: true),
        isFalse,
      );
    });

    test('of a send that may not go again is never ours', () async {
      await sendUnanswered(await save(a));
      final queued = await save(b);
      await send(queued);

      expect(
        await layouts.settleChanged(
          queued.entryId,
          at(5, a),
          mayResend: false,
        ),
        isFalse,
      );

      expect((await known()).own, a);
      expect((await known()).dropped, 1);
    });

    test('with a layout sent before the last answer is not ours', () async {
      await sendUnanswered(await save(a));
      await saveAndLand(b, 2);
      final queued = await save(c);
      await send(queued);

      // Another device made the same layout since.
      expect(
        await layouts.settleChanged(
          queued.entryId,
          at(5, a),
          mayResend: true,
        ),
        isFalse,
      );
    });

    test('with a layout sent before a read that found another is not ours '
        '', () async {
      await saveAndLand(a, 1);
      final lost = await save(b);
      await sendUnanswered(lost);
      await park(lost);
      await layouts.discardQueuedOp(lost.entryId);
      // The read says that it never landed.
      await read(own: at(1, a));
      final queued = await save(c);
      await send(queued);

      // So this one is the same change, made again on another device.
      expect(
        await layouts.settleChanged(
          queued.entryId,
          at(5, b),
          mayResend: true,
        ),
        isFalse,
      );
      expect((await known()).own, b);
    });

    test('the newest 20 unanswered sends are known, one sent again counted '
        'once', () async {
      for (var i = 0; i < 20; i++) {
        final queued = await save(only('n$i'));
        await sendUnanswered(queued);
        await sendUnanswered(queued);
      }
      final queued = await save(d);

      Future<bool> isOurs(HomeLayout layout) => db
          .transaction(() async {
            final ours = await layouts.settleChanged(
              queued.entryId,
              at(5, layout),
              mayResend: true,
            );
            if (!ours) throw _Undo();
            return ours;
          })
          .onError<_Undo>((_, _) => false);

      expect(await isOurs(only('n0')), isTrue);

      await send(queued);

      expect(await isOurs(only('n0')), isFalse);
      expect(await isOurs(only('n1')), isTrue);
      expect(await isOurs(d), isTrue);
    });
  });

  group('an answer for an op another tab has replaced', () {
    /// One sent from this tab, whose claim ran out, so that another tab's
    /// save took its place. Gives the two.
    Future<(QueuedHomeLayout, QueuedHomeLayout)> replaced() async {
      await saveAndLand(a, 1);
      final first = await save(b);
      await send(first);
      clock.current = clock.current.add(
        SyncQueueEntry.claimLease + const Duration(seconds: 1),
      );
      return (first, await save(c));
    }

    test('changes nothing, and the 409 the new op then gets is ours '
        '', () async {
      final (first, second) = await replaced();
      final before = await everything();

      await layouts.settleSaved(first.entryId, at(2, b));

      expect(await everything(), before);
      expect(await send(second), 1);
      expect(
        await layouts.settleChanged(
          second.entryId,
          at(2, b),
          mayResend: true,
        ),
        isTrue,
      );
    });

    test('changes nothing when it is a 409', () async {
      final (first, _) = await replaced();
      final before = await everything();

      // Its own layout again, which would be ours for an op still going.
      for (final current in [at(2, d), at(2, b), null]) {
        expect(
          await layouts.settleChanged(first.entryId, current, mayResend: true),
          isFalse,
        );
        expect(await everything(), before);
      }
    });

    test('changes nothing once the op is gone', () async {
      await saveAndLand(a, 1);
      final before = (await known(), await syncRow());

      await layouts.settleSaved('no-such-entry', at(2, b));
      expect(
        await layouts.settleChanged(
          'no-such-entry',
          at(2, b),
          mayResend: true,
        ),
        isFalse,
      );

      expect((await known(), await syncRow()), before);
    });
  });

  group('discarding', () {
    test("a stuck op puts the server's layout back", () async {
      await saveAndLand(a, 1);
      final queued = await save(b);
      await park(queued);
      final mark = await layouts.readMark();

      expect(await layouts.discardQueuedOp(queued.entryId), isTrue);

      expect(await known(), HomeLayouts(own: a, adoption: 1));
      expect(await changes(), [(a, SyncStatus.completed)]);
      // A read already on its way may know less than the discard does.
      await layouts.recordRead(HomeLayoutRead(own: at(1, d)), mark: mark);
      expect((await known()).own, a);
    });

    test('a stuck op with no layout on the server leaves none', () async {
      final queued = await save(a);
      await park(queued);

      await layouts.discardQueuedOp(queued.entryId);

      expect((await known()).own, isNull);
    });

    test("a stuck use of the default puts the user's layout back", () async {
      await saveAndLand(a, 1);
      final queued = await save(null);
      await park(queued);

      await layouts.discardQueuedOp(queued.entryId);

      expect((await known()).own, a);
    });

    /// Two stuck at once: another tab saved the second between the first's
    /// refusal and its being recorded, and then that was refused too.
    Future<(QueuedHomeLayout, QueuedHomeLayout)> bothStuck() async {
      await saveAndLand(a, 1);
      final first = await save(b);
      await send(first);
      final second = await save(c);
      await park(first);
      await park(second);
      return (first, second);
    }

    test('a stuck op with a newer one waiting leaves the device copy alone '
        '', () async {
      final (first, _) = await bothStuck();
      final before = (await known(), await syncRow());

      expect(await layouts.discardQueuedOp(first.entryId), isTrue);

      expect((await known(), await syncRow()), before);
      expect(await changes(), [
        (a, SyncStatus.completed),
        (c, SyncStatus.failed),
      ]);
    });

    test('the newer of two stuck ops goes back to what the older one asks '
        'for, so that a retry of it leaves the device right', () async {
      final (first, second) = await bothStuck();

      expect(await layouts.discardQueuedOp(second.entryId), isTrue);
      expect(await known(), HomeLayouts(own: b, adoption: 1));

      await queue.retry(first.entryId);
      await send(first);
      await layouts.settleSaved(first.entryId, at(2, b));

      expect((await known()).own, b);
    });

    test('an op that is not stuck, or not there, does nothing', () async {
      await saveAndLand(a, 1);
      final queued = await save(b);

      expect(await layouts.discardQueuedOp(queued.entryId), isFalse);
      await send(queued);
      expect(await layouts.discardQueuedOp(queued.entryId), isFalse);
      expect(await layouts.discardQueuedOp('no-such-entry'), isFalse);

      expect(await known(), HomeLayouts(own: b));
      expect((await changes()).last, (b, SyncStatus.inProgress));
    });

    test("another repository's op is refused", () async {
      final entry = await queue.enqueue(
        const UpdateCollectionOperation(collectionId: 'gc', rating: 7),
      );
      await queue.park(entry.id, error: 'refused');

      await expectLater(
        layouts.discardQueuedOp(entry.id),
        throwsArgumentError,
      );

      expect(await queue.getEntry(entry.id), isNotNull);
    });
  });

  // Queued by a newer build, say: this one can't send it, but it is the
  // user's change all the same.
  group('a home layout op this build can not read', () {
    Future<String> queueUnreadable() async {
      final queued = await save(b);
      await (db.update(
        db.syncQueueTable,
      )..where((t) => t.id.equals(queued.entryId))).write(
        const SyncQueueTableCompanion(
          payload: Value('{"type":"save_home_layout","entries":"zip:x"}'),
        ),
      );
      return queued.entryId;
    }

    test('still keeps a read from replacing the layout, until a save takes '
        'its place', () async {
      await saveAndLand(a, 1);
      final id = await queueUnreadable();

      await read(own: at(2, c));
      expect((await known()).own, b);

      await save(d);
      expect((await queue.getEntry(id))!.status, SyncStatus.completed);
    });

    test("puts the server's layout back when it is discarded", () async {
      await saveAndLand(a, 1);
      final id = await queueUnreadable();
      await queue.park(id, error: 'unreadable');

      expect(await layouts.discardQueuedOp(id), isTrue);

      expect((await known()).own, a);
    });
  });

  test('garbled sync state reads as none, and never throws', () async {
    await db
        .into(db.homeLayoutSyncTable)
        .insert(
          HomeLayoutSyncTableCompanion.insert(
            userId: 'a',
            serverEntries: const Value('{oops'),
            serverVersion: const Value(4),
            defaultEntries: const Value('7'),
            unanswered: const Value('{"a":1}'),
          ),
        );
    expect(await known(), const HomeLayouts());

    final queued = await save(a);
    expect(await send(queued), 4);
    expect(
      await layouts.settleChanged(queued.entryId, null, mayResend: true),
      isFalse,
    );

    await db
        .update(db.homeLayoutSyncTable)
        .write(
          const HomeLayoutSyncTableCompanion(unanswered: Value('[7, {"a":1}]')),
        );
    final next = await save(b);
    await send(next);
    // What can't be read is no use of the default.
    expect(
      await layouts.settleChanged(next.entryId, null, mayResend: true),
      isFalse,
    );
  });

  test('another user on the device is untouched by each call', () async {
    await saveAndLand(a, 1);
    await read(own: at(1, a), serverDefault: at(3, standard));
    await sendUnanswered(await save(b));
    final before = await everything();

    final otherQueue = queueOf('b');
    final other = layoutsOf('b', otherQueue);
    addTearDown(other.onDispose);
    addTearDown(otherQueue.onDispose);
    Future<void> untouched(String by) async {
      expect(
        await everything(),
        before,
        reason: by,
      );
    }

    expect(await other.watch().first, const HomeLayouts());
    final first = (await other.save(c, adoption: 0))!;
    await untouched('save');
    await otherQueue.claim(first.entryId);
    expect(await other.beginSend(first.operation), isNull);
    await untouched('beginSend');
    await other.settleSaved(first.entryId, at(8, c));
    await untouched('settleSaved');
    await other.recordRead(
      HomeLayoutRead(own: at(9, d)),
      mark: await other.readMark(),
    );
    await untouched('recordRead');
    final second = (await other.save(c, adoption: 1))!;
    await other.settleChanged(second.entryId, at(10, d), mayResend: true);
    await untouched('settleChanged');
    final overtaken = (await other.save(a, adoption: 2))!;
    await otherQueue.claim(overtaken.entryId);
    final third = (await other.save(null, adoption: 2))!;
    expect(await other.settleOvertaken(overtaken.entryId), isTrue);
    await untouched('settleOvertaken');
    await otherQueue.park(third.entryId, error: 'refused');
    await other.discardQueuedOp(third.entryId);
    await untouched('discardQueuedOp');

    // Nor can either answer for the other's.
    final mine = (await queue.getAllEntries()).last;
    await other.settleSaved(mine.id, at(11, d));
    expect(
      await other.settleChanged(mine.id, at(11, d), mayResend: true),
      isFalse,
    );
    expect(await other.settleOvertaken(mine.id), isFalse);
    await queue.park(mine.id, error: 'refused');
    expect(await other.discardQueuedOp(mine.id), isFalse);
    expect((await known()).own, b);
  });

  test('the sync state keeps layouts as the JSON the server sends', () async {
    await read(
      own: at(
        2,
        HomeLayout(const [
          HomeLayoutEntry('core.shelf_1', settings: '{"count":5}'),
        ]),
      ),
      serverDefault: at(3, standard),
    );
    await send(await save(null));

    final row = (await syncRow())!;
    expect(jsonDecode(row.serverEntries!), [
      {
        'id': 'core.shelf_1',
        'hidden': false,
        'settings': {'count': 5},
      },
    ]);
    expect(row.serverVersion, 2);
    expect(jsonDecode(row.defaultEntries!), [
      {'id': 'core.standard', 'hidden': false},
    ]);
    expect(row.defaultVersion, 3);
    expect(jsonDecode(row.unanswered!), [null]);
  });
}

/// Rolls a transaction back.
class _Undo implements Exception {}
