import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Which plugins of a household's or a user's list to see (#801).
enum PluginUnitListFilter {
  all,
  on,
  off,

  /// Those that don't run whole, whoever it is that has to act.
  needsAttention;

  bool admits(PluginUnitRow row) => switch (this) {
    PluginUnitListFilter.all => true,
    PluginUnitListFilter.on => row.enabled,
    PluginUnitListFilter.off => !row.enabled,
    PluginUnitListFilter.needsAttention =>
      row.manifestUnreadable ||
          switch (row.standing.state) {
            PluginUnitState.reviewPending ||
            PluginUnitState.needsConfiguration ||
            PluginUnitState.unavailable => true,
            PluginUnitState.off ||
            PluginUnitState.on ||
            PluginUnitState.unknown => false,
          },
  };
}

/// What a household's or a user's plugin list is showing (#801).
sealed class PluginUnitListState extends Equatable {
  const PluginUnitListState({this.filter = PluginUnitListFilter.all});

  /// In every state, so the filter keeps its choice while the list is read.
  final PluginUnitListFilter filter;

  @override
  List<Object?> get props => [filter];
}

/// The list is being read from the server.
final class PluginUnitListLoading extends PluginUnitListState {
  const PluginUnitListLoading({super.filter});
}

/// The server refused the read: the caller may not see these plugins.
final class PluginUnitListDenied extends PluginUnitListState {
  const PluginUnitListDenied({super.filter});
}

/// The read failed for a reason that says nothing about access. Retryable.
final class PluginUnitListFailed extends PluginUnitListState {
  const PluginUnitListFailed({super.filter});
}

/// The plugins, in the order of their labels.
final class PluginUnitListReady extends PluginUnitListState {
  const PluginUnitListReady({required this.plugins, super.filter});

  /// Every plugin the list is of, whatever the filter.
  final List<PluginUnitRow> plugins;

  /// Those the filter lets through.
  List<PluginUnitRow> get visible => [
    for (final plugin in plugins)
      if (filter.admits(plugin)) plugin,
  ];

  @override
  List<Object?> get props => [plugins, filter];
}
