// The page `check.mjs` serves and drives in real browser tabs (#323).
//
// It runs `WebDatabaseOpener`, the code the app runs to open its database
// (#1111), and shows it through `globalThis.bge`:
//
//   * `open()` answers the storage mode's name; `'IN USE'` when another tab
//     held the database for the whole wait; or `'GAVE WAY'` when this tab got
//     its hold and the opener refused the database anyway, as it does when
//     another tab moved it to OPFS meanwhile. Two answers, so a case can't
//     pass on a wait that ran out when it means the move check;
//   * `add(text)` inserts a row;
//   * `rows()` answers every row's text, comma-joined, in insertion order;
//   * `close()` settles, closes and gives the lock back, as the app does when
//     its scope is disposed.
//
// It imports the opener through `src/`, not through the `web_storage.dart`
// barrel: the barrel reaches Flutter through `drift_storage`, and
// `dart compile js` has no Flutter.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:drift/drift.dart';
import 'package:web_storage/src/composition/web_database_exclusivity.dart';
import 'package:web_storage/src/composition/web_database_in_use.dart';
import 'package:web_storage/src/composition/web_database_opener.dart';

const _serverId = 'browser-check';

/// One table of its own, made on first open, so a row written in one tab can
/// be read in another.
final class _CheckDatabase extends GeneratedDatabase {
  _CheckDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await customStatement(
        'CREATE TABLE rows (id INTEGER PRIMARY KEY, x TEXT)',
      );
    },
  );
}

/// The browser's Web Locks, noting whether the last request was granted.
final class _NotingExclusivity implements WebDatabaseExclusivity {
  final _locks = const WebLocksDatabaseExclusivity();

  /// Whether the last hold asked for was granted.
  bool lastGranted = false;

  @override
  Future<WebDatabaseHold> acquire(
    String databaseName, {
    required Duration wait,
    WebDatabaseHoldMode mode = WebDatabaseHoldMode.exclusive,
  }) async {
    final hold = await _locks.acquire(databaseName, wait: wait, mode: mode);
    lastGranted = hold is WebDatabaseHeld;
    return hold;
  }
}

HeldWebDatabase? _held;
_CheckDatabase? _database;

Future<String> _open() async {
  final exclusivity = _NotingExclusivity();
  try {
    final held = await WebDatabaseOpener(
      exclusivity: exclusivity,
    ).open(_serverId);
    final database = _CheckDatabase(held.opening.executor);
    try {
      // The first query, which runs `onCreate` and the migrations, as the
      // installer's forced open does.
      await database.customSelect('SELECT 1').get();
    } catch (_) {
      // Closed before the hold goes back, as the installer does, so no other
      // tab gets the database while this one is still connected to it.
      await _closeQuietly(database);
      held.release();
      rethrow;
    }
    _held = held;
    _database = database;
    return held.opening.implementation.name;
  } on WebDatabaseInUse {
    return exclusivity.lastGranted ? 'GAVE WAY' : 'IN USE';
  }
}

/// Closes a database whose first query failed, which is the error to report.
Future<void> _closeQuietly(_CheckDatabase database) async {
  try {
    await database.close();
  } on Object catch (_) {
    // Best-effort, as above.
  }
}

Future<void> _add(String text) async {
  await _database!.customInsert(
    'INSERT INTO rows (x) VALUES (?)',
    variables: [Variable<String>(text)],
  );
}

Future<String> _rows() async {
  final rows = await _database!
      .customSelect('SELECT x FROM rows ORDER BY id')
      .get();
  return rows.map((row) => row.read<String>('x')).join(',');
}

Future<void> _close() async {
  final database = _database;
  final held = _held;
  if (database == null || held == null) return;
  _database = null;
  _held = null;
  try {
    try {
      // Closing only hangs up on the worker, which goes on to run what it was
      // sent, so the last query settles first.
      await database.customSelect('SELECT 1').get();
    } finally {
      // Even when that failed: the hold goes back next, and no other tab may
      // get the database while this one is still connected to it.
      await database.close();
    }
  } finally {
    held.release();
  }
}

void main() {
  globalContext['bge'] = JSObject()
    ..['open'] = (() => _open().then((mode) => mode.toJS).toJS).toJS
    ..['add'] = ((JSString text) => _add(
      text.toDart,
    ).then((_) => null).toJS).toJS
    ..['rows'] = (() => _rows().then((rows) => rows.toJS).toJS).toJS
    ..['close'] = (() => _close().then((_) => null).toJS).toJS;
}
