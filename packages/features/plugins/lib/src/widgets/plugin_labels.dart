import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';

/// What kind of plugin [category] is, in words.
String pluginCategoryLabel(
  PluginsLocalizations l10n,
  PluginCategory category,
) => switch (category) {
  PluginCategory.dataGateway => l10n.pluginCategoryDataGateway,
  PluginCategory.notificationChannel => l10n.pluginCategoryNotificationChannel,
  PluginCategory.storageDriver => l10n.pluginCategoryStorageDriver,
  PluginCategory.mediaIntegration => l10n.pluginCategoryMediaIntegration,
  PluginCategory.feedbackSink => l10n.pluginCategoryFeedbackSink,
  PluginCategory.analyticsSink => l10n.pluginCategoryAnalyticsSink,
  PluginCategory.observability => l10n.pluginCategoryObservability,
  PluginCategory.backupSink => l10n.pluginCategoryBackupSink,
  PluginCategory.calendarSync => l10n.pluginCategoryCalendarSync,
  PluginCategory.recommendationEngine =>
    l10n.pluginCategoryRecommendationEngine,
  PluginCategory.eventHook => l10n.pluginCategoryEventHook,
  PluginCategory.unknown => l10n.pluginCategoryUnknown,
};

/// Where [plugin] stands, in one line: uninstalled, else the Server switch,
/// else what the server says keeps a switched-on plugin from running whole
/// (#238).
///
/// A state this client doesn't know reads as the switch says.
String pluginStateLine(PluginsLocalizations l10n, InstalledPlugin plugin) {
  if (plugin.uninstalledAt != null) return l10n.pluginStateUninstalled;
  if (!plugin.enabled) return l10n.pluginStateOff;
  return switch (plugin.state) {
    PluginUnitState.off => l10n.pluginStateOff,
    PluginUnitState.on || PluginUnitState.unknown => l10n.pluginStateOn,
    PluginUnitState.reviewPending => l10n.pluginStateReviewPending,
    PluginUnitState.needsConfiguration => l10n.pluginStateNeedsConfiguration,
    PluginUnitState.unavailable => l10n.pluginStateUnavailable,
  };
}

/// Which of the server's processes to restart, in words. A process this
/// client doesn't know is left out, and with none it knows, the line names
/// none.
String pluginRestartLine(
  PluginsLocalizations l10n,
  List<PluginProcessRole> roles,
) => switch ((
  roles.contains(PluginProcessRole.api),
  roles.contains(PluginProcessRole.coordinator),
)) {
  (true, true) => l10n.pluginRestartBoth,
  (true, false) => l10n.pluginRestartApi,
  (false, true) => l10n.pluginRestartCoordinator,
  (false, false) => l10n.pluginRestartRequired,
};
