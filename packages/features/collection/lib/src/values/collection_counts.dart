import 'package:equatable/equatable.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:models/domain.dart';

/// How much a collection holds (#1210): its games, and its expansions apart
/// from them.
final class CollectionCounts extends Equatable {
  const CollectionCounts({required this.games, required this.expansions});

  /// The games that aren't expansions, standalone expansions included.
  final int games;

  /// The expansions and DLC.
  final int expansions;

  int get total => games + expansions;

  @override
  List<Object?> get props => [games, expansions];
}

/// Counts [items], each game once however many entries it has.
///
/// A game is an expansion only where every one of its entries says so. Each
/// entry carries its platform's content type, and platforms can disagree.
CollectionCounts countCollection(Iterable<GameCollectionListItem> items) {
  final isExpansion = <String, bool>{};
  for (final item in items) {
    final expansion =
        item.contentType == ContentType.expansion ||
        item.contentType == ContentType.dlc;
    isExpansion[item.gameId] = expansion && (isExpansion[item.gameId] ?? true);
  }
  final expansions = isExpansion.values.where((value) => value).length;
  return CollectionCounts(
    games: isExpansion.length - expansions,
    expansions: expansions,
  );
}

/// [counts] in words, as "42 games, 17 expansions". With no expansions, only
/// the games.
String collectionCountLabel(
  GameCollectionLocalizations l10n,
  CollectionCounts counts,
) => counts.expansions == 0
    ? l10n.collectionCountGames(counts.games)
    : l10n.collectionCountGamesAndExpansions(counts.games, counts.expansions);
