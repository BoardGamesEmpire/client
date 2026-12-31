import 'package:dio_network/src/games/game_search_wire.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

void main() {
  test('searchFilterFields keeps types and omits unset ranges', () {
    final fields = searchFilterFields(
      const GameSearchFilter(
        contentTypes: {ContentType.baseGame, ContentType.expansion},
        platformTypes: {PlatformType.pc},
        publishYear: GameSearchRange(min: 1990, max: 1999),
        playerCount: GameSearchRange(min: 2, includeUnknown: true),
      ),
    );

    expect(fields, {
      'contentTypes': ['BaseGame', 'Expansion'],
      'platformTypes': ['PC'],
      'publishYearMin': 1990,
      'publishYearMax': 1999,
      'playerCountMin': 2,
      'playerCountIncludeUnknown': true,
    });
    expect(searchFilterFields(const GameSearchFilter()), isEmpty);
  });

  group('game types (#1138)', () {
    test('searchFilterFields names the types chosen', () {
      expect(
        searchFilterFields(
          const GameSearchFilter(
            gameTypes: {GameType.boardGame, GameType.tabletopRolePlayingGame},
          ),
        ),
        {
          'gameTypes': ['BoardGame', 'TabletopRolePlayingGame'],
        },
      );
    });

    test('searchFilterFields sends an empty exclusion for every type, which '
        'turns the default off', () {
      expect(
        searchFilterFields(const GameSearchFilter(allGameTypes: true)),
        {'excludedGameTypes': <String>[]},
      );
    });

    test('checkSearchArguments refuses an unknown type, and types chosen '
        'beside every type', () {
      for (final filter in const [
        GameSearchFilter(gameTypes: {GameType.unknown}),
        GameSearchFilter(gameTypes: {GameType.boardGame}, allGameTypes: true),
      ]) {
        expect(
          () => checkSearchArguments(limit: 10, offset: 0, filter: filter),
          throwsArgumentError,
          reason: '$filter',
        );
      }
      for (final filter in const [
        GameSearchFilter(gameTypes: {GameType.boardGame}),
        GameSearchFilter(allGameTypes: true),
      ]) {
        expect(
          () => checkSearchArguments(limit: 10, offset: 0, filter: filter),
          returnsNormally,
          reason: '$filter',
        );
      }
    });

    test('hiddenGameTypesOf reads the types the echo says were left out', () {
      Set<GameType>? hidden(Object? excluded) => hiddenGameTypesOf({
        'gameTypes': <String>[],
        'excludedGameTypes': excluded,
      });

      expect(
        hidden(['TabletopRolePlayingGame', 'TradingCardGame']),
        GameType.hiddenByDefault,
      );
      expect(hidden(<String>[]), isEmpty);
      // Kept, so the filter never says less is hidden than is.
      expect(hidden(['WarGame']), {GameType.unknown});
      expect(hidden(['WarGame', 'TradingCardGame']), {
        GameType.unknown,
        GameType.tradingCardGame,
      });
    });

    test('hiddenGameTypesOf reads an echo that is missing, or that it cannot '
        'read, as none', () {
      expect(hiddenGameTypesOf(null), isNull);
      expect(hiddenGameTypesOf('all'), isNull);
      expect(hiddenGameTypesOf(<String, Object?>{}), isNull);
      expect(hiddenGameTypesOf({'excludedGameTypes': null}), isNull);
    });
  });

  group('mapSearchHit', () {
    test('reads the game type by its stored name, and none where the game is '
        'not classified (#1138)', () {
      GameType? typeOf(Map<String, Object?> fields) => mapSearchHit({
        'externalId': 'bgg-1',
        'title': 'A game',
        'contentType': 'CONTENT_TYPE_BASE_GAME',
        ...fields,
      }).gameType;

      expect(
        typeOf({'gameType': 'TabletopRolePlayingGame'}),
        GameType.tabletopRolePlayingGame,
      );
      expect(typeOf({'gameType': null}), isNull);
      expect(typeOf({}), isNull);
      expect(typeOf({'gameType': 'Something'}), GameType.unknown);
    });

    test('reads an RPG line, which has no year, player counts or '
        'platforms (#1138)', () {
      expect(
        mapSearchHit({
          'externalId': 'rpg-43',
          'title': 'Dungeon Crawler Carl RPG',
          'contentType': 'CONTENT_TYPE_BASE_GAME',
          'gameType': 'TabletopRolePlayingGame',
          'inSystem': false,
        }),
        const GameSearchHit(
          externalId: 'rpg-43',
          title: 'Dungeon Crawler Carl RPG',
          contentType: ContentType.baseGame,
          gameType: GameType.tabletopRolePlayingGame,
        ),
      );
    });

    test('reads the Accessory a DataGateway may still send as an unknown '
        'content type (#1144)', () {
      final hit = mapSearchHit({
        'externalId': 'bgg-1',
        'title': 'Metal Coins',
        'contentType': 'CONTENT_TYPE_ACCESSORY',
      });

      expect(hit.contentType, ContentType.unknown);
    });

    test('reads a virtual tabletop platform by its proto and its stored '
        'name (#1139)', () {
      final hit = mapSearchHit({
        'externalId': 'bgg-1',
        'title': 'Catan',
        'contentType': 'BaseGame',
        'platforms': [
          {
            'name': 'Board Game Arena',
            'platformType': 'PLATFORM_TYPE_VIRTUAL_TABLETOP',
          },
          {'name': 'Tabletopia', 'platformType': 'VirtualTabletop'},
        ],
      });

      expect(
        [for (final platform in hit.platforms) platform.platformType],
        [PlatformType.virtualTabletop, PlatformType.virtualTabletop],
      );
    });
  });

  group('searchSourceFields', () {
    test('sends nothing for no choice', () {
      expect(searchSourceFields(const GameSearchSources()), isEmpty);
    });

    test('sends includeLocal false for DataGateways only', () {
      expect(
        searchSourceFields(const GameSearchSources(dataGateways: true)),
        {'includeLocal': false},
      );
    });

    test('sends includeExternal false for this server only', () {
      expect(searchSourceFields(GameSearchSources.serverOnly), {
        'includeExternal': false,
      });
    });

    test('sends sorted gatewayIds for named DataGateways', () {
      expect(
        searchSourceFields(
          const GameSearchSources(gatewayIds: {'b', 'a'}),
        ),
        {
          'includeLocal': false,
          'gatewayIds': ['a', 'b'],
        },
      );
    });

    test('keeps this server and names the DataGateways beside it', () {
      expect(
        searchSourceFields(
          const GameSearchSources(thisServer: true, gatewayIds: {'a'}),
        ),
        {
          'gatewayIds': ['a'],
        },
      );
    });

    test('leaves the ids out when every DataGateway is asked', () {
      expect(
        searchSourceFields(
          const GameSearchSources(
            thisServer: true,
            dataGateways: true,
            gatewayIds: {'a'},
          ),
        ),
        isEmpty,
      );
    });
  });

  test('checkSearchArguments refuses a blank or whitespace DataGateway id', () {
    expect(
      () => checkSearchArguments(
        limit: 10,
        offset: 0,
        filter: const GameSearchFilter(),
        sources: const GameSearchSources(gatewayIds: {'a', ''}),
      ),
      throwsArgumentError,
    );
    expect(
      () => checkSearchArguments(
        limit: 10,
        offset: 0,
        filter: const GameSearchFilter(),
        sources: const GameSearchSources(gatewayIds: {'a', ' \t'}),
      ),
      throwsArgumentError,
    );
    expect(
      () => checkSearchArguments(
        limit: 10,
        offset: 0,
        filter: const GameSearchFilter(),
        sources: const GameSearchSources(gatewayIds: {'a'}),
      ),
      returnsNormally,
    );
  });
}
