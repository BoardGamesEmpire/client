import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One permission a plugin asks for, read as one: why it is asked for, then
/// its [PermissionFacts]. Before the install (#236) and after it (#237).
class PermissionRow extends StatelessWidget {
  const PermissionRow({required this.reason, required this.facts, super.key});

  /// The plugin's own words for why it asks.
  final String reason;

  final PermissionFacts facts;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(reason), facts],
    ),
  );
}

/// What to know about a permission besides why it is asked for: its slug,
/// whether the plugin can do without it, the feature it is for, its risk, and
/// where it stands.
class PermissionFacts extends StatelessWidget {
  const PermissionFacts({
    required this.slug,
    required this.required,
    required this.risk,
    this.feature,
    this.standing = const [],
    super.key,
  });

  final String slug;
  final bool required;
  final RiskLevel risk;

  /// What to call the feature it is for, as `pluginFeatureLabel` does. Null
  /// where it is for the whole plugin.
  final String? feature;

  /// Where it stands, a line each, as `pluginPermissionStanding` words it.
  /// Empty before the install.
  final List<String> standing;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color) = switch (risk) {
      RiskLevel.critical => (Icons.dangerous_outlined, scheme.error),
      RiskLevel.high => (Icons.warning_amber_outlined, scheme.error),
      RiskLevel.medium => (Icons.info_outline, scheme.onSurfaceVariant),
      RiskLevel.low => (Icons.check_circle_outline, scheme.onSurfaceVariant),
      RiskLevel.unknown => (Icons.help_outline, scheme.onSurfaceVariant),
    };
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(slug, style: quiet),
        Text(
          required ? l10n.pluginReviewRequired : l10n.pluginReviewOptional,
          style: quiet,
        ),
        if (feature case final feature?)
          Text(l10n.pluginPermissionFeature(feature), style: quiet),
        Row(
          children: [
            Icon(icon, size: BgeTokens.of(context).spaceMd, color: color),
            const BgeGap.xs(axis: Axis.horizontal),
            Expanded(child: Text(pluginRiskLabel(l10n, risk), style: quiet)),
          ],
        ),
        // In the text's own colour whatever it says: leaving a permission off
        // is a choice, not an error.
        for (final line in standing)
          Text(
            line,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
            ),
          ),
      ],
    );
  }
}
