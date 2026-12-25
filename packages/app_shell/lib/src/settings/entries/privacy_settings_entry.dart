import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:privacy_settings/privacy_settings.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the Privacy page (#1438).
///
/// [serverName] is the name the server gives itself, the one the sign-in
/// methods row names too.
class PrivacySettingsEntry implements SettingsEntry {
  const PrivacySettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'privacySettings';

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacySettingsLocalizations.of(context);
    return BgeRowFocusRing(
      builder: (context, row) => ListTile(
        key: const Key('settings_privacy'),
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        title: Text(l10n.privacySettingsTitle),
        subtitle: Text(l10n.privacySettingsEntrySubtitle(serverName)),
        // Decorative: it adds nothing to the row's name.
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: row.onTap(() => context.push(AppRoutes.settingsPrivacy)),
      ),
    );
  }
}
