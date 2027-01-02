import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';

/// The most manifest problems one refusal lists. The rest are counted.
const int _maxIssues = 10;

/// Why the server refused, in the client's words (#236).
///
/// A refusal that means the plugin changed since it was read, whatever part of
/// it, has one text: the page is read again, and shows what the plugin needs
/// now.
String pluginRefusalCopy(PluginsLocalizations l10n, PluginRefusal refusal) {
  final PluginRefusal(:code, :reason, :subject, :issues) = refusal;
  final names = refusal.names.isEmpty ? null : refusal.names.join(', ');

  return switch (code) {
    PluginRefusalCode.checksumMismatch => l10n.pluginRefusedChecksum,
    PluginRefusalCode.archiveRefused => _archive(l10n, reason, subject),
    PluginRefusalCode.linkRefused => switch (reason) {
      'invalid-link' => l10n.pluginRefusedLinkInvalid,
      'blocked-by-policy' => l10n.pluginRefusedLinkPolicy,
      'redirect-blocked' => l10n.pluginRefusedLinkRedirect,
      'too-many-redirects' => l10n.pluginRefusedLinkRedirects,
      _ => l10n.pluginRefusedLink,
    },
    PluginRefusalCode.downloadFailed => switch ((reason, subject)) {
      ('upstream-status', final status?) => l10n.pluginRefusedDownloadStatus(
        status,
      ),
      ('unreachable', _) => l10n.pluginRefusedDownloadUnreachable,
      ('timeout', _) => l10n.pluginRefusedDownloadTimeout,
      _ => l10n.pluginRefusedDownload,
    },
    PluginRefusalCode.tooLarge => l10n.pluginRefusedTooLarge(
      pluginFileSize(
        l10n,
        int.tryParse(subject ?? '') ??
            PluginArtifactRemoteDataSource.maxArtifactBytes,
      ),
    ),
    PluginRefusalCode.uploadInvalid => l10n.pluginRefusedUpload,
    PluginRefusalCode.sourceInvalid => l10n.pluginRefusedSource,
    PluginRefusalCode.artifactNotFound => l10n.pluginRefusedNotFound,
    PluginRefusalCode.manifestInvalid =>
      issues.isEmpty
          ? l10n.pluginRefusedManifest
          : l10n.pluginRefusedManifestIssues(
              [
                for (final issue in issues.take(_maxIssues))
                  pluginManifestIssueLine(l10n, issue),
                if (issues.length > _maxIssues)
                  l10n.pluginRefusedManifestMore(issues.length - _maxIssues),
              ].join('\n'),
            ),
    PluginRefusalCode.analysisUnavailable => l10n.pluginRefusedAnalysis,
    PluginRefusalCode.advisoryConfirmation ||
    PluginRefusalCode.criticalConfirmation ||
    PluginRefusalCode.staticAnalysis ||
    PluginRefusalCode.consentStale ||
    PluginRefusalCode.consentLocale ||
    PluginRefusalCode.installConflict ||
    PluginRefusalCode.reinstallConflict => l10n.pluginRefusedChanged,
    PluginRefusalCode.consentRequiredSet ||
    PluginRefusalCode.consentAnswer ||
    PluginRefusalCode.unitOff => l10n.pluginRefusedConsentChanged,
    PluginRefusalCode.consentUngrantable =>
      l10n.pluginRefusedConsentUngrantable,
    PluginRefusalCode.consentNoUserScope =>
      l10n.pluginRefusedConsentNoUserScope,
    PluginRefusalCode.unitScope => l10n.pluginRefusedUnitScope,
    PluginRefusalCode.dataGatewayNameConflict =>
      subject == null
          ? l10n.pluginRefusedGatewayName
          : l10n.pluginRefusedGatewayNamed(subject),
    PluginRefusalCode.permissionCollision =>
      names == null
          ? l10n.pluginRefusedCollision
          : l10n.pluginRefusedCollisionNamed(names),
    PluginRefusalCode.unknownCorePermission =>
      names == null
          ? l10n.pluginRefusedUnknownPermission
          : l10n.pluginRefusedUnknownPermissionNamed(names),
    PluginRefusalCode.forbiddenPermission =>
      subject == null
          ? l10n.pluginRefusedForbiddenPermission
          : l10n.pluginRefusedForbiddenPermissionNamed(subject),
    PluginRefusalCode.installAuthority => l10n.pluginRefusedAuthority,
    PluginRefusalCode.executionModeUnsupported =>
      l10n.pluginRefusedExecutionMode,
    PluginRefusalCode.serverSettingsRequired =>
      l10n.pluginRefusedServerSettings,
    PluginRefusalCode.unitSettingsRequired => l10n.pluginRefusedUnitSettings,
    PluginRefusalCode.settingsInvalid => l10n.pluginRefusedSettingsInvalid,
    PluginRefusalCode.settingsUndeclared =>
      l10n.pluginRefusedSettingsUndeclared,
    PluginRefusalCode.settingsUnusable => l10n.pluginRefusedSettingsUnusable,
    PluginRefusalCode.pluginChanged => l10n.pluginRefusedPluginChanged,
    PluginRefusalCode.neverSwitchedOn => l10n.pluginRefusedNeverSwitchedOn,
    PluginRefusalCode.manifestUnreadable => l10n.pluginRefusedUnreadable,
    PluginRefusalCode.unknown => l10n.pluginRefusedUnknown,
  };
}

/// As [pluginRefusalCopy], at [unit]: a household or a user is never told to
/// do what only a server admin can (#801).
String pluginRefusalCopyAt(
  PluginsLocalizations l10n,
  PluginRefusal refusal,
  PluginUnit unit,
) =>
    unit is! PluginServerUnit &&
        refusal.code == PluginRefusalCode.settingsUnusable
    ? l10n.pluginUnitSettingsUnusable
    : pluginRefusalCopy(l10n, refusal);

/// One thing the server says about a manifest: its own words, which are
/// English data, then where it is and its code.
String pluginManifestIssueLine(
  PluginsLocalizations l10n,
  PluginManifestIssue issue,
) => l10n.pluginRefusedManifestIssue(issue.message, issue.path, issue.code);

String _archive(PluginsLocalizations l10n, String? rule, String? entry) =>
    switch (rule) {
      'not-gzip' => l10n.pluginRefusedNotGzip,
      'corrupt' => l10n.pluginRefusedCorrupt,
      'entry-type' => l10n.pluginRefusedEntryType,
      'unsafe-path' =>
        entry == null
            ? l10n.pluginRefusedUnsafePath
            : l10n.pluginRefusedUnsafePathNamed(entry),
      'top-level' => l10n.pluginRefusedTopLevel,
      'entry-count' => l10n.pluginRefusedEntryCount,
      'extracted-size' => l10n.pluginRefusedExtractedSize,
      'required-file' => l10n.pluginRefusedRequiredFile,
      'manifest-slug' => l10n.pluginRefusedManifestSlug,
      'manifest-size' => l10n.pluginRefusedManifestSize,
      _ => l10n.pluginRefusedArchive,
    };
