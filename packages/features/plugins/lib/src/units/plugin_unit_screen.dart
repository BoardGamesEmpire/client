import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/consent_outcome.dart';
import 'package:plugins/src/consent/widgets/critical_confirmation.dart';
import 'package:plugins/src/consent/widgets/feature_states.dart';
import 'package:plugins/src/consent/widgets/optional_permissions.dart';
import 'package:plugins/src/consent/widgets/review_section.dart';
import 'package:plugins/src/consent/widgets/settled_permissions.dart';
import 'package:plugins/src/consent/widgets/staged_update_section.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/units/widgets/switch_on_section.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A plugin's page for a household, or for the signed-in user (#801): what it
/// asks of them, and their own switch for it.
///
/// Decoupled from DI like the server's page for it: the caller resolves the
/// per-server [PluginUnitRemoteDataSource]. One [PluginConsentBloc] reads all
/// of the page, on opening and whenever it comes back into view, and says what
/// a read that fails in part means.
///
/// ## Switched off
///
/// The page is a form, the [SwitchOnSection]. What was chosen and typed is
/// kept here until the plugin is on, through every read and every refusal, so
/// that nobody gives a token twice. A refusal about settings is shown on
/// them. Somebody else may switch it on first, which ends the form, and then
/// the page says what became of anything chosen or typed.
///
/// ## Switched on
///
/// Where it stands, what waits for an answer, what an update that waits for a
/// server admin adds, its features, a row that opens its settings, and Switch
/// off, which asks first. Declining a review switches the plugin off, so that
/// asks first too, and says so. Which optional permissions of the update are
/// switched on is kept here for as long as it waits.
///
/// A plugin that can't run here says so, and that a server admin has to fix
/// it: nothing here ever asks a household or a user to. Switch off stays, and
/// is all there is for one whose manifest the server can't read.
///
/// ## Keeping keyboard focus
///
/// Every control can leave the page with the answer it gave. Focus then goes to
/// the Dismiss of the banner that says what came of it, else to Switch off,
/// else to the app bar's title. One of the waiting update's that leaves with
/// no banner hands it to that section's heading, which hands it on to the
/// banner if one follows.
class PluginUnitScreen extends StatelessWidget {
  const PluginUnitScreen({
    required this.remote,
    required this.unit,
    required this.slug,
    required this.onOpenSettings,
    super.key,
  });

  static const Key loadingKey = Key('plugin_unit.loading');
  static const Key deniedKey = Key('plugin_unit.denied');
  static const Key goneKey = Key('plugin_unit.gone');
  static const Key errorKey = Key('plugin_unit.error');
  static const Key settingsKey = Key('plugin_unit.settings');
  static const Key switchOffKey = Key('plugin_unit.switch_off');
  static const Key outcomeKey = Key('plugin_unit.outcome');

  final PluginUnitRemoteDataSource remote;

  /// Whose page this is: a household's or the user's.
  final PluginUnit unit;

  final String slug;

  /// Opens the settings of a plugin that is on, given its name for their page.
  final void Function(BuildContext context, String slug, String name)
  onOpenSettings;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginConsentBloc>(
    // Keyed on both: go_router keys a page by its path pattern, so going from
    // one plugin's page to another's rebuilds this in place.
    key: ValueKey<(PluginUnit, String)>((unit, slug)),
    create: (_) =>
        PluginConsentBloc(remote: remote, unit: unit, slug: slug)
          ..add(const PluginConsentLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<PluginConsentBloc>().add(
          const PluginConsentLoadRequested(),
        ),
        child: _PluginUnitView(
          unit: unit,
          onOpenSettings: (context, name) =>
              onOpenSettings(context, slug, name),
        ),
      ),
    ),
  );
}

class _PluginUnitView extends StatefulWidget {
  const _PluginUnitView({required this.unit, required this.onOpenSettings});

  final PluginUnit unit;
  final void Function(BuildContext context, String name) onOpenSettings;

  @override
  State<_PluginUnitView> createState() => _PluginUnitViewState();
}

class _PluginUnitViewState extends State<_PluginUnitView> {
  /// On the app bar's title, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin unit heading',
    skipTraversal: true,
  );

  /// Round everything above the footer. It takes no focus itself.
  final FocusNode _body = FocusNode(
    debugLabel: 'plugin unit body',
    canRequestFocus: false,
    skipTraversal: true,
  );

  final FocusNode _settingsHeading = FocusNode(
    debugLabel: 'plugin unit settings heading',
    skipTraversal: true,
  );

  /// Round the waiting update's section. It takes no focus itself.
  final FocusNode _update = FocusNode(
    debugLabel: 'plugin unit update',
    canRequestFocus: false,
    skipTraversal: true,
  );

  final FocusNode _updateHeading = FocusNode(
    debugLabel: 'plugin unit update heading',
    skipTraversal: true,
  );

  final FocusNode _settingsRow = FocusNode(debugLabel: 'plugin unit settings');
  final FocusNode _switchOff = FocusNode(debugLabel: 'plugin unit switch off');
  final FocusNode _dismiss = FocusNode(debugLabel: 'plugin unit dismiss');

  /// What was chosen for each optional permission while the plugin is off.
  final Map<String, bool> _choices = {};

  /// Which of the optional permissions a waiting update adds are switched on.
  final Map<String, bool> _updateChoices = {};

  /// The last read of the waiting update, which [_updateChoices] are made on.
  PluginConsentSurface? _updateChosenOn;

  /// The form of the settings a switch-on sends, over the last read of them.
  /// Null where the plugin has none.
  PluginSettingsController? _settings;

  /// The last read that had the plugin off, which [_choices] are made on. Null
  /// once it is on.
  PluginConsentReady? _chosenOn;

  /// Whether the plugin went on with something chosen or typed here, which the
  /// bloc was told of. False again once it is off.
  bool _draftDropped = false;

  /// How many answers this has seen reported.
  int _answered = 0;

  PluginConsentBloc get _bloc => context.read<PluginConsentBloc>();

  bool get _ofUser => widget.unit is PluginUserUnit;

  void _onState(BuildContext context, PluginConsentState state) {
    if (state is PluginConsentReady) {
      _keepDraft(state);
      _keepUpdateChoices(state);
    }
    _handFocusOn();
    if (state is! PluginConsentShown || state.answers == _answered) return;
    _answered = state.answers;
    if (state is! PluginConsentReady) return;
    if (state.outcome != null) _handFocusToLateReport();
    if (state.outcome
        case PluginConsentRefusal(
          :final refusal,
        )
        when _aboutSettings(refusal)) {
      _showSettings(refusal.settingsIssues);
    }
  }

  /// Drops what was switched on for a waiting update once it means nothing:
  /// with the update gone or the plugin off, and for what a read of the update
  /// no longer offers to choose, as once it has been agreed to. A hidden choice
  /// would come back switched on. One whose risk is higher by now goes too.
  void _keepUpdateChoices(PluginConsentReady state) {
    if (state.switchedOff || state.update == null) {
      _updateChoices.clear();
      _updateChosenOn = null;
    } else if (state.update case final PluginStagedUpdateRead update) {
      final offered = {for (final p in update.choosable) p.slug};
      _updateChoices.removeWhere((slug, _) => !offered.contains(slug));
      _dropRisen(_updateChoices, from: _updateChosenOn, to: update.surface);
      _updateChosenOn = update.surface;
    }
  }

  /// Drops from [choices] each permission that was switched on at a lower risk
  /// than the next read has it at: that yes was to less than it would allow
  /// now. One switched off stays so.
  static void _dropRisen(
    Map<String, bool> choices, {
    required PluginConsentSurface? from,
    required PluginConsentSurface to,
  }) {
    if (from == null) return;
    final before = {for (final p in from.permissions) p.slug: p.riskLevel};
    for (final PluginRequestedPermission(:slug, :riskLevel) in to.permissions) {
      final chosenAt = before[slug];
      // The levels are in order, with one that isn't known above the rest.
      if (chosenAt != null &&
          riskLevel.index > chosenAt.index &&
          (choices[slug] ?? false)) {
        choices.remove(slug);
      }
    }
  }

  /// An Accept for the waiting update is reported once that has been read
  /// back. Its button has by then left, with its focus on the section's
  /// heading, or stands disabled with nothing left switched on.
  void _handFocusToLateReport() {
    if (!_update.hasFocus) return;
    final focused = FocusManager.instance.primaryFocus;
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      to: () {
        if (focused != _updateHeading && nodeTakesFocus(focused)) return null;
        return nodeTakesFocus(_dismiss) ? _dismiss : null;
      },
    );
  }

  static bool _aboutSettings(PluginRefusal refusal) =>
      refusal.code == PluginRefusalCode.unitSettingsRequired ||
      refusal.code == PluginRefusalCode.settingsInvalid;

  /// Takes the user to what the server wants of the settings: the first one it
  /// named, which the form does, or else the form as a whole.
  void _showSettings(List<PluginSettingsIssue> issues) {
    final form = _settings;
    if (form == null) return;
    if (issues.isNotEmpty) {
      form.showIssues(issues);
      return;
    }
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => nodeTakesFocus(_settingsHeading) ? _settingsHeading : null,
      reveal: FocusReveal.always,
    );
  }

  /// Carries what was chosen and typed from read to read for as long as the
  /// plugin is off, and drops it once it is on. Unless this page's own
  /// switch-on is what is being reported, that is said too.
  void _keepDraft(PluginConsentReady state) {
    if (!state.switchedOff) {
      final answers = switch (_chosenOn) {
        null => const <PluginConsentAnswer>[],
        final shown => SwitchOnSection.changesIn(shown, _choices),
      };
      final settingsEdited = _settings?.edited ?? false;
      if (state.answers == _answered &&
          (answers.isNotEmpty || settingsEdited)) {
        _draftDropped = true;
        _bloc.add(
          PluginConsentDraftDropped(
            answers: answers,
            settingsEdited: settingsEdited,
          ),
        );
      }
      _chosenOn = null;
      _choices.clear();
      _replaceSettings(null);
      return;
    }
    final chosenOn = _chosenOn;
    _chosenOn = state;
    _draftDropped = false;
    // As for a waiting update: a hidden choice would come back switched on.
    final asked = {for (final p in state.surface.permissions) p.slug};
    _choices.removeWhere((slug, _) => !asked.contains(slug));
    _dropRisen(_choices, from: chosenOn?.surface, to: state.surface);
    // Settings the server refuses to give leave no form, and what was typed
    // waits for the read that has them again.
    if (state.settings case PluginUnitSettingsRead(:final settings)) {
      final old = _settings;
      if (settings == null) {
        _replaceSettings(null);
      } else {
        // The settings are kept while the plugin is off, so an empty document
        // is what was left in it, and no default belongs there.
        final saved = state.features.standing.consent.lastActAt != null;
        if (old == null || old.settings != settings || old.saved != saved) {
          _replaceSettings(
            PluginSettingsController(settings, saved: saved, carryFrom: old),
          );
        }
      }
    }
  }

  void _replaceSettings(PluginSettingsController? next) {
    final old = _settings;
    _settings = next;
    next?.edits.addListener(_onSettingsEdited);
    // Its fields are still on screen until this frame is over.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  /// Takes down a refusal that was about what is being edited.
  void _onSettingsEdited() {
    final state = _bloc.state;
    if (state is! PluginConsentShown) return;
    if (state.outcome
        case PluginConsentRefusal(
          :final refusal,
        )
        when _aboutSettings(refusal)) {
      _bloc.add(const PluginConsentOutcomeDismissed());
    }
  }

  /// Hands keyboard focus on when the control that has it leaves the page:
  /// see the screen's doc. Runs before the frame that takes the control away.
  void _handFocusOn() {
    final onDismiss = _dismiss.hasFocus;
    if (!onDismiss && !_body.hasFocus) return;
    final focused = FocusManager.instance.primaryFocus;
    final inUpdate = _update.hasFocus;
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      to: () {
        if (nodeTakesFocus(focused)) return null;
        // A control that is only disabled stays where the user left it.
        if (!onDismiss && nodeIsBuilt(focused)) return null;
        return [
          if (!onDismiss) _dismiss,
          if (inUpdate) _updateHeading,
          _switchOff,
        ].firstWhere(nodeTakesFocus, orElse: () => _heading);
      },
    );
  }

  /// Sends what the form holds, once it passes its own checks and every
  /// Critical permission in it is confirmed.
  Future<void> _switchOn(PluginConsentReady state) async {
    if (state.busy) return;
    final bloc = _bloc;
    final form = _settings;
    final settings = form?.submit();
    if (form != null && settings == null) return;
    final answers = SwitchOnSection.answersFor(state, _choices);
    final allowed = [
      for (final answer in answers)
        if (answer.granted) ?state.permissionOf(answer.slug),
    ];
    if (!await confirmCritical(context, allowed) || bloc.isClosed) return;
    // It went on behind the question, and the page has said what was lost.
    if (_draftDropped) return;
    bloc.add(
      PluginConsentSwitchedOn(
        shown: state.surface,
        answers: answers,
        settings:
            settings == null ||
                (settings.config == null && settings.secrets.isEmpty)
            ? null
            : settings,
      ),
    );
  }

  Future<void> _confirmSwitchOff(String name) async {
    final l10n = PluginsLocalizations.of(context);
    final bloc = _bloc;
    final confirmed = await _confirm(
      title: l10n.pluginSwitchOffConfirmTitle(name),
      body: _ofUser
          ? l10n.pluginSwitchOffUserConfirmBody
          : l10n.pluginSwitchOffHouseholdConfirmBody,
      action: l10n.pluginSwitchOff,
    );
    if (!confirmed || bloc.isClosed) return;
    bloc.add(const PluginConsentSwitchedOff());
  }

  /// Asks before turning down what the plugin waits for, since that switches
  /// it off.
  Future<void> _decline(PluginConsentReady state) async {
    if (state.busy) return;
    final l10n = PluginsLocalizations.of(context);
    final bloc = _bloc;
    final confirmed = await _confirm(
      title: l10n.pluginDeclineConfirmTitle,
      body: l10n.pluginDeclineConfirmBody(state.name),
      action: l10n.pluginConsentDecline,
    );
    if (!confirmed || bloc.isClosed) return;
    bloc.add(
      PluginConsentDeclined(
        shown: state.surface,
        answers: [
          for (final permission in state.acceptable)
            PluginConsentAnswer.to(permission, granted: false),
        ],
      ),
    );
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final cancel = PluginsLocalizations.of(context).pluginCancel;
    final confirmed = await showBgeDialog<bool>(
      context,
      semanticLabel: title,
      builder: (dialogContext) => BgeAlertDialog(
        title: title,
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  @override
  void dispose() {
    _settings?.dispose();
    _heading.dispose();
    _body.dispose();
    _settingsHeading.dispose();
    _update.dispose();
    _updateHeading.dispose();
    _settingsRow.dispose();
    _switchOff.dispose();
    _dismiss.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final inset = BgeTokens.of(context).spaceLg;

    return BlocConsumer<PluginConsentBloc, PluginConsentState>(
      listener: _onState,
      builder: (context, state) => BgePage.slivers(
        title: Focus(
          focusNode: _heading,
          child: Text(
            state is PluginConsentShown ? state.name : l10n.pluginListTitle,
          ),
        ),
        width: BgePageWidth.pane,
        // As on the server's page for a plugin: the bottom inset ends the
        // slivers, so that an empty footer is no band.
        padding: EdgeInsets.fromLTRB(inset, inset, inset, 0),
        // On every build, in every state, so the page keeps one tree.
        footer: _footer(state),
        slivers: [
          switch (state) {
            PluginConsentLoading() => BgeStateSliver(
              child: BgeLoadingState(
                key: PluginUnitScreen.loadingKey,
                label: l10n.pluginDetailLoading,
              ),
            ),
            PluginConsentDenied() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginUnitScreen.deniedKey,
                icon: Icons.lock_outline,
                title: l10n.pluginDeniedTitle,
                body: _ofUser
                    ? l10n.pluginUnitDeniedUserBody
                    : l10n.pluginUnitDeniedHouseholdBody,
              ),
            ),
            PluginConsentGone() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginUnitScreen.goneKey,
                icon: Icons.search_off_outlined,
                title: l10n.pluginDetailGoneTitle,
                body: l10n.pluginDetailGoneBody,
              ),
            ),
            PluginConsentFailed(:final refusal, :final retrying) =>
              BgeStateSliver(
                child: BgeErrorState(
                  key: PluginUnitScreen.errorKey,
                  icon: Icons.cloud_off_outlined,
                  title: l10n.pluginDetailErrorTitle,
                  body: refusal == null
                      ? l10n.pluginListErrorBody
                      : pluginRefusalCopyAt(l10n, refusal, widget.unit),
                  retryLabel: l10n.pluginRetry,
                  retrying: retrying,
                  retryProgressLabel: l10n.pluginDetailLoading,
                  onRetry: () => _bloc.add(const PluginConsentLoadRequested()),
                ),
              ),
            final PluginConsentShown shown => SliverToBoxAdapter(
              child: Focus(
                focusNode: _body,
                includeSemantics: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...switch (shown) {
                      PluginConsentUnreadable(:final switchedOff) => [
                        _about(context, shown.name),
                        ..._onlySwitchOff(
                          context,
                          shown,
                          why: l10n.pluginUnitUnreadable,
                          switchedOff: switchedOff,
                        ),
                      ],
                      PluginConsentOutOfScope(
                        :final surface,
                        :final switchedOff,
                      ) =>
                        [
                          _about(context, shown.name, surface),
                          ..._onlySwitchOff(
                            context,
                            shown,
                            why: l10n.pluginUnitOutOfScope,
                            switchedOff: switchedOff,
                          ),
                        ],
                      PluginConsentReady(switchedOff: true) => [
                        _about(context, shown.name, shown.surface),
                        SwitchOnSection(
                          state: shown,
                          unit: widget.unit,
                          choices: _choices,
                          onChosen: (slug, {required allowed}) =>
                              setState(() => _choices[slug] = allowed),
                          onSwitchOn: () => unawaited(_switchOn(shown)),
                          settings: _settings,
                          settingsHeading: _settingsHeading,
                        ),
                      ],
                      PluginConsentReady() => [
                        _about(context, shown.name, shown.surface),
                        ..._switchedOn(context, shown),
                      ],
                    },
                  ],
                ),
              ),
            ),
          },
          const SliverToBoxAdapter(child: BgeGap.lg()),
        ],
      ),
    );
  }

  /// What came of the last answer.
  Widget _footer(PluginConsentState state) {
    if (state is! PluginConsentShown || state.outcome == null) {
      return const SizedBox.shrink();
    }
    final tokens = BgeTokens.of(context);

    return Padding(
      key: PluginUnitScreen.outcomeKey,
      padding: EdgeInsets.only(top: tokens.spaceSm, bottom: tokens.spaceLg),
      child: PluginConsentOutcomeBanner(
        state: state,
        unit: widget.unit,
        dismiss: _dismiss,
      ),
    );
  }

  /// What the plugin is, its name whole, as the app bar cuts a long one short.
  /// Only its name where the server can't read it, without a [surface].
  Widget _about(
    BuildContext context,
    String name, [
    PluginConsentSurface? surface,
  ]) {
    final l10n = PluginsLocalizations.of(context);

    return PluginSection(
      children: [
        BgeHeading(
          name,
          headingLevel: 2,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (surface != null) ...[
          const BgeGap.sm(),
          if (surface.description.isNotEmpty) Text(surface.description),
          Text(l10n.pluginVersion(surface.version)),
        ],
      ],
    );
  }

  /// What is left of a plugin that can't run here for the reason [why], which
  /// no household or user can do anything about.
  List<Widget> _onlySwitchOff(
    BuildContext context,
    PluginConsentShown state, {
    required String why,
    required bool switchedOff,
  }) {
    final l10n = PluginsLocalizations.of(context);

    return [
      PluginSection(
        heading: l10n.pluginStatusHeading,
        children: [
          if (switchedOff) Text(l10n.pluginStateOff),
          Text(why),
        ],
      ),
      if (!switchedOff) _switchOffSection(context, state),
    ];
  }

  List<Widget> _switchedOn(BuildContext context, PluginConsentReady state) {
    final l10n = PluginsLocalizations.of(context);
    final PluginUnitFeatures(:standing, :serverEnabled) = state.features;
    final settings = state.settings;

    return [
      PluginSection(
        heading: l10n.pluginStatusHeading,
        children: [
          Text(
            pluginUnitStateLine(
              l10n,
              standing,
              enabled: true,
              serverEnabled: serverEnabled,
              // Nothing of such a plugin can be read to show here.
              manifestUnreadable: false,
            ),
          ),
          if (settings case PluginUnitSettingsRefused(:final code))
            Text(
              code == PluginRefusalCode.unitScope
                  ? l10n.pluginUnitOutOfScope
                  : l10n.pluginUnitSettingsUnusable,
            ),
        ],
      ),
      PluginReviewSection(
        state: state,
        onDecline: () => unawaited(_decline(state)),
      ),
      Focus(
        focusNode: _update,
        includeSemantics: false,
        child: PluginStagedUpdateSection(
          state: state,
          choices: _updateChoices,
          onChosen: (slug, {required allowed}) =>
              setState(() => _updateChoices[slug] = allowed),
          headingFocus: _updateHeading,
        ),
      ),
      OptionalPermissionsSection(state: state),
      SettledPermissionsSection(state: state),
      FeatureStatesSection(state: state),
      if (state.opensSettings) _settingsTile(context, state.name),
      _switchOffSection(context, state),
    ];
  }

  Widget _settingsTile(BuildContext context, String name) => Padding(
    padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceLg),
    child: BgeRowFocusRing(
      focusNode: _settingsRow,
      // Its page hands focus back to the row.
      focusOnTap: true,
      outsideSides: true,
      builder: (context, row) => ListTile(
        key: PluginUnitScreen.settingsKey,
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.tune),
        title: Text(PluginsLocalizations.of(context).pluginSettingsHeading),
        trailing: const Icon(Icons.chevron_right),
        onTap: row.onTap(() => widget.onOpenSettings(context, name)),
      ),
    ),
  );

  Widget _switchOffSection(BuildContext context, PluginConsentShown state) {
    final l10n = PluginsLocalizations.of(context);
    final switching = state.writing is PluginConsentSwitching;
    final waits = state.busy && !switching;
    final label = switching ? l10n.pluginSwitchingOff : l10n.pluginSwitchOff;

    return PluginSection(
      heading: l10n.pluginUnitSwitchOffHeading,
      children: [
        BgeOnlineOnly(
          enabled: !waits,
          child: BgeInertButton(
            inert: switching,
            label: label,
            focusNode: _switchOff,
            onPressed: waits || BgeConnectivityScope.offlineOf(context)
                ? null
                : () => unawaited(_confirmSwitchOff(state.name)),
            builder: (context, focusNode, onPressed) => BgeBusyInView(
              busy: switching,
              child: OutlinedButton.icon(
                key: PluginUnitScreen.switchOffKey,
                focusNode: focusNode,
                onPressed: onPressed,
                style: switching
                    ? BgeInertButton.heldStyle(context, muted: false)
                    : null,
                icon: switching
                    ? const BgeSpinner()
                    : const Icon(Icons.power_settings_new),
                label: Text(label),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
