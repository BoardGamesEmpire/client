import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Asks before any of [granted] that is Critical is allowed, naming each, and
/// completes with whether to go on (#237). True at once when none is.
///
/// Cancel, a tap outside and Back all answer false, and the caller then sends
/// nothing.
Future<bool> confirmCritical(
  BuildContext context,
  List<PluginRequestedPermission> granted,
) async {
  final critical = [
    for (final permission in granted)
      if (permission.riskLevel == RiskLevel.critical) permission,
  ];
  if (critical.isEmpty) return true;

  final title = PluginsLocalizations.of(context).pluginCriticalConfirmTitle;
  final confirmed = await showBgeDialog<bool>(
    context,
    semanticLabel: title,
    builder: (context) {
      final l10n = PluginsLocalizations.of(context);
      final theme = Theme.of(context);

      return BgeAlertDialog(
        title: title,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.pluginCriticalConfirmBody),
            for (final permission in critical)
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: BgeTokens.of(context).spaceMd,
                  top: BgeTokens.of(context).spaceSm,
                ),
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(permission.reason),
                      Text(
                        permission.slug,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.pluginCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.pluginCriticalConfirmAction),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
