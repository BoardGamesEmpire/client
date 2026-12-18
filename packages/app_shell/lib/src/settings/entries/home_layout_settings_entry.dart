import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/router/app_router.dart';
import 'package:app_shell/src/settings/settings_entry.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:ui/ui.dart';

/// The per-server Settings row that opens Customize home page (#1369), for
/// whoever looks for it in Settings rather than in Home's header.
///
/// A push of [AppRoutes.settingsHomePage], beneath Settings, so Back returns
/// to Settings and the shell doesn't mark Home.
class HomeLayoutSettingsEntry implements SettingsEntry {
  const HomeLayoutSettingsEntry();

  /// Finds the row.
  static const Key rowKey = Key('settings_home_layout');

  @override
  String get id => 'homeLayout';

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    return BgeRowFocusRing(
      builder: (context, row) => ListTile(
        key: rowKey,
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        title: Text(l10n.homeLayoutSettingsTitle),
        subtitle: Text(l10n.homeLayoutSettingsSubtitle),
        // Decorative: it adds nothing to the row's name.
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: row.onTap(() => context.push(AppRoutes.settingsHomePage)),
      ),
    );
  }
}
