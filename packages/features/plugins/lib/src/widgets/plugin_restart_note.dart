import 'package:flutter/widgets.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';

/// Says a plugin change waits for a restart, and of which processes (#238).
class PluginRestartNote extends StatelessWidget {
  const PluginRestartNote({required this.roles, super.key});

  /// The processes to restart, as the server names them.
  final List<PluginProcessRole> roles;

  @override
  Widget build(BuildContext context) =>
      Text(pluginRestartLine(PluginsLocalizations.of(context), roles));
}
