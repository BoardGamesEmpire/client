import 'package:drift/wasm.dart' show WasmStorageImplementation;
import 'package:web_storage/src/composition/web_database_exclusivity.dart';
import 'package:web_storage/src/composition/web_database_in_use.dart';
import 'package:web_storage/src/databases/opfs_database_copy.dart';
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
/// two ordinary tabs still open side by side. What the shared hold is for is
/// a tab that finds OPFS available and would move the database there: it
/// asks for the exclusive hold, so it can tell that another tab has the
/// database open.
///
/// ## Moving to OPFS (#1111)
///
/// Drift can move an IndexedDB database to OPFS when the browser offers it,
/// which copies the data and deletes the IndexedDB copy. A tab still on that
/// copy would lose what it writes after the delete. So a tab that would move
/// it takes the exclusive hold first, which every tab on IndexedDB holds in
/// its own mode, and gives it back once the open is done.
///
/// If another tab has the database for the whole wait, the move is put off
/// when it can be ([OpfsMove.deferrable]): the tab opens without it, on
/// `sharedIndexedDb` under the shared hold, beside the other tab. So a move
/// that fails on every load, on a full disk say, doesn't keep every second tab
/// out. The move then waits for a load with no other tab open. Where it can't
/// be put off, as without a shared worker, the tab throws [WebDatabaseInUse];
/// it opens nothing and moves nothing.
///
/// No lock, no move: where Web Locks are missing or the request fails, the
/// open is not allowed to move, and the tab stays on IndexedDB for this load.
/// One case gets past that: with a zero-byte leftover in OPFS and no shared
/// worker, drift opens the leftover. OPFS needs a secure context, which has
/// Web Locks, so it takes a lock request that fails outright.
///
/// A move that fails, or a tab that goes mid-copy, leaves a file in OPFS that
/// drift would open as the database. Under the same hold,
/// [WebWasmExecutorFactory.serverDatabase] removes a zero-byte leftover
/// before the open and the copy a failed move made after it, and
/// [WebWasmExecutorFactory.opfsMove] counts a leftover as a move to
/// make. A failed move that lands on `sharedIndexedDb` gives the exclusive
/// hold back before it asks for the shared one, and another tab may move the
/// database in that gap. So this tab notes what OPFS holds before it gives the
/// exclusive hold back, looks again once the shared one is granted, and gives
/// way if a copy with data has appeared or been written over. IndexedDB can't
/// tell it: drift leaves this tab's connection to the old copy open when the
/// move fails, which holds the other tab's delete up, so the name stays listed.
/// A tab that put its move off looks again too, as the tab it waited for may
/// have been moving the database; it notes what OPFS holds before it waits.
///
/// So does a tab that moves nothing, as one that can't use OPFS does, beside
/// a cross-origin isolated tab that can. It opens before it asks for its hold,
/// so a tab that moves the database in that gap leaves it on a copy that is
/// gone, on `sharedIndexedDb` or `unsafeIndexedDb` alike. It notes what OPFS
/// holds before it opens. Where OPFS can't be read, it skips the check: a
/// browser context that can't read OPFS can't have moved the database there
/// either.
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
  /// A tab that would move the database to OPFS takes the exclusive hold
  /// first and gives it back after the open, unless the open lands on
  /// IndexedDB after all, where the hold is the one that mode needs (#1111). If
  /// another tab keeps that hold from it, it opens without moving where that is
  /// safe, waiting again for the shared hold if the other tab is moving.
  /// With no Web Locks, the tab moves nothing and stays on IndexedDB for this
  /// load, but for the case the class doc names: no lock, no move.
  ///
  /// Nothing has queried the database when this answers: the hold is taken
  /// before the first query, which is where the worker reads the stored file,
  /// so a tab refused here has read nothing and has no stale copy to write
  /// back (#686). That rests on drift offering `unsafeIndexedDb` only once its
  /// dedicated worker answered the probe (2.35.4): its in-page fallback reads
  /// the file during the open, before this hold.
  ///
  /// Throws [WebDatabaseInUse] when another tab holds the database against
  /// this one, after closing the connection if one was opened.
  Future<HeldWebDatabase> open(String serverId) async {
    final databaseName = WebWasmExecutorFactory.databaseName(serverId);

    final move = await _factory.opfsMove(serverId);
    var moving = move != OpfsMove.none;
    // What OPFS held before another tab could have moved the database there
    // without this one knowing, once [opfsRead]. Read again once the hold is
    // granted.
    OpfsDatabaseStamp? opfsBefore;
    var opfsRead = false;
    // The exclusive hold taken ahead of a move, until it is given back or
    // handed on as the database's own.
    void Function()? movingRelease;
    if (moving) {
      // Before the wait: the tab waited for may be moving the database.
      if (move == OpfsMove.deferrable) {
        opfsBefore = await _factory.opfsStamp(serverId);
        opfsRead = true;
      }
      switch (await _exclusivity.acquire(databaseName, wait: _wait)) {
        case WebDatabaseHeld(:final release):
          movingRelease = release;
        case WebDatabaseHoldUnavailable():
          moving = false;
        case WebDatabaseHeldElsewhere():
          if (move != OpfsMove.deferrable) {
            throw WebDatabaseInUse(databaseName);
          }
          moving = false;
      }
    }

    // An open that moves nothing asks for its hold only after it opens, and
    // another tab can move the database in that gap. Best-effort: where OPFS
    // can't be read, it opens as before.
    if (!moving && !opfsRead) {
      try {
        opfsBefore = await _factory.opfsStamp(serverId);
        opfsRead = true;
      } on Object catch (_) {
        // Nothing to compare with, so nothing is checked.
      }
    }

    final WebDatabaseOpening opening;
    try {
      opening = await _factory.serverDatabase(serverId, moveToOpfs: moving);
    } catch (_) {
      movingRelease?.call();
      rethrow;
    }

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

    // A move was tried, and failed, and the exclusive hold goes back before
    // the shared one is asked for, which is a gap: a tab queued for the
    // exclusive hold takes it, moves the database, and has it back by the time
    // the shared hold is granted. This tab is then on a copy that is gone, and
    // would hang at its first query. So what OPFS holds is read now, with the
    // hold still kept and this tab's own copying done, to be told from what
    // another tab moves there. `unsafeIndexedDb` keeps the exclusive hold, so
    // it has no gap.
    //
    // A tab that put its move off, or moved nothing, has a gap too, and read
    // OPFS before it.
    if (moving && mode == WebDatabaseHoldMode.shared) {
      try {
        opfsBefore = await _factory.opfsStamp(serverId);
        opfsRead = true;
      } catch (_) {
        await closeUnused(opening);
        movingRelease?.call();
        rethrow;
      }
    }

    // Kept only as the database's own hold, which a move that failed on
    // `unsafeIndexedDb` already has.
    if (movingRelease != null && mode != WebDatabaseHoldMode.exclusive) {
      movingRelease();
      movingRelease = null;
    }
    if (mode == null) {
      return HeldWebDatabase(
        opening: opening,
        isHeld: false,
        release: _releaseNothing,
      );
    }
    if (movingRelease != null) {
      return HeldWebDatabase(
        opening: opening,
        isHeld: true,
        release: movingRelease,
      );
    }

    switch (await _exclusivity.acquire(databaseName, wait: _wait, mode: mode)) {
      case WebDatabaseHeld(:final release):
        if (opfsRead) {
          try {
            final opfsNow = await _factory.opfsStamp(serverId);
            if (opfsNow != null && opfsNow != opfsBefore) {
              throw WebDatabaseInUse(databaseName);
            }
          } catch (_) {
            // Kept, the hold would shut this tab out of its own next move.
            await closeUnused(opening);
            release();
            rethrow;
          }
        }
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
