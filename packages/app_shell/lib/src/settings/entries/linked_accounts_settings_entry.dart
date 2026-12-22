import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the user's accounts at upstreams
/// such as BoardGameGeek (#1051).
///
/// [serverName] is the name the server gives itself, the one the sign-in
/// methods row names too.
class LinkedAccountsSettingsEntry implements SettingsEntry {
  const LinkedAccountsSettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'linkedAccounts';

  @override
  Widget build(BuildContext context) {
    final l10n = LinkedAccountsLocalizations.of(context);
    return BgeRowFocusRing(
      builder: (context, row) => ListTile(
        key: const Key('settings_linked_accounts'),
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        title: Text(l10n.linkedAccountsTitle),
        subtitle: Text(l10n.linkedAccountsSettingsSubtitle(serverName)),
        // Decorative: it adds nothing to the row's name.
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: row.onTap(
          () => context.push(AppRoutes.settingsLinkedAccounts),
        ),
      ),
    );
  }
}
