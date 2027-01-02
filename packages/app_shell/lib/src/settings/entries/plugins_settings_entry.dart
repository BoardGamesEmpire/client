import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the plugins the user can switch on
/// for themselves (#801).
///
/// [serverName] is the name the server gives itself, the one the API keys row
/// names too.
class PluginsSettingsEntry implements SettingsEntry {
  const PluginsSettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'plugins';

  @override
  Widget build(BuildContext context) => BgeRowFocusRing(
    builder: (context, row) => ListTile(
      key: const Key('settings_plugins'),
      focusNode: row.focusNode,
      onFocusChange: row.onFocusChange,
      focusColor: row.focusColor,
      title: Text(PluginsLocalizations.of(context).pluginUnitListUserTitle),
      subtitle: Text(
        ShellLocalizations.of(context).pluginsSettingsSubtitle(serverName),
      ),
      // Decorative: it adds nothing to the row's name.
      trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
      onTap: row.onTap(() => context.push(AppRoutes.settingsPlugins)),
    ),
  );
}
