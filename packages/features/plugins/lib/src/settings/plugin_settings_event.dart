import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Events of `PluginSettingsBloc`.
sealed class PluginSettingsEvent extends Equatable {
  const PluginSettingsEvent();

  @override
  List<Object?> get props => [];
}

/// Read the settings from the server: on opening and on retry.
final class PluginSettingsLoadRequested extends PluginSettingsEvent {
  const PluginSettingsLoadRequested();
}

/// The user pressed Save, and the form passed [write]. Not Equatable by its
/// secrets, so that none is printed.
final class PluginSettingsSaveRequested extends PluginSettingsEvent {
  const PluginSettingsSaveRequested(this.write);

  final PluginSettingsWrite write;

  @override
  List<Object?> get props => [identityHashCode(write)];
}

/// The user edited the form, which retires the report of the last save.
final class PluginSettingsEdited extends PluginSettingsEvent {
  const PluginSettingsEdited();
}
