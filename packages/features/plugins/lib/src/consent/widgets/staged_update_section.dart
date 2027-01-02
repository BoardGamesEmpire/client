import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/critical_confirmation.dart';
import 'package:plugins/src/consent/widgets/permission_choice_row.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What an update that waits for a server admin adds, with one Accept that
/// agrees early to what can be (#801): every permission it adds as required,
/// and of the optional ones those that are switched on. A switch is a choice
/// and no write. Nothing with no update to agree to.
///
/// There is no Decline, as the server takes no refusal ahead of the update:
/// leaving it is fine, and the unit decides once the update is in. Nor can an
/// early yes be taken back before then, so one given shows with no switch.
///
/// A permission that can't be agreed to here is listed with why, and one the
/// update requires and the running version asks for too with where on the page
/// it is answered, so that a unit that lacks something for the update is told
/// what.
///
/// What was switched on is the page's to keep, in [choices], so that it
/// outlives this widget.
///
/// Sends to the [PluginConsentBloc] above it.
class PluginStagedUpdateSection extends StatelessWidget {
  const PluginStagedUpdateSection({
    required this.state,
    required this.choices,
    required this.onChosen,
    this.headingFocus,
    super.key,
  });

  static const Key acceptKey = Key('plugin_consent.update_accept');
  static const Key retryKey = Key('plugin_consent.update_retry');
  static Key choiceKey(String slug) =>
      Key('plugin_consent.update_choice.$slug');

  final PluginConsentReady state;

  /// Whether each optional permission is to be agreed to, by its slug, where
  /// its switch was moved here. One that wasn't is off.
  final Map<String, bool> choices;
  final void Function(String slug, {required bool allowed}) onChosen;

  /// As for [PluginSection.headingFocus].
  final FocusNode? headingFocus;

  /// What an Accept sends: the required permissions, and the optional ones
  /// switched on.
  List<PluginRequestedPermission> _allowedBy(PluginStagedUpdateRead update) =>
      riskiestFirst([
        ...update.acceptable,
        for (final permission in update.choosable)
          if (choices[permission.slug] ?? false) permission,
      ]);

  Future<void> _accept(
    BuildContext context,
    PluginStagedUpdateRead update,
  ) async {
    if (state.busy) return;
    final bloc = context.read<PluginConsentBloc>();
    final allowed = _allowedBy(update);
    if (!await confirmCritical(context, allowed) || bloc.isClosed) return;
    bloc.add(
      PluginConsentPreConsented(
        shown: update.surface,
        answers: [
          for (final permission in allowed)
            PluginConsentAnswer.to(permission, granted: true),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final update = state.update;
    if (update == null) return const SizedBox.shrink();

    return PluginSection(
      heading: PluginsLocalizations.of(context).pluginStagedHeading,
      headingFocus: headingFocus,
      children: switch (update) {
        PluginStagedUpdateReading() => _reading(context, update),
        PluginStagedUpdateUnread() => [_unread(context, update)],
        PluginStagedUpdateRead() => _read(context, update),
      },
    );
  }

  /// Nothing here is announced: what the read brings says itself where it has
  /// to.
  List<Widget> _reading(
    BuildContext context,
    PluginStagedUpdateReading update,
  ) {
    final l10n = PluginsLocalizations.of(context);

    return [
      Text(l10n.pluginStagedWaiting(update.version)),
      const BgeGap.md(),
      MergeSemantics(
        child: Row(
          children: [
            const BgeSpinner(tint: BgeSpinnerTint.theme),
            const BgeGap.sm(axis: Axis.horizontal),
            Expanded(child: Text(l10n.pluginConsentLoading)),
          ],
        ),
      ),
    ];
  }

  Widget _unread(BuildContext context, PluginStagedUpdateUnread update) {
    final l10n = PluginsLocalizations.of(context);
    final PluginStagedUpdateUnread(:version, :retrying) = update;
    final label = retrying ? l10n.pluginConsentLoading : l10n.pluginRetry;

    return BgeInlineBanner(
      tone: BgeBannerTone.warning,
      message: l10n.pluginStagedUnread(version),
      // The page opens at its head, and this is one part of it.
      reveal: false,
      action: BgeInertButton(
        inert: retrying,
        label: label,
        onPressed: () => context.read<PluginConsentBloc>().add(
          const PluginConsentLoadRequested(),
        ),
        builder: (context, focusNode, onPressed) => TextButton(
          key: retryKey,
          focusNode: focusNode,
          onPressed: onPressed,
          style: retrying
              ? BgeInertButton.heldStyle(context, muted: false)
              : null,
          child: Text(label),
        ),
      ),
    );
  }

  List<Widget> _read(BuildContext context, PluginStagedUpdateRead update) {
    final l10n = PluginsLocalizations.of(context);
    final version = update.surface.version;
    final acceptable = update.acceptable;
    final choosable = update.choosable;
    final optional = riskiestFirst(update.optional);
    final lastSwitch = optional.lastWhereOrNull(choosable.contains);
    // What is added as required and not yet agreed to.
    final added = riskiestFirst(
      update.required.where((permission) => permission.stagedOnly),
    );
    final running = riskiestFirst(
      update.required.where((permission) => !permission.stagedOnly),
    );

    return [
      Text(
        acceptable.isNotEmpty
            ? l10n.pluginStagedIntro(version)
            : update.agreed
            ? l10n.pluginStagedAgreed(version)
            : update.agreedRequired
            ? l10n.pluginStagedAgreedRequired(version)
            : !update.addsRequired && choosable.isNotEmpty
            ? l10n.pluginStagedOptional(version)
            : l10n.pluginStagedWaiting(version),
      ),
      for (final permission in added)
        ..._row(update, permission, _standing(l10n, permission)),
      for (final permission in optional) ...[
        if (choosable.contains(permission))
          KeyedSubtree(
            key: ValueKey(permission.slug),
            child: PermissionChoiceRow(
              switchKey: choiceKey(permission.slug),
              reason: permission.reason,
              facts: _facts(
                update,
                permission,
                _choiceStanding(l10n, permission),
              ),
              allowed: choices[permission.slug] ?? false,
              held: state.busy,
              onChosen: (allowed) =>
                  onChosen(permission.slug, allowed: allowed),
            ),
          )
        else
          ..._row(update, permission, _choiceStanding(l10n, permission)),
        if (permission == lastSwitch) ...[
          const BgeGap.sm(),
          Text(l10n.pluginStagedLasting),
        ],
      ],
      if (acceptable.isNotEmpty || choosable.isNotEmpty) ...[
        const BgeGap.md(),
        _acceptButton(context, update),
        const BgeGap.sm(),
        Text(l10n.pluginStagedLeave(state.name)),
      ],
      // Neither Accept nor leaving it is about these.
      for (final permission in running)
        ..._row(update, permission, _whereAnswered(l10n, permission)),
    ];
  }

  static PermissionFacts _facts(
    PluginStagedUpdateRead update,
    PluginRequestedPermission permission,
    List<String> standing,
  ) => PermissionFacts(
    slug: permission.slug,
    required: permission.required,
    feature: pluginFeatureLabel(update.surface.features, permission.feature),
    risk: permission.riskLevel,
    standing: standing,
  );

  static List<Widget> _row(
    PluginStagedUpdateRead update,
    PluginRequestedPermission permission,
    List<String> standing,
  ) => [
    const BgeGap.md(),
    PermissionRow(
      reason: permission.reason,
      facts: _facts(update, permission, standing),
    ),
  ];

  /// Why [permission] can't be answered here, or null where it can.
  static String? _blocked(
    PluginsLocalizations l10n,
    PluginRequestedPermission permission,
  ) => !permission.grantable
      ? l10n.pluginConsentUngrantable
      : permission.riskLevel == RiskLevel.unknown
      ? l10n.pluginConsentNeedsNewerApp
      : null;

  /// Where a required permission the update adds stands, a line each.
  static List<String> _standing(
    PluginsLocalizations l10n,
    PluginRequestedPermission permission,
  ) => [
    if (permission.staleRisk)
      l10n.pluginConsentRiskRaised
    // One that can't be allowed waits for no answer, unless it was refused.
    else if (permission.grantable ||
        permission.decision == PluginConsentDecision.denied)
      ...pluginPermissionStanding(l10n, permission),
    ?_blocked(l10n, permission),
  ];

  /// As [_standing], for an optional one, which waits for nothing.
  static List<String> _choiceStanding(
    PluginsLocalizations l10n,
    PluginRequestedPermission permission,
  ) {
    if (permission.decision == PluginConsentDecision.granted) {
      return pluginPermissionStanding(l10n, permission);
    }
    return [
      if (permission.staleRisk)
        l10n.pluginConsentRiskRaised
      else if (permission.decision == PluginConsentDecision.denied)
        ...pluginPermissionStanding(l10n, permission),
      ?_blocked(l10n, permission),
    ];
  }

  /// Where on the page to answer what the running version asks for too, or why
  /// it can't be.
  List<String> _whereAnswered(
    PluginsLocalizations l10n,
    PluginRequestedPermission permission,
  ) => [
    if (_blocked(l10n, permission) case final why?)
      why
    else if (state.permissionOf(permission.slug) case final asked?)
      if (asked.required)
        l10n.pluginStagedAnswerReview
      else
        l10n.pluginStagedAnswerOptional,
  ];

  Widget _acceptButton(BuildContext context, PluginStagedUpdateRead update) {
    final l10n = PluginsLocalizations.of(context);
    final accepting = state.writing is PluginConsentPreConsenting;
    final nothing = !accepting && _allowedBy(update).isEmpty;
    final available = !nothing && (accepting || !state.busy);
    final label = accepting
        ? l10n.pluginConsentAccepting
        : l10n.pluginStagedAccept;

    return BgeOnlineOnly(
      enabled: available,
      child: Semantics(
        hint: nothing ? l10n.pluginStagedChooseFirst : null,
        child: BgeInertButton(
          inert: accepting,
          label: label,
          onPressed: available && !BgeConnectivityScope.offlineOf(context)
              ? () => unawaited(_accept(context, update))
              : null,
          builder: (context, focusNode, onPressed) => BgeBusyInView(
            busy: accepting,
            child: FilledButton.icon(
              key: acceptKey,
              focusNode: focusNode,
              onPressed: onPressed,
              style: accepting
                  ? BgeInertButton.heldStyle(context, muted: false)
                  : null,
              icon: accepting ? const BgeSpinner() : const Icon(Icons.check),
              label: Text(label),
            ),
          ),
        ),
      ),
    );
  }
}
