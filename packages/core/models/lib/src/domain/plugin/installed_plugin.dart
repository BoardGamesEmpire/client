import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/plugin/plugin_consent.dart';
import 'package:models/src/domain/plugin/plugin_enums.dart';

part 'installed_plugin.freezed.dart';

/// A plugin as the server's inventory lists it (#238).
///
/// Installation configuration, read from the server whenever a plugin screen
/// opens and never stored on the device.
///
/// Its [standing] says which of the server's permissions it lacks (#237). What
/// it asks for in full, and the answers, are in a `PluginConsentSurface`.
@freezed
abstract class InstalledPlugin with _$InstalledPlugin {
  const factory InstalledPlugin({
    required String id,

    /// The install identity every plugin route is addressed by.
    required String slug,
    required PluginCategory category,
    required PluginScope scope,

    /// The active version.
    required String version,

    /// The Server switch.
    required bool enabled,
    required DateTime installedAt,

    /// Where the plugin artifact came from.
    required PluginProvenance provenance,

    /// Where the plugin stands for the Server unit.
    required PluginUnitStanding standing,

    /// The mode the server runs it in: a server admin's choice when there is
    /// one, else the server's own (#1267).
    required PluginExecutionMode effectiveMode,

    /// The manifest's name and description, in the request's language. Null
    /// when the server can't read the manifest it stored.
    String? displayName,
    String? description,

    /// The server can't read this plugin's manifest, so nothing that comes
    /// from it can be shown. Its page answers an error until it is reinstalled.
    @Default(false) bool manifestUnreadable,

    /// The server has recorded a change it acts on only after a restart.
    @Default(false) bool restartRequired,

    /// The processes to restart, when the server names them.
    @Default(<PluginProcessRole>[]) List<PluginProcessRole> restartProcessRoles,
    DateTime? uninstalledAt,

    /// The version of a staged update waiting for approval.
    String? pendingVersion,

    /// The mode the plugin's author asks for, which the server reports and
    /// never obeys. Null when the manifest asks for none or can't be read.
    PluginExecutionMode? requestedMode,

    /// The mode a server admin chose. Null leaves it to the server.
    PluginExecutionMode? overrideMode,

    /// The processes that are not running the plugin though it is switched on,
    /// and that a restart alone won't change.
    @Default(<PluginNotRunning>[]) List<PluginNotRunning> notRunning,

    /// What the manifest says the plugin adds. Empty from the list, which does
    /// not send them.
    @Default(<PluginFeature>[]) List<PluginFeature> features,
  }) = _InstalledPlugin;
  const InstalledPlugin._();

  /// What to call the plugin: its name, or its slug when the manifest can't be
  /// read.
  String get label => displayName ?? slug;

  /// The Server unit's state.
  PluginUnitState get state => standing.state;

  /// Whether what keeps it from running is a setting or secret the server
  /// lacks, whether or not it is switched on.
  bool get needsServerSettings =>
      standing.dormancy == PluginDormancy.needsConfiguration;
}

/// Why one of the server's processes is not running a switched-on plugin
/// (#1267).
@freezed
abstract class PluginNotRunning with _$PluginNotRunning {
  const factory PluginNotRunning({
    required PluginProcessRole processRole,

    /// The server's stable code for why.
    required String code,

    /// What is wrong and what fixes it, in the server's words and the
    /// request's language.
    required String message,
  }) = _PluginNotRunning;
}

/// Where a plugin artifact came from (#238).
@freezed
abstract class PluginProvenance with _$PluginProvenance {
  const factory PluginProvenance({
    /// The plugin artifact's checksum.
    required String sha256,

    /// The link the server downloaded it from; null for an upload.
    String? url,

    /// The registry it was found through.
    String? registrySlug,
  }) = _PluginProvenance;
}

/// One thing a plugin adds, as its manifest describes it (#238).
@freezed
abstract class PluginFeature with _$PluginFeature {
  const factory PluginFeature({
    required String name,
    required String displayName,
    required String description,
  }) = _PluginFeature;
}
