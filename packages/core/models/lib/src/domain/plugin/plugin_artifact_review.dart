import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/api_key/risk_level.dart';
import 'package:models/src/domain/plugin/installed_plugin.dart';
import 'package:models/src/domain/plugin/plugin_enums.dart';

part 'plugin_artifact_review.freezed.dart';

/// A plugin artifact the server holds and nobody has installed: what it is,
/// what it asks for, and what installing it needs confirmed (#236).
///
/// Read from the server every time it is shown and never stored on the device.
/// The server also says where the plugin would run and what it would change as
/// an update. This type reads neither: nothing shows them yet.
@freezed
abstract class PluginArtifactReview with _$PluginArtifactReview {
  const factory PluginArtifactReview({
    /// The plugin artifact's checksum, which is how every route names it.
    required String sha256,

    required String slug,
    required String version,

    /// The size of the file as the server received it.
    required int compressedBytes,

    /// When the server throws the file away if nobody has installed it.
    required DateTime expiresAt,

    /// The manifest's name and description, in the request's language.
    required String displayName,
    required String description,
    required PluginCategory category,
    required PluginScope scope,

    /// The language the server worded this in, which the install sends back.
    required String locale,
    required PluginAdvisoryCheck advisoryCheck,

    /// Whether a plugin with this slug is on the server already.
    required PluginInstallState installState,

    /// The link the server downloaded it from; null for an upload.
    String? url,

    /// The domains the plugin says it reaches.
    @Default(<String>[]) List<String> outboundDomains,

    /// The server settings it takes more hosts from: it may reach whatever
    /// host is entered in one (#1504).
    @Default(<PluginDomainSetting>[])
    List<PluginDomainSetting> outboundDomainSettings,
    @Default(<PluginFeature>[]) List<PluginFeature> features,
    @Default(<PluginPermissionRequest>[])
    List<PluginPermissionRequest> permissions,

    /// The critical permissions to retype before installing.
    @Default(<String>[]) List<String> criticalSlugsToReenter,

    /// The forbidden imports to retype before installing.
    @Default(<String>[]) List<String> forbiddenImportsToAccept,

    /// The name the plugin's DataGateway would take, when another DataGateway
    /// has it already.
    String? dataGatewayNameConflict,

    /// What the server found in the plugin's code.
    @Default(<PluginAnalysisFinding>[]) List<PluginAnalysisFinding> findings,

    /// Whether the server left findings out. It never leaves out a forbidden
    /// import.
    @Default(false) bool findingsTruncated,

    /// What the server has to say about the manifest. None of it stops an
    /// install.
    @Default(<PluginManifestIssue>[]) List<PluginManifestIssue> warnings,

    /// The version of the plugin with this slug that is on the server, or was
    /// until it was uninstalled.
    String? installedVersion,
  }) = _PluginArtifactReview;
}

/// One permission a plugin asks for (#236).
@freezed
abstract class PluginPermissionRequest with _$PluginPermissionRequest {
  const factory PluginPermissionRequest({
    required String slug,

    /// Whether the plugin can't run without it.
    required bool required,

    /// Who agrees to it.
    required PluginConsentScope consentScope,

    /// [RiskLevel.unknown] also when the server has none, which is a
    /// permission it doesn't know.
    required RiskLevel riskLevel,

    /// Why the plugin asks, in its author's words.
    required String reason,

    /// The name of the feature it is for.
    String? feature,
  }) = _PluginPermissionRequest;
}

/// One thing the server found in a plugin's code (#236).
@freezed
abstract class PluginAnalysisFinding with _$PluginAnalysisFinding {
  const factory PluginAnalysisFinding({
    /// The file's path inside the plugin artifact.
    required String file,

    /// Whether it is a forbidden import, which the install needs retyped.
    required bool forbidden,

    /// What the code imports, where the server could tell.
    String? specifier,
  }) = _PluginAnalysisFinding;
}

/// One thing the server says about a plugin manifest. Data about the manifest,
/// so it is shown as sent, in English.
@freezed
abstract class PluginManifestIssue with _$PluginManifestIssue {
  const factory PluginManifestIssue({
    required String code,

    /// Where in the manifest it is.
    required String path,
    required String message,
  }) = _PluginManifestIssue;
}

/// The advisory check of a plugin artifact's dependencies (#236).
@freezed
abstract class PluginAdvisoryCheck with _$PluginAdvisoryCheck {
  const factory PluginAdvisoryCheck({
    required PluginAdvisoryOutcome outcome,

    /// What the check came to, in the request's language.
    required String message,
    required DateTime checkedAt,

    /// Whether installing needs a confirmation to go on without the check.
    required bool skipConfirmationRequired,

    /// The known problems. Null when nobody was asked.
    List<PluginAdvisoryFinding>? findings,

    /// The packages to retype before installing.
    @Default(<String>[]) List<String> packagesToReenter,
  }) = _PluginAdvisoryCheck;
}

/// A known security problem in one of a plugin's dependencies (#236).
@freezed
abstract class PluginAdvisoryFinding with _$PluginAdvisoryFinding {
  const factory PluginAdvisoryFinding({
    required String packageName,
    required String version,
    required PluginAdvisorySeverity severity,
    required String title,
    required String advisoryUrl,
  }) = _PluginAdvisoryFinding;
}

/// A server setting a plugin takes a host from.
@freezed
abstract class PluginDomainSetting with _$PluginDomainSetting {
  const factory PluginDomainSetting({
    /// The setting's name in the server's settings.
    required String setting,

    /// The setting's title as the author wrote it, or null when it has none.
    String? title,
  }) = _PluginDomainSetting;
}
