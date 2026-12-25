import 'package:models/domain.dart';

/// The whole list of a shelf that reads the collection (#1481), in order, one
/// row per game, from [items] as the repository gives them: in title order.
/// Only entries that own a copy count. A random shelf's list isn't shuffled
/// here.
///
/// A source that doesn't read the collection lists nothing.
List<GameSummary> collectionShelfGames(
  List<GameCollectionListItem> items,
  HomeShelfSettings settings,
) {
  final owned = [
    for (final item in items)
      if (item.entry.isOwned) item,
  ];
  // Both sorts are stable, so games that tie stay in title order.
  return _oneRowPerGame(switch (settings.source) {
    HomeShelfSource.collectionRecent => sortCollection(
      owned,
      CollectionSort.recentlyAdded,
    ),
    HomeShelfSource.collectionUnrated => sortCollection(
      _unrated(owned),
      CollectionSort.recentlyAdded,
    ),
    HomeShelfSource.collectionTopRated => sortCollection([
      for (final item in owned)
        if (item.entry.rating != null) item,
    ], CollectionSort.rating),
    HomeShelfSource.collectionRandom => filterCollection(
      owned,
      // A range leaves out a game with no value for it.
      CollectionFilter(
        game: GameSearchFilter(
          playerCount: GameSearchRange(min: settings.players),
          playTime: GameSearchRange(max: settings.maxMinutes),
        ),
      ),
    ),
    HomeShelfSource.serverRandom ||
    HomeShelfSource.householdsRandom ||
    null => const [],
  });
}

/// The entries of games rated on no platform.
List<GameCollectionListItem> _unrated(List<GameCollectionListItem> items) {
  final rated = {
    for (final item in items)
      if (item.entry.rating != null) item.gameId,
  };
  return [
    for (final item in items)
      if (!rated.contains(item.gameId)) item,
  ];
}

/// Each game once, where its first entry puts it.
List<GameSummary> _oneRowPerGame(List<GameCollectionListItem> items) {
  final listed = <String>{};
  return [
    for (final item in items)
      if (listed.add(item.gameId))
        GameSummary(
          id: item.gameId,
          title: item.title,
          subtitle: item.subtitle,
          thumbnail: item.thumbnail,
        ),
  ];
}
