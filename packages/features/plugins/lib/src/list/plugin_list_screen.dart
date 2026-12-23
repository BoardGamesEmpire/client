import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/list/plugin_list_bloc.dart';
import 'package:plugins/src/list/plugin_list_event.dart';
import 'package:plugins/src/list/plugin_list_state.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_not_running_note.dart';
import 'package:plugins/src/widgets/plugin_restart_note.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The plugins installed on the active server (#238).
///
/// Decoupled from DI: the caller resolves the per-server
/// [PluginRemoteDataSource] and the session's [CallerAccessRepository], and
/// owns the routes through [onAdd] and [onOpen]. The list is read again
/// whenever it comes back into view, so a switch turned on a plugin's page
/// shows up.
///
/// ## What a row says
///
/// The plugin's name, its description, version and category, one line for
/// where it stands, and which processes to restart while a change waits on
/// that, all as text. A switched-on plugin that isn't running says so, and
/// why, under a warning icon, in place of saying that it is switched on
/// (#1267). A plugin whose manifest the server can't read is named by
/// its slug and says so where its description would be. It has no page to
/// open, as that route answers an error; neither does an uninstalled one.
class PluginListScreen extends StatelessWidget {
  const PluginListScreen({
    required this.remote,
    required this.onOpen,
    this.access,
    this.onAdd,
    super.key,
  });

  static const Key loadingKey = Key('plugin_list.loading');
  static const Key emptyKey = Key('plugin_list.empty');
  static const Key errorKey = Key('plugin_list.error');
  static const Key deniedKey = Key('plugin_list.denied');
  static const Key addKey = Key('plugin_list.add');
  static const Key uninstalledFilterKey = Key('plugin_list.uninstalled');

  /// Per-row key, held by the wrapper [BgeKeyedSliverList] puts around each
  /// row (#549).
  static Key rowKey(String id) => Key('plugin_list.row_$id');

  final PluginRemoteDataSource remote;

  /// The session's access, or null for a composition without one, which
  /// offers no action.
  final CallerAccessRepository? access;

  /// Starts adding a plugin. Null hides the Add button.
  final void Function(BuildContext context)? onAdd;

  /// Opens one plugin's page, by its slug.
  final void Function(BuildContext context, String slug) onOpen;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginListBloc>(
    create: (_) =>
        PluginListBloc(remote: remote, access: access)
          ..add(const PluginListLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<PluginListBloc>().add(
          const PluginListLoadRequested(),
        ),
        child: _PluginListView(onAdd: onAdd, onOpen: onOpen),
      ),
    ),
  );
}

class _PluginListView extends StatefulWidget {
  const _PluginListView({required this.onOpen, this.onAdd});

  final void Function(BuildContext context)? onAdd;
  final void Function(BuildContext context, String slug) onOpen;

  @override
  State<_PluginListView> createState() => _PluginListViewState();
}

class _PluginListViewState extends State<_PluginListView> {
  /// On the page's heading, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin list heading',
    skipTraversal: true,
  );

  final FocusNode _add = FocusNode(debugLabel: 'plugin add');

  final FocusNode _filter = FocusNode(debugLabel: 'plugin filter');

  /// Each row's own node, by plugin id, for as long as the row is listed.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'plugin',
  );

  /// Hands keyboard focus to the heading when the control that has it goes, as
  /// a read or an access answer can take a row, the filter or the Add button
  /// (#456, #692).
  /// Runs before the frame that takes the control away, and hands it on after,
  /// unless the control is still there or the user has moved.
  void _onState(BuildContext context, PluginListState state) {
    final onAdd = _add.hasFocus;
    if (!onAdd && !_filter.hasFocus && _rows.focused == null) return;

    final focused = FocusManager.instance.primaryFocus;
    final bloc = context.read<PluginListBloc>();
    handFocusOnAfterFrame(
      this.context,
      untouched: focused,
      to: () {
        final now = bloc.state;
        // The Add button can still take focus while it animates out, so it
        // has stayed only if it is still offered.
        final addGoes = onAdd && !(now is PluginListReady && now.mayAdd);
        return nodeTakesFocus(focused) && !addGoes ? null : _heading;
      },
    );
  }

  void _forgetRowsGone(BuildContext context, PluginListState state) {
    final bloc = context.read<PluginListBloc>();
    _rows.keepOnly(() {
      final now = bloc.state;
      return {
        if (now is PluginListReady)
          for (final plugin in now.plugins) plugin.id,
      };
    });
  }

  @override
  void dispose() {
    _heading.dispose();
    _add.dispose();
    _filter.dispose();
    _rows.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);

    return MultiBlocListener(
      listeners: [
        BlocListener<PluginListBloc, PluginListState>(listener: _onState),
        BlocListener<PluginListBloc, PluginListState>(
          listener: _forgetRowsGone,
        ),
      ],
      child: BlocBuilder<PluginListBloc, PluginListState>(
        builder: (context, state) {
          final ready = state is PluginListReady ? state : null;
          final add = widget.onAdd;
          final mayAdd = ready?.mayAdd ?? false;
          final bloc = context.read<PluginListBloc>();

          return BgePage.slivers(
            title: Focus(
              focusNode: _heading,
              child: Text(l10n.pluginListTitle),
            ),
            width: BgePageWidth.pane,
            semanticChildCount: ready == null || ready.plugins.isEmpty
                ? null
                : ready.plugins.length,
            floatingActionButton: add == null || !mayAdd
                ? null
                : BgeExtendedFab(
                    key: PluginListScreen.addKey,
                    focusNode: _add,
                    onPressed: () => add(context),
                    icon: const Icon(Icons.add),
                    label: l10n.pluginAdd,
                  ),
            slivers: [
              // Kept in every state, so it keeps its focus while the list is
              // read under the choice just made.
              SliverToBoxAdapter(
                child: state is PluginListDenied
                    ? const SizedBox.shrink()
                    : _UninstalledFilter(
                        focusNode: _filter,
                        selected: state.includeUninstalled,
                        onSelected: (shown) => bloc.add(
                          PluginListUninstalledFilterChanged(shown: shown),
                        ),
                      ),
              ),
              switch (state) {
                PluginListLoading() => BgeStateSliver(
                  child: BgeLoadingState(
                    key: PluginListScreen.loadingKey,
                    label: l10n.pluginListLoading,
                  ),
                ),
                PluginListDenied() => BgeStateSliver(
                  child: BgeEmptyState(
                    key: PluginListScreen.deniedKey,
                    icon: Icons.lock_outline,
                    title: l10n.pluginDeniedTitle,
                    body: l10n.pluginDeniedBody,
                  ),
                ),
                PluginListFailed() => BgeStateSliver(
                  child: BgeErrorState(
                    key: PluginListScreen.errorKey,
                    icon: Icons.cloud_off_outlined,
                    title: l10n.pluginListErrorTitle,
                    body: l10n.pluginListErrorBody,
                    retryLabel: l10n.pluginRetry,
                    onRetry: () => bloc.add(const PluginListLoadRequested()),
                  ),
                ),
                PluginListReady(:final plugins) when plugins.isEmpty =>
                  BgeStateSliver(
                    child: BgeEmptyState(
                      key: PluginListScreen.emptyKey,
                      title: l10n.pluginListEmptyTitle,
                      body: mayAdd ? l10n.pluginListEmptyBody : null,
                    ),
                  ),
                PluginListReady(:final plugins) =>
                  BgeKeyedSliverList<InstalledPlugin>(
                    items: plugins,
                    keyOf: (plugin) => PluginListScreen.rowKey(plugin.id),
                    itemBuilder: (context, plugin) => _PluginRow(
                      plugin: plugin,
                      focusNode: _rows.of(plugin.id),
                      onOpen:
                          plugin.manifestUnreadable ||
                              plugin.uninstalledAt != null
                          ? null
                          : () => widget.onOpen(context, plugin.slug),
                    ),
                  ),
              },
            ],
          );
        },
      ),
    );
  }
}

class _UninstalledFilter extends StatelessWidget {
  const _UninstalledFilter({
    required this.focusNode,
    required this.selected,
    required this.onSelected,
  });

  final FocusNode focusNode;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceSm),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilterChip(
        key: PluginListScreen.uninstalledFilterKey,
        focusNode: focusNode,
        chipAnimationStyle: BgeMotion.chipAnimationStyleOf(context),
        // A chip is one line tall, so a long label scales down rather than
        // being cut.
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            PluginsLocalizations.of(context).pluginListShowUninstalled,
          ),
        ),
        selected: selected,
        onSelected: onSelected,
      ),
    ),
  );
}

class _PluginRow extends StatelessWidget {
  const _PluginRow({
    required this.plugin,
    required this.focusNode,
    this.onOpen,
  });

  final InstalledPlugin plugin;
  final FocusNode focusNode;

  /// Null leaves the row content, not a control.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final description = plugin.manifestUnreadable
        ? l10n.pluginManifestUnreadable
        : plugin.description;

    return BgeOutlinedRow(
      child: MergeSemantics(
        child: BgeRowFocusRing(
          focusNode: focusNode,
          builder: (context, row) => ListTile(
            onTap: row.onTap(onOpen),
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            focusColor: row.focusColor,
            title: Text(plugin.label),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (description != null && description.isNotEmpty)
                  Text(description),
                Text(l10n.pluginVersion(plugin.version)),
                Text(pluginCategoryLabel(l10n, plugin.category)),
                const BgeGap.xs(),
                if (plugin.notRunning.isNotEmpty)
                  PluginNotRunningNote(notRunning: plugin.notRunning),
                if (plugin.notRunning.isEmpty || !pluginReadsSwitchedOn(plugin))
                  Text(pluginStateLine(l10n, plugin)),
                if (plugin.restartRequired)
                  PluginRestartNote(roles: plugin.restartProcessRoles),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
