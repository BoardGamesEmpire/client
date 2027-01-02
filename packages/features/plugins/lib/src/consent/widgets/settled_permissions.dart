import 'package:flutter/material.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The permissions that need no answer here: what the plugin requires and has,
/// and what others decide (#237). With those the other sections list, it is
/// all the plugin asks for, and says so when that is nothing.
class SettledPermissionsSection extends StatelessWidget {
  const SettledPermissionsSection({required this.state, super.key});

  final PluginConsentReady state;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final settled = state.settled;
    final listedAbove =
        state.outstanding.isNotEmpty || state.optional.isNotEmpty;
    if (settled.isEmpty && listedAbove) return const SizedBox.shrink();

    return PluginSection(
      heading: listedAbove
          ? l10n.pluginConsentOtherHeading
          : l10n.pluginReviewPermissionsHeading,
      children: [
        if (settled.isEmpty) Text(l10n.pluginReviewPermissionsNone),
        for (final (index, permission) in settled.indexed) ...[
          if (index > 0) const BgeGap.md(),
          PermissionRow(
            reason: permission.reason,
            facts: PermissionFacts(
              slug: permission.slug,
              required: permission.required,
              feature: pluginFeatureLabel(
                state.surface.features,
                permission.feature,
              ),
              risk: permission.riskLevel,
              standing: pluginPermissionStanding(l10n, permission),
            ),
          ),
        ],
      ],
    );
  }
}
