import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/detail/plugin_detail_bloc.dart';
import 'package:plugins/src/detail/plugin_detail_event.dart';
import 'package:plugins/src/detail/plugin_detail_state.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_restart_note.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One plugin's page (#238): what it is, where it stands, its Server switch
/// and what it adds.
///
/// Decoupled from DI like the list screen: the caller resolves the per-server
/// [PluginRemoteDataSource] and the session's [CallerAccessRepository]. The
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
/// ## Keeping keyboard focus
///
/// The button and the banner's Dismiss can each leave the page: access falls,
/// a read finds the plugin gone, or the banner is dismissed. If that control
/// had focus, it goes to the banner's Dismiss, else to the button, else to the
/// app bar's title.
class PluginDetailScreen extends StatelessWidget {
  const PluginDetailScreen({
    required this.remote,
    required this.slug,
    this.access,
    super.key,
  });

  static const Key loadingKey = Key('plugin_detail.loading');
  static const Key deniedKey = Key('plugin_detail.denied');
  static const Key goneKey = Key('plugin_detail.gone');
  static const Key errorKey = Key('plugin_detail.error');
  static const Key switchKey = Key('plugin_detail.switch');
  static const Key outcomeKey = Key('plugin_detail.outcome');

  final PluginRemoteDataSource remote;

  /// The plugin to show.
  final String slug;

  /// The session's access, or null for a composition without one, which
  /// offers no change.
  final CallerAccessRepository? access;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginDetailBloc>(
    // Keyed on the slug: go_router keys a page by its path pattern, so going
    // from one plugin's location straight to another rebuilds this screen in
    // place, and a new slug has to start a new bloc.
    key: ValueKey<String>(slug),
    create: (_) =>
        PluginDetailBloc(remote: remote, slug: slug, access: access)
          ..add(const PluginDetailLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<PluginDetailBloc>().add(
          const PluginDetailLoadRequested(),
        ),
        child: const _PluginDetailView(),
      ),
    ),
  );
}

class _PluginDetailView extends StatefulWidget {
  const _PluginDetailView();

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

  final FocusNode _dismiss = FocusNode(debugLabel: 'plugin dismiss');

  /// Hands keyboard focus on when the control that has it leaves the page:
  /// see the screen's doc. Runs before the frame that takes the control away.
  void _onState(BuildContext context, PluginDetailState state) {
    final onDismiss = _dismiss.hasFocus;
    if (!onDismiss && !_switch.hasFocus) return;
    final focused = FocusManager.instance.primaryFocus;
    handFocusOnAfterFrame(
      this.context,
      untouched: focused,
      to: () {
        if (nodeTakesFocus(focused)) return null;
        if (!onDismiss && nodeTakesFocus(_dismiss)) return _dismiss;
        return nodeTakesFocus(_switch) ? _switch : _heading;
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
      builder: (dialogContext) => AlertDialog(
        semanticLabel: title,
        scrollable: true,
        title: Text(title),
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

  @override
  void dispose() {
    _heading.dispose();
    _switch.dispose();
    _dismiss.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final inset = BgeTokens.of(context).spaceLg;

    return BlocListener<PluginDetailBloc, PluginDetailState>(
      listener: _onState,
      child: BlocBuilder<PluginDetailBloc, PluginDetailState>(
        builder: (context, state) {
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
            // The bottom inset ends the slivers instead. The page would put it
            // around the footer, which would then be a band with nothing in it.
            padding: EdgeInsets.fromLTRB(inset, inset, inset, 0),
            // On every build, in every state, so the page keeps one tree.
            footer: _OutcomeFooter(state: state, dismiss: _dismiss),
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
                      onRetry: () =>
                          bloc.add(const PluginDetailLoadRequested()),
                    ),
                  ),
                ],
                PluginDetailReady(:final plugin, :final mayManage) => [
                  _Section(children: _about(context, plugin)),
                  _Section(
                    heading: l10n.pluginStatusHeading,
                    children: _status(context, plugin),
                  ),
                  if (mayManage)
                    _Section(
                      heading: l10n.pluginSwitchHeading,
                      children: [_switchButton(context, state)],
                    ),
                  if (plugin.features.isNotEmpty)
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
    );
  }

  /// What the plugin is: its name whole, as the app bar cuts a long one short,
  /// its description, version, where it came from and its checksum.
  List<Widget> _about(BuildContext context, InstalledPlugin plugin) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final description = plugin.manifestUnreadable
        ? l10n.pluginManifestUnreadable
        : plugin.description;

    return [
      BgeHeading(
        plugin.label,
        headingLevel: 2,
        style: theme.textTheme.headlineSmall,
      ),
      const BgeGap.sm(),
      if (description != null && description.isNotEmpty) Text(description),
      Text(l10n.pluginVersion(plugin.version)),
      Text(_provenanceLine(l10n, plugin.provenance)),
      const BgeGap.sm(),
      // The checksum's own node is named by the label.
      ExcludeSemantics(
        child: Text(l10n.pluginChecksum, style: theme.textTheme.labelMedium),
      ),
      // Selectable also on touch, where there is no app-wide selection, and
      // at least a tap target tall.
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: tokens.minTapTarget),
        child: Semantics(
          label: l10n.pluginChecksum,
          child: SelectableText(plugin.provenance.sha256),
        ),
      ),
    ];
  }

  /// The registry it was found through, else the site it was downloaded from,
  /// else that it was uploaded.
  String _provenanceLine(
    PluginsLocalizations l10n,
    PluginProvenance provenance,
  ) {
    if (provenance.registrySlug case final registry?) {
      return l10n.pluginProvenanceRegistry(registry);
    }
    if (provenance.url case final url?) {
      final host = Uri.tryParse(url)?.host ?? '';
      return l10n.pluginProvenanceUrl(host.isEmpty ? url : host);
    }
    return l10n.pluginProvenanceUpload;
  }

  List<Widget> _status(BuildContext context, InstalledPlugin plugin) {
    final l10n = PluginsLocalizations.of(context);

    return [
      Text(pluginStateLine(l10n, plugin)),
      if (plugin.restartRequired)
        PluginRestartNote(roles: plugin.restartProcessRoles),
      for (final note in [
        if (plugin.needsServerSettings) l10n.pluginNeedsSettingsNote,
        if (plugin.state == PluginUnitState.reviewPending)
          l10n.pluginReviewPendingNote,
        if (plugin.pendingVersion case final version?)
          l10n.pluginPendingVersion(version),
        if (plugin.scope == PluginScope.household && plugin.enabled)
          l10n.pluginHouseholdNote,
      ]) ...[const BgeGap.sm(), Text(note)],
    ];
  }

  Widget _switchButton(BuildContext context, PluginDetailReady state) {
    final l10n = PluginsLocalizations.of(context);
    final plugin = state.plugin;
    final offline = BgeConnectivityScope.offlineOf(context);
    final label = switch ((plugin.enabled, state.busy)) {
      (false, false) => l10n.pluginSwitchOn,
      (false, true) => l10n.pluginSwitchingOn,
      (true, false) => l10n.pluginSwitchOff,
      (true, true) => l10n.pluginSwitchingOff,
    };
    final bloc = context.read<PluginDetailBloc>();

    return BgeOnlineOnly(
      child: BgeInertButton(
        inert: state.busy,
        label: label,
        focusNode: _switch,
        onPressed: offline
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
          style: state.busy
              ? BgeInertButton.heldStyle(context, muted: false)
              : null,
          icon: state.busy
              ? const BgeSpinner()
              : const Icon(Icons.power_settings_new),
          label: Text(label),
        ),
      ),
    );
  }
}

/// One block of the page, as a sliver of its own, with room after it.
class _Section extends StatelessWidget {
  const _Section({required this.children, this.heading});

  final String? heading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final heading = this.heading;

    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (heading != null) ...[
              BgeHeading(heading, headingLevel: 2),
              const BgeGap.sm(),
            ],
            ...children,
          ],
        ),
      ),
    );
  }
}

/// What the last change did, at the foot of the page.
class _OutcomeFooter extends StatelessWidget {
  const _OutcomeFooter({required this.state, required this.dismiss});

  final PluginDetailState state;

  /// The Dismiss button's node, kept by the screen so that it can tell when
  /// the button goes, and hold its focus through a new banner.
  final FocusNode dismiss;

  @override
  Widget build(BuildContext context) {
    final ready = state;
    if (ready is! PluginDetailReady) return const SizedBox.shrink();
    final outcome = ready.outcome;
    if (outcome == null) return const SizedBox.shrink();

    final l10n = PluginsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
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
      PluginDetailOutcome.refused => (
        l10n.pluginChangeRefused,
        BgeBannerTone.error,
      ),
    };
    final restart =
        outcome != PluginDetailOutcome.refused && plugin.restartRequired
        ? '\n${pluginRestartLine(l10n, plugin.restartProcessRoles)}'
        : '';

    return Padding(
      key: PluginDetailScreen.outcomeKey,
      padding: EdgeInsets.only(top: tokens.spaceSm, bottom: tokens.spaceLg),
      child: BgeInlineBanner(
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
      ),
    );
  }
}
