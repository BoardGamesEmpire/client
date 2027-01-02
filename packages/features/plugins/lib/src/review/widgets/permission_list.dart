import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/review/plugin_confirmations.dart';
import 'package:plugins/src/review/widgets/retype_field.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What a plugin asks to be allowed, under who decides it, the riskiest first
/// (#236). A critical permission the install agrees to has its field under it.
class PermissionList extends StatelessWidget {
  const PermissionList({
    required this.review,
    required this.confirmations,
    required this.readOnly,
    super.key,
  });

  final PluginArtifactReview review;
  final PluginConfirmations confirmations;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final listed = {for (final p in review.permissions) p.slug};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (review.permissions.isEmpty) Text(l10n.pluginReviewPermissionsNone),
        for (final scope in PluginConsentScope.values)
          ..._group(context, scope),
        // One to retype that the list leaves out has to be reachable all the
        // same, or the install would be refused for good.
        for (final slug in review.criticalSlugsToReenter)
          if (!listed.contains(slug))
            RetypeField(
              key: ValueKey(slug),
              confirmations: confirmations,
              kind: PluginRetypeKind.permission,
              expected: slug,
              readOnly: readOnly,
            ),
      ],
    );
  }

  List<Widget> _group(BuildContext context, PluginConsentScope scope) {
    final asked = [
      // By risk, and in the plugin's order within one.
      for (final risk in const [
        RiskLevel.critical,
        RiskLevel.high,
        RiskLevel.medium,
        RiskLevel.low,
        RiskLevel.unknown,
      ])
        for (final permission in review.permissions)
          if (permission.consentScope == scope && permission.riskLevel == risk)
            permission,
    ];
    if (asked.isEmpty) return const [];

    final l10n = PluginsLocalizations.of(context);
    final (heading, note) = switch (scope) {
      PluginConsentScope.server => (
        l10n.pluginReviewServerDecides,
        l10n.pluginReviewServerDecidesNote,
      ),
      PluginConsentScope.household => (
        l10n.pluginReviewHouseholdDecides,
        l10n.pluginReviewHouseholdDecidesNote,
      ),
      PluginConsentScope.user => (
        l10n.pluginReviewUserDecides,
        l10n.pluginReviewUserDecidesNote,
      ),
      PluginConsentScope.unknown => (
        l10n.pluginReviewOtherDecides,
        l10n.pluginReviewOtherDecidesNote,
      ),
    };

    return [
      BgeHeading(
        heading,
        headingLevel: 3,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(note),
      const BgeGap.sm(),
      for (final permission in asked) ...[
        PermissionRow(
          reason: permission.reason,
          facts: PermissionFacts(
            slug: permission.slug,
            required: permission.required,
            feature: pluginFeatureLabel(review.features, permission.feature),
            risk: permission.riskLevel,
          ),
        ),
        RetypeField(
          key: ValueKey(permission.slug),
          confirmations: confirmations,
          kind: PluginRetypeKind.permission,
          expected: permission.slug,
          readOnly: readOnly,
        ),
        const BgeGap.md(),
      ],
    ];
  }
}
