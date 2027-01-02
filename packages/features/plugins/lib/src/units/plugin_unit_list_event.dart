import 'package:equatable/equatable.dart';
import 'package:plugins/src/units/plugin_unit_list_state.dart';

/// Events of `PluginUnitListBloc`.
sealed class PluginUnitListEvent extends Equatable {
  const PluginUnitListEvent();

  @override
  List<Object?> get props => [];
}

/// Read the list from the server: on opening, on retry, and on coming back
/// into view, as from a plugin's page.
final class PluginUnitListLoadRequested extends PluginUnitListEvent {
  const PluginUnitListLoadRequested();
}

/// The user chose which plugins to see.
final class PluginUnitListFilterChanged extends PluginUnitListEvent {
  const PluginUnitListFilterChanged(this.filter);

  final PluginUnitListFilter filter;

  @override
  List<Object?> get props => [filter];
}
