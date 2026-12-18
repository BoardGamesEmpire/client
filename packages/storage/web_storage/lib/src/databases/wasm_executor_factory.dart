import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:web/web.dart' as web;

import 'package:web_storage/src/databases/opfs_database_copy.dart';
import 'package:web_storage/src/databases/web_storage_persistence.dart';

/// The outcome of opening a web database: the executor, plus what kind of
/// storage the browser turned out to offer.
///
/// The diagnostics are part of the return value rather than a log line
/// because they are a decision input, not trivia: [persistence] of
/// [WebStoragePersistence.ephemeral] means this "database" forgets
/// everything on reload, and the app layer is entitled to say so.
final class WebDatabaseOpening {
  /// Wraps the results of one open.
  const WebDatabaseOpening({
    required this.executor,
    required this.implementation,
    required this.missingFeatures,
  });

  /// The connection to hand to a `ServerDatabase`.
  final QueryExecutor executor;

  /// The storage mechanism drift selected.
  final WasmStorageImplementation implementation;

  /// Browser features drift probed for and did not find.
  ///
  /// Non-empty is normal, not an error: it is why [implementation] is what
  /// it is. Under `flutter test --platform chrome`, for instance, OPFS is
  /// unavailable because the test server sends no cross-origin isolation
  /// headers and Chrome does not let a shared worker spawn a dedicated one.
  final Set<MissingBrowserFeature> missingFeatures;

  /// How much persistence [implementation] actually provides.
  WebStoragePersistence get persistence =>
      WebStoragePersistence.of(implementation);

  /// A one-line summary for a log sink or a diagnostics screen.
  String describe() =>
      '${implementation.name} (${persistence.name})'
      '${missingFeatures.isEmpty ? '' : ', missing: '
                '${missingFeatures.map((f) => f.name).join(', ')}'}';
}

/// The drift entry point [WebWasmExecutorFactory] calls, as a seam.
///
/// Matches [WasmDatabase.open]'s named parameters so production passes it
/// straight through, and a browser test can substitute a stub.
///
/// The stub is what makes the *degraded* paths testable at all. Which
/// implementation a real open lands on is the browser's decision, not the
/// test's — `unsafeIndexedDb` and `inMemory` in particular need a browser
/// missing features that Chrome under `flutter test` has. Substituting the
/// open lets those branches be asserted deterministically, while a separate
/// test still exercises the real thing end to end.
///
/// Note this is a *browser*-test seam, not a VM one: `package:drift/wasm.dart`
/// reaches `dart:js_interop`, so no VM suite can import this library at all.
typedef DriftWasmOpen = Future<WasmDatabaseResult> Function({
  required String databaseName,
  required Uri sqlite3Uri,
  required Uri driftWorkerUri,
  required bool moveExistingIndexedDbToOpfs,
});

/// The drift entry point [WebWasmExecutorFactory.opfsMove] calls, as a
/// seam, for the same reason as [DriftWasmOpen] (#1111): which storages a
/// browser offers and which databases it holds is its own business, and a
/// test has to make them up.
///
/// Matches [WasmDatabase.probe]'s named parameters.
typedef DriftWasmProbe = Future<WasmProbeResult> Function({
  required Uri sqlite3Uri,
  required Uri driftWorkerUri,
  required String databaseName,
});

/// What an open allowed to move a database to OPFS would do (#1111).
enum OpfsMove {
  /// Move nothing.
  none,

  /// Move it. An open not allowed to would use the database where it is, on
  /// `sharedIndexedDb`, which is safe alongside other tabs, so the move can
  /// wait for a later load.
  deferrable,

  /// Move it, and an open not allowed to isn't safe alongside another tab: it
  /// would land on `unsafeIndexedDb`, or take a leftover in OPFS, which may be
  /// another tab's unfinished copy, for the database.
  notDeferrable,
}

/// Opens drift/wasm databases for the browser (#288, #63).
///
/// The web counterpart of `EncryptedExecutorFactory`, and deliberately the
/// same shape: databases obtain their executor from a factory rather than
/// building one inline, so the storage choice, the asset URIs and the
/// diagnostics cannot be wired inconsistently or skipped.
///
/// It supplies a [QueryExecutor] and nothing else. Every database and
/// repository is shared, platform-neutral code in `drift_storage` (#287);
/// there is no web-specific query anywhere.
///
/// ## NO AT-REST ENCRYPTION ON WEB — divergence from #16 (#63)
///
/// Every native database is encrypted with SQLCipher, keyed per server from
/// the platform keychain. **Web databases are plaintext**, and that is a
/// decision, not an omission:
///
///   * the browser **origin sandbox** is the security boundary — OPFS and
///     IndexedDB are already origin-scoped, so another origin cannot read
///     this data;
///   * any key the page can read, **page-injected JavaScript can read too**,
///     so a key shipped to the browser protects against nothing that the
///     sandbox does not already cover;
///   * drift does publish an encrypted wasm build (`sqlite3mc.wasm`), so
///     this is a choice between available options —
///     `tool/fetch_web_assets.dart` fetches the plain `sqlite3.wasm` on
///     purpose.
///
/// Revisit only if the threat model changes: a shared-device deployment
/// where the browser profile itself is not trusted. Until then, do not
/// "fix" this by adding a key.
///
/// ## Storage implementation
///
/// [WasmDatabase.open] probes the browser and picks the most reliable
/// mechanism available — OPFS, then IndexedDB, then in-memory — and, when
/// [serverDatabase] is asked to move, migrates an existing IndexedDB database
/// to OPFS once the browser gains support. That last part is why this calls
/// `open` rather than driving `probe` + `WasmProbeResult.open` by hand for
/// finer control: a user whose browser improves should keep their data. The
/// flag is **not** drift's default; see `_openWithDrift` for why the default
/// would strand every existing user on IndexedDB.
///
/// The move is never on by default, because it deletes the IndexedDB copy,
/// and a tab still on that copy would lose what it writes after (#1111). So
/// the caller asks [opfsMove], takes the database's lock, and only then
/// opens with the move allowed. The check is one extra probe, about 20 ms and
/// an idle drift worker, and only while IndexedDB still has the database and
/// the page has OPFS: a database already on OPFS, a first run, or a server on
/// plain HTTP pays nothing.
///
/// Which mechanism a given browser actually reaches is a live question
/// rather than a settled one: Firefox is the only browser that can host the
/// database in a shared worker over OPFS today, and the other OPFS mode,
/// which Chromium can use, needs the page to be cross-origin isolated. The
/// dev proxy serves that locally, with
/// `Cross-Origin-Embedder-Policy: credentialless` so covers from hosts
/// without CORP still load, and production is to get the same headers from
/// the API server's static serving (backend#1502). Safari and plain-HTTP
/// self-hosting stay without it. Once a browser has moved its database to
/// OPFS under isolation, serving without isolation strands that data. See
/// #323 and #320.
///
/// What it does *not* do is decide whether the answer is good enough. That
/// is [WebDatabaseOpening.persistence], and the caller's call.
class WebWasmExecutorFactory {
  /// Creates the factory.
  ///
  /// `sqlite3Uri` and `driftWorkerUri` locate the two assets fetched by
  /// `melos run web:assets`. They default to bare filenames, resolved by the
  /// browser against the document — correct both for the app (assets sit in
  /// `apps/browser/web/`, served at the root) and for a browser test (assets
  /// sit beside the test in `test/`, which the test server serves at the
  /// root). Override them for a deployment that serves the app from a
  /// sub-path.
  ///
  /// `open` and `probe` are the drift entry points, injectable so a test can
  /// drive the factory's own logic without a browser.
  const WebWasmExecutorFactory({
    this._sqlite3Uri,
    this._driftWorkerUri,
    this._open,
    this._probe,
  });

  /// Where the `sqlite3.wasm` asset is fetched from when no override is given.
  static final Uri defaultSqlite3Uri = Uri.parse('sqlite3.wasm');

  /// Where the drift worker asset is fetched from when no override is given.
  static final Uri defaultDriftWorkerUri = Uri.parse('drift_worker.js');

  /// Prefix for every database name this factory produces.
  static const String databaseNamePrefix = 'bge_server';

  final Uri? _sqlite3Uri;
  final Uri? _driftWorkerUri;
  final DriftWasmOpen? _open;
  final DriftWasmProbe? _probe;

  /// Whether an open allowed to would move [serverId]'s database to OPFS, and
  /// whether the move can wait (#1111).
  ///
  /// It follows drift's own choice, `WasmDatabase.open`'s: the first database
  /// of this name that `existingDatabases` lists, in a storage with an
  /// implementation on offer, is the one drift opens. A move happens when that
  /// is the IndexedDB copy and the best storage on offer is OPFS. Moving
  /// copies it to OPFS and then deletes the IndexedDB copy, which a tab still
  /// on that copy would lose its later writes to, so the caller takes the
  /// database's lock before it allows the move.
  ///
  /// It is also a move when drift would open the OPFS copy, IndexedDB has the
  /// database too, and the OPFS copy is a zero-byte file. Drift's move
  /// creates that file before it writes it, so a move that failed or was cut
  /// short leaves one, and drift would open it as an empty database, with the
  /// rows still in IndexedDB. An open that is allowed to move, with the
  /// leftover removed first, finds them. A copy that holds data answers
  /// [OpfsMove.none], as nothing would move: which of two copies wins is not
  /// decided here (#1362).
  ///
  /// The move is [OpfsMove.deferrable] when drift would open the IndexedDB
  /// copy and a shared worker can host it, as the same choice then puts an open
  /// that moves nothing on `sharedIndexedDb`.
  ///
  /// A page without OPFS, as on plain HTTP, answers none at once: drift
  /// writes the copy from the page, so no move could succeed. Then IndexedDB
  /// is asked for the name, with `indexedDB.databases()`, and a database it
  /// doesn't list answers none without a probe. Where the browser has no
  /// `databases()` (Firefox before 126), or it fails, the probe decides. The
  /// probe costs about 20 ms and leaves an idle drift worker, which drift gives
  /// no way to close, and only a page with OPFS and a database still in
  /// IndexedDB pays it. A zero-byte leftover is read from OPFS besides, and
  /// only when drift would open that copy.
  Future<OpfsMove> opfsMove(String serverId) async {
    if (!hasOpfs) return OpfsMove.none;
    final name = databaseName(serverId);
    if (!await _indexedDbMayHold(name)) return OpfsMove.none;

    final probed = await (_probe ?? WasmDatabase.probe)(
      sqlite3Uri: _sqlite3Uri ?? defaultSqlite3Uri,
      driftWorkerUri: _driftWorkerUri ?? defaultDriftWorkerUri,
      databaseName: name,
    );

    // Drift's order, from `WasmDatabase.open`: the enum is ordered by
    // preference, and the first available storage is the one it opens on.
    final available = probed.availableStorages;
    if (available.isEmpty) return OpfsMove.none;
    final best = available.reduce((a, b) => a.index <= b.index ? a : b);

    // And `_selectExistingDatabase`: the first copy listed with a storage
    // that has an implementation on offer.
    final existing = [
      for (final (api, listed) in probed.existingDatabases)
        if (listed == name && _hasImplementation(available, api)) api,
    ];
    if (existing.isEmpty) return OpfsMove.none;
    if (existing.first == WebStorageApi.indexedDb) {
      if (best.storageApi != WebStorageApi.opfs) return OpfsMove.none;
      return available.contains(WasmStorageImplementation.sharedIndexedDb)
          ? OpfsMove.deferrable
          : OpfsMove.notDeferrable;
    }

    // Drift would open OPFS. That is only a move to make when IndexedDB has
    // the database as well, in a storage drift could open it from, and the
    // OPFS copy is a leftover.
    final isLeftover =
        existing.contains(WebStorageApi.indexedDb) &&
        await opfsDatabaseSize(name) == 0;
    return isLeftover ? OpfsMove.notDeferrable : OpfsMove.none;
  }

  /// The stamp of [serverId]'s copy in OPFS, or null when OPFS holds none with
  /// data in it (#1111). It changes when a tab moves the database there,
  /// whether or not a copy was there before.
  Future<OpfsDatabaseStamp?> opfsStamp(String serverId) =>
      opfsDatabaseStamp(databaseName(serverId));

  static bool _hasImplementation(
    List<WasmStorageImplementation> available,
    WebStorageApi api,
  ) => available.any((implementation) => implementation.storageApi == api);

  /// Whether IndexedDB lists [name], or can't say.
  static Future<bool> _indexedDbMayHold(String name) async {
    final indexedDb = web.window.indexedDB;
    if (!indexedDb.has('databases')) return true;
    try {
      final infos = (await indexedDb.databases().toDart).toDart;
      return infos.any((info) => info.name == name);
    } on Object catch (_) {
      return true;
    }
  }

  /// Opens the per-server database for [serverId].
  ///
  /// With [moveToOpfs], drift moves an IndexedDB database to OPFS when OPFS is
  /// the better storage on offer. Not by default: a move deletes the
  /// IndexedDB copy, so the caller asks for it only once it holds the
  /// database's exclusive lock (#1111), and the open then looks after what a
  /// move leaves in OPFS, which only the lock makes safe to do:
  ///
  ///   * Before the open, a zero-byte `database` is removed, after its size
  ///     is read again. It is what a move that failed or was cut short left
  ///     (see [opfsMove]). A copy that holds data is never removed
  ///     here, with or without a `meta` file: the OPFS storage never writes
  ///     one, so it says nothing of whether a copy is whole.
  ///   * Drift keeps the IndexedDB database when a move fails. If the open
  ///     lands on IndexedDB, the copy that move left in OPFS is removed too,
  ///     or the next load would open it, whole or not, ahead of the IndexedDB
  ///     copy this tab then wrote to. That removal is best-effort: nothing
  ///     can be done about a failure here that the open's caller could
  ///     answer, the tab is working on the IndexedDB copy, and an error would
  ///     only take it down. It is skipped when a copy that holds data was
  ///     there before the open, which this open didn't make. Which of the two
  ///     wins is #1362's to decide.
  ///
  /// Unlike the native factory this is `async` and returns an already-open
  /// connection rather than a `LazyDatabase`: the storage probe is itself
  /// asynchronous, and deferring it would move a browser-capability failure
  /// to an arbitrary first query. Same reasoning as the native installer's
  /// eager open, one layer down.
  Future<WebDatabaseOpening> serverDatabase(
    String serverId, {
    bool moveToOpfs = false,
  }) async {
    if (serverId.isEmpty) {
      throw ArgumentError.value(serverId, 'serverId', 'must not be empty');
    }
    final name = databaseName(serverId);

    var copyHadData = false;
    if (moveToOpfs) {
      final size = await opfsDatabaseSize(name);
      if (size == 0) await removeOpfsDatabase(name);
      copyHadData = size != null && size > 0;
    }

    final result = await (_open ?? _openWithDrift)(
      databaseName: name,
      sqlite3Uri: _sqlite3Uri ?? defaultSqlite3Uri,
      driftWorkerUri: _driftWorkerUri ?? defaultDriftWorkerUri,
      moveExistingIndexedDbToOpfs: moveToOpfs,
    );

    if (moveToOpfs &&
        !copyHadData &&
        result.chosenImplementation.storageApi == WebStorageApi.indexedDb) {
      try {
        await removeOpfsDatabase(name);
      } on Object catch (_) {
        // Best-effort, as above.
      }
    }

    return WebDatabaseOpening(
      executor: result.resolvedExecutor,
      implementation: result.chosenImplementation,
      missingFeatures: result.missingFeatures,
    );
  }

  /// The storage name for [serverId]'s database.
  ///
  /// Drift asks for "valid identifiers" here because the name becomes an
  /// OPFS directory and an IndexedDB database name, so anything outside
  /// `[A-Za-z0-9_]` is folded to `_` — `ServerIdentity.serverId` is a UUID,
  /// whose hyphens would otherwise land in a filesystem path.
  ///
  /// Visible (and stable) because it is effectively a storage location: a
  /// change here orphans every existing user's database.
  static String databaseName(String serverId) {
    final sanitized = serverId.replaceAll(RegExp('[^A-Za-z0-9_]'), '_');
    return '${databaseNamePrefix}_$sanitized';
  }

  static Future<WasmDatabaseResult> _openWithDrift({
    required String databaseName,
    required Uri sqlite3Uri,
    required Uri driftWorkerUri,
    required bool moveExistingIndexedDbToOpfs,
  }) {
    return WasmDatabase.open(
      databaseName: databaseName,
      sqlite3Uri: sqlite3Uri,
      driftWorkerUri: driftWorkerUri,
      // Drift defaults this to `false`, and the default is a trap for a
      // deployment that expects to reach OPFS later (#323): once an
      // IndexedDB database exists, `open` pins the storage API to whatever
      // that database already uses, so a browser that *gains* OPFS keeps
      // being served IndexedDB forever. Every existing user would have to
      // clear site data to benefit.
      //
      // So the caller sets it, but only while it holds the database's lock
      // (#1111): the move deletes the IndexedDB copy, which another tab
      // still on it would lose its later writes to. Drift attempts the move
      // and, on any failure, keeps using the IndexedDB database. It does not
      // undo the move: the OPFS file it created before writing stays, empty or
      // part-way, and `serverDatabase` clears it.
      moveExistingIndexedDbToOpfs: moveExistingIndexedDbToOpfs,
    );
  }
}
