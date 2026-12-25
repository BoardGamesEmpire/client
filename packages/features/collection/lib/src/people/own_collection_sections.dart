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
/// ([BgeFocusHandoff]).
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

class _OwnCollectionSectionState extends State<OwnCollectionSection> {
  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: OwnCollectionSection.headingFocusLabel,
    skipTraversal: true,
  );

  /// Round each game's row: it says whether focus is inside it, and takes
  /// none itself.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'OwnCollectionSection row',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// On the game whose row opened the page above.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (gameId) {
      final shown = _shownIds(_state);
      if (shown == null) return BgeRowStanding.unknown;
      return shown.contains(gameId)
          ? BgeRowStanding.listed
          : BgeRowStanding.gone;
    },
    target: _firstShown,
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
    _heading.dispose();
    _rows.dispose();
    super.dispose();
  }

  void _retry(_OwnCollectionCubit cubit) {
    _heading.requestFocus();
    cubit.retry();
  }

  /// The games [state] shows, a row each, or null where it can't say: the
  /// collection is being read, or the read failed.
  static List<List<GameCollectionListItem>>? _shownGames(
    _OwnCollectionState state,
  ) {
    final items = state.items;
    if (items == null || (items.isEmpty && !state.known)) return null;
    return _newestFirst(
      groupByGame(items),
    ).take(OwnCollectionSection.previewCount).toList();
  }

  static List<String>? _shownIds(_OwnCollectionState state) => _shownGames(
    state,
  )?.map((group) => group.first.gameId).toList();

  /// The first of [candidates] whose row is shown, else the heading.
  FocusNode _firstShown(List<String> candidates) {
    final shown = _shownIds(_state) ?? const [];
    for (final gameId in candidates) {
      if (!shown.contains(gameId)) continue;
      final row = _rows[gameId]?.traversalDescendants.firstOrNull;
      if (row != null) return row;
    }
    return _heading;
  }

  /// Hands focus on from a row that [state] takes away. Runs before the frame
  /// that does, while the row still has it.
  void _follow(BuildContext context, _OwnCollectionState state) {
    _state = state;
    _watch.listChanged(before: _listed);
    final row = _rows.focused;
    if (row == null || (_shownIds(state)?.contains(row) ?? false)) return;
    final candidates = rowsAround(_listed, row);
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _firstShown(candidates),
    );
  }

  /// Opens one entry of the game [gameId], and keeps watch on its row.
  void _open(BuildContext context, String gameId, String entryId) {
    _watch.open(gameId, focused: _rows[gameId]?.hasFocus ?? false);
    widget.onOpen(context, entryId);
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
          key: OwnCollectionSection.rowKey(gameId),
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
    final games = groupByGame(items).length;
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
      if (games > OwnCollectionSection.previewCount) ...[
        const BgeGap.xs(),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: OwnCollectionSection.seeAllKey,
            onPressed: widget.onSeeAll,
            child: Text(l10n.ownCollectionSeeAll),
          ),
        ),
      ],
    ];
  }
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
