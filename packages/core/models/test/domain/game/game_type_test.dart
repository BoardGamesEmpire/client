import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('GameType', () {
    test('every Prisma GameType value has a Dart binding', () {
      // Mirrors prisma/models/game/game-type.prisma at backend bf56b5462.
      const serverValues = <String, GameType>{
        'BoardGame': GameType.boardGame,
        'VideoGame': GameType.videoGame,
        'TabletopRolePlayingGame': GameType.tabletopRolePlayingGame,
        'TradingCardGame': GameType.tradingCardGame,
        'TraditionalCardGame': GameType.traditionalCardGame,
      };

      for (final entry in serverValues.entries) {
        expect(GameType.fromWire(entry.key), entry.value);
        expect(entry.value.toWire(), entry.key);
      }
      expect(
        serverValues.values.toSet().union({GameType.unknown}),
        GameType.values.toSet(),
      );
    });

    test('a name this client does not know reads as unknown, which is stored '
        'as Unknown', () {
      expect(GameType.fromWire('WarGame'), GameType.unknown);
      expect(GameType.unknown.toWire(), 'Unknown');
      expect(GameType.fromWire('Unknown'), GameType.unknown);
    });

    test('wire helpers agree with the @JsonValue mappings', () {
      final now = DateTime.utc(2026);
      for (final value in GameType.values) {
        final json = Game(
          id: 'g',
          title: 'G',
          gameType: value,
          createdAt: now,
          updatedAt: now,
        ).toJson();

        expect(json['gameType'], value.toWire(), reason: value.name);
      }
    });

    test('a search that names no game type leaves out tabletop RPGs and '
        'trading card games', () {
      expect(GameType.hiddenByDefault, {
        GameType.tabletopRolePlayingGame,
        GameType.tradingCardGame,
      });
    });
  });
}
