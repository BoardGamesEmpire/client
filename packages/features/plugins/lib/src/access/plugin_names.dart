import 'package:network_interface/network_interface.dart';
import 'package:plugins/src/list/plugin_list_bloc.dart';

/// Every plugin's label by its id, for a screen that names the plugin
/// something comes from (#962).
///
/// Uninstalled plugins are named too: the server keeps an uninstalled plugin's
/// DataGateway.
///
/// Only a caller whose access allows `read` on every plugin gets every name;
/// a refused read throws a [PluginForbiddenException]. Throws [StateError]
/// when the list still has more after [pluginListMaxPages] pages, as the
/// plugin list treats that, and whatever the remote throws for a failed page.
Future<Map<String, String>> readPluginNames(
  PluginRemoteDataSource remote,
) async {
  final names = <String, String>{};
  for (var page = 1; page <= pluginListMaxPages; page++) {
    final result = await remote.fetchPage(page: page, includeUninstalled: true);
    for (final plugin in result.items) {
      names[plugin.id] = plugin.label;
    }
    if (!result.meta.hasMore) return names;
  }
  throw StateError(
    'the plugin list still had more after $pluginListMaxPages pages',
  );
}
