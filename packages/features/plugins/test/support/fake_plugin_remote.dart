import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A [PluginRemoteDataSource] whose every answer the test scripts.
///
/// Each method records its call in [calls] and then runs the matching
/// handler. An unscripted call throws [StateError], so a test can't pass by
/// reaching a route it never meant to.
class FakePluginRemote implements PluginRemoteDataSource {
  final List<String> calls = [];

  Future<PaginatedResult<InstalledPlugin>> Function(
    int page, {
    required bool includeUninstalled,
  })?
  onFetchPage;
  Future<InstalledPlugin> Function(String slug)? onFetchOne;
  Future<void> Function(String slug, {required bool enabled})? onSetEnabled;
  Future<void> Function(String slug, PluginExecutionMode? mode)?
  onSetExecutionMode;

  /// Answers every list read with [rows] on one page, an uninstalled one only
  /// when the read asks for them, as the server does.
  void listing(List<InstalledPlugin> rows) =>
      onFetchPage = (page, {required includeUninstalled}) async => pageOf([
        for (final row in rows)
          if (includeUninstalled || row.uninstalledAt == null) row,
      ]);

  @override
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
    bool includeUninstalled = false,
  }) {
    calls.add('fetchPage($page, $includeUninstalled)');
    return _run(onFetchPage, 'fetchPage')(
      page,
      includeUninstalled: includeUninstalled,
    );
  }

  @override
  Future<InstalledPlugin> fetchOne(String slug) {
    calls.add('fetchOne($slug)');
    return _run(onFetchOne, 'fetchOne')(slug);
  }

  @override
  Future<void> setEnabled(String slug, {required bool enabled}) {
    calls.add('setEnabled($slug, $enabled)');
    return _run(onSetEnabled, 'setEnabled')(slug, enabled: enabled);
  }

  @override
  Future<void> setExecutionMode(String slug, PluginExecutionMode? mode) {
    calls.add('setExecutionMode($slug, ${mode?.name})');
    return _run(onSetExecutionMode, 'setExecutionMode')(slug, mode);
  }

  static T _run<T>(T? handler, String name) =>
      handler ?? (throw StateError('unscripted call: $name'));
}

PaginatedResult<InstalledPlugin> pageOf(
  List<InstalledPlugin> rows, {
  bool hasMore = false,
}) => PaginatedResult(
  items: rows,
  meta: PaginationMeta(
    page: 1,
    limit: PluginRemoteDataSource.maxPageSize,
    total: rows.length,
    totalPages: 1,
    hasMore: hasMore,
  ),
);

/// A switched-on plugin, with what a test varies.
InstalledPlugin plugin(
  String slug, {
  String? displayName = 'BoardGameGeek',
  String? description = 'Game data from BoardGameGeek',
  PluginCategory category = PluginCategory.dataGateway,
  PluginScope scope = PluginScope.server,
  bool enabled = true,
  PluginUnitState? state,
  bool manifestUnreadable = false,
  bool restartRequired = false,
  List<PluginProcessRole> roles = const [],
  DateTime? uninstalledAt,
  String? pendingVersion,
  bool needsServerSettings = false,
  PluginConsentStanding consent = const PluginConsentStanding(),
  List<PluginFeature> features = const [],
  PluginExecutionMode effectiveMode = PluginExecutionMode.separateProcess,
  PluginExecutionMode? requestedMode,
  PluginExecutionMode? overrideMode,
  List<PluginNotRunning> notRunning = const [],
  PluginProvenance provenance = const PluginProvenance(
    sha256: 'abc123',
    url: 'https://plugins.example.com/bgg.tgz',
  ),
}) => InstalledPlugin(
  id: 'id-$slug',
  slug: slug,
  category: category,
  scope: scope,
  version: '1.2.0',
  enabled: enabled,
  installedAt: DateTime.utc(2026, 12),
  provenance: provenance,
  standing: PluginUnitStanding(
    state: state ?? (enabled ? PluginUnitState.on : PluginUnitState.off),
    dormancy: needsServerSettings ? PluginDormancy.needsConfiguration : null,
    consent: consent,
  ),
  displayName: displayName,
  description: description,
  manifestUnreadable: manifestUnreadable,
  restartRequired: restartRequired,
  restartProcessRoles: roles,
  uninstalledAt: uninstalledAt,
  pendingVersion: pendingVersion,
  features: features,
  effectiveMode: effectiveMode,
  requestedMode: requestedMode,
  overrideMode: overrideMode,
  notRunning: notRunning,
);

/// The session's answer for plugins: [read] and [manage], nothing else.
CallerAccess pluginAccess({
  AccessExtent read = AccessExtent.all,
  AccessExtent manage = AccessExtent.all,
}) => CallerAccess.known({
  ResourceType.plugin: ResourceAccess(
    create: AccessExtent.none,
    read: read,
    update: AccessExtent.none,
    delete: AccessExtent.none,
    manage: manage,
  ),
});

/// Why [role] is not running a plugin, as the server says it.
PluginNotRunning notRunningIn(
  PluginProcessRole role, {
  String message = 'Run the server on Node.js 25 or later.',
}) => PluginNotRunning(
  processRole: role,
  code: 'PLUGIN_NOT_RUNNING_SEPARATE_PROCESS_UNAVAILABLE',
  message: message,
);

PluginForbiddenException forbidden() =>
    const PluginForbiddenException('refused', statusCode: 403);

PluginTransientException unreachable() =>
    const PluginTransientException('unreachable');
