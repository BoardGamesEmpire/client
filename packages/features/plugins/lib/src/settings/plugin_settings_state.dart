import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What a plugin's settings page is showing (#1241).
sealed class PluginSettingsState extends Equatable {
  const PluginSettingsState();

  @override
  List<Object?> get props => [];
}

/// The settings are being read from the server.
final class PluginSettingsLoading extends PluginSettingsState {
  const PluginSettingsLoading();
}

/// The server refused the read: the caller may not see these settings.
final class PluginSettingsDenied extends PluginSettingsState {
  const PluginSettingsDenied();
}

/// The read failed for a reason that says nothing about access or about the
/// plugin. Retryable.
final class PluginSettingsFailed extends PluginSettingsState {
  const PluginSettingsFailed();
}

/// The plugin isn't installed: never was, or was uninstalled.
final class PluginSettingsGone extends PluginSettingsState {
  const PluginSettingsGone();
}

/// The installed version has no settings of this kind.
final class PluginSettingsNone extends PluginSettingsState {
  const PluginSettingsNone();
}

/// There is no form to draw until the plugin is put right, for the reason in
/// [code]: the server can't use the settings the installed version declares,
/// can't read its manifest, or no longer has it for this kind of unit.
final class PluginSettingsUnusable extends PluginSettingsState {
  const PluginSettingsUnusable([
    this.code = PluginRefusalCode.settingsUnusable,
  ]);

  final PluginRefusalCode code;

  @override
  List<Object?> get props => [code];
}

/// The settings, to show in a form.
final class PluginSettingsReady extends PluginSettingsState {
  const PluginSettingsReady({
    required this.settings,
    required this.reading,
    this.documentSaved = false,
    this.keepsTyping = false,
    this.saving = false,
    this.outcome,
    this.answers = 0,
  });

  final PluginSettings settings;

  /// Which read [settings] came from. A form is built anew for each.
  final int reading;

  /// Whether the document in [settings] is known to have been saved, since an
  /// empty one reads the same as none.
  final bool documentSaved;

  /// Whether the form built for this read keeps what was typed into the one
  /// before: after a save that did not, or may not have, applied.
  final bool keepsTyping;

  /// Whether a save is out, or its answer is being read back.
  final bool saving;

  /// How the last save ended, until the form is edited or saved again.
  final PluginSettingsOutcome? outcome;

  /// How many saves have answered, so that an [outcome] that repeats the last
  /// is told apart from it, and announced again.
  final int answers;

  @override
  List<Object?> get props => [
    settings,
    reading,
    documentSaved,
    keepsTyping,
    saving,
    outcome,
    answers,
  ];
}

/// How a save ended.
sealed class PluginSettingsOutcome extends Equatable {
  const PluginSettingsOutcome();

  @override
  List<Object?> get props => [];
}

/// The settings are saved.
final class PluginSettingsSaved extends PluginSettingsOutcome {
  const PluginSettingsSaved({this.restartRoles});

  /// The processes to restart before the change applies, or null when the
  /// server asks for no restart.
  final List<PluginProcessRole>? restartRoles;

  @override
  List<Object?> get props => [restartRoles];
}

/// Save was pressed with nothing to send.
final class PluginSettingsUnchanged extends PluginSettingsOutcome {
  const PluginSettingsUnchanged();
}

/// The answer was lost, and what the server holds can't settle it.
final class PluginSettingsUnconfirmed extends PluginSettingsOutcome {
  const PluginSettingsUnconfirmed();
}

/// The save did not apply.
final class PluginSettingsNotSaved extends PluginSettingsOutcome {
  const PluginSettingsNotSaved();
}

/// The server would not take the save, and says no more: trying again as it
/// is won't help.
final class PluginSettingsRejected extends PluginSettingsOutcome {
  const PluginSettingsRejected();
}

/// The server refused the save for the user's role.
final class PluginSettingsForbidden extends PluginSettingsOutcome {
  const PluginSettingsForbidden();
}

/// The server refused the save, and says why.
final class PluginSettingsRefused extends PluginSettingsOutcome {
  const PluginSettingsRefused(this.refusal);

  final PluginRefusal refusal;

  @override
  List<Object?> get props => [refusal];
}
