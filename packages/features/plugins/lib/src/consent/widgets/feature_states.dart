import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';

/// What a plugin adds, and whether each part is on for a unit or why not
/// (#237, #801). Nothing when it adds nothing.
class FeatureStatesSection extends StatelessWidget {
  const FeatureStatesSection({
    required this.state,
    this.notRunning = false,
    this.restartRequired = false,
    super.key,
  });

  final PluginConsentReady state;

  /// Whether the page says that the switched-on plugin isn't running (#1267),
  /// which the unit's own standing doesn't.
  final bool notRunning;

  /// Whether the page says that the plugin waits for a restart. The server
  /// doesn't say whether it runs until then: one just switched on doesn't, and
  /// one that was updated, or is to run another way, does.
  final bool restartRequired;

  @override
  Widget build(BuildContext context) {
    final features = state.features.features;
    if (features.isEmpty) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    return PluginSection(
      heading: l10n.pluginAddsHeading,
      children: [
        for (final feature in features)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(feature.displayName),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(feature.description),
                for (final line in _standing(l10n, feature)) Text(line),
              ],
            ),
          ),
      ],
    );
  }

  List<String> _standing(
    PluginsLocalizations l10n,
    PluginFeatureState feature,
  ) => [
    if (feature.active)
      _whenAllowed(l10n)
    else if (feature.blockingSlugs.isEmpty)
      l10n.pluginFeatureOff
    else
      for (final slug in feature.blockingSlugs) _blocked(l10n, slug),
    if (feature.perUnitSlugs.isNotEmpty) l10n.pluginFeaturePerUnit,
  ];

  /// Where a feature with every permission it needs stands. The server calls
  /// it active even while the plugin itself isn't in use.
  String _whenAllowed(PluginsLocalizations l10n) {
    final PluginUnitFeatures(:served, :serverEnabled, :standing) =
        state.features;
    if (served) {
      if (notRunning) return l10n.pluginFeatureOffNotRunning;
      return restartRequired
          ? l10n.pluginFeatureOnRestart
          : l10n.pluginFeatureOn;
    }
    if (!serverEnabled || standing.state == PluginUnitState.off) {
      return l10n.pluginFeatureOffSwitchedOff;
    }
    return standing.state == PluginUnitState.needsConfiguration ||
            standing.dormancy == PluginDormancy.needsConfiguration
        ? l10n.pluginFeatureOffNeedsSettings
        : l10n.pluginFeatureOffUnavailable;
  }

  /// Why the permission [slug] keeps a feature off. Who owes an answer comes
  /// from the entry alone: to a household, the server calls a feature denied
  /// that a server admin refused, though no one here refused it.
  String _blocked(PluginsLocalizations l10n, String slug) {
    final permission = state.permissionOf(slug);
    final entry = state.entryOf(slug);
    final reason = permission?.reason ?? entry?.reason ?? slug;
    return switch (entry?.kind) {
      PluginConsentKind.refused => l10n.pluginFeatureOffRefused(reason),
      PluginConsentKind.ungrantable => l10n.pluginFeatureOffUngrantable(reason),
      PluginConsentKind.outstandingElsewhere => l10n.pluginFeatureOffElsewhere(
        reason,
      ),
      PluginConsentKind.neverAsked ||
      PluginConsentKind.riskRaised ||
      PluginConsentKind.unknown => l10n.pluginFeatureOffWaiting(reason),
      // Not listed as lacking, so only the permission says.
      null =>
        permission?.decidableByUnit == false &&
                permission?.consentScope == PluginConsentScope.server
            ? l10n.pluginFeatureOffElsewhere(reason)
            : permission?.decision == PluginConsentDecision.denied
            ? l10n.pluginFeatureOffRefused(reason)
            : l10n.pluginFeatureOffWaiting(reason),
    };
  }
}
