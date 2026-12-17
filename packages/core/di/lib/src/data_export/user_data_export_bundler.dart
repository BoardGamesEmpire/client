import 'package:interfaces/orchestration.dart';
import 'package:interfaces/portability.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// Assembles the per-server user-data export bundle (GDPR Article 20,
/// #11).
///
/// Pure coordinator over the registered exporters: no file IO. Saving the
/// returned bundle is the platform's `UserDataExportSink` (#92), and the
/// screen that drives it is the `data_export` feature (#93). Merging a
/// server-side bundle is still #94.
///
/// ## Envelope
///
/// ```json
/// {
///   "schemaVersion": 1,
///   "bgeClientVersion": "0.1.0",
///   "exportedAt": "2026-05-17T19:33:00.000Z",
///   "serverId": "<bgeServerId>",
///   "serverName": "Example BGE",
///   "userId": "...",
///   "categories": { "gameCollection": { "entries": [] } }
/// }
/// ```
///
/// - `schemaVersion` versions the bundle *format*, independent of the
///   client version ([schemaVersion]).
/// - `bgeClientVersion` is the client's version: [BuildInfo.version], the
///   root-scope singleton read once at boot (#35).
/// - `exportedAt` is ISO-8601 UTC, from the injected `now` clock
///   (injectable for deterministic tests).
/// - `serverId` and `serverName` are the server-vended identity of the
///   *data controller*: [ServerIdentity.serverId] and
///   [ServerIdentity.name] from [ActiveServer.identity], NOT the
///   client-local [ActiveServer.serverId] key or the locally-editable
///   [ActiveServer.displayName] nickname. The export is a legal-rights
///   artifact, so its server identity must be the authoritative values,
///   not one the user can rename.
/// - `userId` is the signed-in user's id, from the cached per-server
///   session ([AuthRepository.getCachedSession]). Export requires an
///   authenticated session.
/// - Only exporters returning non-null appear under `categories`, in
///   registration order. [UserDataExportBundle.gaps] names the ones that
///   may lack something the server holds, and why.
///
/// ## Waiting
///
/// The exporters run side by side. Each may wait on the network, for a
/// bounded time of its own, so an export takes as long as the slowest of
/// them rather than all of them in turn (#91).
///
/// ## Failure semantics
///
/// Every foreseeable lower-layer failure is mapped into the sealed
/// [UserDataExportException] hierarchy that #93's UI switches on:
/// - No session → [ExportNotAuthenticatedException]: no cached session,
///   or no live [SessionLease] in the server's container. No exporter
///   runs before this gate passes.
/// - A session that ends while the exporters run, or that belongs to a
///   different user by the time they finish → also
///   [ExportNotAuthenticatedException], and no bundle. The session ends
///   when the lease taken at the start does, even where its cached
///   session survives, as a server switch leaves it. An exporter that
///   finds the user's scope already torn down answers `null`, which would
///   otherwise leave its category silently out of a bundle the screen
///   reports as saved.
/// - Either session read itself fails, as on a locked keychain →
///   [ExportSessionUnavailableException], wrapping the originating
///   failure with its stack trace preserved ([readExportSession]).
///
/// Anything outside these anticipated failures (including exporter
/// errors) propagates unchanged: a GDPR export must be complete or fail
/// legibly, so a failing exporter fails the whole bundle fast rather
/// than silently dropping a category. The others are not cancelled: their
/// answers are dropped.
class UserDataExportBundler {
  UserDataExportBundler({
    required this._registry,
    required this._buildInfo,
    this._now = _defaultNow,
  });

  /// Version of the bundle format itself, independent of the client
  /// version. Bump only on a breaking envelope-shape change.
  static const int schemaVersion = 1;

  static DateTime _defaultNow() => DateTime.now();

  final UserDataExportRegistry _registry;
  final BuildInfo _buildInfo;
  final DateTime Function() _now;

  /// Assembles the export bundle for [server].
  ///
  /// [refresh] is passed to every exporter, asking it to bring its cache
  /// up to date first.
  ///
  /// Throws a [UserDataExportException] for every anticipated failure
  /// (see the class doc's *Failure semantics*). Exporter failures
  /// propagate unchanged.
  Future<UserDataExportBundle> assemble(
    ActiveServer server, {
    bool refresh = false,
  }) async {
    final lease = _sessionLease(server);
    final session = await readExportSession(server);
    if (!lease.isLive) throw const ExportNotAuthenticatedException();

    // Side by side, since each may wait on the network. The results keep the
    // registration order, and a failure after the first is dropped.
    final exports = await Future.wait([
      for (final exporter in _registry.exporters)
        _export(exporter, server, refresh: refresh),
    ], eagerError: true);
    final categories = <String, Object?>{};
    final gaps = <String, UserDataExportGap>{};
    for (final (key, export) in exports) {
      if (export == null) continue;
      categories[key] = export.data;
      if (export.gap case final gap?) gaps[key] = gap;
    }

    // An exporter that found the user's scope torn down answered null;
    // only the session the export started in, still held by the same user,
    // vouches for the bundle. The lease catches a session that ended while
    // its cached session survives, as a server switch leaves it.
    final sessionAfter = await readExportSession(server);
    if (!lease.isLive || sessionAfter.user.id != session.user.id) {
      throw const ExportNotAuthenticatedException();
    }

    return UserDataExportBundle(
      json: <String, Object?>{
        'schemaVersion': schemaVersion,
        'bgeClientVersion': _buildInfo.version,
        'exportedAt': _now().toUtc().toIso8601String(),
        'serverId': server.identity.serverId,
        'serverName': server.identity.name,
        'userId': session.user.id,
        'categories': categories,
      },
      gaps: Map.unmodifiable(gaps),
    );
  }

  /// Runs [exporter], and names its answer with its key. `async`, so that one
  /// that throws before its first await fails like any other.
  static Future<(String, UserDataExport?)> _export(
    UserDataExporter exporter,
    ActiveServer server, {
    required bool refresh,
  }) async => (exporter.key, await exporter.export(server, refresh: refresh));

  /// The [SessionLease] of [server]'s open user session, taken when the
  /// export starts. Without one no session is open, so the lease reads as
  /// ended.
  static SessionLease _sessionLease(ActiveServer server) {
    final container = server.container;
    return container.isRegistered<SessionLease>()
        ? container.get<SessionLease>()
        : const _EndedSessionLease();
  }
}

/// The lease an export reads when no user session is open: ended from the
/// start.
final class _EndedSessionLease implements SessionLease {
  const _EndedSessionLease();

  @override
  bool get isLive => false;

  @override
  Future<void> get ended => Future<void>.value();
}
