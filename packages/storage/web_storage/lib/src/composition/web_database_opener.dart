import 'package:drift/wasm.dart' show WasmStorageImplementation;
import 'package:web_storage/src/composition/web_database_exclusivity.dart';
import 'package:web_storage/src/composition/web_database_in_use.dart';
import 'package:web_storage/src/databases/wasm_executor_factory.dart';

/// An open web database, and the lock it is held under (#1111).
final class HeldWebDatabase {
  /// Wraps what [WebDatabaseOpener.open] answers.
  const HeldWebDatabase({
    required this.opening,
    required this.isHeld,
    required this.release,
  });

  /// The connection, and the storage the browser gave it.
  final WebDatabaseOpening opening;

  /// Whether a lock is held for [opening]. False where the storage needs
  /// none, and where the browser context has no Web Locks.
  final bool isHeld;

  /// Gives the lock back, once the database is closed. Does nothing when
  /// [isHeld] is false.
  final void Function() release;
}

/// Opens a server's web database, and holds the lock its storage needs
/// (#1111, #686).
///
/// It imports drift and `package:web` only, so a page compiled with
/// `dart compile js` can run the code the app runs, which `flutter test`
/// can't do for OPFS (#323).
///
/// ## One tab at a time on `unsafeIndexedDb` (#686)
///
/// On that storage each tab works on its own copy of the database, read once
/// when it opens, and writes its pages back over the other tabs'. Two tabs
/// open at once can lose one tab's writes, and the sync queue can send an op
/// twice or out of order. So when the open lands there, the tab must hold the
/// database (a [WebDatabaseExclusivity], Web Locks in production) before the
/// first query, and holds it until its owner gives it back.
///
/// A second tab waits up to the wait for the hold, long enough for a reloaded
/// page to outlast the page it replaces. If the other tab still holds it, the
/// second tab closes its connection, having read and written nothing, and
/// [open] throws [WebDatabaseInUse].
///
/// ## A shared hold on `sharedIndexedDb` (#1111)
///
/// That storage is safe for many tabs, so they hold the database shared, and
/// two ordinary tabs still open side by side. The shared hold keeps out only
/// a tab that holds the database exclusively.
///
/// OPFS storage and in-memory storage take no hold, and nor does a browser
/// context without Web Locks: those open as before.
final class WebDatabaseOpener {
  /// Creates the opener.
  ///
  /// `factory` opens the wasm database. `exclusivity` takes the hold,
  /// waiting up to `wait` for another tab to let go.
  const WebDatabaseOpener({
    this._factory = const WebWasmExecutorFactory(),
    this._exclusivity = const WebLocksDatabaseExclusivity(),
    this._wait = defaultWait,
  });

  /// How long a tab waits for another to let go of the database before it
  /// reports the database in use (#686). Long enough for a reload, whose old
  /// page may still hold it when the new one asks; short enough that a second
  /// tab hears soon.
  static const Duration defaultWait = Duration(seconds: 2);

  final WebWasmExecutorFactory _factory;
  final WebDatabaseExclusivity _exclusivity;
  final Duration _wait;

  /// Opens the database for [serverId], holding the lock its storage needs.
  ///
  /// Nothing has queried the database when this answers: the hold is taken
  /// before the first query, which is where the worker reads the stored file,
  /// so a tab refused here has read nothing and has no stale copy to write
  /// back (#686). That rests on drift offering `unsafeIndexedDb` only once its
  /// dedicated worker answered the probe (2.35.4): its in-page fallback reads
  /// the file during the open, before this hold.
  ///
  /// Throws [WebDatabaseInUse] when the database landed on IndexedDB and
  /// another tab holds it in a way that keeps this one out, after closing the
  /// connection.
  Future<HeldWebDatabase> open(String serverId) async {
    final opening = await _factory.serverDatabase(serverId);
    final databaseName = WebWasmExecutorFactory.databaseName(serverId);

    // Not from `persistence`: both OPFS modes are durable too, and they take
    // no hold.
    final mode = switch (opening.implementation) {
      WasmStorageImplementation.unsafeIndexedDb =>
        WebDatabaseHoldMode.exclusive,
      WasmStorageImplementation.sharedIndexedDb => WebDatabaseHoldMode.shared,
      WasmStorageImplementation.opfsShared ||
      WasmStorageImplementation.opfsLocks ||
      WasmStorageImplementation.inMemory => null,
    };
    if (mode == null) {
      return HeldWebDatabase(
        opening: opening,
        isHeld: false,
        release: _releaseNothing,
      );
    }

    switch (await _exclusivity.acquire(databaseName, wait: _wait, mode: mode)) {
      case WebDatabaseHeld(:final release):
        return HeldWebDatabase(
          opening: opening,
          isHeld: true,
          release: release,
        );
      case WebDatabaseHoldUnavailable():
        return HeldWebDatabase(
          opening: opening,
          isHeld: false,
          release: _releaseNothing,
        );
      case WebDatabaseHeldElsewhere():
        await closeUnused(opening);
        throw WebDatabaseInUse(databaseName);
    }
  }

  /// Closes the connection of an [opening] nothing has queried. Best-effort:
  /// the error that sent the caller here is the one that matters.
  static Future<void> closeUnused(WebDatabaseOpening opening) async {
    try {
      await opening.executor.close();
    } on Object catch (_) {
      // Nothing was read or written through it.
    }
  }

  static void _releaseNothing() {}
}
