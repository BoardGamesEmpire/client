import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:models/src/domain/game/content_type.dart';
import 'package:models/src/domain/game/game_type.dart';
import 'package:models/src/domain/game/platform_type.dart';

part 'game_search_filter.freezed.dart';

/// An inclusive range a search narrows by (#565, #580). Either bound may be
/// left out.
///
/// What a bound left out means is the axis's own rule: a publish year or a
/// play time is open on that side, while a single player count is one count.
/// [includeUnknown] keeps the games with no value, and with neither bound
/// the range narrows nothing, so it is not sent.
@freezed
abstract class GameSearchRange with _$GameSearchRange {
  const factory GameSearchRange({
    int? min,
    int? max,
    @Default(false) bool includeUnknown,
  }) = _GameSearchRange;
  const GameSearchRange._();

  /// Whether the range names a bound, which is what makes it a filter.
  bool get narrows => min != null || max != null;

  /// Whether both bounds are set and the minimum is above the maximum, which
  /// the server refuses.
  bool get isReversed {
    final (min, max) = (this.min, this.max);
    return min != null && max != null && min > max;
  }
}

/// What a search is narrowed to (#42, #474). An empty set or a range that
/// doesn't narrow is no filter.
///
/// A game matches a set when it has any value the set names, and the filter
/// when it matches every set and range that narrows.
///
/// Game types are the exception (#1138): with none named, the search leaves
/// out [GameType.hiddenByDefault], and [allGameTypes] is what searches every
/// type.
@freezed
abstract class GameSearchFilter with _$GameSearchFilter {
  const factory GameSearchFilter({
    @Default(<ContentType>{}) Set<ContentType> contentTypes,
    @Default(<PlatformType>{}) Set<PlatformType> platformTypes,

    /// The game types to keep (#1138). Naming any leaves out the games with
    /// no type.
    @Default(<GameType>{}) Set<GameType> gameTypes,

    /// Whether to search every game type, the ones a search leaves out by
    /// default included (#1138). Never with [gameTypes]: a remote search
    /// refuses the two together.
    @Default(false) bool allGameTypes,

    /// Publish years, negative before the common era (#565).
    @Default(GameSearchRange()) GameSearchRange publishYear,

    /// Player counts, every one of which a game must support (#580).
    @Default(GameSearchRange()) GameSearchRange playerCount,

    /// Play time in minutes, which a game's whole play time must fit (#580).
    @Default(GameSearchRange()) GameSearchRange playTime,
  }) = _GameSearchFilter;
  const GameSearchFilter._();

  /// Whether the filter says which game types to search, so that the default
  /// doesn't apply (#1138).
  bool get choosesGameTypes => allGameTypes || gameTypes.isNotEmpty;

  /// Whether any axis narrows the search. [allGameTypes] widens it, so it is
  /// not one.
  bool get narrows =>
      contentTypes.isNotEmpty ||
      platformTypes.isNotEmpty ||
      gameTypes.isNotEmpty ||
      publishYear.narrows ||
      playerCount.narrows ||
      playTime.narrows;
}
