import 'package:models/domain.dart';

import 'package:network_interface/src/paginated_result.dart';
import 'package:network_interface/src/plugin_refusal.dart';
import 'package:network_interface/src/plugin_remote_exception.dart';

/// Remote data source for the server's plugins (#238).
///
/// Server administration with no local copy: the plugin screens read through
/// this every time they open, and every change goes straight to the server.
///
/// Implementations run over a **per-server** authenticated transport: the
/// injected client carries the base URL and the session, and this interface
/// adds no auth handling of its own.
///
/// ## Wire contract
///
/// Backend `libs/api/plugin`, all under the `api` global prefix:
///
/// | Method | Path | Body |
/// |---|---|---|
/// | [fetchPage] | `GET /api/plugins` | `{ plugins: [...], pagination }` |
/// | [fetchOne] | `GET /api/plugins/:slug` | `{ plugin }` |
/// | [setEnabled] | `POST /api/plugins/:slug/enable` or `/disable` | `{ message, plugin }` |
/// | [setExecutionMode] | `PATCH /api/plugins/:slug/execution-mode` | `{ message, plugin }` |
///
/// Each change answers the plugin's database row, not an inventory entry, so
/// it returns nothing here and a caller reads the plugin again.
///
/// ## Who may call what
///
/// A server admin, and an API key scoped to it. No route says in advance what
/// the caller may do; the access report does, as the `Plugin` resource type.
///
/// ## Failure classification
///
/// Every transport failure is wrapped as a [PluginRemoteException]; callers
/// never see a raw transport error.
///
/// - [PluginRefusedException]: the API's envelope with a `code`, not
///   `retryable: true`, on a 4xx other than 403, 404 and 410. A code the
///   client has words for is one at any status.
/// - [PluginForbiddenException]: a 403 carrying the envelope.
/// - [PluginNotFoundException]: a 404 carrying the envelope, from a route
///   naming one plugin.
/// - [PluginUninstalledException]: a 410 carrying the envelope, from a route
///   naming one plugin.
/// - [PluginPermanentException]: any other 4xx, and a 2xx whose body can't be
///   read.
/// - [PluginTransientException]: no response, 401, 407, 408, 429, a 5xx whose
///   code has no words, a 403 or 404 without the envelope, a 404 from
///   [fetchPage] (a list route is never absent, so it is not deployed) and a
///   409 saying `retryable: true`.
///
/// A call that cannot produce a valid request throws [ArgumentError]
/// unwrapped.
abstract class PluginRemoteDataSource {
  /// The backend's `limit` ceiling. A larger limit is a 400, not clamped.
  static const int maxPageSize = 100;

  /// One page of the installed plugins. An uninstalled one is left out unless
  /// [includeUninstalled].
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = maxPageSize,
    bool includeUninstalled = false,
  });

  /// One installed plugin, with its features.
  ///
  /// Throws [PluginNotFoundException] when there is none with [slug], and
  /// [PluginUninstalledException] when it was uninstalled.
  Future<InstalledPlugin> fetchOne(String slug);

  /// Turns the plugin's Server switch on or off.
  Future<void> setEnabled(String slug, {required bool enabled});

  /// Chooses the mode the plugin runs in, or with a null [mode] leaves it to
  /// the server (#1267). It takes effect once the process that runs the plugin
  /// restarts.
  ///
  /// [PluginExecutionMode.unknown] throws [ArgumentError]. Throws
  /// [PluginRefusedException] with
  /// [PluginRefusalCode.executionModeUnsupported] for a plugin of a kind that
  /// can't run in a process of its own.
  Future<void> setExecutionMode(String slug, PluginExecutionMode? mode);
}
