import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/l10n/game_collection_localizations_en.dart';
import 'package:models/domain.dart';

import '../support/list_items.dart';

void main() {
  var entries = 0;
  GameCollectionListItem item(String gameId, ContentType contentType) =>
      listItem('e-${entries++}', gameId: gameId, contentType: contentType);

  group('countCollection', () {
    test('a game owned twice counts once', () {
      expect(
        countCollection([
          item('g1', ContentType.baseGame),
          item('g1', ContentType.baseGame),
        ]),
        const CollectionCounts(games: 1, expansions: 0),
      );
    });

    test('expansions and DLC are expansions, everything else is a game', () {
      expect(
        countCollection([
          item('g1', ContentType.baseGame),
          item('g2', ContentType.standaloneExpansion),
          item('g3', ContentType.expansion),
          item('g4', ContentType.dlc),
        ]),
        const CollectionCounts(games: 2, expansions: 2),
      );
    });

    test('a game its platforms disagree on is a game', () {
      expect(
        countCollection([
          item('g1', ContentType.expansion),
          item('g1', ContentType.baseGame),
        ]),
        const CollectionCounts(games: 1, expansions: 0),
      );
      expect(
        countCollection([
          item('g1', ContentType.baseGame),
          item('g1', ContentType.dlc),
        ]),
        const CollectionCounts(games: 1, expansions: 0),
        reason: 'whichever entry is read first',
      );
    });

    test('total is the games and the expansions together', () {
      expect(const CollectionCounts(games: 2, expansions: 3).total, 5);
    });
  });

  group('collectionCountLabel', () {
    final l10n = GameCollectionLocalizationsEn();
    String label(int games, int expansions) => collectionCountLabel(
      l10n,
      CollectionCounts(games: games, expansions: expansions),
    );

    test('names games and expansions apart', () {
      expect(label(42, 17), '42 games, 17 expansions');
      expect(label(1, 1), '1 game, 1 expansion');
    });

    test('with no expansions, names only the games', () {
      expect(label(42, 0), '42 games');
      expect(label(0, 0), '0 games');
    });
  });
}
