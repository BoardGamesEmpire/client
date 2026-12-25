import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:models/domain.dart';

/// What a shelf the user added is called (#1481): the title they gave it, or a
/// name made from what it shows. Null with no source, which is no added shelf
/// this build can name.
String? addedShelfName(
  GameCatalogLocalizations l10n,
  HomeShelfSettings settings,
) {
  final source = settings.source;
  if (source == null) return null;
  final title = settings.title;
  if (title != null) return title;
  final name = shelfSourceName(l10n, source);
  final narrowing = _narrowing(l10n, source, settings);
  return narrowing == null
      ? name
      : l10n.catalogShelfNameNarrowed(name, narrowing);
}

/// What [source] shows, in a few words.
String shelfSourceName(
  GameCatalogLocalizations l10n,
  HomeShelfSource source,
) => switch (source) {
  HomeShelfSource.serverRandom => l10n.catalogShelfSourceServerRandom,
  HomeShelfSource.householdsRandom => l10n.catalogShelfSourceHouseholdsRandom,
  HomeShelfSource.collectionRecent => l10n.catalogShelfSourceCollectionRecent,
  HomeShelfSource.collectionRandom => l10n.catalogShelfSourceCollectionRandom,
  HomeShelfSource.collectionUnrated => l10n.catalogShelfSourceCollectionUnrated,
  HomeShelfSource.collectionTopRated =>
    l10n.catalogShelfSourceCollectionTopRated,
};

/// How [settings] narrows [source], or null when it doesn't. Only a random
/// draw from the collection is narrowed.
String? _narrowing(
  GameCatalogLocalizations l10n,
  HomeShelfSource source,
  HomeShelfSettings settings,
) {
  if (source != HomeShelfSource.collectionRandom) return null;
  final players = switch (settings.players) {
    final count? => l10n.catalogShelfPlayers(count),
    null => null,
  };
  final time = switch (settings.maxMinutes) {
    final minutes? => l10n.catalogShelfNameUpTo(minutes),
    null => null,
  };
  return players != null && time != null
      ? l10n.catalogShelfNameNarrowedBoth(players, time)
      : players ?? time;
}
