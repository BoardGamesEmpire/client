import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/settings/plugin_settings_bloc.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/plugin_settings_event.dart';
import 'package:plugins/src/settings/plugin_settings_form.dart';
import 'package:plugins/src/settings/plugin_settings_state.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A plugin's settings for one unit (#1241): a form built from the schema the
/// installed version declares, and its Save.
///
/// Decoupled from DI like the plugin's page: the caller resolves the
/// per-server [PluginUnitRemoteDataSource]. [PluginSettingsBloc] says when the
/// settings are read and how a save settles. They are not read again when the
/// page comes back into view, so what was typed stays.
///
/// ## Saving
///
/// One button at the end of the form, gated while offline (#49). The form's
/// own checks run first. While the save is out the fields are read-only and
/// the button busy. A failure sits on the button; a save that applied is said
/// above it, until the form is edited.
///
/// On the server's settings, the page also says which addresses the plugin can
/// reach with what is saved (#1504).
class PluginSettingsScreen extends StatelessWidget {
  const PluginSettingsScreen({
    required this.remote,
    required this.unit,
    required this.slug,
    required this.name,
    this.plugins,
    super.key,
  });

  static const Key loadingKey = Key('plugin_settings.loading');
  static const Key deniedKey = Key('plugin_settings.denied');
  static const Key goneKey = Key('plugin_settings.gone');
  static const Key errorKey = Key('plugin_settings.error');
  static const Key noneKey = Key('plugin_settings.none');
  static const Key unusableKey = Key('plugin_settings.unusable');
  static const Key saveKey = Key('plugin_settings.save');
  static const Key outcomeKey = Key('plugin_settings.outcome');
  static const Key failureKey = Key('plugin_settings.failure');

  final PluginUnitRemoteDataSource remote;

  /// Whose settings these are.
  final PluginUnit unit;

  final String slug;

  /// The plugin's name, for the app bar.
  final String name;

  /// Reads the plugin after a save, for the restart it may ask for.
  final PluginRemoteDataSource? plugins;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginSettingsBloc>(
    // Keyed on the plugin: go_router keys a page by its path pattern, so
    // going from one plugin's settings to another's rebuilds this in place.
    key: ValueKey<(PluginUnit, String)>((unit, slug)),
    create: (_) => PluginSettingsBloc(
      remote: remote,
      unit: unit,
      slug: slug,
      plugins: plugins,
    )..add(const PluginSettingsLoadRequested()),
    child: _PluginSettingsView(
      name: name,
      unit: unit,
    ),
  );
}

class _PluginSettingsView extends StatefulWidget {
  const _PluginSettingsView({required this.name, required this.unit});

  final String name;
  final PluginUnit unit;

  @override
  State<_PluginSettingsView> createState() => _PluginSettingsViewState();
}

class _PluginSettingsViewState extends State<_PluginSettingsView> {
  /// On the app bar's title, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin settings heading',
    skipTraversal: true,
  );

  /// Round the form and its Save. It takes no focus itself.
  final FocusNode _body = FocusNode(
    debugLabel: 'plugin settings body',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// The form of the read on screen, which it keeps between saves.
  PluginSettingsController? _controller;
  int _reading = 0;
  int _answered = 0;

  PluginSettingsController _controllerFor(PluginSettingsReady state) {
    final old = _controller;
    if (old != null && state.reading == _reading) return old;

    final controller = PluginSettingsController(
      state.settings,
      saved: state.documentSaved,
      carryFrom: state.keepsTyping ? old : null,
    );
    final bloc = context.read<PluginSettingsBloc>();
    controller.edits.addListener(
      () => bloc.add(const PluginSettingsEdited()),
    );
    _reading = state.reading;
    _controller = controller;
    // Its fields are still on screen until this frame is over.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    return controller;
  }

  void _onState(BuildContext context, PluginSettingsState state) {
    if (state is! PluginSettingsReady) {
      // The form leaves the page, and focus that was in it moves to the title.
      if (!_body.hasFocus) return;
      final focused = FocusManager.instance.primaryFocus;
      handFocusOnAfterFrame(
        this.context,
        untouched: focused,
        to: () => nodeTakesFocus(focused) ? null : _heading,
      );
      return;
    }
    final controller = _controllerFor(state);
    if (state.answers == _answered) return;
    _answered = state.answers;
    if (state.outcome case PluginSettingsRefused(:final refusal)) {
      controller.showIssues(refusal.settingsIssues);
    }
  }

  void _save() {
    final write = _controller?.submit();
    if (write == null) return;
    context.read<PluginSettingsBloc>().add(PluginSettingsSaveRequested(write));
  }

  @override
  void dispose() {
    _controller?.dispose();
    _heading.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);

    return BlocConsumer<PluginSettingsBloc, PluginSettingsState>(
      listener: _onState,
      builder: (context, state) => BgePage.slivers(
        title: Focus(focusNode: _heading, child: Text(widget.name)),
        width: BgePageWidth.pane,
        slivers: [
          switch (state) {
            PluginSettingsLoading() => BgeStateSliver(
              child: BgeLoadingState(
                key: PluginSettingsScreen.loadingKey,
                label: l10n.pluginSettingsLoading,
              ),
            ),
            PluginSettingsDenied() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginSettingsScreen.deniedKey,
                icon: Icons.lock_outline,
                title: l10n.pluginDeniedTitle,
                body: switch (widget.unit) {
                  PluginServerUnit() => l10n.pluginDeniedBody,
                  PluginHouseholdUnit() => l10n.pluginUnitDeniedHouseholdBody,
                  PluginUserUnit() => l10n.pluginUnitDeniedUserBody,
                },
              ),
            ),
            PluginSettingsGone() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginSettingsScreen.goneKey,
                icon: Icons.search_off_outlined,
                title: l10n.pluginDetailGoneTitle,
                body: l10n.pluginDetailGoneBody,
              ),
            ),
            PluginSettingsNone() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginSettingsScreen.noneKey,
                icon: Icons.tune,
                title: l10n.pluginSettingsNoneTitle,
                body: l10n.pluginRefusedSettingsUndeclared,
              ),
            ),
            PluginSettingsUnusable(:final code) => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginSettingsScreen.unusableKey,
                icon: Icons.error_outline,
                title: l10n.pluginSettingsUnusableTitle,
                // Nothing a household or a user can put right (#801).
                body: widget.unit is PluginServerUnit
                    ? pluginRefusalCopy(l10n, PluginRefusal(code: code))
                    : switch (code) {
                        PluginRefusalCode.unitScope =>
                          l10n.pluginUnitOutOfScope,
                        PluginRefusalCode.manifestUnreadable =>
                          l10n.pluginUnitUnreadable,
                        _ => l10n.pluginUnitSettingsUnusable,
                      },
              ),
            ),
            PluginSettingsFailed() => BgeStateSliver(
              child: BgeErrorState(
                key: PluginSettingsScreen.errorKey,
                icon: Icons.cloud_off_outlined,
                title: l10n.pluginSettingsErrorTitle,
                body: l10n.pluginListErrorBody,
                retryLabel: l10n.pluginRetry,
                onRetry: () => context.read<PluginSettingsBloc>().add(
                  const PluginSettingsLoadRequested(),
                ),
              ),
            ),
            final PluginSettingsReady ready => SliverToBoxAdapter(
              child: Focus(
                focusNode: _body,
                includeSemantics: false,
                child: _ready(context, ready),
              ),
            ),
          },
        ],
      ),
    );
  }

  Widget _ready(BuildContext context, PluginSettingsReady state) {
    final l10n = PluginsLocalizations.of(context);
    final controller = _controllerFor(state);
    final settings = state.settings;
    final hosts = widget.unit is PluginServerUnit
        ? settings.outboundHosts
        : null;
    // With no field, an empty document may still have to be saved.
    final savable = controller.savable;

    return PluginSection(
      heading: l10n.pluginSettingsHeading,
      children: [
        if (hosts != null) ...[
          Text(
            hosts.isEmpty
                ? l10n.pluginSettingsReachesNothing
                : l10n.pluginSettingsReachable(hosts.join(', ')),
          ),
          Text(l10n.pluginSettingsHomeNetwork),
          const BgeGap.md(),
        ],
        if (!savable)
          Text(l10n.pluginSettingsNothingHere)
        else ...[
          PluginSettingsForm(controller: controller, readOnly: state.saving),
          const BgeGap.lg(),
          ..._applied(context, state),
          _actions(context, state),
        ],
      ],
    );
  }

  /// The report of a save that is no failure.
  List<Widget> _applied(BuildContext context, PluginSettingsReady state) {
    final l10n = PluginsLocalizations.of(context);
    final report = switch (state.outcome) {
      PluginSettingsSaved(:final restartRoles) => (
        [
          l10n.pluginSettingsSaved,
          if (restartRoles != null) pluginRestartLine(l10n, restartRoles),
        ].join('\n'),
        BgeBannerTone.success,
      ),
      PluginSettingsUnchanged() => (
        l10n.pluginSettingsUnchanged,
        BgeBannerTone.info,
      ),
      PluginSettingsUnconfirmed() => (
        l10n.pluginSettingsUnconfirmed,
        BgeBannerTone.warning,
      ),
      _ => null,
    };
    if (report == null) return const [];
    final (message, tone) = report;

    return [
      SizedBox(
        key: PluginSettingsScreen.outcomeKey,
        width: double.infinity,
        child: BgeInlineBanner(
          // A new banner for each answer: a live region speaks only when it
          // appears or changes.
          key: ValueKey<int>(state.answers),
          message: message,
          tone: tone,
        ),
      ),
      const BgeGap.md(),
    ];
  }

  Widget _actions(BuildContext context, PluginSettingsReady state) {
    final l10n = PluginsLocalizations.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final failure = switch (state.outcome) {
      PluginSettingsRefused(:final refusal) => pluginRefusalCopyAt(
        l10n,
        refusal,
        widget.unit,
      ),
      PluginSettingsForbidden() => l10n.pluginChangeRefused,
      PluginSettingsNotSaved() => l10n.pluginSettingsNotSaved,
      PluginSettingsRejected() => l10n.pluginSettingsRejected,
      _ => null,
    };

    return BgeFormActions(
      failure: failure == null
          ? null
          : BgeFormFailure(
              key: PluginSettingsScreen.failureKey,
              title: null,
              message: failure,
              // With settings flagged, the form takes the page to them.
              reveal: switch (state.outcome) {
                PluginSettingsRefused(:final refusal) =>
                  refusal.settingsIssues.isEmpty,
                _ => true,
              },
            ),
      action: BgeOnlineOnly(
        child: BgeSubmitButton(
          key: PluginSettingsScreen.saveKey,
          label: l10n.pluginSettingsSave,
          progressLabel: l10n.pluginSettingsSaving,
          submitting: state.saving,
          onPressed: offline ? null : _save,
        ),
      ),
    );
  }
}
