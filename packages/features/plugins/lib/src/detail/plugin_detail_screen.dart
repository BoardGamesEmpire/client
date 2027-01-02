import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/consent/plugin_consent_bloc.dart';
import 'package:plugins/src/consent/plugin_consent_event.dart';
import 'package:plugins/src/consent/plugin_consent_state.dart';
import 'package:plugins/src/consent/widgets/consent_outcome.dart';
import 'package:plugins/src/consent/widgets/consent_unread.dart';
import 'package:plugins/src/consent/widgets/feature_states.dart';
import 'package:plugins/src/consent/widgets/optional_permissions.dart';
import 'package:plugins/src/consent/widgets/review_section.dart';
import 'package:plugins/src/consent/widgets/settled_permissions.dart';
import 'package:plugins/src/detail/plugin_detail_bloc.dart';
import 'package:plugins/src/detail/plugin_detail_event.dart';
import 'package:plugins/src/detail/plugin_detail_state.dart';
import 'package:plugins/src/widgets/plugin_execution_mode_section.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_not_running_note.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:plugins/src/widgets/plugin_restart_note.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One plugin's page (#238): what it is, where it stands, what it asks of the
/// server (#237), its Server switch, how it runs (#1267), and what it adds with
/// whether each part is on. A switched-on plugin that isn't running says so
/// above everything else, naming the process.
///
/// Where the plugin has settings, a row under its status opens them (#1241),
/// for a caller who manages plugins.
///
/// Decoupled from DI like the list screen: the caller resolves the per-server
/// [PluginRemoteDataSource], the [PluginUnitRemoteDataSource] and the
/// session's [CallerAccessRepository]. The
/// screen takes a slug rather than a row, and reads the plugin itself, again
/// whenever it comes back into view. [PluginDetailBloc] says how a change and
/// a read that overlap settle.
///
/// ## The switch
///
/// One button, offered while the caller manages every plugin (#456), gated
/// while offline (#49). Switching off asks first, since it stops the plugin
/// for everyone on the server. The button stays enabled and focused through
/// its own change and reads as busy, so a press then sends nothing. What the
/// change did is in the page's footer, which is always built, so the banner is
/// seen and announced and moves no control.
///
/// ## How it runs
///
/// The mode is said to whoever can read the plugin. The choice of it is a menu,
/// offered and gated as the switch is. Choosing to run inside the server, a
/// plugin that runs in its own process now, asks first. While one of the two
/// writes is out the other's control is unavailable, and only the one that
/// started it says it is busy.
///
/// ## Permissions
///
/// What the plugin asks of the server has a bloc of its own, the
/// [PluginConsentBloc], and is read beside the plugin: on opening, on coming
/// back into view, when a failed page is tried again, and after a change made
/// here, since a feature can be off because the plugin is. Each bloc reads
/// again by itself once access allows it. An answer has the plugin read again
/// in turn, for its state, and so does finding it gone while the page shows
/// it. No read of the plugin has the permissions read, or a plugin that is
/// gone would have the two set each other off for ever. The page shows the
/// plugin without waiting for them, and they fail and are tried again on their
/// own.
///
/// A caller who can't manage plugins reads them with no controls. A review
/// for the server can't be declined, so it says that the plugin can be
/// switched off instead.
///
/// An answer on its way disables the switch and the menu, and a change to
/// either disables the answers, as the two disable each other. What an answer
/// did is a banner of its own beside the switch's in the footer.
///
/// ## Keeping keyboard focus
///
/// The button, the menu, the settings row, the controls that answer for a
/// permission and each banner's Dismiss can leave the page: access falls, a
/// read finds the plugin gone, an answer settles what the control was for, or
/// the banner is dismissed. If that control had focus, or the open menu did,
/// it goes to a banner's Dismiss, the control's own banner first, else to the
/// switch button, else to the app bar's title. A control another's write
/// disables is still on the page: its park keeps the focus (#741), and hands
/// it back.
class PluginDetailScreen extends StatelessWidget {
  const PluginDetailScreen({
    required this.remote,
    required this.slug,
    this.access,
    this.units,
    this.onOpenSettings,
    super.key,
  });

  static const Key loadingKey = Key('plugin_detail.loading');
  static const Key deniedKey = Key('plugin_detail.denied');
  static const Key goneKey = Key('plugin_detail.gone');
  static const Key errorKey = Key('plugin_detail.error');
  static const Key switchKey = Key('plugin_detail.switch');
  static const Key outcomeKey = Key('plugin_detail.outcome');
  static const Key modeKey = Key('plugin_detail.mode');
  static const Key settingsKey = Key('plugin_detail.settings');
  static const Key consentOutcomeKey = Key('plugin_detail.consent_outcome');

  /// The key on a choice's item in the execution mode menu, null being the
  /// server's choice.
  static Key modeItemKey(PluginExecutionMode? mode) =>
      Key('plugin_detail.mode_${mode?.name ?? 'server'}');

  final PluginRemoteDataSource remote;

  /// The plugin to show.
  final String slug;

  /// The session's access, or null for a composition without one, which
  /// offers no change.
  final CallerAccessRepository? access;

  /// Reads and answers what the plugin asks of the server, and reads whether
  /// it has settings. Without it the page shows neither.
  final PluginUnitRemoteDataSource? units;

  /// Opens the plugin's settings, given its name for their page. No row
  /// without it.
  final void Function(BuildContext context, String slug, String name)?
  onOpenSettings;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginDetailBloc>(
    // Keyed on the slug: go_router keys a page by its path pattern, so going
    // from one plugin's location straight to another rebuilds this screen in
    // place, and a new slug has to start a new bloc.
    key: ValueKey<String>(slug),
    create: (_) => PluginDetailBloc(
      remote: remote,
      slug: slug,
      access: access,
      units: onOpenSettings == null ? null : units,
    )..add(const PluginDetailLoadRequested()),
    child: switch (units) {
      null => Builder(builder: (context) => _page(context, null)),
      final units => BlocProvider<PluginConsentBloc>(
        create: (context) {
          final plugin = context.read<PluginDetailBloc>();
          return PluginConsentBloc(
            remote: units,
            unit: const PluginServerUnit(),
            slug: slug,
            access: access,
            onChanged: () {
              // A page that shows no plugin has read, or is reading, the same
              // for itself. This bloc closes before the page's, and is silent
              // once closed.
              if (plugin.state is PluginDetailReady) {
                plugin.add(const PluginDetailLoadRequested());
              }
            },
          )..add(const PluginConsentLoadRequested());
        },
        child: Builder(
          builder: (context) =>
              _page(context, context.read<PluginConsentBloc>()),
        ),
      ),
    },
  );

  Widget _page(BuildContext context, PluginConsentBloc? consent) =>
      ReadAgainWhenUncovered(
        onUncovered: () {
          context.read<PluginDetailBloc>().add(
            const PluginDetailLoadRequested(),
          );
          consent?.add(const PluginConsentLoadRequested());
        },
        child: _PluginDetailView(
          consent: consent,
          onOpenSettings: onOpenSettings,
        ),
      );
}

class _PluginDetailView extends StatefulWidget {
  const _PluginDetailView({
    required this.consent,
    required this.onOpenSettings,
  });

  /// Null where nothing reads the plugin's permissions.
  final PluginConsentBloc? consent;

  final void Function(BuildContext context, String slug, String name)?
  onOpenSettings;

  @override
  State<_PluginDetailView> createState() => _PluginDetailViewState();
}

class _PluginDetailViewState extends State<_PluginDetailView> {
  /// On the app bar's title, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin heading',
    skipTraversal: true,
  );

  final FocusNode _switch = FocusNode(debugLabel: 'plugin switch');

  final FocusNode _mode = FocusNode(debugLabel: 'plugin execution mode');

  /// Round the menu and its button. An open menu's items are under neither
  /// the button's node nor its park's, and this hears of focus on them.
  final FocusNode _modeSection = FocusNode(
    debugLabel: 'plugin execution mode section',
    canRequestFocus: false,
    skipTraversal: true,
  );

  final FocusNode _dismiss = FocusNode(debugLabel: 'plugin dismiss');

  final FocusNode _settings = FocusNode(debugLabel: 'plugin settings row');

  /// Round every control that answers for a permission, which come and go
  /// with what there is to answer.
  final FocusNode _permissions = FocusNode(
    debugLabel: 'plugin permissions',
    canRequestFocus: false,
    skipTraversal: true,
  );

  final FocusNode _dismissConsent = FocusNode(
    debugLabel: 'plugin permissions dismiss',
  );

  /// Whether a change to the plugin has settled, which can turn every feature
  /// off or on, so the permissions are read again. Not when the page merely
  /// reads the plugin again: the permissions can have asked for that.
  static bool _changeSettled(PluginDetailState before, PluginDetailState now) =>
      before is PluginDetailReady &&
      before.busy &&
      now is PluginDetailReady &&
      !now.busy;

  /// Hands keyboard focus on when the control that has it leaves the page:
  /// see the screen's doc. Runs before the frame that takes the control away.
  void _handFocusOn() {
    final onDismiss = _dismiss.hasFocus || _dismissConsent.hasFocus;
    final onPermission = _permissions.hasFocus;
    if (!onDismiss &&
        !onPermission &&
        !BgeFocusPark.hasFocusOf(_switch) &&
        !_modeSection.hasFocus &&
        !_settings.hasFocus) {
      return;
    }
    final focused = FocusManager.instance.primaryFocus;
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      to: () {
        if (nodeTakesFocus(focused)) return null;
        // A control that is only disabled stays where the user left it.
        if (!onDismiss && nodeIsBuilt(focused)) return null;
        return [
          if (!onDismiss) ...[
            if (onPermission) _dismissConsent,
            _dismiss,
            _dismissConsent,
          ],
          _switch,
        ].firstWhere(nodeTakesFocus, orElse: () => _heading);
      },
    );
  }

  /// Asks before switching [plugin] off, then sends it.
  Future<void> _confirmSwitchOff(InstalledPlugin plugin) async {
    final l10n = PluginsLocalizations.of(context);
    final bloc = context.read<PluginDetailBloc>();
    final title = l10n.pluginSwitchOffConfirmTitle(plugin.label);
    final confirmed = await showBgeDialog<bool>(
      context,
      semanticLabel: title,
      builder: (dialogContext) => BgeAlertDialog(
        title: title,
        content: Text(l10n.pluginSwitchOffConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.pluginCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.pluginSwitchOff),
          ),
        ],
      ),
    );
    // The bloc drops a switch the caller's access no longer allows, and one
    // that would change nothing.
    if (confirmed != true || bloc.isClosed) return;
    bloc.add(const PluginDetailSwitchRequested(on: false));
  }

  /// Sends the choice [mode] for [plugin], asking first where it moves a
  /// plugin from a process of its own into the server's.
  Future<void> _chooseMode(
    InstalledPlugin plugin,
    PluginExecutionMode? mode,
  ) async {
    final bloc = context.read<PluginDetailBloc>();
    if (mode == PluginExecutionMode.inProcess &&
        plugin.effectiveMode == PluginExecutionMode.separateProcess) {
      final l10n = PluginsLocalizations.of(context);
      final title = l10n.pluginModeInServerConfirmTitle(plugin.label);
      final confirmed = await showBgeDialog<bool>(
        context,
        semanticLabel: title,
        builder: (dialogContext) => BgeAlertDialog(
          title: title,
          content: Text(l10n.pluginModeInServerConfirmBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.pluginCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.pluginModeInServer),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    // The bloc drops a choice the caller's access no longer allows, and one
    // that would change nothing.
    if (bloc.isClosed) return;
    bloc.add(PluginDetailModeRequested(mode));
  }

  @override
  void dispose() {
    _heading.dispose();
    _mode.dispose();
    _modeSection.dispose();
    _switch.dispose();
    _dismiss.dispose();
    _settings.dispose();
    _permissions.dispose();
    _dismissConsent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final inset = BgeTokens.of(context).spaceLg;

    final permissions = widget.consent;

    return MultiBlocListener(
      listeners: [
        BlocListener<PluginDetailBloc, PluginDetailState>(
          listener: (_, _) => _handFocusOn(),
        ),
        if (permissions != null) ...[
          BlocListener<PluginDetailBloc, PluginDetailState>(
            listenWhen: _changeSettled,
            listener: (_, _) =>
                permissions.add(const PluginConsentLoadRequested()),
          ),
          BlocListener<PluginConsentBloc, PluginConsentState>(
            bloc: permissions,
            listener: (_, _) => _handFocusOn(),
          ),
        ],
      ],
      child: _ConsentBuilder(
        bloc: permissions,
        builder: (consent) => BlocBuilder<PluginDetailBloc, PluginDetailState>(
          builder: (context, state) {
            final answering = consent?.busy ?? false;
            final bloc = context.read<PluginDetailBloc>();

            return BgePage.slivers(
              title: Focus(
                focusNode: _heading,
                child: Text(
                  state is PluginDetailReady
                      ? state.plugin.label
                      : l10n.pluginListTitle,
                ),
              ),
              width: BgePageWidth.pane,
              // The bottom inset ends the slivers instead. The page would put
              // it around the footer, which would then be a band with nothing
              // in it.
              padding: EdgeInsets.fromLTRB(inset, inset, inset, 0),
              // On every build, in every state, so the page keeps one tree.
              footer: _OutcomeFooter(
                state: state,
                consent: consent,
                dismiss: _dismiss,
                dismissConsent: _dismissConsent,
              ),
              slivers: [
                ...switch (state) {
                  PluginDetailLoading() => [
                    BgeStateSliver(
                      child: BgeLoadingState(
                        key: PluginDetailScreen.loadingKey,
                        label: l10n.pluginDetailLoading,
                      ),
                    ),
                  ],
                  PluginDetailDenied() => [
                    BgeStateSliver(
                      child: BgeEmptyState(
                        key: PluginDetailScreen.deniedKey,
                        icon: Icons.lock_outline,
                        title: l10n.pluginDeniedTitle,
                        body: l10n.pluginDeniedBody,
                      ),
                    ),
                  ],
                  PluginDetailGone() => [
                    BgeStateSliver(
                      child: BgeEmptyState(
                        key: PluginDetailScreen.goneKey,
                        icon: Icons.search_off_outlined,
                        title: l10n.pluginDetailGoneTitle,
                        body: l10n.pluginDetailGoneBody,
                      ),
                    ),
                  ],
                  PluginDetailFailed() => [
                    BgeStateSliver(
                      child: BgeErrorState(
                        key: PluginDetailScreen.errorKey,
                        icon: Icons.cloud_off_outlined,
                        title: l10n.pluginDetailErrorTitle,
                        body: l10n.pluginListErrorBody,
                        retryLabel: l10n.pluginRetry,
                        onRetry: () {
                          bloc.add(const PluginDetailLoadRequested());
                          permissions?.add(const PluginConsentLoadRequested());
                        },
                      ),
                    ),
                  ],
                  PluginDetailReady(
                    :final plugin,
                    :final mayManage,
                    :final writing,
                  ) =>
                    [
                      _Section(children: _about(context, plugin)),
                      _Section(
                        heading: l10n.pluginStatusHeading,
                        children: [
                          ..._status(context, plugin),
                          if (state.offersSettings)
                            _settingsRow(context, plugin),
                        ],
                      ),
                      // One sliver, whatever it shows, so that what is below
                      // keeps its place in the tree as an answer settles.
                      if (consent != null)
                        SliverToBoxAdapter(
                          child: Focus(
                            focusNode: _permissions,
                            includeSemantics: false,
                            child: _ToAnswer(
                              consent: consent,
                              plugin: plugin,
                              mayAnswer: mayManage,
                              enabled: !state.busy,
                            ),
                          ),
                        ),
                      if (mayManage)
                        _Section(
                          heading: l10n.pluginSwitchHeading,
                          children: [
                            if (!plugin.enabled) ...[
                              Text(l10n.pluginInstalledOff(plugin.label)),
                              const BgeGap.sm(),
                            ],
                            _switchButton(context, state, answering: answering),
                          ],
                        ),
                      SliverToBoxAdapter(
                        child: Focus(
                          focusNode: _modeSection,
                          includeSemantics: false,
                          child: PluginExecutionModeSection(
                            plugin: plugin,
                            focusNode: _mode,
                            onChosen: mayManage
                                ? (mode) => unawaited(_chooseMode(plugin, mode))
                                : null,
                            // Another control's write disables it; its own
                            // only holds it.
                            enabled:
                                writing != PluginDetailWrite.serverSwitch &&
                                !answering,
                            changing:
                                writing == PluginDetailWrite.executionMode,
                            buttonKey: PluginDetailScreen.modeKey,
                            itemKey: PluginDetailScreen.modeItemKey,
                          ),
                        ),
                      ),
                      if (consent is PluginConsentReady) ...[
                        SliverToBoxAdapter(
                          child: SettledPermissionsSection(state: consent),
                        ),
                        SliverToBoxAdapter(
                          child: FeatureStatesSection(
                            state: consent,
                            notRunning: plugin.notRunning.isNotEmpty,
                            restartRequired: plugin.restartRequired,
                          ),
                        ),
                      ] else if (plugin.features.isNotEmpty)
                        _Section(
                          heading: l10n.pluginAddsHeading,
                          children: [
                            for (final feature in plugin.features)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(feature.displayName),
                                subtitle: Text(feature.description),
                              ),
                          ],
                        ),
                    ],
                },
                const SliverToBoxAdapter(child: BgeGap.lg()),
              ],
            );
          },
        ),
      ),
    );
  }

  /// What the plugin is: its name whole, as the app bar cuts a long one short,
  /// its description, version, where it came from and its checksum.
  List<Widget> _about(BuildContext context, InstalledPlugin plugin) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final description = plugin.manifestUnreadable
        ? l10n.pluginManifestUnreadable
        : plugin.description;

    return [
      if (plugin.notRunning.isNotEmpty) ...[
        MergeSemantics(
          child: PluginNotRunningNote(
            notRunning: plugin.notRunning,
            namesProcesses: true,
          ),
        ),
        const BgeGap.md(),
      ],
      BgeHeading(
        plugin.label,
        headingLevel: 2,
        style: theme.textTheme.headlineSmall,
      ),
      const BgeGap.sm(),
      if (description != null && description.isNotEmpty) Text(description),
      Text(l10n.pluginVersion(plugin.version)),
      Text(
        pluginProvenanceLine(
          l10n,
          url: plugin.provenance.url,
          registrySlug: plugin.provenance.registrySlug,
        ),
      ),
      const BgeGap.sm(),
      PluginChecksum(plugin.provenance.sha256),
    ];
  }

  List<Widget> _status(BuildContext context, InstalledPlugin plugin) {
    final l10n = PluginsLocalizations.of(context);

    return [
      Text(pluginStateLine(l10n, plugin)),
      if (plugin.restartRequired)
        PluginRestartNote(roles: plugin.restartProcessRoles),
      for (final note in [
        if (plugin.needsServerSettings) l10n.pluginNeedsSettingsNote,
        if (plugin.pendingVersion case final version?)
          l10n.pluginPendingVersion(version),
        if (plugin.scope == PluginScope.household && plugin.enabled)
          l10n.pluginHouseholdNote,
      ]) ...[const BgeGap.sm(), Text(note)],
    ];
  }

  Widget _settingsRow(BuildContext context, InstalledPlugin plugin) {
    final l10n = PluginsLocalizations.of(context);

    return BgeRowFocusRing(
      focusNode: _settings,
      // Its page hands focus back to the row.
      focusOnTap: true,
      outsideSides: true,
      builder: (context, row) => ListTile(
        key: PluginDetailScreen.settingsKey,
        focusNode: row.focusNode,
        onFocusChange: row.onFocusChange,
        focusColor: row.focusColor,
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.tune),
        title: Text(l10n.pluginSettingsHeading),
        trailing: const Icon(Icons.chevron_right),
        onTap: row.onTap(
          () => widget.onOpenSettings?.call(context, plugin.slug, plugin.label),
        ),
      ),
    );
  }

  /// The Server switch, which waits while [answering] for a permission.
  Widget _switchButton(
    BuildContext context,
    PluginDetailReady state, {
    required bool answering,
  }) {
    final l10n = PluginsLocalizations.of(context);
    final plugin = state.plugin;
    final offline = BgeConnectivityScope.offlineOf(context);
    final switching = state.writing == PluginDetailWrite.serverSwitch;
    // A choice of execution mode on its way disables the switch.
    final waits = (state.busy && !switching) || answering;
    final label = switch ((plugin.enabled, switching)) {
      (false, false) => l10n.pluginSwitchOn,
      (false, true) => l10n.pluginSwitchingOn,
      (true, false) => l10n.pluginSwitchOff,
      (true, true) => l10n.pluginSwitchingOff,
    };
    final bloc = context.read<PluginDetailBloc>();

    return BgeOnlineOnly(
      enabled: !waits,
      child: BgeInertButton(
        inert: switching,
        label: label,
        focusNode: _switch,
        onPressed: offline || waits
            ? null
            : plugin.enabled
            ? () => unawaited(_confirmSwitchOff(plugin))
            : () => bloc.add(const PluginDetailSwitchRequested(on: true)),
        // One button for both ways, so that focus stays on it through the
        // change.
        builder: (context, focusNode, onPressed) => OutlinedButton.icon(
          key: PluginDetailScreen.switchKey,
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
    );
  }
}

/// One block of the page, as a sliver of its own.
class _Section extends StatelessWidget {
  const _Section({required this.children, this.heading});

  final String? heading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: PluginSection(heading: heading, children: children),
  );
}

/// Builds with what [bloc] says of the plugin's permissions, or with null where
/// there is none.
class _ConsentBuilder extends StatelessWidget {
  const _ConsentBuilder({required this.bloc, required this.builder});

  final PluginConsentBloc? bloc;
  final Widget Function(PluginConsentState? consent) builder;

  @override
  Widget build(BuildContext context) => switch (bloc) {
    null => builder(null),
    final bloc => BlocBuilder<PluginConsentBloc, PluginConsentState>(
      bloc: bloc,
      builder: (_, state) => builder(state),
    ),
  };
}

/// What the server can answer for, above the switch: what the plugin requires
/// and lacks, then what it can do without.
class _ToAnswer extends StatelessWidget {
  const _ToAnswer({
    required this.consent,
    required this.plugin,
    required this.mayAnswer,
    required this.enabled,
  });

  final PluginConsentState consent;
  final InstalledPlugin plugin;
  final bool mayAnswer;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final consent = this.consent;
    if (consent is! PluginConsentReady) {
      // They come from the manifest, and the page has said that the server
      // can't read it.
      return plugin.manifestUnreadable
          ? const SizedBox.shrink()
          : PluginConsentUnread(state: consent);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PluginReviewSection(
          state: consent,
          mayAnswer: mayAnswer,
          enabled: enabled,
          // Off already, there is nothing to turn down.
          declineNote: plugin.enabled
              ? PluginsLocalizations.of(context).pluginConsentSwitchOffInstead
              : null,
        ),
        OptionalPermissionsSection(
          state: consent,
          mayAnswer: mayAnswer,
          enabled: enabled,
        ),
      ],
    );
  }
}

/// What the last change did, at the foot of the page, and what the last answer
/// about a permission did under it.
class _OutcomeFooter extends StatelessWidget {
  const _OutcomeFooter({
    required this.state,
    required this.consent,
    required this.dismiss,
    required this.dismissConsent,
  });

  final PluginDetailState state;
  final PluginConsentState? consent;

  /// The Dismiss button's node, kept by the screen so that it can tell when
  /// the button goes, and hold its focus through a new banner.
  final FocusNode dismiss;

  /// As [dismiss], for the banner about a permission.
  final FocusNode dismissConsent;

  @override
  Widget build(BuildContext context) {
    final ready = state;
    if (ready is! PluginDetailReady) return const SizedBox.shrink();
    final consent = this.consent;
    final tokens = BgeTokens.of(context);
    final banners = [
      if (ready.outcome case final outcome?)
        KeyedSubtree(
          key: PluginDetailScreen.outcomeKey,
          child: _banner(context, ready, outcome),
        ),
      if (consent is PluginConsentReady && consent.outcome != null)
        KeyedSubtree(
          key: PluginDetailScreen.consentOutcomeKey,
          child: PluginConsentOutcomeBanner(
            state: consent,
            unit: const PluginServerUnit(),
            dismiss: dismissConsent,
          ),
        ),
    ];
    if (banners.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(top: tokens.spaceSm, bottom: tokens.spaceLg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tokens.spaceSm,
        children: banners,
      ),
    );
  }

  Widget _banner(
    BuildContext context,
    PluginDetailReady ready,
    PluginDetailOutcome outcome,
  ) {
    final l10n = PluginsLocalizations.of(context);
    final plugin = ready.plugin;
    final name = plugin.label;
    final (message, tone) = switch (outcome) {
      PluginDetailOutcome.switchedOn => (
        l10n.pluginSwitchedOn(name),
        BgeBannerTone.success,
      ),
      PluginDetailOutcome.switchedOff => (
        l10n.pluginSwitchedOff(name),
        BgeBannerTone.success,
      ),
      PluginDetailOutcome.stayedOn => (
        l10n.pluginSwitchOffFailed(name),
        BgeBannerTone.warning,
      ),
      PluginDetailOutcome.stayedOff => (
        l10n.pluginSwitchOnFailed(name),
        BgeBannerTone.warning,
      ),
      PluginDetailOutcome.modeChanged => (
        switch (plugin.overrideMode) {
          PluginExecutionMode.separateProcess => l10n.pluginModeSetSeparate(
            name,
          ),
          PluginExecutionMode.inProcess => l10n.pluginModeSetInServer(name),
          // A choice is only reported as asked, and none asks for one the
          // client doesn't know.
          PluginExecutionMode.unknown ||
          null => l10n.pluginModeSetServerChoice(name),
        },
        BgeBannerTone.success,
      ),
      PluginDetailOutcome.modeKept => (
        switch (plugin.overrideMode) {
          PluginExecutionMode.separateProcess => l10n.pluginModeKeptSeparate(
            name,
          ),
          PluginExecutionMode.inProcess => l10n.pluginModeKeptInServer(name),
          PluginExecutionMode.unknown => l10n.pluginModeKeptUnknown(name),
          null => l10n.pluginModeKeptServerChoice(name),
        },
        BgeBannerTone.warning,
      ),
      PluginDetailOutcome.modeUnsupported => (
        l10n.pluginRefusedExecutionMode,
        BgeBannerTone.error,
      ),
      PluginDetailOutcome.refused => (
        l10n.pluginChangeRefused,
        BgeBannerTone.error,
      ),
    };
    final restart =
        outcome != PluginDetailOutcome.refused &&
            outcome != PluginDetailOutcome.modeUnsupported &&
            plugin.restartRequired
        ? '\n${pluginRestartLine(l10n, plugin.restartProcessRoles)}'
        : '';

    return BgeInlineBanner(
      // A new banner for each answer: a live region speaks only when it
      // appears or changes.
      key: ValueKey<int>(ready.answers),
      message: '$message$restart',
      tone: tone,
      action: TextButton(
        focusNode: dismiss,
        onPressed: () => context.read<PluginDetailBloc>().add(
          const PluginDetailOutcomeDismissed(),
        ),
        child: Text(l10n.pluginDismiss),
      ),
    );
  }
}
