import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/home/collection_shelf_games.dart';
import 'package:models/domain.dart';

import '../support/fake_game_pool.dart';

/// Which games a shelf reading the collection lists, and in what order
/// (#1481). Items are given in title order, as the repository gives them.
void main() {
  List<String> ids(
    List<GameCollectionListItem> items,
    HomeShelfSource source, {
    int? players,
    int? maxMinutes,
  }) => [
    for (final game in collectionShelfGames(
      items,
      HomeShelfSettings(
        source: source,
        players: players,
        maxMinutes: maxMinutes,
      ),
    ))
      game.id,
  ];

  /// A second entry of [gameId], on another platform.
  GameCollectionListItem again(
    String gameId, {
    int addedOn = 1,
    int? rating,
    int quantity = 1,
    int? minPlayers,
    int? maxPlayers,
    int? minPlayTime,
    int? maxPlayTime,
  }) => ownItem(
    gameId,
    entryId: 'second-$gameId',
    medium: GameMedium.digital,
    addedOn: addedOn,
    rating: rating,
    quantity: quantity,
    minPlayers: minPlayers,
    maxPlayers: maxPlayers,
    minPlayTime: minPlayTime,
    maxPlayTime: maxPlayTime,
  );

  group('recently added', () {
    test('newest first, a game placed by its newest entry, once', () {
      final items = [
        ownItem('a', addedOn: 2),
        again('a', addedOn: 9),
        ownItem('b', addedOn: 5),
        ownItem('c', addedOn: 7),
      ];

      expect(ids(items, HomeShelfSource.collectionRecent), ['a', 'c', 'b']);
    });

    test('games added together keep title order', () {
      final items = [ownItem('a'), ownItem('b'), ownItem('c')];

      expect(ids(items, HomeShelfSource.collectionRecent), ['a', 'b', 'c']);
    });
  });

  group('top rated', () {
    test("only rated games, by the game's best rating, ties in title "
        'order', () {
      final items = [
        ownItem('a', rating: 7),
        ownItem('b'),
        ownItem('c', rating: 3),
        again('c', rating: 9),
        ownItem('d', rating: 7),
      ];

      expect(ids(items, HomeShelfSource.collectionTopRated), ['c', 'a', 'd']);
    });
  });

  group('owned but not rated', () {
    test('a game rated on any platform is left out, newest first', () {
      final items = [
        ownItem('a', addedOn: 2),
        again('a', addedOn: 8),
        ownItem('b', addedOn: 9),
        again('b', rating: 6),
        ownItem('c', addedOn: 5),
        ownItem('d', rating: 1),
      ];

      expect(ids(items, HomeShelfSource.collectionUnrated), ['a', 'c']);
    });
  });

  group('random from the collection', () {
    final items = [
      // Plays 2 to 4 on one platform, 1 to 8 on another.
      ownItem('a', minPlayers: 2, maxPlayers: 4, maxPlayTime: 90),
      again('a', minPlayers: 1, maxPlayers: 8, maxPlayTime: 90),
      ownItem('b', minPlayers: 2, maxPlayers: 2, maxPlayTime: 30),
      ownItem('c', minPlayTime: 20, maxPlayTime: 60),
      ownItem('d', minPlayers: 1, maxPlayers: 6),
      ownItem('e', minPlayers: 4, maxPlayers: 4, minPlayTime: 45),
    ];

    test('with nothing to narrow by, every game once, in the order '
        'given', () {
      expect(ids(items, HomeShelfSource.collectionRandom), [
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
    });

    test('a player count keeps games that take it, leaving out those that '
        'do not say', () {
      expect(ids(items, HomeShelfSource.collectionRandom, players: 4), [
        'a',
        'd',
        'e',
      ]);
      expect(ids(items, HomeShelfSource.collectionRandom, players: 8), ['a']);
    });

    test('a play time keeps games whose whole time fits, leaving out those '
        'that do not say', () {
      expect(ids(items, HomeShelfSource.collectionRandom, maxMinutes: 60), [
        'b',
        'c',
        'e',
      ]);
    });

    test('both together', () {
      expect(
        ids(
          items,
          HomeShelfSource.collectionRandom,
          players: 4,
          maxMinutes: 60,
        ),
        ['e'],
      );
    });

    test('the other sources do not narrow', () {
      expect(
        ids(items, HomeShelfSource.collectionRecent, players: 8),
        hasLength(5),
      );
    });
  });

  test('an entry that owns no copy does not count', () {
    final items = [
      ownItem('a', quantity: 0),
      ownItem('b', quantity: 0, rating: 9),
      again('b'),
    ];

    for (final source in HomeShelfSource.values) {
      expect(
        ids(items, source),
        switch (source) {
          HomeShelfSource.collectionRecent ||
          HomeShelfSource.collectionRandom ||
          HomeShelfSource.collectionUnrated => ['b'],
          _ => isEmpty,
        },
        reason: source.wire,
      );
    }
  });

  test('a game is named by the entry that places it', () {
    final games = collectionShelfGames(
      [
        ownItem('a', thumbnail: 'old'),
        ownItem(
          'a',
          entryId: 'newer',
          addedOn: 9,
          subtitle: 'Legacy',
          thumbnail: 'new',
        ),
      ],
      const HomeShelfSettings(source: HomeShelfSource.collectionRecent),
    );

    expect(games, const [
      GameSummary(
        id: 'a',
        title: 'Game a',
        subtitle: 'Legacy',
        thumbnail: 'new',
      ),
    ]);
  });

  test('the whole list is given, however many the shelf shows', () {
    expect(
      ids([
        for (var n = 0; n < 30; n++) ownItem('g-$n'),
      ], HomeShelfSource.collectionRecent),
      hasLength(30),
    );
  });
}
