import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Events of `PluginDetailBloc`.
sealed class PluginDetailEvent extends Equatable {
  const PluginDetailEvent();

  @override
  List<Object?> get props => [];
}

/// Read the plugin from the server: on opening, on retry, and on coming back
/// into view.
final class PluginDetailLoadRequested extends PluginDetailEvent {
  const PluginDetailLoadRequested();
}

/// The user asked for the Server switch to be [on] or off. Switching off has
/// been confirmed by now.
final class PluginDetailSwitchRequested extends PluginDetailEvent {
  const PluginDetailSwitchRequested({required this.on});

  final bool on;

  @override
  List<Object?> get props => [on];
}

/// The user chose the execution mode [mode], or with null left it to the
/// server (#1267). Running inside the server has been confirmed by now, where
/// it needs that.
final class PluginDetailModeRequested extends PluginDetailEvent {
  const PluginDetailModeRequested(this.mode);

  final PluginExecutionMode? mode;

  @override
  List<Object?> get props => [mode];
}

/// The user closed the banner reporting the last change.
final class PluginDetailOutcomeDismissed extends PluginDetailEvent {
  const PluginDetailOutcomeDismissed();
}

/// The caller's access changed under the screen: the session kept a new
/// answer (#456). Internal.
final class PluginDetailAccessChanged extends PluginDetailEvent {
  const PluginDetailAccessChanged();
}
