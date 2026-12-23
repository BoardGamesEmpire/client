import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:models/src/domain/game/game_search_results.dart';

part 'game_families.freezed.dart';

/// What a game family is (#1047): the server's `FamilyType`.
enum GameFamilyKind {
  series,
  universe,
  unknown;

  /// The server's name for a kind. An absent one, or one this client doesn't
  /// know, is [unknown].
  static GameFamilyKind fromWire(String? wire) => switch (wire) {
    'Series' => series,
    'Universe' => universe,
    _ => unknown,
  };
}

/// One page of one family's games, as a DataGateway lists them (#1047).
@freezed
abstract class GameFamilyPage with _$GameFamilyPage {
  const factory GameFamilyPage({
    /// The family's id at the DataGateway, to page through it alone.
    required String externalId,

    /// Null where the server sent none, as for a page asked for by family.
    String? name,
    @Default(GameFamilyKind.unknown) GameFamilyKind kind,
    @Default(<GameSearchHit>[]) List<GameSearchHit> games,

    /// Whether another page follows. Null where this page failed, was rate
    /// limited or was cut short, so the same page is to be asked for again.
    bool? hasMore,
  }) = _GameFamilyPage;
}

/// The families a game is in, each with its first page of games (#1047).
@freezed
abstract class GameFamilies with _$GameFamilies {
  const factory GameFamilies({
    @Default(<GameFamilyPage>[]) List<GameFamilyPage> families,

    /// Whether the DataGateway couldn't say which families the game is in.
    /// Then an empty [families] doesn't mean it is in none.
    @Default(false) bool unanswered,
  }) = _GameFamilies;
}
