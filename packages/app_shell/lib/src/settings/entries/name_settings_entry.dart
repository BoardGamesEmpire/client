import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the page that changes the user's
/// first and last name (#1478).
///
/// [serverName] is the name the server gives itself, the one the sign-in
/// methods row names too.
class NameSettingsEntry implements SettingsEntry {
  const NameSettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'name';

  @override
  Widget build(BuildContext context) => BgeRowFocusRing(
    builder: (context, row) => ListTile(
      key: const Key('settings_name'),
      focusNode: row.focusNode,
      onFocusChange: row.onFocusChange,
      focusColor: row.focusColor,
      title: Text(ProfileLocalizations.of(context).yourNameTitle),
      subtitle: Text(
        ShellLocalizations.of(context).nameSettingsSubtitle(serverName),
      ),
      // Decorative: it adds nothing to the row's name.
      trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
      onTap: row.onTap(() => context.push(AppRoutes.settingsName)),
    ),
  );
}
