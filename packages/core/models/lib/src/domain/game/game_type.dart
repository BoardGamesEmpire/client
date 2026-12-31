import 'package:freezed_annotation/freezed_annotation.dart';

/// What kind of game something is (#1138): a board game, a video game, and so
/// on.
///
/// The server's `GameType`. A game has one, or none when its DataGateway
/// can't classify it, which is a null [GameType] and not [unknown].
///
/// Wire format mirrors the server enum (PascalCase) via `@JsonValue`, and
/// [fromWire] / [toWire] serve the transports and the storage layer. The two
/// must agree, as `ContentType`'s do; `game_type_test.dart` holds them
/// together. Every route sends the stored name, search included: only
/// platform and content types arrive as proto names.
///
/// See: `prisma/models/game/game-type.prisma` in
/// `board-games-empire-backend`.
enum GameType {
  @JsonValue('BoardGame')
  boardGame,
  @JsonValue('VideoGame')
  videoGame,
  @JsonValue('TabletopRolePlayingGame')
  tabletopRolePlayingGame,
  @JsonValue('TradingCardGame')
  tradingCardGame,
  @JsonValue('TraditionalCardGame')
  traditionalCardGame,

  /// A name this client does not know. Kept, never sent as a filter.
  @JsonValue('Unknown')
  unknown;

  /// Parses a wire-format name, degrading to [unknown] for one this client
  /// does not know rather than failing the whole game.
  static GameType fromWire(String value) => switch (value) {
    'BoardGame' => boardGame,
    'VideoGame' => videoGame,
    'TabletopRolePlayingGame' => tabletopRolePlayingGame,
    'TradingCardGame' => tradingCardGame,
    'TraditionalCardGame' => traditionalCardGame,
    _ => unknown,
  };

  /// The server's name for the type, and `Unknown` for [unknown], which is
  /// how the cache stores one.
  String toWire() => switch (this) {
    boardGame => 'BoardGame',
    videoGame => 'VideoGame',
    tabletopRolePlayingGame => 'TabletopRolePlayingGame',
    tradingCardGame => 'TradingCardGame',
    traditionalCardGame => 'TraditionalCardGame',
    unknown => 'Unknown',
  };

  /// What a search that names no game type leaves out (backend#1570). A game
  /// with no type stays in.
  static const Set<GameType> hiddenByDefault = {
    tabletopRolePlayingGame,
    tradingCardGame,
  };
}
