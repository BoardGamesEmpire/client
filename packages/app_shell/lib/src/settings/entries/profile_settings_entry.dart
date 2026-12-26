import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the form that edits the user's own
/// profile (#1477).
///
/// [serverName] is the name the server gives itself, the one the sign-in
/// methods row names too.
class ProfileSettingsEntry implements SettingsEntry {
  const ProfileSettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'profile';

  @override
  Widget build(BuildContext context) => BgeRowFocusRing(
    builder: (context, row) => ListTile(
      key: const Key('settings_profile'),
      focusNode: row.focusNode,
      onFocusChange: row.onFocusChange,
      focusColor: row.focusColor,
      title: Text(ProfileLocalizations.of(context).profileTitle),
      subtitle: Text(
        ShellLocalizations.of(context).profileSettingsSubtitle(serverName),
      ),
      // Decorative: it adds nothing to the row's name.
      trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
      onTap: row.onTap(() => context.push(AppRoutes.settingsProfile)),
    ),
  );
}
