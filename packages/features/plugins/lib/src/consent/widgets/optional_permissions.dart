import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/critical_confirmation.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The permissions a plugin can do without, each with a switch that writes at
/// once (#237). Nothing when it asks for none.
///
/// One whose risk has gone up since it was allowed is first, with two buttons
/// in place of a switch: an off switch wouldn't say that it waits for an
/// answer, which it does even while the plugin lacks nothing it requires
/// (#801).
///
/// A switch shows what the server last answered, never what was pressed. All
/// of them stay enabled through an answer of their own, so that the one
/// pressed keeps focus, and a bar above them says it is on its way; the bloc
/// drops a press made meanwhile.
///
/// Sends to the [PluginConsentBloc] above it.
class OptionalPermissionsSection extends StatelessWidget {
  const OptionalPermissionsSection({
    required this.state,
    this.mayAnswer = true,
    this.enabled = true,
    super.key,
  });

  static Key switchKey(String slug) => Key('plugin_consent.switch.$slug');
  static Key keepKey(String slug) => Key('plugin_consent.keep.$slug');
  static Key refuseKey(String slug) => Key('plugin_consent.refuse.$slug');

  final PluginConsentReady state;

  /// As for `PluginReviewSection.mayAnswer`.
  final bool mayAnswer;

  /// As for `PluginReviewSection.enabled`.
  final bool enabled;

  Future<void> _answer(
    BuildContext context,
    PluginRequestedPermission permission, {
    required bool granted,
  }) async {
    if (state.busy) return;
    final bloc = context.read<PluginConsentBloc>();
    final shown = state.surface;
    if (granted && !await confirmCritical(context, [permission])) return;
    if (bloc.isClosed) return;
    bloc.add(
      PluginConsentToggled(
        shown: shown,
        answer: PluginConsentAnswer.to(permission, granted: granted),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slugs = state.optional;
    if (slugs.isEmpty) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    return PluginSection(
      heading: l10n.pluginConsentOptionalHeading,
      children: [
        Text(l10n.pluginConsentOptionalIntro),
        BgeSavingBar(
          saving: state.writing is PluginConsentToggling,
          label: l10n.pluginConsentSaving,
        ),
        for (final slug in slugs)
          KeyedSubtree(key: ValueKey(slug), child: _permission(context, slug)),
        if (mayAnswer) const BgeOnlineOnlyNote(),
      ],
    );
  }

  Widget _permission(BuildContext context, String slug) {
    final l10n = PluginsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final permission = state.permissionOf(slug);
    final entry = state.entryOf(slug);
    final answerable = entry == null
        ? (permission?.answerable ?? false ? permission : null)
        : state.answerableFor(entry);
    final reason = permission?.reason ?? entry?.reason ?? slug;
    final facts = PermissionFacts(
      slug: slug,
      required: false,
      feature: pluginFeatureLabel(
        state.surface.features,
        permission?.feature ?? entry?.feature,
      ),
      risk: permission?.riskLevel ?? entry?.riskLevel ?? RiskLevel.unknown,
      standing: [
        ...entry == null
            ? pluginPermissionStanding(l10n, permission)
            : pluginEntryStanding(l10n, entry, permission),
        if (mayAnswer && state.needsNewerApp(slug))
          l10n.pluginConsentNeedsNewerApp,
      ],
    );

    if (!mayAnswer || answerable == null) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: PermissionRow(reason: reason, facts: facts),
      );
    }
    if (entry?.kind == PluginConsentKind.riskRaised) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PermissionRow(reason: reason, facts: facts),
            const BgeGap.xs(),
            Wrap(
              spacing: tokens.spaceSm,
              runSpacing: tokens.spaceSm,
              children: [
                _riskButton(context, answerable, granted: true),
                _riskButton(context, answerable, granted: false),
              ],
            ),
          ],
        ),
      );
    }

    // Held through a switch's own answer, and disabled by any other.
    final available =
        enabled &&
        (state.writing == null || state.writing is PluginConsentToggling);
    return BgeOnlineOnly(
      enabled: available,
      showNote: false,
      child: BgeRowFocusRing(
        outsideSides: true,
        builder: (context, row) => SwitchListTile(
          key: switchKey(slug),
          focusNode: row.focusNode,
          onFocusChange: row.onFocusChange,
          contentPadding: EdgeInsets.zero,
          title: Text(reason),
          subtitle: facts,
          value: answerable.decision == PluginConsentDecision.granted,
          onChanged: available && !BgeConnectivityScope.offlineOf(context)
              ? (on) => unawaited(_answer(context, answerable, granted: on))
              : null,
        ),
      ),
    );
  }

  Widget _riskButton(
    BuildContext context,
    PluginRequestedPermission permission, {
    required bool granted,
  }) {
    final l10n = PluginsLocalizations.of(context);
    final saving =
        state.writing ==
        PluginConsentToggling(permission.slug, granted: granted);
    final available = enabled && (saving || !state.busy);
    final label = switch ((saving, granted)) {
      (true, _) => l10n.pluginConsentSaving,
      (false, true) => l10n.pluginConsentKeepAllowing,
      (false, false) => l10n.pluginConsentDontAllow,
    };

    return BgeOnlineOnly(
      key: ValueKey(granted),
      enabled: available,
      showNote: false,
      child: BgeInertButton(
        inert: saving,
        label: label,
        // Which permission, where several have the same two buttons.
        hint: permission.reason,
        onPressed: available && !BgeConnectivityScope.offlineOf(context)
            ? () => unawaited(_answer(context, permission, granted: granted))
            : null,
        builder: (context, focusNode, onPressed) => OutlinedButton.icon(
          key: granted ? keepKey(permission.slug) : refuseKey(permission.slug),
          focusNode: focusNode,
          onPressed: onPressed,
          style: saving
              ? BgeInertButton.heldStyle(context, muted: false)
              : null,
          icon: saving
              ? const BgeSpinner()
              : Icon(granted ? Icons.check : Icons.close),
          label: Text(label),
        ),
      ),
    );
  }
}
