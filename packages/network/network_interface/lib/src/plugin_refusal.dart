import 'package:models/domain.dart';

/// Why the server refused a plugin request, as it codes it (#238).
///
/// The client words a refusal from its [code]. The server's own message is not
/// read (#499).
final class PluginRefusal {
  const PluginRefusal({
    required this.code,
    this.reason,
    this.names = const [],
    this.subject,
    this.issues = const [],
    this.settingsIssues = const [],
    this.documentRequired = false,
  });

  final PluginRefusalCode code;

  /// Which of a code's cases this is, where the server says.
  final String? reason;

  /// What the refusal is about, where it names several things.
  final List<String> names;

  /// What the refusal is about, where it names one.
  final String? subject;

  /// What is wrong with the plugin manifest, where the refusal lists it.
  final List<PluginManifestIssue> issues;

  /// What is wrong with a unit's settings and secrets, where the refusal lists
  /// it (#1241).
  final List<PluginSettingsIssue> settingsIssues;

  /// With [PluginRefusalCode.unitSettingsRequired]: the switch-on brought no
  /// settings document, and needs one.
  final bool documentRequired;
}

/// The refusals the client words. Each is documented with what the server
/// means and which [PluginRefusal] fields it fills.
enum PluginRefusalCode {
  /// The file doesn't have the checksum it was posted with. The subject is the
  /// file's own checksum, or null when what was posted is no checksum.
  checksumMismatch,

  /// The file is not an archive the server takes. The reason is the rule it
  /// breaks, and the subject the entry that breaks it.
  archiveRefused,

  /// The server won't follow the link. The reason says why.
  linkRefused,

  /// The server couldn't download the file. The reason says how it failed, and
  /// the subject is the status it was answered with, if any.
  downloadFailed,

  /// The file is over the server's limit. The subject is the limit in bytes.
  tooLarge,

  /// The upload arrived incomplete or malformed.
  uploadInvalid,

  /// The request named no link and no file, or both.
  sourceInvalid,

  /// The server holds no plugin artifact with that checksum.
  artifactNotFound,

  /// The plugin's manifest is not valid. The issues say where.
  manifestInvalid,

  /// The server can't scan the plugin's code just now.
  analysisUnavailable,

  /// What was confirmed is not what the advisory check needs. The reason is
  /// the problem, and the names are the packages it expected.
  advisoryConfirmation,

  /// What was confirmed is not the critical permissions the names list.
  criticalConfirmation,

  /// What was confirmed is not every forbidden import. The names are the ones
  /// left out.
  staticAnalysis,

  /// The plugin, or a permission's risk, changed since what was answered was
  /// read.
  consentStale,

  /// The server doesn't support the language the review was read in.
  consentLocale,

  /// The answers leave out or refuse a permission the plugin requires.
  consentRequiredSet,

  /// An answer is not one the unit can give: the plugin doesn't ask for it, or
  /// not of this unit.
  consentAnswer,

  /// An answer allows a permission that no answer can give.
  consentUngrantable,

  /// The plugin asks nothing of a user, so there is nothing to switch on.
  consentNoUserScope,

  /// The plugin is switched off for the household or user that answered.
  unitOff,

  /// The plugin serves the whole server, so a household has no switch or
  /// permissions of its own there.
  unitScope,

  /// Something else changed the plugin while it was being installed.
  installConflict,

  /// As [installConflict], for a plugin that was uninstalled before.
  reinstallConflict,

  /// Another DataGateway has the name the plugin's would take, the subject.
  dataGatewayNameConflict,

  /// The plugin declares permissions that exist already, the names.
  permissionCollision,

  /// The plugin asks for permissions the server doesn't know, the names.
  unknownCorePermission,

  /// The plugin asks for a permission no plugin may have, the subject.
  forbiddenPermission,

  /// The caller may not install plugins, or may not grant what this one asks
  /// for.
  installAuthority,

  /// The plugin is of a kind that can't run in a process of its own (#1267).
  executionModeUnsupported,

  /// The server's own settings of the plugin don't fit, which only a server
  /// admin can fix (#1241).
  serverSettingsRequired,

  /// A household or user can't switch the plugin on without settings. The
  /// settings issues say what is wrong, unless a document is required.
  unitSettingsRequired,

  /// The settings or a secret don't fit. The settings issues say where.
  settingsInvalid,

  /// The plugin has no settings for this unit.
  settingsUndeclared,

  /// The server can't use the settings schema of the plugin's active version.
  settingsUnusable,

  /// The plugin's active manifest was replaced while the request was judged
  /// against the old one.
  pluginChanged,

  /// The unit has never switched the plugin on, so it has no settings to save.
  neverSwitchedOn,

  /// The server can't read the manifest it stored for the plugin, so it can say
  /// nothing of it. A unit that has it on can still switch it off (#801).
  manifestUnreadable,

  /// A refusal whose code this client has no words for.
  unknown,
}
