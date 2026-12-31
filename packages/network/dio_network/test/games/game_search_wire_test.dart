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

  group('mapSearchHit', () {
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
