import 'package:equatable/equatable.dart';

/// Events of `PluginListBloc`.
sealed class PluginListEvent extends Equatable {
  const PluginListEvent();

  @override
  List<Object?> get props => [];
}

/// Read the list from the server: on opening, on retry, and on coming back
/// into view, as from a plugin's page.
final class PluginListLoadRequested extends PluginListEvent {
  const PluginListLoadRequested();
}

/// The user turned the uninstalled plugins on or off.
final class PluginListUninstalledFilterChanged extends PluginListEvent {
  const PluginListUninstalledFilterChanged({required this.shown});

  final bool shown;

  @override
  List<Object?> get props => [shown];
}

/// The caller's access changed under the screen: the session kept a new
/// answer (#456). Internal.
final class PluginListAccessChanged extends PluginListEvent {
  const PluginListAccessChanged();
}
