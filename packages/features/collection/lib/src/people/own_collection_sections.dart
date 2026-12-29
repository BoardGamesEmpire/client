import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/screens/collection_groups.dart';
import 'package:game_collection/src/screens/collection_list_items.dart';
import 'package:game_collection/src/values/collection_counts.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Stats" section of your own profile (#1477): how many games and
/// expansions your collection holds, from this device's cache.
///
/// Until the collection is known it draws nothing, heading included: a
/// heading with nothing under it says nothing, and a number that the first
/// sync is still adding to isn't yours yet.
class OwnCollectionStats extends StatelessWidget {
  const OwnCollectionStats({
    required this.repository,
    this.hydration,
    super.key,
  });

  /// Key on the heading.
  static const Key headingKey = Key('own_collection_stats.heading');

  /// Key on the count.
  static const Key countKey = Key('own_collection_stats.count');

  final GameCollectionRepository repository;

  /// What the collection's hydrate is doing, when this composition runs one.
  /// Null reads as settled rather than as loading forever.
  final Stream<Hydration>? hydration;

  @override
  Widget build(BuildContext context) => _OwnCollection(
    repository: repository,
    hydration: hydration,
    builder: (context, cubit, state) {
      final items = state.items;
      if (items == null || !state.known) return const SizedBox.shrink();

      final l10n = GameCollectionLocalizations.of(context);
      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BgeHeading(
            l10n.ownCollectionStatsHeading,
            key: headingKey,
            headingLevel: 2,
            style: theme.textTheme.titleLarge,
          ),
          const BgeGap.sm(),
          Text(
            collectionCountLabel(l10n, countCollection(items)),
            key: countKey,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      );
    },
  );
}

/// The "Game collection" section of your own profile (#1477): how many games
/// you have, how many of them are set to Only me, the ones changed most
/// recently, and *See all* when there are more.
///
/// Read from this device's cache, so it works offline. Its rows are the
/// collection list's, with their sync badge, heart and tap.
///
/// Rows show as they land during the first sync, with no number beside them:
/// the collection isn't all here to count. Nor is it after a first sync that
/// failed part way, which says some may be missing. A read that failed says
/// so, with its own retry, and is never mistaken for empty. So is a first
/// sync that failed over an empty cache, which has no retry, as nothing here
/// runs a pass.
///
/// ## Keeping keyboard focus
///
/// Focus goes to the section's heading, which is no Tab stop but is always
/// there, when Try again goes as the read starts.
///
/// A row's game can leave the section while the page its entry opened is up
/// ([BgeOpenedRowWatch]), or while the row has focus here. Focus then goes to
/// the row after it, else the nearest before it, else the heading. A game
/// that only turns from one entry into a stack, or back, keeps its focus
/// ([BgeFocusHandoff]). Where a change of the cache takes *See all* away while
/// it has focus, focus goes to the last row, else to the heading, and the same
/// on the way back from the page *See all* opened.
class OwnCollectionSection extends StatefulWidget {
  const OwnCollectionSection({
    required this.repository,
    required this.onOpen,
    required this.onSeeAll,
    this.hydration,
    super.key,
  });

  /// How many games the section shows.
  static const int previewCount = 5;

  /// Key on the heading.
  static const Key headingKey = Key('own_collection.heading');

  /// Key on the count.
  static const Key countKey = Key('own_collection.count');

  /// Key on the line saying how many games are set to Only me.
  static const Key onlyMeKey = Key('own_collection.only_me');

  /// Key on the *See all* button.
  static const Key seeAllKey = Key('own_collection.see_all');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('own_collection.retry');

  /// The debug label of the heading's focus node, where a retry leaves focus.
  static const String headingFocusLabel = 'OwnCollectionSection heading';

  /// Key on the row of the game [gameId].
  static Key rowKey(String gameId) => ValueKey('own_collection.row_$gameId');

  final GameCollectionRepository repository;

  /// What the collection's hydrate is doing, when this composition runs one.
  /// Null reads as settled rather than as loading forever.
  final Stream<Hydration>? hydration;

  /// Opens one entry, from its row or from the picker over a game's entries.
  final void Function(BuildContext context, String entryId) onOpen;

  /// Opens the whole collection.
  final VoidCallback onSeeAll;

  @override
  State<OwnCollectionSection> createState() => _OwnCollectionSectionState();
}

class _OwnCollectionSectionState extends State<OwnCollectionSection>
    with _OwnGameRows {
  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: OwnCollectionSection.headingFocusLabel,
    skipTraversal: true,
  );

  @override
  String get _rowsLabel => 'OwnCollectionSection row';

  @override
  FocusNode get _fallback => _heading;

  @override
  Key _rowKey(String gameId) => OwnCollectionSection.rowKey(gameId);

  @override
  void _onOpen(BuildContext context, String entryId) =>
      widget.onOpen(context, entryId);

  @override
  List<List<GameCollectionListItem>>? _shownGames(_OwnCollectionState state) =>
      _gamesOf(state)?.take(OwnCollectionSection.previewCount).toList();

  @override
  bool _offersMore(_OwnCollectionState state) =>
      (_gamesOf(state)?.length ?? 0) > OwnCollectionSection.previewCount;

  @override
  void dispose() {
    _heading.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(OwnCollectionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository == oldWidget.repository) return;
    // The rows and See all go until the new cache answers.
    if (_rows.focused != null || _more.hasFocus) _heading.requestFocus();
  }

  void _retry(_OwnCollectionCubit cubit) {
    _heading.requestFocus();
    cubit.retry();
  }

  @override
  Widget build(BuildContext context) => _OwnCollection(
    repository: widget.repository,
    hydration: widget.hydration,
    listener: _follow,
    builder: (context, cubit, state) {
      final l10n = GameCollectionLocalizations.of(context);
      final theme = Theme.of(context);
      _state = state;
      return BgeFocusHandoffScope(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              focusNode: _heading,
              child: BgeHeading(
                l10n.ownCollectionHeading,
                key: OwnCollectionSection.headingKey,
                headingLevel: 2,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const BgeGap.sm(),
            ..._content(context, l10n, cubit, state),
          ],
        ),
      );
    },
  );

  List<Widget> _content(
    BuildContext context,
    GameCollectionLocalizations l10n,
    _OwnCollectionCubit cubit,
    _OwnCollectionState state,
  ) {
    final shown = _shownGames(state);
    _listed = [...?shown?.map((group) => group.first.gameId)];
    Widget failed({Widget? action}) => BgeInlineBanner(
      tone: BgeBannerTone.error,
      message: l10n.ownCollectionLoadFailed,
      reveal: false,
      action: action,
    );

    if (state.readFailed) {
      return [
        failed(
          action: TextButton(
            key: OwnCollectionSection.retryKey,
            onPressed: () => _retry(cubit),
            child: Text(l10n.ownCollectionRetry),
          ),
        ),
      ];
    }

    final items = state.items;
    if (items == null || (items.isEmpty && !state.known)) {
      // A pass that failed over an empty cache is not a collection that is
      // empty, nor one still on its way.
      return [
        if (items != null && state.passFailed)
          failed()
        else
          Center(child: BgeLoadingState(label: l10n.collectionListLoading)),
      ];
    }
    if (items.isEmpty) {
      return [BgeEmptyState(title: l10n.ownCollectionEmpty)];
    }

    final textStyle = Theme.of(context).textTheme.bodyMedium;
    final onlyMe = _onlyMe(items);
    return [
      if (state.passFailed) ...[
        BgeInlineBanner(
          tone: BgeBannerTone.warning,
          message: l10n.ownCollectionPartLoaded,
          reveal: false,
        ),
        const BgeGap.sm(),
      ],
      if (state.known) ...[
        Text(
          collectionCountLabel(l10n, countCollection(items)),
          key: OwnCollectionSection.countKey,
          style: textStyle,
        ),
        if (onlyMe.total > 0)
          Text(
            _onlyMeLabel(l10n, onlyMe),
            key: OwnCollectionSection.onlyMeKey,
            style: textStyle,
          ),
        const BgeGap.sm(),
      ],
      for (final group in shown!) _row(cubit, group),
      if (_offersMore(state))
        ..._moreButton(
          key: OwnCollectionSection.seeAllKey,
          onPressed: () => _openFromMore(widget.onSeeAll),
          label: l10n.ownCollectionSeeAll,
        ),
    ];
  }
}

/// The "Favorites" section of your own profile (#1546): your games with an
/// entry marked as a favorite, the ones changed most recently first, a few,
/// then *Show more* in place.
///
/// Read from this device's cache, so it works offline. Its rows are the ones
/// the collection section draws under it, a stack for a game owned more than
/// once, and they show as they land during the first sync.
///
/// It draws nothing for none, heading included, as on another person's
/// profile. So it does before the cache answers and after its read fails,
/// which the collection section under it says. Try again there brings this
/// back too: both listen to one query, which Drift reads once for all.
///
/// ## Keeping keyboard focus
///
/// A row that goes hands focus on as the collection section's rows do, but
/// with no row left, focus stays at the section's place, which is always
/// there, so that Tab goes on from it. *Show more* hands focus to the first
/// row it adds when it goes with your press, and to the last row when a
/// change of the cache takes it away.
class OwnFavoritesSection extends StatefulWidget {
  const OwnFavoritesSection({
    required this.repository,
    required this.onOpen,
    this.hydration,
    super.key,
  });

  /// How many games the section shows at first, and how many *Show more* adds.
  static const int pageSize = 5;

  /// Key on the heading.
  static const Key headingKey = Key('own_favorites.heading');

  /// Key on the *Show more* button.
  static const Key showMoreKey = Key('own_favorites.show_more');

  /// Key on the row of the game [gameId].
  static Key rowKey(String gameId) => ValueKey('own_favorites.row_$gameId');

  final GameCollectionRepository repository;

  /// What the collection's hydrate is doing, when this composition runs one.
  /// Null reads as settled rather than as loading forever.
  final Stream<Hydration>? hydration;

  /// Opens one entry, from its row or from the picker over a game's entries.
  final void Function(BuildContext context, String entryId) onOpen;

  @override
  State<OwnFavoritesSection> createState() => _OwnFavoritesSectionState();
}

class _OwnFavoritesSectionState extends State<OwnFavoritesSection>
    with _OwnGameRows {
  /// Round the whole section, which takes focus only when sent there.
  final FocusNode _section = FocusNode(
    debugLabel: 'OwnFavoritesSection section',
    skipTraversal: true,
  );

  /// How many games are shown, where there are as many.
  int _limit = OwnFavoritesSection.pageSize;

  @override
  String get _rowsLabel => 'OwnFavoritesSection row';

  @override
  FocusNode get _fallback => _section;

  @override
  Key _rowKey(String gameId) => OwnFavoritesSection.rowKey(gameId);

  @override
  void _onOpen(BuildContext context, String entryId) =>
      widget.onOpen(context, entryId);

  /// The games of [state] with an entry marked as a favorite.
  static Iterable<List<GameCollectionListItem>>? _favorites(
    _OwnCollectionState state,
  ) => _gamesOf(
    state,
  )?.where((group) => group.any((item) => item.entry.hasFavorited));

  @override
  List<List<GameCollectionListItem>>? _shownGames(_OwnCollectionState state) =>
      _favorites(state)?.take(_limit).toList();

  @override
  bool _offersMore(_OwnCollectionState state) =>
      (_favorites(state)?.length ?? 0) > _limit;

  @override
  void didUpdateWidget(OwnFavoritesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository == oldWidget.repository) return;
    // Everything goes until the new cache answers.
    if (_section.hasFocus) _section.requestFocus();
    _limit = OwnFavoritesSection.pageSize;
  }

  @override
  void dispose() {
    _section.dispose();
    super.dispose();
  }

  /// Shows a few more, and hands focus to the first of them if that takes the
  /// button away, or to the last row if a change of the cache leaves none to
  /// add.
  void _showMore() {
    final before = _limit;
    setState(() => _limit += OwnFavoritesSection.pageSize);
    if (_offersMore(_state)) return;
    handFocusOnAfterFrame(
      context,
      untouched: _more.hasFocus ? FocusManager.instance.primaryFocus : null,
      to: () {
        final shown = _shownIds(_state) ?? const [];
        return _firstShown([...shown.skip(before), ...shown.reversed]);
      },
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _section,
    includeSemantics: false,
    child: _OwnCollection(
      repository: widget.repository,
      hydration: widget.hydration,
      listener: _follow,
      builder: (context, cubit, state) {
        final l10n = GameCollectionLocalizations.of(context);
        final theme = Theme.of(context);
        final shown = _shownGames(state) ?? const [];
        _state = state;
        _listed = [for (final group in shown) group.first.gameId];
        return BgeFocusHandoffScope(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (shown.isNotEmpty) ...[
                BgeHeading(
                  l10n.favoritesHeading,
                  key: OwnFavoritesSection.headingKey,
                  headingLevel: 2,
                  style: theme.textTheme.titleLarge,
                ),
                const BgeGap.sm(),
                for (final group in shown) _row(cubit, group),
                if (_offersMore(state))
                  ..._moreButton(
                    key: OwnFavoritesSection.showMoreKey,
                    onPressed: _showMore,
                    label: l10n.userCollectionShowMore,
                  ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

/// How many of [items]' games and expansions have an entry set to Only me.
///
/// Each is counted with all its entries, so that it is the game or the
/// expansion it is in the count of the whole collection.
CollectionCounts _onlyMe(List<GameCollectionListItem> items) {
  final private = {
    for (final item in items)
      if (item.entry.reach == Reach.private) item.gameId,
  };
  return countCollection(
    items.where((item) => private.contains(item.gameId)),
  );
}

String _onlyMeLabel(GameCollectionLocalizations l10n, CollectionCounts counts) {
  final CollectionCounts(:games, :expansions) = counts;
  final reach = l10n.collectionReachPrivate;
  if (expansions == 0) return l10n.ownCollectionOnlyMe(games, reach);
  if (games == 0) return l10n.ownCollectionOnlyMeExpansions(expansions, reach);
  return l10n.ownCollectionOnlyMeWithExpansions(games, expansions, reach);
}

/// Every game [state] holds, the one changed most recently first, or null
/// where it can't say: the collection is being read, or the read failed.
List<List<GameCollectionListItem>>? _gamesOf(_OwnCollectionState state) {
  final items = state.items;
  if (items == null || (items.isEmpty && !state.known)) return null;
  return _newestFirst(groupByGame(items));
}

/// [games] by the newest change among each one's entries, newest first. Games
/// changed at the same moment keep the order they came in.
List<List<GameCollectionListItem>> _newestFirst(
  List<List<GameCollectionListItem>> games,
) {
  DateTime newest(List<GameCollectionListItem> group) => group
      .map((item) => item.entry.updatedAt)
      .reduce((a, b) => a.isAfter(b) ? a : b);

  final ranked =
      [
        for (final (index, group) in games.indexed)
          (index: index, at: newest(group), group: group),
      ]..sort((a, b) {
        final newer = b.at.compareTo(a.at);
        return newer != 0 ? newer : a.index.compareTo(b.index);
      });
  return [for (final game in ranked) game.group];
}

/// The rows of a section of your own games, one per game, with the button
/// under them for more, and where keyboard focus goes as one leaves.
///
/// From a row it goes to the row after it, else the nearest before it, else
/// [_fallback]. From the button it goes to the last row, else [_fallback].
mixin _OwnGameRows<W extends StatefulWidget> on State<W> {
  /// What [_watch] calls the button under the rows. No game has this id.
  static const String _moreId = '';

  /// What the debug label of each row's focus node starts with.
  String get _rowsLabel;

  /// Where focus goes with no row to take it. Always built.
  FocusNode get _fallback;

  /// The key on the row of the game [gameId].
  Key _rowKey(String gameId);

  /// Opens one entry's page.
  void _onOpen(BuildContext context, String entryId);

  /// The games [state] shows, a row each, or null where it can't say: the
  /// collection is being read, or the read failed.
  List<List<GameCollectionListItem>>? _shownGames(_OwnCollectionState state);

  /// Whether [state] has more games than the section shows, and so a button
  /// under the rows.
  bool _offersMore(_OwnCollectionState state);

  /// Round each game's row: it says whether focus is inside it, and takes
  /// none itself.
  late final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: _rowsLabel,
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round the button under the rows, as [_rows] are round theirs.
  final FocusNode _more = FocusNode(
    debugLabel: 'own games more',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// On the game whose row, or the button that, opened the page above.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) {
      final shown = _shownIds(_state);
      if (shown == null) return BgeRowStanding.unknown;
      final listed = id == _moreId ? _offersMore(_state) : shown.contains(id);
      return listed ? BgeRowStanding.listed : BgeRowStanding.gone;
    },
    target: _targetFor,
  );

  /// The latest state of the section's cubit.
  _OwnCollectionState _state = const _OwnCollectionState();

  /// The games whose rows the last build drew, in order.
  List<String> _listed = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void dispose() {
    _watch.dispose();
    _rows.dispose();
    _more.dispose();
    super.dispose();
  }

  List<String>? _shownIds(_OwnCollectionState state) => _shownGames(
    state,
  )?.map((group) => group.first.gameId).toList();

  /// The first of [candidates] whose row is shown, else [_fallback].
  FocusNode _firstShown(List<String> candidates) {
    final shown = _shownIds(_state) ?? const [];
    for (final gameId in candidates) {
      if (!shown.contains(gameId)) continue;
      final row = _rows[gameId]?.traversalDescendants.firstOrNull;
      if (row != null) return row;
    }
    return _fallback;
  }

  /// Where focus goes back on the page, for what opened the one above: from
  /// the button, to itself where it is there again, else to the last row.
  FocusNode? _targetFor(List<String> candidates) {
    if (candidates.first != _moreId) return _firstShown(candidates);
    if (_offersMore(_state)) return _more.traversalDescendants.firstOrNull;
    return _firstShown([...?_shownIds(_state)?.reversed]);
  }

  /// Hands focus on from a row, or the button, that [state] takes away. Runs
  /// before the frame that does, while it still has it.
  void _follow(BuildContext context, _OwnCollectionState state) {
    _state = state;
    _watch.listChanged(before: _listed);
    _rows.keepOnly(() => {...?_shownIds(_state)});
    final shown = _shownIds(state) ?? const [];
    final row = _rows.focused;
    final List<String> candidates;
    if (row != null && !shown.contains(row)) {
      candidates = rowsAround(_listed, row);
    } else if (_more.hasFocus && !_offersMore(state)) {
      candidates = [...shown.reversed];
    } else {
      return;
    }
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _firstShown(candidates),
    );
  }

  /// Opens one entry of the game [gameId], and keeps watch on its row.
  void _open(BuildContext context, String gameId, String entryId) {
    _watch.open(gameId, focused: _rows[gameId]?.hasFocus ?? false);
    _onOpen(context, entryId);
  }

  /// Opens the page the button leads to, and keeps watch on the button.
  void _openFromMore(VoidCallback open) {
    _watch.open(_moreId, focused: _more.hasFocus);
    open();
  }

  Widget _row(
    _OwnCollectionCubit cubit,
    List<GameCollectionListItem> group,
  ) {
    final gameId = group.first.gameId;
    return Focus(
      key: ValueKey(gameId),
      focusNode: _rows.of(gameId),
      includeSemantics: false,
      // A stack's row and an entry's are two widgets: keyed apart, so that
      // focus is handed from the one to the other.
      child: BgeFocusHandoff(
        key: ValueKey(group.length > 1),
        identity: gameId,
        child: KeyedSubtree(
          key: _rowKey(gameId),
          child: collectionRowFor(
            (
              group: group,
              parentGameId: null,
              parentTitle: null,
              missingBase: false,
            ),
            onOpen: (context, entryId) => _open(context, gameId, entryId),
            updates: (_) => followCollectionEntries(
              cubit,
              (state) => state.items ?? const [],
            ),
          ),
        ),
      ),
    );
  }

  /// The button under the rows, and the gap over it.
  List<Widget> _moreButton({
    required Key key,
    required VoidCallback onPressed,
    required String label,
  }) => [
    const BgeGap.xs(),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: Focus(
        focusNode: _more,
        includeSemantics: false,
        child: OutlinedButton(
          key: key,
          onPressed: onPressed,
          child: Text(label),
        ),
      ),
    ),
  ];
}

/// Holds a section's [_OwnCollectionCubit] for as long as the section is
/// there, and makes another when the repository changes, as it does with the
/// active server.
class _OwnCollection extends StatefulWidget {
  const _OwnCollection({
    required this.repository,
    required this.hydration,
    required this.builder,
    this.listener,
  });

  /// Told of each new state before the frame that draws it.
  final void Function(BuildContext context, _OwnCollectionState state)?
  listener;

  final GameCollectionRepository repository;

  /// Listened to once per cubit. Each build of the section may hand in a
  /// new stream of the same status, which is left alone.
  final Stream<Hydration>? hydration;

  final Widget Function(
    BuildContext context,
    _OwnCollectionCubit cubit,
    _OwnCollectionState state,
  )
  builder;

  @override
  State<_OwnCollection> createState() => _OwnCollectionReaderState();
}

class _OwnCollectionReaderState extends State<_OwnCollection> {
  late _OwnCollectionCubit _cubit;

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(_OwnCollection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository == oldWidget.repository) return;
    unawaited(_cubit.close());
    _cubit = _read();
  }

  _OwnCollectionCubit _read() => _OwnCollectionCubit(
    repository: widget.repository,
    hydration: widget.hydration,
  );

  @override
  void dispose() {
    unawaited(_cubit.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<_OwnCollectionCubit, _OwnCollectionState>(
        bloc: _cubit,
        listener: (context, state) => widget.listener?.call(context, state),
        builder: (context, state) => widget.builder(context, _cubit, state),
      );
}

final class _OwnCollectionState extends Equatable {
  const _OwnCollectionState({
    this.items,
    this.readFailed = false,
    this.known = false,
    this.passFailed = false,
  });

  /// Every entry the cache holds, or null before it answers and after its
  /// read fails.
  final List<GameCollectionListItem>? items;

  final bool readFailed;

  /// Whether [items] is the whole collection, so that it may be counted.
  final bool known;

  /// Whether the last hydrate pass to finish failed, with none that ever
  /// landed on this device: [items] may be part of the collection.
  final bool passFailed;

  @override
  List<Object?> get props => [items, readFailed, known, passFailed];
}

/// Reads the collection from the cache, with its hydrate beside it.
class _OwnCollectionCubit extends Cubit<_OwnCollectionState> {
  _OwnCollectionCubit({
    required this._repository,
    Stream<Hydration>? hydration,
  }) : _hydrates = hydration != null,
       super(const _OwnCollectionState()) {
    // Before the cache, so that its first reading is in hand before rows are.
    _hydrationUpdates = hydration?.listen(
      _onHydration,
      onError: (Object error, StackTrace stackTrace) => _logger.warn(
        'Collection hydration status stream failed',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _listen();
  }

  final GameCollectionRepository _repository;
  final BgeLogger _logger = BgeLogger('bge.collection.own');

  /// Whether there is a hydrate to wait for, as against none.
  final bool _hydrates;

  var _reads = CachedListReads<GameCollectionListItem>();
  StreamSubscription<List<GameCollectionListItem>>? _cache;
  StreamSubscription<Hydration>? _hydrationUpdates;

  void _listen() {
    _cache = _repository.watchCollectionListItems().listen(
      (items) {
        _reads.rowsArrived(items);
        _publish();
      },
      onError: (Object error, StackTrace stackTrace) {
        _logger.warn(
          'Collection read failed',
          error: error,
          stackTrace: stackTrace,
        );
        _reads.failed();
        _publish();
      },
      onDone: () {
        if (_reads.streamEnded()) _publish();
      },
    );
  }

  /// Listens to the cache afresh, after a failed read.
  void retry() {
    if (isClosed) return;
    unawaited(_cache?.cancel());
    _reads = CachedListReads()..hydration = _reads.hydration;
    _listen();
    _publish();
  }

  void _onHydration(Hydration hydration) {
    _reads.hydration = hydration;
    _publish();
  }

  /// The rows are all there to count: a pass has landed on this device, in
  /// this session or an earlier one, or there is no hydrate to wait for.
  ///
  /// Not merely that the first sync has stopped, as the collection list has
  /// it (#810): one that failed part way leaves some of the rows, and here
  /// the number would stand for them all.
  bool get _known =>
      _reads.rows != null && (!_hydrates || _reads.hydration.everConfirmed);

  void _publish() {
    if (isClosed) return;
    final failed = _reads.readFailed;
    final hydration = _reads.hydration;
    emit(
      _OwnCollectionState(
        items: failed ? null : _reads.rows,
        readFailed: failed,
        known: !failed && _known,
        passFailed: hydration.lastPassFailed && !hydration.everConfirmed,
      ),
    );
  }

  @override
  Future<void> close() async {
    await Future.wait([?_cache?.cancel(), ?_hydrationUpdates?.cancel()]);
    return super.close();
  }
}
