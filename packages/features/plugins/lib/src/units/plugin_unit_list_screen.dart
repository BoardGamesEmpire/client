import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/units/plugin_unit_list_bloc.dart';
import 'package:plugins/src/units/plugin_unit_list_event.dart';
import 'package:plugins/src/units/plugin_unit_list_state.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The plugins a household can switch on, or the signed-in user can for
/// themselves, each with where it stands there (#801).
///
/// Decoupled from DI like the server's own list: the caller resolves the
/// per-server [PluginUnitRemoteDataSource] and owns the route through
/// [onOpen]. The list is read again whenever it comes back into view, so a
/// plugin switched on its page shows so here. [PluginUnitListBloc] says which
/// plugins a user's list leaves out.
///
/// ## What a row says
///
/// The plugin's name, its description and category, and one line for where it
/// stands. One that can't run says what keeps it from it. A plugin the server
/// can't read is named by its slug and says so. It opens its page only while it
/// is on, as the one thing to do there is to switch it off.
class PluginUnitListScreen extends StatelessWidget {
  const PluginUnitListScreen({
    required this.remote,
    required this.unit,
    required this.onOpen,
    super.key,
  });

  static const Key loadingKey = Key('plugin_unit_list.loading');
  static const Key emptyKey = Key('plugin_unit_list.empty');
  static const Key errorKey = Key('plugin_unit_list.error');
  static const Key deniedKey = Key('plugin_unit_list.denied');
  static const Key filterKey = Key('plugin_unit_list.filter');

  /// The key on a choice's item in the filter's menu.
  static Key filterItemKey(PluginUnitListFilter filter) =>
      Key('plugin_unit_list.filter_${filter.name}');

  /// Per-row key, held by the wrapper [BgeKeyedSliverList] puts around each
  /// row (#549).
  static Key rowKey(String id) => Key('plugin_unit_list.row_$id');

  final PluginUnitRemoteDataSource remote;

  /// Whose plugins these are: a household's or the user's.
  final PluginUnit unit;

  /// Opens one plugin's page, by its slug.
  final void Function(BuildContext context, String slug) onOpen;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginUnitListBloc>(
    // Keyed on the unit: go_router keys a page by its path pattern, so going
    // from one household's plugins to another's rebuilds this in place.
    key: ValueKey<PluginUnit>(unit),
    create: (_) =>
        PluginUnitListBloc(remote: remote, unit: unit)
          ..add(const PluginUnitListLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<PluginUnitListBloc>().add(
          const PluginUnitListLoadRequested(),
        ),
        child: _PluginUnitListView(unit: unit, onOpen: onOpen),
      ),
    ),
  );
}

class _PluginUnitListView extends StatefulWidget {
  const _PluginUnitListView({required this.unit, required this.onOpen});

  final PluginUnit unit;
  final void Function(BuildContext context, String slug) onOpen;

  @override
  State<_PluginUnitListView> createState() => _PluginUnitListViewState();
}

class _PluginUnitListViewState extends State<_PluginUnitListView> {
  /// On the page's heading, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin unit list heading',
    skipTraversal: true,
  );

  final FocusNode _filter = FocusNode(debugLabel: 'plugin unit filter');

  /// Each row's own node, by plugin id, for as long as the row is listed.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'plugin unit',
  );

  /// Hands keyboard focus to the heading when the row or the filter that has
  /// it goes, as a read can take either (#692). Runs before the frame that
  /// takes it away, and hands it on after.
  void _onState(BuildContext context, PluginUnitListState state) {
    final bloc = context.read<PluginUnitListBloc>();
    if (_filter.hasFocus || _rows.focused != null) {
      final focused = FocusManager.instance.primaryFocus;
      handFocusOnAfterFrame(
        this.context,
        untouched: focused,
        to: () => nodeTakesFocus(focused) ? null : _heading,
      );
    }
    _rows.keepOnly(() {
      final now = bloc.state;
      return {
        if (now is PluginUnitListReady)
          for (final plugin in now.visible) plugin.id,
      };
    });
  }

  @override
  void dispose() {
    _heading.dispose();
    _filter.dispose();
    _rows.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final ofHousehold = widget.unit is PluginHouseholdUnit;

    return BlocConsumer<PluginUnitListBloc, PluginUnitListState>(
      listener: _onState,
      builder: (context, state) {
        final visible = state is PluginUnitListReady ? state.visible : null;
        final bloc = context.read<PluginUnitListBloc>();

        return BgePage.slivers(
          title: Focus(
            focusNode: _heading,
            child: Text(
              ofHousehold
                  ? l10n.pluginUnitListHouseholdTitle
                  : l10n.pluginUnitListUserTitle,
            ),
          ),
          width: BgePageWidth.pane,
          semanticChildCount: visible == null || visible.isEmpty
              ? null
              : visible.length,
          slivers: [
            // Kept in every state, so it keeps its focus while the list is
            // read under the choice just made.
            SliverToBoxAdapter(
              child: state is PluginUnitListDenied
                  ? const SizedBox.shrink()
                  : _Filter(
                      filter: state.filter,
                      focusNode: _filter,
                      onChosen: (filter) =>
                          bloc.add(PluginUnitListFilterChanged(filter)),
                    ),
            ),
            switch (state) {
              PluginUnitListLoading() => BgeStateSliver(
                child: BgeLoadingState(
                  key: PluginUnitListScreen.loadingKey,
                  label: l10n.pluginListLoading,
                ),
              ),
              PluginUnitListDenied() => BgeStateSliver(
                child: BgeEmptyState(
                  key: PluginUnitListScreen.deniedKey,
                  icon: Icons.lock_outline,
                  title: l10n.pluginDeniedTitle,
                  body: ofHousehold
                      ? l10n.pluginUnitDeniedHouseholdBody
                      : l10n.pluginUnitDeniedUserBody,
                ),
              ),
              PluginUnitListFailed() => BgeStateSliver(
                child: BgeErrorState(
                  key: PluginUnitListScreen.errorKey,
                  icon: Icons.cloud_off_outlined,
                  title: l10n.pluginListErrorTitle,
                  body: l10n.pluginListErrorBody,
                  retryLabel: l10n.pluginRetry,
                  onRetry: () => bloc.add(const PluginUnitListLoadRequested()),
                ),
              ),
              PluginUnitListReady(visible: final plugins)
                  when plugins.isEmpty =>
                BgeStateSliver(
                  child: _empty(l10n, state.filter, ofHousehold: ofHousehold),
                ),
              PluginUnitListReady(visible: final plugins) =>
                BgeKeyedSliverList<PluginUnitRow>(
                  items: plugins,
                  keyOf: (plugin) => PluginUnitListScreen.rowKey(plugin.id),
                  itemBuilder: (context, plugin) => _PluginUnitTile(
                    plugin: plugin,
                    focusNode: _rows.of(plugin.id),
                    // All such a plugin's page has is a way to switch it off.
                    onOpen: plugin.manifestUnreadable && !plugin.enabled
                        ? null
                        : () => widget.onOpen(context, plugin.slug),
                  ),
                ),
            },
          ],
        );
      },
    );
  }

  Widget _empty(
    PluginsLocalizations l10n,
    PluginUnitListFilter filter, {
    required bool ofHousehold,
  }) => BgeEmptyState(
    key: PluginUnitListScreen.emptyKey,
    title: switch (filter) {
      PluginUnitListFilter.all => l10n.pluginUnitListEmptyTitle,
      PluginUnitListFilter.on => l10n.pluginUnitListEmptyOn,
      PluginUnitListFilter.off => l10n.pluginUnitListEmptyOff,
      PluginUnitListFilter.needsAttention => l10n.pluginUnitListEmptyAttention,
    },
    body: filter != PluginUnitListFilter.all
        ? null
        : ofHousehold
        ? l10n.pluginUnitListEmptyHouseholdBody
        : l10n.pluginUnitListEmptyUserBody,
  );
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.filter,
    required this.focusNode,
    required this.onChosen,
  });

  final PluginUnitListFilter filter;
  final FocusNode focusNode;
  final ValueChanged<PluginUnitListFilter> onChosen;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceSm),
      child: BgeChoiceMenu<PluginUnitListFilter>(
        buttonKey: PluginUnitListScreen.filterKey,
        itemKey: PluginUnitListScreen.filterItemKey,
        focusNode: focusNode,
        fillsWidth: true,
        choices: PluginUnitListFilter.values,
        chosen: filter,
        labelOf: (choice) => switch (choice) {
          PluginUnitListFilter.all => l10n.pluginUnitFilterAll,
          PluginUnitListFilter.on => l10n.pluginStateOn,
          PluginUnitListFilter.off => l10n.pluginStateOff,
          PluginUnitListFilter.needsAttention =>
            l10n.pluginUnitFilterNeedsAttention,
        },
        buttonLabel: l10n.pluginUnitListFilterLabel,
        onChosen: onChosen,
      ),
    );
  }
}

class _PluginUnitTile extends StatelessWidget {
  const _PluginUnitTile({
    required this.plugin,
    required this.focusNode,
    this.onOpen,
  });

  final PluginUnitRow plugin;
  final FocusNode focusNode;

  /// Null leaves the row content, not a control.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final description = plugin.description;
    final state = pluginUnitStateLine(
      l10n,
      plugin.standing,
      enabled: plugin.enabled,
      serverEnabled: plugin.serverEnabled,
      manifestUnreadable: plugin.manifestUnreadable,
    );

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
                Text(pluginCategoryLabel(l10n, plugin.category)),
                const BgeGap.xs(),
                Text(state),
                // Why its page has nothing to show, or why it opens none.
                if (plugin.manifestUnreadable &&
                    state != l10n.pluginStateUnreadable)
                  Text(l10n.pluginStateUnreadable),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
