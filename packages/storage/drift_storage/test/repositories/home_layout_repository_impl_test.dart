import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/home_layout_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/fixed_clock.dart';

void main() {
  late ServerDatabase db;
  late HomeLayoutRepositoryImpl layouts;

  const stats = HomeLayoutEntry('core.stats');
  const newest = HomeLayoutEntry('core.newest_games', hidden: true);

  // Both of these read the device's clock, which judges a claim's lease.
  final clock = FixedClockService(DateTime.utc(2027, 1, 2, 12));

  SyncQueueRepositoryImpl queueOf(String userId) => SyncQueueRepositoryImpl(
    db,
    clock,
    userId: userId,
    localNowUtc: clock.nowUtc,
  );

  HomeLayoutRepositoryImpl layoutsOf(String userId) => HomeLayoutRepositoryImpl(
    db,
    userId: userId,
    syncQueue: queueOf(userId),
    localNowUtc: clock.nowUtc,
  );

  setUp(() {
    db = inMemoryServerDatabase();
    layouts = layoutsOf('a');
  });

  tearDown(() async {
    await layouts.onDispose();
    await db.close();
  });

  Future<void> insertRaw(String entries, {String userId = 'a'}) =>
      db.customInsert(
        'INSERT INTO home_layouts (user_id, entries) VALUES (?, ?)',
        variables: [Variable.withString(userId), Variable.withString(entries)],
      );

  Future<HomeLayout?> first() => layouts.watchOwn().first;

  Future<String> storedEntries({String userId = 'a'}) async {
    final row = await (db.select(
      db.homeLayoutsTable,
    )..where((t) => t.userId.equals(userId))).getSingle();
    return row.entries;
  }

  test('watch emits null with no layout, then each write', () async {
    final seen = <HomeLayout?>[];
    final sub = layouts.watchOwn().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await layouts.write(HomeLayout(const [stats, newest]));
    await pumpEventQueue();
    await layouts.write(HomeLayout(const [newest]));
    await pumpEventQueue();

    expect(seen, [
      null,
      HomeLayout(const [stats, newest]),
      HomeLayout(const [newest]),
    ]);
  });

  test('write replaces the whole layout', () async {
    await layouts.write(HomeLayout(const [stats, newest]));
    await layouts.write(HomeLayout(const [newest]));

    expect(await first(), HomeLayout(const [newest]));
  });

  test('a layout keeps its order and each entry its hidden flag', () async {
    await layouts.write(HomeLayout(const [newest, stats]));

    final read = await first();

    expect(read!.entries, [newest, stats]);
    expect(read.entries.first.hidden, isTrue);
  });

  test('clear goes back to null', () async {
    await layouts.write(HomeLayout(const [stats]));

    await layouts.clear();

    expect(await first(), isNull);
  });

  test('clear with nothing saved is fine', () async {
    await layouts.clear();

    expect(await first(), isNull);
  });

  test('another user on the same database reads only their own', () async {
    final other = layoutsOf('b');
    addTearDown(other.onDispose);

    await layouts.write(HomeLayout(const [stats]));

    expect(await other.watchOwn().first, isNull);
    await other.write(HomeLayout(const [newest]));
    expect(await first(), HomeLayout(const [stats]));
    expect(await other.watchOwn().first, HomeLayout(const [newest]));

    await other.clear();

    expect(await first(), HomeLayout(const [stats]));
    expect(await other.watchOwn().first, isNull);
  });

  test("another user's write emits nothing to this user's watch", () async {
    final other = layoutsOf('b');
    addTearDown(other.onDispose);
    final seen = <HomeLayout?>[];
    final sub = layouts.watchOwn().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await other.write(HomeLayout(const [stats]));
    await pumpEventQueue();

    expect(seen, [null]);
  });

  test('settings come back exactly as written', () async {
    const settings = '{"limit":5,"tags":["a","b"],"nested":{"on":true}}';
    await layouts.write(
      HomeLayout(const [HomeLayoutEntry('core.stats', settings: settings)]),
    );

    final read = await first();

    expect(read!.entries.single.settings, settings);
    for (final value in ['"text"', '7', '[1,2]', 'true']) {
      await layouts.write(
        HomeLayout([HomeLayoutEntry('core.stats', settings: value)]),
      );
      expect((await first())!.entries.single.settings, value);
    }
  });

  test(
    'an object settings value round-trips, nested in the stored text',
    () async {
      await layouts.write(
        HomeLayout(const [
          HomeLayoutEntry('core.stats', settings: '{"limit":5}'),
        ]),
      );

      expect((await first())!.entries.single.settings, '{"limit":5}');
      final stored = jsonDecode(await storedEntries()) as List<Object?>;
      expect(stored, [
        {
          'id': 'core.stats',
          'hidden': false,
          'settings': {'limit': 5},
        },
      ]);
    },
  );

  test("settings that aren't JSON text are refused, naming the entry, and "
      'what was saved stays', () async {
    await layouts.write(HomeLayout(const [stats]));
    final before = await storedEntries();

    await expectLater(
      layouts.write(
        HomeLayout(const [
          newest,
          HomeLayoutEntry('plugin.x.news', settings: 'not json'),
        ]),
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message.toString(),
          'message',
          contains('plugin.x.news'),
        ),
      ),
    );

    expect(await storedEntries(), before);
    expect(await first(), HomeLayout(const [stats]));
  });

  test('settings that would read back different are refused, and what was '
      'saved stays', () async {
    await layouts.write(HomeLayout(const [stats]));
    final before = await storedEntries();

    // JSON null reads back as none; the others read back in jsonEncode's
    // form, or, for a number too large for a double, which jsonDecode reads
    // as infinity, not at all. Accepting any of them would leave a layout
    // that reads back unequal to the one written.
    for (final settings in ['null', '{ "a": 1 }', ' 7', '1e2', '[1e401]']) {
      await expectLater(
        layouts.write(
          HomeLayout([HomeLayoutEntry('plugin.x.news', settings: settings)]),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message.toString(),
            'message',
            contains('plugin.x.news'),
          ),
        ),
        reason: settings,
      );
    }

    expect(await storedEntries(), before);
    expect(await first(), HomeLayout(const [stats]));
  });

  test("ids that wouldn't read back are refused, naming the entry, and what "
      'was saved stays', () async {
    await layouts.write(HomeLayout(const [stats]));
    final before = await storedEntries();

    // Reading drops a blank id and every entry after the first of an id, so
    // either would leave a layout that reads back short.
    final refused = <(HomeLayout, String)>[
      (HomeLayout(const [newest, HomeLayoutEntry('  ')]), 'blank'),
      (HomeLayout(const [HomeLayoutEntry('')]), 'blank'),
      (
        HomeLayout(const [
          HomeLayoutEntry('core.stats'),
          newest,
          HomeLayoutEntry('core.stats', hidden: true),
        ]),
        'core.stats',
      ),
    ];
    for (final (layout, named) in refused) {
      await expectLater(
        layouts.write(layout),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message.toString(),
            'message',
            contains(named),
          ),
        ),
        reason: '$layout',
      );
    }

    expect(await storedEntries(), before);
    expect(await first(), HomeLayout(const [stats]));
  });

  test('an entry without settings stores no settings key', () async {
    await layouts.write(HomeLayout(const [stats]));

    final stored = jsonDecode(await storedEntries()) as List<Object?>;

    expect(stored, [
      {'id': 'core.stats', 'hidden': false},
    ]);
  });

  // One row per test: a raw write invalidates no watch, and drift briefly
  // keeps a query's last result, so a second read in the same test could see
  // the first row again.
  for (final stored in ['{oops', '{"id":1}', '"text"', '']) {
    test("a row that isn't a JSON array reads as null: '$stored'", () async {
      await insertRaw(stored);
      expect(await first(), isNull);
    });
  }

  test('bad entries are dropped', () async {
    await insertRaw(
      jsonEncode([
        null,
        42,
        's',
        {'id': ''},
        {'id': '  '},
        {'id': 7},
        {'id': 'core.stats', 'hidden': 'yes'},
        {'id': 'core.newest_games', 'hidden': null},
        {'id': 'core.stats'},
      ]),
    );

    expect((await first())!.entries, [const HomeLayoutEntry('core.stats')]);
  });

  test('an absent hidden reads as false and a stored one is kept', () async {
    await insertRaw(
      jsonEncode([
        {'id': 'core.stats'},
        {'id': 'core.newest_games', 'hidden': true},
      ]),
    );

    expect((await first())!.entries, [
      const HomeLayoutEntry('core.stats'),
      const HomeLayoutEntry('core.newest_games', hidden: true),
    ]);
  });

  test('settings that are absent or null read as none, and any other '
      'value is kept as its JSON', () async {
    await insertRaw(
      jsonEncode([
        {'id': 'a'},
        {'id': 'b', 'settings': null},
        {'id': 'c', 'settings': 'text'},
        {'id': 'd', 'settings': 3},
        {
          'id': 'e',
          'settings': {'k': 1},
        },
        {
          'id': 'f',
          'settings': [1, 2],
        },
      ]),
    );

    expect((await first())!.entries, const [
      HomeLayoutEntry('a'),
      HomeLayoutEntry('b'),
      HomeLayoutEntry('c', settings: '"text"'),
      HomeLayoutEntry('d', settings: '3'),
      HomeLayoutEntry('e', settings: '{"k":1}'),
      HomeLayoutEntry('f', settings: '[1,2]'),
    ]);
  });

  test('an unknown id is kept', () async {
    await insertRaw(
      jsonEncode([
        {'id': 'plugin.x.y'},
        {'id': 'core.stats'},
      ]),
    );

    expect((await first())!.entries.map((e) => e.id), [
      'plugin.x.y',
      'core.stats',
    ]);
  });

  test('a row whose entries are all bad reads as null', () async {
    await insertRaw(
      jsonEncode([
        {'bad': 1},
      ]),
    );

    expect(await first(), isNull);
  });

  test('an empty stored array reads as null', () async {
    await insertRaw('[]');

    expect(await first(), isNull);
  });

  test('an entry whose settings can not be encoded again is dropped, and '
      'claims no id', () async {
    // Written by hand: jsonDecode reads 1e401 as infinity, which jsonEncode
    // refuses, so no encoder writes it.
    await insertRaw(
      '[{"id":"core.stats","settings":[1e401]},'
      '{"id":"core.newest_games"},'
      '{"id":"core.stats","hidden":true}]',
    );

    expect((await first())!.entries, [
      const HomeLayoutEntry('core.newest_games'),
      const HomeLayoutEntry('core.stats', hidden: true),
    ]);
  });

  test('a duplicate id keeps its first entry', () async {
    await insertRaw(
      jsonEncode([
        {'id': 'core.stats', 'hidden': true},
        {'id': 'core.newest_games'},
        {'id': 'core.stats', 'hidden': false},
      ]),
    );

    expect((await first())!.entries, [
      const HomeLayoutEntry('core.stats', hidden: true),
      const HomeLayoutEntry('core.newest_games'),
    ]);
  });

  test('writing an empty layout clears it', () async {
    await layouts.write(HomeLayout(const [stats]));

    await layouts.write(HomeLayout(const []));

    expect(await first(), isNull);
    final rows = await db.select(db.homeLayoutsTable).get();
    expect(rows, isEmpty);
  });

  test('writing an empty layout with none saved keeps no row', () async {
    await layouts.write(HomeLayout(const []));

    expect(await db.select(db.homeLayoutsTable).get(), isEmpty);
  });

  test('a write of the same layout emits nothing new', () async {
    final seen = <HomeLayout?>[];
    final sub = layouts.watchOwn().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await layouts.write(HomeLayout(const [stats]));
    await pumpEventQueue();
    await layouts.write(HomeLayout(const [stats]));
    await pumpEventQueue();

    expect(seen, [
      null,
      HomeLayout(const [stats]),
    ]);
  });

  test('a read of a garbled row, then a good write, emits the write', () async {
    await insertRaw('{oops');
    final seen = <HomeLayout?>[];
    final sub = layouts.watchOwn().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await layouts.write(HomeLayout(const [stats]));
    await pumpEventQueue();

    expect(seen, [
      null,
      HomeLayout(const [stats]),
    ]);
  });

  test(
    'after dispose, write and clear throw StateError and watch closes',
    () async {
      await layouts.onDispose();

      await expectLater(
        layouts.write(HomeLayout(const [stats])),
        throwsStateError,
      );
      await expectLater(layouts.clear(), throwsStateError);
      expect(await layouts.watchOwn().toList(), isEmpty);
    },
  );

  test('dispose closes a stream already being watched', () async {
    final done = Completer<void>();
    final sub = layouts.watchOwn().listen((_) {}, onDone: done.complete);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await layouts.onDispose();

    await done.future.timeout(const Duration(seconds: 5));
  });
}
