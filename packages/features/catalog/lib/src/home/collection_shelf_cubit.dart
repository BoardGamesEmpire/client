import 'dart:async';
import 'dart:math';

import 'package:game_catalog/src/home/added_shelf_state.dart';
import 'package:game_catalog/src/home/collection_shelf_games.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// An added shelf that reads the collection saved on this device (#1481), and
/// so works offline and follows it as it changes.
///
/// ## Before a sync has landed
///
/// Until `confirmed` says a sync has landed on this device, a shelf with
/// nothing to show says the collection isn't synced, and gives no reason drawn
/// from the games here: they may be a few of it, as partway through a first
/// sync. So an empty collection isn't called empty, nor its games all rated.
/// With no `confirmed` stream there is no sync to wait for.
///
/// ## A random shelf
///
/// It keeps its draw as the collection changes: a game that leaves or no
/// longer fits is dropped, and no other takes its place. It draws again when
/// asked, or when it has none of its draw left to show.
///
/// The first sync is the exception, as it writes a page at a time: a draw made
/// partway through may hold only the few games that had come. So until it has
/// landed, a shelf short of its count is filled up with games as they come.
/// The ones up stay where they are, and it is the same draw.
class CollectionShelfCubit extends AddedShelfCubit {
  CollectionShelfCubit({
    required this._collection,
    required this._settings,
    Stream<bool>? confirmed,
    super.gone,
    super.goneIds,
    Random? random,
    super.logger,
  }) : assert(
         _settings.source?.readsCollection ?? false,
         'The shelf must show part of the collection.',
       ),
       _random = random ?? Random(),
       _confirmed = confirmed == null {
    _confirmedUpdates = confirmed?.listen(
      (value) {
        _confirmed = value;
        if (!value) _filling = true;
        _publish();
      },
      onError: (Object error, StackTrace stackTrace) => logger.warn(
        'Collection sync stream failed',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _listen();
  }

  final GameCollectionRepository _collection;
  final HomeShelfSettings _settings;
  final Random _random;

  StreamSubscription<bool>? _confirmedUpdates;
  StreamSubscription<List<GameCollectionListItem>>? _itemUpdates;

  /// Whether a sync has landed, so that what is here can be spoken for.
  bool _confirmed;

  /// Whether the first sync is still bringing games, so that a random shelf
  /// short of its count is filled up. Ends with the first answer after the
  /// sync is confirmed: the last page's rows can be heard after it.
  bool _filling = false;

  /// The collection as it last said, or null before its answer.
  List<GameCollectionListItem>? _items;

  /// Whether the collection failed with no rows up to keep.
  bool _failed = false;

  /// The games of the random draw up, or null with none.
  List<String>? _picked;

  /// How many random draws have been made.
  int _draws = 0;

  @override
  void reshuffle() {
    if (closing ||
        _settings.source != HomeShelfSource.collectionRandom ||
        state is! AddedShelfReady) {
      return;
    }
    _picked = null;
    _publish();
  }

  @override
  void retry() {
    if (!holdRetry()) return;
    unawaited(_itemUpdates?.cancel());
    _listen();
    unawaited(dwelt.then((_) => _publish()));
  }

  /// Does nothing: the collection is watched, so there is nothing to read
  /// again.
  @override
  void uncovered() {}

  @override
  void onGone(String gameId) => _publish();

  void _listen() {
    _items = null;
    _failed = false;
    _itemUpdates = _collection.watchCollectionListItems().listen(
      (items) {
        _items = items;
        _failed = false;
        _publish();
        if (_confirmed) _filling = false;
      },
      onError: _onFailed,
      // A repository closes its stream when disposed, rather than failing it.
      onDone: () {
        if (_items == null && !_failed) {
          _onFailed(StateError('closed with no answer'), StackTrace.current);
        }
      },
    );
  }

  void _onFailed(Object error, StackTrace stackTrace) {
    logger.warn(
      'Collection stream failed',
      error: error,
      stackTrace: stackTrace,
    );
    if (state is AddedShelfReady) return;
    _failed = true;
    _publish();
  }

  /// Shows what the collection, as last heard, comes to. Held while a retry's
  /// state is having its time on screen.
  void _publish() {
    if (closing) return;
    if (state case AddedShelfFailed(retrying: true) when dwelling) return;
    if (_failed) return emit(const AddedShelfFailed());
    final items = _items;
    if (items != null) emit(_shelfOf(items));
  }

  AddedShelfState _shelfOf(List<GameCollectionListItem> items) {
    final here = [
      for (final item in items)
        if (item.entry.isOwned && !goneIds.contains(item.gameId)) item,
    ];
    final games = collectionShelfGames(here, _settings);
    if (games.isEmpty) {
      _picked = null;
      return AddedShelfEmpty(_whyEmpty(ownsNone: here.isEmpty));
    }
    if (_settings.source != HomeShelfSource.collectionRandom) {
      return AddedShelfReady(
        games: games.take(_settings.count).toList(),
        draw: 1,
      );
    }
    final byId = {for (final game in games) game.id: game};
    var shown = [for (final id in _picked ?? const <String>[]) ?byId[id]];
    if (shown.isEmpty) {
      shown = ([...games]..shuffle(_random)).take(_settings.count).toList();
      _draws++;
    } else if (_filling && shown.length < _settings.count) {
      final up = {for (final game in shown) game.id};
      final others = [
        for (final game in games)
          if (!up.contains(game.id)) game,
      ]..shuffle(_random);
      shown = [...shown, ...others.take(_settings.count - shown.length)];
    }
    _picked = [for (final game in shown) game.id];
    return AddedShelfReady(games: shown, draw: _draws);
  }

  AddedShelfEmptyReason _whyEmpty({required bool ownsNone}) {
    if (!_confirmed) return AddedShelfEmptyReason.notSynced;
    if (ownsNone) return AddedShelfEmptyReason.noGames;
    return switch (_settings.source) {
      HomeShelfSource.collectionRandom => AddedShelfEmptyReason.nothingFits,
      HomeShelfSource.collectionUnrated => AddedShelfEmptyReason.allRated,
      HomeShelfSource.collectionTopRated => AddedShelfEmptyReason.noneRated,
      // The rest list every game owned, so they aren't empty while any is.
      _ => AddedShelfEmptyReason.noGames,
    };
  }

  @override
  Future<void> cancelSources() => Future.wait([
    ?_confirmedUpdates?.cancel(),
    ?_itemUpdates?.cancel(),
  ]);
}
