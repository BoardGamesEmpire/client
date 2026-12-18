import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:privacy_policy/privacy_policy.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens the server's privacy policy (#593).
///
/// [serverName] is the name the server gives itself, the one the sign-in
/// methods row names too. The row is offered only for a server whose identity
/// names a policy.
class PrivacyPolicySettingsEntry implements SettingsEntry {
  const PrivacyPolicySettingsEntry({required this.serverName});

  final String serverName;

  @override
  String get id => 'privacyPolicy';

  @override
  Widget build(BuildContext context) {
    final l10n = PrivacyPolicyLocalizations.of(context);
    return BgeRowFocusRing(
      builder: (context, row) => ListTile(
        key: const Key('settings_privacy_policy'),
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        title: Text(l10n.privacyPolicyTitle),
        subtitle: Text(l10n.privacyPolicySettingsSubtitle(serverName)),
        // Decorative: it adds nothing to the row's name.
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: row.onTap(() => context.push(AppRoutes.privacyPolicy)),
      ),
    );
  }
}
