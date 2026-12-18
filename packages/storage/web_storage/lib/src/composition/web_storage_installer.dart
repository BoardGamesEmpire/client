// The library is @experimental for its wire protocol; its API, this type
// included, is documented stable. drift/isolate.dart, the other export,
// needs dart:isolate.
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:drift_storage/drift_storage.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:sqlite3/common.dart' show SqliteException;
import 'package:storage_interface/storage_interface.dart'
    show SchemaDowngradeError;

import 'package:web_storage/src/composition/web_database_exclusivity.dart';
import 'package:web_storage/src/composition/web_database_in_use.dart';
import 'package:web_storage/src/composition/web_database_open_failure.dart';
import 'package:web_storage/src/composition/web_database_opener.dart';
import 'package:web_storage/src/databases/wasm_executor_factory.dart';

/// Reports how much persistence the browser gave this session (#288).
///
/// Mirrors `StorageScopeInstaller`'s `onRecovery` hook: the installer states
/// a fact about storage and the app layer decides what the user should be
/// told, so this package never reaches for a UI or a logger.
typedef WebStorageReport = void Function(WebDatabaseOpening opening);

/// Opens the web [ServerDatabase] and registers it into the server scope
/// (#288, #63).
///
/// The web counterpart of `StorageScopeInstaller`, and the same shape where
/// the shapes can be the same:
///
///   * the database is opened **inside** [install], not on first query, so a
///     browser that cannot provide storage fails while the bootstrap is
///     still the thing on screen;
///   * the database is registered as a singleton with a dispose hook, so the
///     scope owns its lifetime.
///
/// ## Why this is not a `ServerScopeInstaller`
///
/// Native's installers implement that interface because they are run by
/// `ServerContextImpl` over a `ServerConfig`. Web has neither: there is one
/// origin, fetched at bootstrap, and no persisted config to install against
/// (#96). Implementing the interface would mean accepting a `ServerConfig`
/// parameter that does not exist on this platform and could only be faked.
/// So this takes the [ServerIdentity] web actually has, and
/// `bootstrapWebServerScope` calls it through its storage seam.
///
/// A general web installer *tier* — the thing that would make this an
/// installer in the native sense — is #289's per-user scope primitive, and
/// is deliberately not built here.
///
/// ## Registrations
///
/// The [ServerDatabase], and the `UnsentChangesNoticeRepository` over it
/// (#142). `GameRepository` reads per user, so it is registered in the
/// user-session scope by `UserSessionScopeInstaller`, which web runs too
/// (#434).
///
/// ## No key, no recovery flow
///
/// `StorageScopeInstaller`'s one-shot key-loss recovery (delete key, delete
/// file, reopen, report) has no analogue here, because there is no key:
/// web databases are plaintext by decision (#63, documented at
/// [WebWasmExecutorFactory]). A corrupt web database is not a key mismatch
/// and must not be silently deleted, so nothing is deleted here. A database
/// that won't open throws [WebDatabaseOpenFailure]; deleting it is
/// `deleteServerDatabases`, behind a confirmation the app layer owns (#793).
///
/// ## Holding the database (#686, #1111)
///
/// A tab on IndexedDB holds the database, before its first query, until the
/// scope disposes it: exclusively on `unsafeIndexedDb`, where each tab works
/// on its own copy, and shared on `sharedIndexedDb`. A tab that would move
/// the database to OPFS takes it exclusively first, so no tab moves it under
/// another, and puts the move off where it can when another tab has it.
/// [WebDatabaseOpener] takes the hold and carries the reasoning; a tab that
/// finds the database held against it makes [install] throw
/// [WebDatabaseInUse].
class WebStorageInstaller {
  /// Creates the installer.
  ///
  /// `factory` opens the wasm database; `onReport` is the app layer's
  /// notification hook and may be null. `exclusivity` takes the hold on
  /// IndexedDB storage, waiting up to `exclusiveWait` for another tab to let
  /// go (#686).
  const WebStorageInstaller({
    this._factory = const WebWasmExecutorFactory(),
    this._onReport,
    this._exclusivity = const WebLocksDatabaseExclusivity(),
    this._exclusiveWait = defaultExclusiveWait,
  });

  /// How long a tab waits for another to let go of the database before it
  /// reports the database in use (#686). See [WebDatabaseOpener.defaultWait].
  static const Duration defaultExclusiveWait = WebDatabaseOpener.defaultWait;

  final WebWasmExecutorFactory _factory;
  final WebStorageReport? _onReport;
  final WebDatabaseExclusivity _exclusivity;
  final Duration _exclusiveWait;

  /// Opens the database for [identity]'s origin and registers it in
  /// [container], with the `UnsentChangesNoticeRepository` over it (#142).
  ///
  /// The database is keyed by [ServerIdentity.serverId] — the server-vended
  /// UUID, the same value the web scope keys everything else by. Web talks to
  /// one origin, so this is not about switching servers; it is about a
  /// redeployed origin (a genuinely different server behind the same URL) not
  /// silently inheriting the previous one's rows.
  ///
  /// Throws [WebDatabaseInUse] when another tab holds the database against
  /// this one (#686): the database landed on IndexedDB and the tab holds it,
  /// or another tab is moving it to OPFS, or this tab would move it there,
  /// can't put that off, and another has it open, in which case it opened
  /// nothing (#1111).
  Future<void> install(
    DependencyContainer container,
    ServerIdentity identity,
  ) async {
    final held = await WebDatabaseOpener(
      factory: _factory,
      exclusivity: _exclusivity,
      wait: _exclusiveWait,
    ).open(identity.serverId);
    final opening = held.opening;
    final release = held.release;
    // From here on, every way out gives the hold back.

    // WAL off (#288): sqlite3-wasm does not support it. Measured as a
    // silent no-op rather than a throw, so this is explicitness, not a
    // crash fix — see `BgeMigrationDefaults.applyStandardPragmas`.
    final ServerDatabase db;
    try {
      db = ServerDatabase(opening.executor, enableWriteAheadLog: false);
    } catch (_) {
      // Nothing was queried, so the connection closes like a refused one.
      await WebDatabaseOpener.closeUnused(opening);
      release();
      rethrow;
    }

    // Force the open (and therefore `onCreate`/migrations) here, for the
    // same reason the native installer does: drift would otherwise defer it
    // to an arbitrary first repository call, moving any failure out of
    // bootstrap and into a feature screen.
    try {
      await db.customSelect('SELECT 1').get();
    } catch (error, stackTrace) {
      await _safeClose(db);
      // Kept, the hold would lock this tab out of its own retry.
      release();
      // Typed so the app layer can tell a database that won't open, which
      // deleting it can fix, from any other failure (#793).
      //
      // A database saved by a newer app is one of those, and is carried as
      // the typed error, not as the worker's text (#55).
      final downgrade = _asSchemaDowngrade(error);
      if (downgrade != null) {
        Error.throwWithStackTrace(
          WebDatabaseOpenFailure(downgrade),
          stackTrace,
        );
      }
      if (_isStoredDataFault(error)) {
        Error.throwWithStackTrace(WebDatabaseOpenFailure(error), stackTrace);
      }
      rethrow;
    }

    // Registration is where ownership transfers, and it is guarded for the
    // same reason the open above is: between a successful open and a
    // successful register, nothing owns the database. A throw here — a
    // `ServerDatabase` already registered, a container already disposed —
    // would strand an open wasm database, holding its worker and its
    // IndexedDB connection, somewhere the caller cannot reach it: the
    // compensating `container.dispose()` in `bootstrapWebServerScope` fires
    // the dispose hooks the container *has*, and this one never landed.
    try {
      container
        ..registerSingleton<ServerDatabase>(
          db,
          // Released once the database is closed, so the next tab can't open
          // it while this one may still write. Closing only hangs up on the
          // worker, which goes on to run what it was already sent, so a held
          // database first settles those statements.
          dispose: (database) async {
            try {
              if (held.isHeld) {
                await _settle(database);
              }
              await database.close();
            } finally {
              release();
            }
          },
        )
        // Beside the database it reads, and inside this guard for the same
        // reason: a throw here must still close the database. It holds nothing
        // but the database, so it needs no dispose hook of its own (#142).
        ..registerSingleton<UnsentChangesNoticeRepository>(
          UnsentChangesNoticeRepositoryImpl(db),
        );
    } catch (_) {
      await _safeClose(db);
      release();
      rethrow;
    }

    // Reported after registration, and never allowed to fail the install.
    // A degraded-storage notice is not a failure — and the caller treats a
    // throw from here as one: `bootstrapWebServerScope` disposes the
    // container on any throw, which would close the database that had just
    // opened perfectly well. So a broken diagnostics hook is dropped, the
    // way web's bootstrap drops its secondary dispose failures (this
    // package has no logger of its own to report it to).
    try {
      _onReport?.call(opening);
    } on Object {
      // Intentionally ignored; see above.
    }
  }

  /// How long a dispose waits for the statements already sent to settle
  /// before it closes the database anyway.
  static const Duration _settleLimit = Duration(seconds: 5);

  /// Waits until the worker has run, and flushed to storage, every statement
  /// [database] already sent it (#686).
  ///
  /// The worker runs statements one at a time, in the order they arrive, and
  /// flushes each write before the next starts, so a query sent last finishes
  /// last. Best-effort: a query that fails or outlasts [_settleLimit] still
  /// lets the dispose close the database and give the hold back.
  static Future<void> _settle(ServerDatabase database) async {
    try {
      await database.customSelect('SELECT 1').get().timeout(_settleLimit);
    } on Object catch (_) {
      // The close below and the release after it matter more.
    }
  }

  /// Whether [error], raised by the forced open, is about the stored database
  /// rather than the engine (#793).
  ///
  /// The worker loads `sqlite3.wasm` and opens the storage lazily, on that
  /// first query, so a missing or blocked wasm asset, or storage the browser
  /// won't provide, fails there too, as a [DriftRemoteException]. Deleting
  /// the database can't fix those. A database fault is a [SqliteException]
  /// raised in the worker, which drift's shared worker sends back as its text
  /// (measured on 2.35.4; protocol v4 can send it typed, so both count). An
  /// error raised in this page, such as a [SqliteException] from a database
  /// hosted in the page, is about the stored database too.
  ///
  /// A `SchemaDowngradeError` from a migration is not decided here. The
  /// worker hosts the migration too, so it arrives as a
  /// [DriftRemoteException] whose cause is only the error's text, which this
  /// would call an engine fault. [_asSchemaDowngrade] reads it first (#55).
  static bool _isStoredDataFault(Object error) => switch (error) {
    DriftRemoteException(:final remoteCause) =>
      remoteCause is SqliteException ||
          '$remoteCause'.startsWith('SqliteException('),
    _ => true,
  };

  /// The [SchemaDowngradeError] [error] carries, or null when it is not one
  /// (#55).
  ///
  /// The worker sends an error raised while opening back as its text
  /// (measured on 2.35.4: a [DriftRemoteException] whose `remoteCause` is a
  /// `String`), so the cause's text is parsed. A typed error, as protocol v4
  /// can send or a migration hosted in the page raises, is taken as it is.
  /// Nested [DriftRemoteException]s are followed.
  static SchemaDowngradeError? _asSchemaDowngrade(Object error) {
    Object? cause = error;
    while (cause is DriftRemoteException) {
      cause = cause.remoteCause;
    }
    return switch (cause) {
      SchemaDowngradeError() => cause,
      // Read as text, as [_isStoredDataFault] reads a cause: a worker's
      // error comes back as its `toString`, whatever type the cause is.
      _ => SchemaDowngradeError.tryParse('$cause'),
    };
  }

  /// Closes a database whose open may have failed; drift can throw again from
  /// `close()` in that situation, which is irrelevant here.
  Future<void> _safeClose(ServerDatabase db) async {
    try {
      await db.close();
    } on Object catch (_) {
      // Best-effort: the executor never opened successfully.
    }
  }
}
