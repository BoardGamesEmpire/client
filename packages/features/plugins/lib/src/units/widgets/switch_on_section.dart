import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/plugin_settings_form.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What a household or a user agrees to by switching a plugin on, and the
/// button that does it (#801): what the plugin requires, what it can do
/// without, its settings where it has any, then Switch on.
///
/// The required permissions are only to be read: switching on allows them all.
/// Each optional one has a switch that is a choice and no write, and shows
/// what the unit's standing answer is until it is moved.
///
/// Where the plugin can't be switched on there is no form and no button, and
/// the page says why. That is never the household's or the user's to fix.
///
/// What was chosen and typed is the page's to keep, in [choices] and
/// [settings], so that it outlives this widget.
class SwitchOnSection extends StatelessWidget {
  const SwitchOnSection({
    required this.state,
    required this.unit,
    required this.choices,
    required this.onChosen,
    required this.onSwitchOn,
    required this.settingsHeading,
    this.settings,
    super.key,
  });

  static const Key switchOnKey = Key('plugin_unit.switch_on');

  /// On the reason there is no Switch on.
  static const Key blockedKey = Key('plugin_unit.blocked');

  static Key choiceKey(String slug) => Key('plugin_unit.choice.$slug');

  final PluginConsentReady state;
  final PluginUnit unit;

  /// What was chosen for each optional permission, by its slug, where that was
  /// changed here.
  final Map<String, bool> choices;
  final void Function(String slug, {required bool allowed}) onChosen;

  final VoidCallback onSwitchOn;

  /// The form of the plugin's settings, or null when it has none.
  final PluginSettingsController? settings;

  /// Takes focus on the settings' heading.
  final FocusNode settingsHeading;

  /// Whether [permission] is to be allowed, as chosen or as it stands.
  static bool isAllowed(
    PluginRequestedPermission permission,
    Map<String, bool> choices,
  ) =>
      choices[permission.slug] ??
      permission.decision == PluginConsentDecision.granted;

  /// What a switch-on sends: a grant for each required permission the unit
  /// decides and for each optional one that is allowed, and a refusal for one
  /// that was allowed before and is off now. Left out, one still allowed would
  /// stay so, and one whose risk went up would hold the unit in review over
  /// what was just left off. One that is off and wasn't allowed before is left
  /// out.
  static List<PluginConsentAnswer> answersFor(
    PluginConsentReady state,
    Map<String, bool> choices,
  ) => [
    for (final permission in state.surface.permissions)
      if (permission.answerable)
        if (permission.required || isAllowed(permission, choices))
          PluginConsentAnswer.to(permission, granted: true)
        else if (permission.decision == PluginConsentDecision.granted ||
            permission.staleRisk)
          PluginConsentAnswer.to(permission, granted: false),
  ];

  /// An answer for each optional permission whose choice is other than it
  /// stands.
  static List<PluginConsentAnswer> changesIn(
    PluginConsentReady state,
    Map<String, bool> choices,
  ) => [
    for (final permission in state.surface.permissions)
      if (permission.answerable && !permission.required)
        if (isAllowed(permission, choices) != isAllowed(permission, const {}))
          PluginConsentAnswer.to(
            permission,
            granted: isAllowed(permission, choices),
          ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final permissions = riskiestFirst(state.surface.permissions);
    final required = [
      for (final permission in permissions)
        if (permission.required && permission.decidableByUnit) permission,
    ];
    final optional = [
      for (final permission in permissions)
        if (!permission.required && permission.decidableByUnit) permission,
    ];
    final others = [
      for (final permission in permissions)
        if (!permission.decidableByUnit) permission,
    ];
    final block = state.switchOnBlockFor(unit);
    final form = settings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (permissions.isEmpty)
          PluginSection(
            heading: l10n.pluginReviewPermissionsHeading,
            children: [Text(l10n.pluginReviewPermissionsNone)],
          ),
        if (required.isNotEmpty)
          PluginSection(
            heading: l10n.pluginUnitRequiredHeading,
            children: [
              if (block == null) ...[
                Text(
                  unit is PluginUserUnit
                      ? l10n.pluginUnitRequiredUserIntro
                      : l10n.pluginUnitRequiredHouseholdIntro,
                ),
                const BgeGap.sm(),
              ],
              ..._rows(l10n, required),
            ],
          ),
        if (optional.isNotEmpty)
          PluginSection(
            heading: l10n.pluginConsentOptionalHeading,
            children: [
              Text(l10n.pluginConsentOptionalIntro),
              for (final permission in optional)
                KeyedSubtree(
                  key: ValueKey(permission.slug),
                  child: _optional(
                    context,
                    permission,
                    choosable: block == null && permission.answerable,
                  ),
                ),
            ],
          ),
        if (others.isNotEmpty)
          PluginSection(
            heading: l10n.pluginConsentOtherHeading,
            children: _rows(l10n, others),
          ),
        if (block == null && form != null && form.hasFields)
          PluginSection(
            heading: l10n.pluginSettingsHeading,
            headingFocus: settingsHeading,
            children: [
              PluginSettingsForm(controller: form, readOnly: state.busy),
            ],
          ),
        PluginSection(
          heading: l10n.pluginUnitSwitchOnHeading,
          children: block == null
              ? _switchOn(context)
              : [
                  Text(
                    key: blockedKey,
                    switch (block) {
                      PluginSwitchOnBlock.asksNothing =>
                        l10n.pluginUnitAsksNothing,
                      PluginSwitchOnBlock.scope => l10n.pluginUnitOutOfScope,
                      PluginSwitchOnBlock.settings =>
                        l10n.pluginUnitSettingsUnusable,
                      PluginSwitchOnBlock.permission =>
                        l10n.pluginUnitBlockedPermission,
                      PluginSwitchOnBlock.unavailable =>
                        l10n.pluginUnitBlockedUnavailable,
                      PluginSwitchOnBlock.newerApp =>
                        l10n.pluginUnitBlockedNewerApp,
                    },
                  ),
                ],
        ),
      ],
    );
  }

  List<Widget> _rows(
    PluginsLocalizations l10n,
    List<PluginRequestedPermission> permissions,
  ) => [
    for (final (index, permission) in permissions.indexed) ...[
      if (index > 0) const BgeGap.md(),
      PermissionRow(
        reason: permission.reason,
        facts: _facts(l10n, permission),
      ),
    ],
  ];

  /// The permission's facts, with where it stands only when that isn't the
  /// unit's to change here: it is about to be.
  PermissionFacts _facts(
    PluginsLocalizations l10n,
    PluginRequestedPermission permission,
  ) {
    final entry = state.entryOf(permission.slug);
    return PermissionFacts(
      slug: permission.slug,
      required: permission.required,
      feature: pluginFeatureLabel(state.surface.features, permission.feature),
      risk: permission.riskLevel,
      standing: [
        if (!permission.decidableByUnit)
          ...entry == null
              ? pluginPermissionStanding(l10n, permission)
              : pluginEntryStanding(l10n, entry, permission)
        else if (!permission.grantable)
          l10n.pluginConsentUngrantable
        else if (!permission.answerable)
          l10n.pluginConsentNeedsNewerApp
        else if (permission.staleRisk)
          l10n.pluginConsentRiskRaised,
      ],
    );
  }

  Widget _optional(
    BuildContext context,
    PluginRequestedPermission permission, {
    required bool choosable,
  }) {
    final facts = _facts(PluginsLocalizations.of(context), permission);
    if (!choosable) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceSm),
        child: PermissionRow(reason: permission.reason, facts: facts),
      );
    }

    return BgeRowFocusRing(
      outsideSides: true,
      builder: (context, row) => SwitchListTile(
        key: choiceKey(permission.slug),
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        contentPadding: EdgeInsets.zero,
        title: Text(permission.reason),
        subtitle: facts,
        value: isAllowed(permission, choices),
        // Held while the switch-on is out, and not disabled, which would drop
        // the focus on it.
        onChanged: (allowed) {
          if (!state.busy) onChosen(permission.slug, allowed: allowed);
        },
      ),
    );
  }

  List<Widget> _switchOn(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);

    return [
      if (!state.features.serverEnabled) ...[
        Text(l10n.pluginUnitServerOffNote),
        const BgeGap.sm(),
      ],
      BgeOnlineOnly(
        child: BgeSubmitButton(
          key: switchOnKey,
          label: l10n.pluginSwitchOn,
          progressLabel: l10n.pluginSwitchingOn,
          submitting: state.busy,
          onPressed: offline ? null : onSwitchOn,
        ),
      ),
    ];
  }
}
