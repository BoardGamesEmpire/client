import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/src/access/read_every_page.dart';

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
  final plugins = await readEveryPage(
    (page) => remote.fetchPage(page: page, includeUninstalled: true),
    dropped: () => false,
  );
  return {
    for (final plugin in plugins ?? const <InstalledPlugin>[])
      plugin.id: plugin.label,
  };
}
