import 'dart:convert';

import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/watch_disposal.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// [HomeLayoutRepository] over the per-server database, for one user (#1369).
///
/// Every read and write is keyed to [_userId], so a scope built for one user
/// cannot see or change another's layout. It vends a stream, so it takes
/// [WatchDisposal]: the user-session scope closes the stream with the rest,
/// and after `onDispose()` [write] and [clear] throw [StateError].
///
/// What is stored may be foreign or garbled, since another build or a bad
/// write could have put it there. Reading never throws: see [_decode].
class HomeLayoutRepositoryImpl
    with WatchDisposal
    implements HomeLayoutRepository {
  HomeLayoutRepositoryImpl(this._db, {required this._userId});

  final ServerDatabase _db;
  final String _userId;

  @override
  String get disposedRepositoryName => 'HomeLayoutRepository';

  @override
  Stream<HomeLayout?> watch() => untilDisposed(
    () =>
        (_db.select(_db.homeLayoutsTable)
              ..where((t) => t.userId.equals(_userId)))
            .watch()
            .map(
              (rows) => rows.isEmpty ? null : _decode(rows.single.entries),
            )
            // Drift emits on every write to the table, to another user's row
            // or to this one with the same layout, equal or not.
            .distinct(),
  );

  @override
  Future<void> write(HomeLayout layout) async {
    checkNotDisposed();
    if (layout.entries.isEmpty) return clear();
    await _db
        .into(_db.homeLayoutsTable)
        .insertOnConflictUpdate(
          HomeLayoutsTableCompanion.insert(
            userId: _userId,
            entries: jsonEncode(encodeHomeLayout(layout)),
          ),
        );
  }

  @override
  Future<void> clear() async {
    checkNotDisposed();
    await (_db.delete(
      _db.homeLayoutsTable,
    )..where((t) => t.userId.equals(_userId))).go();
  }

  /// The layout [stored] holds, or null when it holds none that make sense.
  /// Text that isn't JSON is none, and the rest is [decodeHomeLayout]'s to
  /// say, so nothing stored can throw.
  static HomeLayout? _decode(String stored) {
    final Object? decoded;
    try {
      decoded = jsonDecode(stored);
    } on FormatException {
      return null;
    }
    return decodeHomeLayout(decoded);
  }
}
