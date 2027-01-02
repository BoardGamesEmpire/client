import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/queued_discard.dart';
import 'package:drift_storage/src/repositories/watch_disposal.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// [HomeLayoutRepository] over the per-server database, for one user (#1369,
/// #1371).
///
/// The device copy is the user's `home_layouts` row, and the server's side is
/// their `home_layout_sync` row. Every read and write is keyed to [_userId],
/// so a scope built for one user cannot see or change another's layout. It
/// vends streams, so it takes [WatchDisposal]: the user-session scope closes
/// them with the rest, and after `onDispose()` every other call throws
/// [StateError].
///
/// What is stored may be foreign or garbled, since another build or a bad
/// write could have put it there. Reading never throws: see [_decode].
///
/// ## One transaction with the queue
///
/// [_syncQueue] must be backed by [_db] for each call's "one transaction" to
/// hold: the enqueue joins the transaction only when it writes to the same
/// database. `UserSessionScopeInstaller` wires the scope's own queue.
class HomeLayoutRepositoryImpl
    with WatchDisposal
    implements HomeLayoutRepository {
  /// `localNowUtc` injects the device clock for tests; production uses
  /// `DateTime.now().toUtc()`.
  HomeLayoutRepositoryImpl(
    this._db, {
    required this._userId,
    required this._syncQueue,
    this._localNowUtc = _systemNowUtc,
  });

  static DateTime _systemNowUtc() => DateTime.now().toUtc();

  final ServerDatabase _db;
  final String _userId;
  final SyncQueueRepository _syncQueue;

  /// The device's own clock, which stamps the queue's claims and so judges
  /// whether one still holds.
  final DateTime Function() _localNowUtc;

  /// The most layouts sent without an answer that are remembered.
  static const int _maxUnanswered = 20;

  @override
  String get disposedRepositoryName => 'HomeLayoutRepository';

  // ── What is known ───────────────────────────────────────────────────

  @override
  Stream<HomeLayouts> watch() => untilDisposed(
    () => _db
        // Either row may be missing, and one statement gives one snapshot of
        // both, so a read that stores a layout and the default together is
        // never heard in halves.
        .customSelect(
          'SELECT l.entries AS own, s.default_entries AS server_default, '
          's.ever_read AS ever_read, s.adoption AS adoption, '
          's.dropped AS dropped '
          'FROM (SELECT ? AS user_id) u '
          'LEFT JOIN home_layouts l ON l.user_id = u.user_id '
          'LEFT JOIN home_layout_sync s ON s.user_id = u.user_id',
          variables: [Variable.withString(_userId)],
          readsFrom: {_db.homeLayoutsTable, _db.homeLayoutSyncTable},
        )
        .watchSingle()
        .map(
          (row) => HomeLayouts(
            own: _decode(row.readNullable<String>('own')),
            serverDefault: _decode(row.readNullable<String>('server_default')),
            everRead: row.readNullable<bool>('ever_read') ?? false,
            adoption: row.readNullable<int>('adoption') ?? 0,
            dropped: row.readNullable<int>('dropped') ?? 0,
          ),
        )
        // Drift emits on every write to either table, to another user's row
        // or to one of these with nothing changed that this tells.
        .distinct(),
  );

  @override
  Future<int> readMark() async {
    checkNotDisposed();
    return _revisionOf(await _syncRow());
  }

  // ── Writes ──────────────────────────────────────────────────────────

  @override
  Future<QueuedHomeLayout?> save(
    HomeLayout? layout, {
    required int adoption,
  }) async {
    checkNotDisposed();
    final wanted = (layout?.entries.isEmpty ?? true) ? null : layout;
    // Before anything is written, so one that can't be kept changes nothing.
    final entries = _encode(wanted);
    return _db.transaction(() async {
      final sync = await _syncRow();
      if (_adoptionOf(sync) != adoption) return null;
      await _writeOwn(entries);
      final now = _localNowUtc();
      for (final older in await _outstanding()) {
        // One on its way keeps its place, for its answer to settle it: the
        // version to send this one with comes from that.
        if (!_holdsLiveClaim(older, now)) {
          await _syncQueue.markCompleted(older.id);
        }
      }
      final queued = await _enqueue(wanted);
      await _writeSync(
        HomeLayoutSyncTableCompanion(revision: Value(_revisionOf(sync) + 1)),
      );
      return queued;
    });
  }

  @override
  Future<QueuedHomeLayout?> recordRead(
    HomeLayoutRead read, {
    required int mark,
  }) async {
    checkNotDisposed();
    return _db.transaction(() async {
      final sync = await _syncRow();
      final heard = HomeLayoutSyncTableCompanion(
        defaultEntries: Value(_encode(read.serverDefault?.layout)),
        defaultVersion: Value(read.serverDefault?.version),
        everRead: const Value(true),
      );
      if (read.ownWithheld ||
          mark != _revisionOf(sync) ||
          (await _outstanding()).isNotEmpty) {
        await _writeSync(heard);
        return null;
      }

      final own = await _own();
      final neverSynced = own != null && sync?.serverVersion == null;
      if (neverSynced && read.own == null) {
        await _writeSync(heard);
        return _enqueue(own);
      }
      final replaced = own != read.own?.layout;
      if (replaced) await _writeOwn(_encode(read.own?.layout));
      await _writeSync(
        heard.copyWith(
          serverEntries: Value(_encode(read.own?.layout)),
          serverVersion: Value(read.own?.version),
          // With nothing left to send, this is what the server holds,
          // whichever of those sent before got there.
          unanswered: const Value(null),
          revision: Value(_revisionOf(sync) + 1),
          adoption: Value(_adoptionOf(sync) + (replaced ? 1 : 0)),
          dropped: Value(_droppedOf(sync) + (replaced && neverSynced ? 1 : 0)),
        ),
      );
      return null;
    });
  }

  // ── Sending ─────────────────────────────────────────────────────────

  @override
  Future<int?> beginSend(SaveHomeLayoutOperation op) async {
    checkNotDisposed();
    return _db.transaction(() async {
      final sync = await _syncRow();
      final sent = [
        // Sent again, it counts once, as the newest.
        for (final earlier in _unansweredOf(sync))
          if (earlier != op.layout) earlier,
        op.layout,
      ];
      await _writeSync(
        HomeLayoutSyncTableCompanion(
          unanswered: Value(
            jsonEncode([
              for (final layout in sent.skip(
                math.max(0, sent.length - _maxUnanswered),
              ))
                if (layout == null) null else encodeHomeLayout(layout),
            ]),
          ),
        ),
      );
      return sync?.serverVersion;
    });
  }

  @override
  Future<void> settleSaved(String entryId, VersionedHomeLayout? stored) async {
    checkNotDisposed();
    await _db.transaction(() async {
      final outstanding = await _outstanding();
      final at = outstanding.indexWhere((entry) => entry.id == entryId);
      if (at < 0) return;
      // The older ones too. One is there only when it failed just as this one
      // was saved, and it is moot now.
      for (final entry in outstanding.take(at + 1)) {
        await _syncQueue.markCompleted(entry.id);
      }
      final sync = await _syncRow();
      await _writeSync(
        _serverHolds(stored).copyWith(
          unanswered: const Value(null),
          revision: Value(_revisionOf(sync) + 1),
        ),
      );
    });
  }

  @override
  Future<bool> settleChanged(
    String entryId,
    VersionedHomeLayout? current, {
    required bool mayResend,
  }) async {
    checkNotDisposed();
    return _db.transaction(() async {
      final outstanding = await _outstanding();
      if (!outstanding.any((entry) => entry.id == entryId)) return false;
      final sync = await _syncRow();
      if (mayResend && _wasSentHere(current, sync)) {
        await _writeSync(_serverHolds(current));
        return true;
      }
      for (final entry in outstanding) {
        await _syncQueue.markCompleted(entry.id);
      }
      await _writeOwn(_encode(current?.layout));
      await _writeSync(
        _serverHolds(current).copyWith(
          unanswered: const Value(null),
          revision: Value(_revisionOf(sync) + 1),
          adoption: Value(_adoptionOf(sync) + 1),
          dropped: Value(_droppedOf(sync) + 1),
        ),
      );
      return false;
    });
  }

  @override
  Future<bool> settleOvertaken(String entryId) async {
    checkNotDisposed();
    return _db.transaction(() async {
      final outstanding = await _outstanding();
      final at = outstanding.indexWhere((entry) => entry.id == entryId);
      if (at < 0 || at == outstanding.length - 1) return false;
      await _syncQueue.markCompleted(entryId);
      return true;
    });
  }

  @override
  Future<bool> discardQueuedOp(String entryId) async {
    checkNotDisposed();
    return _db.transaction(() async {
      final queued = await readQueuedDiscard(
        _syncQueue,
        entryId,
        owns: (operation) => operation is SaveHomeLayoutOperation,
        refusal: 'is not a home layout change; its own repository discards it',
      );
      if (queued == null) return false;
      // Placed while the entry is still there to place.
      final outstanding = await _outstanding();
      final at = outstanding.indexWhere((entry) => entry.id == entryId);
      // Checked in the statement that deletes it: one another tab retried
      // since may be on its way to the server, so nothing is undone for it.
      if (!await _syncQueue.discardStuck(entryId)) return false;
      if (at < 0 || at < outstanding.length - 1) return true;

      final sync = await _syncRow();
      final older = at == 0 ? null : _operationOf(outstanding[at - 1]);
      await _writeOwn(
        older == null
            ? _encode(_decode(sync?.serverEntries))
            : _encode(older.layout),
      );
      await _writeSync(
        HomeLayoutSyncTableCompanion(
          revision: Value(_revisionOf(sync) + 1),
          adoption: Value(_adoptionOf(sync) + 1),
        ),
      );
      return true;
    });
  }

  // ── The device copy alone ───────────────────────────────────────────

  @override
  Stream<HomeLayout?> watchOwn() => untilDisposed(
    () =>
        (_db.select(_db.homeLayoutsTable)
              ..where((t) => t.userId.equals(_userId)))
            .watchSingleOrNull()
            .map((row) => _decode(row?.entries))
            // Drift emits on every write to the table, to another user's row
            // or to this one with the same layout, equal or not.
            .distinct(),
  );

  @override
  Future<void> write(HomeLayout layout) async {
    checkNotDisposed();
    if (layout.entries.isEmpty) return clear();
    await _writeOwn(_encode(layout));
  }

  @override
  Future<void> clear() async {
    checkNotDisposed();
    await _writeOwn(null);
  }

  // ── Helpers ─────────────────────────────────────────────────────────

  /// The user's home layout changes not yet settled, in queue order, stuck
  /// ones and ones this build can't read included.
  Future<List<SyncQueueEntry>> _outstanding() async => [
    for (final entry in await _syncQueue.getOutstandingEntries())
      if (SaveHomeLayoutOperation.isPayload(entry.payload)) entry,
  ];

  /// Whether [entry] is on its way to the server at [now]: claimed, and not
  /// longer ago than a claim holds. The queue's own rule
  /// ([SyncQueueRepository.claim]), on the clock that stamps its claims.
  static bool _holdsLiveClaim(SyncQueueEntry entry, DateTime now) {
    final claimed = entry.lastAttemptAt;
    return entry.status == SyncStatus.inProgress &&
        claimed != null &&
        !claimed.isBefore(now.subtract(SyncQueueEntry.claimLease));
  }

  /// [entry]'s op, or null for one this build can't read.
  static SaveHomeLayoutOperation? _operationOf(SyncQueueEntry entry) {
    try {
      return entry.operation as SaveHomeLayoutOperation;
    } on FormatException {
      return null;
    }
  }

  Future<QueuedHomeLayout> _enqueue(HomeLayout? layout) async {
    final operation = SaveHomeLayoutOperation(layout);
    final entry = await _syncQueue.enqueue(operation);
    return (entryId: entry.id, operation: operation);
  }

  /// Whether [current] is a layout sent from here with no answer since.
  ///
  /// No layout matches only "use the default". A layout with no entry this app
  /// accepts is still a layout, and not one this app sent.
  static bool _wasSentHere(
    VersionedHomeLayout? current,
    HomeLayoutSyncTableData? sync,
  ) {
    if (current != null && current.layout == null) return false;
    return _unansweredOf(sync).contains(current?.layout);
  }

  Future<HomeLayout?> _own() async {
    final row = await (_db.select(
      _db.homeLayoutsTable,
    )..where((t) => t.userId.equals(_userId))).getSingleOrNull();
    return _decode(row?.entries);
  }

  /// Makes [entries] the device copy, or, for null, deletes it.
  Future<void> _writeOwn(String? entries) async {
    if (entries == null) {
      await (_db.delete(
        _db.homeLayoutsTable,
      )..where((t) => t.userId.equals(_userId))).go();
      return;
    }
    await _db
        .into(_db.homeLayoutsTable)
        .insertOnConflictUpdate(
          HomeLayoutsTableCompanion.insert(userId: _userId, entries: entries),
        );
  }

  Future<HomeLayoutSyncTableData?> _syncRow() => (_db.select(
    _db.homeLayoutSyncTable,
  )..where((t) => t.userId.equals(_userId))).getSingleOrNull();

  /// Writes what [changes] holds, and leaves the rest of the row as it was.
  Future<void> _writeSync(HomeLayoutSyncTableCompanion changes) => _db
      .into(_db.homeLayoutSyncTable)
      .insertOnConflictUpdate(changes.copyWith(userId: Value(_userId)));

  static HomeLayoutSyncTableCompanion _serverHolds(
    VersionedHomeLayout? stored,
  ) => HomeLayoutSyncTableCompanion(
    serverEntries: Value(_encode(stored?.layout)),
    serverVersion: Value(stored?.version),
  );

  // A user with no row yet has none of these.
  static int _revisionOf(HomeLayoutSyncTableData? sync) => sync?.revision ?? 0;
  static int _adoptionOf(HomeLayoutSyncTableData? sync) => sync?.adoption ?? 0;
  static int _droppedOf(HomeLayoutSyncTableData? sync) => sync?.dropped ?? 0;

  /// The layouts sent with no answer yet, null for "use the default". One that
  /// can't be read is left out, so that it never passes for that.
  static List<HomeLayout?> _unansweredOf(HomeLayoutSyncTableData? sync) {
    final stored = _json(sync?.unanswered);
    return [
      if (stored is List<Object?>)
        for (final entries in stored)
          if (entries == null) null else ?decodeHomeLayout(entries),
    ];
  }

  /// [layout] as it is stored, or null for none.
  static String? _encode(HomeLayout? layout) =>
      layout == null ? null : jsonEncode(encodeHomeLayout(layout));

  /// The layout [stored] holds, or null when it holds none that make sense.
  /// Text that isn't JSON is none, and the rest is [decodeHomeLayout]'s to
  /// say, so nothing stored can throw.
  static HomeLayout? _decode(String? stored) => decodeHomeLayout(_json(stored));

  /// [stored] decoded, or null for none or for text that isn't JSON.
  static Object? _json(String? stored) {
    if (stored == null) return null;
    try {
      return jsonDecode(stored);
    } on FormatException {
      return null;
    }
  }
}
