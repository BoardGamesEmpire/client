import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What the plugin list screen is showing (#238).
sealed class PluginListState extends Equatable {
  const PluginListState({this.includeUninstalled = false});

  /// Whether the filter asks for uninstalled plugins too. In every state, so
  /// the filter keeps its choice while the list is read.
  final bool includeUninstalled;

  @override
  List<Object?> get props => [includeUninstalled];
}

/// The list is being read from the server.
final class PluginListLoading extends PluginListState {
  const PluginListLoading({super.includeUninstalled});
}

/// The server refused the read: the caller may not see plugins.
final class PluginListDenied extends PluginListState {
  const PluginListDenied({super.includeUninstalled});
}

/// The read failed for a reason that says nothing about access. Retryable.
final class PluginListFailed extends PluginListState {
  const PluginListFailed({super.includeUninstalled});
}

/// The server's list. May be empty.
final class PluginListReady extends PluginListState {
  const PluginListReady({
    required this.plugins,
    this.mayAdd = false,
    super.includeUninstalled,
  });

  final List<InstalledPlugin> plugins;

  /// Whether the caller may add a plugin, as their access says now (#456).
  /// False while that is unknown.
  final bool mayAdd;

  @override
  List<Object?> get props => [plugins, mayAdd, includeUninstalled];
}
