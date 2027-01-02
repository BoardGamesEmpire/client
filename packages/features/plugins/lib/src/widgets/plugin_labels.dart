import 'package:intl/intl.dart';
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

/// Where a plugin stands for a household or a user, in one line (#801).
///
/// One that can't run there says what keeps it from it, which is never the
/// household's or the user's to fix (#1255). A review that holds nothing they
/// can answer says whose turn it is. A state this client doesn't know reads as
/// their own switch says.
String pluginUnitStateLine(
  PluginsLocalizations l10n,
  PluginUnitStanding standing, {
  required bool enabled,
  required bool serverEnabled,
  required bool manifestUnreadable,
}) => switch (standing.state) {
  PluginUnitState.off => l10n.pluginStateOff,
  PluginUnitState.on => l10n.pluginStateOn,
  PluginUnitState.reviewPending =>
    standing.consent.waitsForUnit
        ? l10n.pluginStateReviewPending
        : l10n.pluginConsentElsewhere,
  PluginUnitState.needsConfiguration => l10n.pluginStateNeedsConfiguration,
  PluginUnitState.unavailable =>
    !serverEnabled
        ? l10n.pluginStateServerOff
        : manifestUnreadable
        ? l10n.pluginStateUnreadable
        : l10n.pluginStateNeedsServerAdmin,
  PluginUnitState.unknown => enabled ? l10n.pluginStateOn : l10n.pluginStateOff,
};

/// Whether [pluginStateLine] says of [plugin] no more than that it is switched
/// on, which a plugin that isn't running says otherwise (#1267).
bool pluginReadsSwitchedOn(InstalledPlugin plugin) =>
    plugin.uninstalledAt == null &&
    plugin.enabled &&
    (plugin.state == PluginUnitState.on ||
        plugin.state == PluginUnitState.unknown);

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

/// How large a file of [bytes] is, in words. A size is rounded up, so one that
/// is just over a limit never reads as the limit itself.
String pluginFileSize(PluginsLocalizations l10n, int bytes) {
  const kib = 1024;
  const mib = kib * kib;
  if (bytes < kib) return l10n.pluginSizeBytes(bytes);
  String tenths(int unit) => NumberFormat(
    '#,##0.#',
    l10n.localeName,
  ).format((bytes * 10 / unit).ceil() / 10);
  return bytes < mib
      ? l10n.pluginSizeKiB(tenths(kib))
      : l10n.pluginSizeMiB(tenths(mib));
}

/// Where a plugin came from: the registry it was found through, else the site
/// it was downloaded from, else that it was uploaded.
String pluginProvenanceLine(
  PluginsLocalizations l10n, {
  String? url,
  String? registrySlug,
}) {
  if (registrySlug != null) return l10n.pluginProvenanceRegistry(registrySlug);
  if (url == null) return l10n.pluginProvenanceUpload;
  final host = Uri.tryParse(url)?.host ?? '';
  return l10n.pluginProvenanceUrl(host.isEmpty ? url : host);
}

/// [permissions] with the riskiest first, and in the plugin's own order within
/// one risk.
List<PluginRequestedPermission> riskiestFirst(
  Iterable<PluginRequestedPermission> permissions,
) => [
  for (final risk in const [
    RiskLevel.critical,
    RiskLevel.high,
    RiskLevel.medium,
    RiskLevel.low,
    RiskLevel.unknown,
  ])
    for (final permission in permissions)
      if (permission.riskLevel == risk) permission,
];

/// How risky a permission is, in words.
String pluginRiskLabel(PluginsLocalizations l10n, RiskLevel risk) =>
    switch (risk) {
      RiskLevel.low => l10n.pluginRiskLow,
      RiskLevel.medium => l10n.pluginRiskMedium,
      RiskLevel.high => l10n.pluginRiskHigh,
      RiskLevel.critical => l10n.pluginRiskCritical,
      RiskLevel.unknown => l10n.pluginRiskUnknown,
    };

/// What to call the feature [name] is the name of: as [features] has it, else
/// by that name. Null for a permission that is for the whole plugin.
String? pluginFeatureLabel(List<PluginFeature> features, String? name) =>
    features
        .where((feature) => feature.name == name)
        .firstOrNull
        ?.displayName ??
    name;

/// How severe a known security problem is, in words.
String pluginSeverityLabel(
  PluginsLocalizations l10n,
  PluginAdvisorySeverity severity,
) => switch (severity) {
  PluginAdvisorySeverity.info => l10n.pluginSeverityInfo,
  PluginAdvisorySeverity.low => l10n.pluginSeverityLow,
  PluginAdvisorySeverity.moderate => l10n.pluginSeverityModerate,
  PluginAdvisorySeverity.high => l10n.pluginSeverityHigh,
  PluginAdvisorySeverity.critical => l10n.pluginSeverityCritical,
  PluginAdvisorySeverity.unknown => l10n.pluginSeverityUnknown,
};

/// Where a permission the plugin lacks stands, a line each, as [entry] has it.
/// [permission] is what the plugin asks for, where it is known.
List<String> pluginEntryStanding(
  PluginsLocalizations l10n,
  PluginConsentEntry entry,
  PluginRequestedPermission? permission,
) => [
  switch (entry.kind) {
    PluginConsentKind.neverAsked ||
    PluginConsentKind.unknown => l10n.pluginConsentWaiting,
    PluginConsentKind.refused => l10n.pluginConsentRefused,
    PluginConsentKind.riskRaised => l10n.pluginConsentRiskRaised,
    PluginConsentKind.ungrantable => l10n.pluginConsentUngrantable,
    // The plugin does without an optional one, so nothing waits for it.
    PluginConsentKind.outstandingElsewhere =>
      entry.required
          ? l10n.pluginConsentElsewhere
          : l10n.pluginConsentServerDecides,
  },
  // A refusal stands when the server can no longer give the permission, and
  // says nothing of that.
  if (entry.kind == PluginConsentKind.refused && permission?.grantable == false)
    l10n.pluginConsentUngrantable,
];

/// Where a permission the plugin isn't said to lack stands: allowed, or for
/// others to decide.
List<String> pluginPermissionStanding(
  PluginsLocalizations l10n,
  PluginRequestedPermission? permission,
) => [
  switch (permission?.decision) {
    // For a server admin to decide, and seen from a household or a user.
    PluginConsentDecision.granted
        when permission?.decidableByUnit == false &&
            permission?.consentScope == PluginConsentScope.server =>
      l10n.pluginConsentServerAllowed,
    PluginConsentDecision.granted => l10n.pluginConsentAllowed,
    PluginConsentDecision.denied => l10n.pluginConsentRefused,
    PluginConsentDecision.perUnit => switch (permission?.consentScope) {
      PluginConsentScope.household => l10n.pluginConsentEachHousehold,
      PluginConsentScope.user => l10n.pluginConsentEachUser,
      PluginConsentScope.server ||
      PluginConsentScope.unknown ||
      null => l10n.pluginConsentOthersDecide,
    },
    PluginConsentDecision.pending ||
    PluginConsentDecision.unknown ||
    null => l10n.pluginConsentWaiting,
  },
];
