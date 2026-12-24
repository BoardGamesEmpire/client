import 'package:equatable/equatable.dart';
import 'package:game_catalog/src/bloc/game_search_state.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';

/// Which game a pick is: its DataGateway, and its id in that DataGateway.
///
/// Picks are identified by this, not by the [GameSearchSourceHit] object, so
/// a later search that finds the same game as a new instance still finds its
/// pick (#595).
typedef ImportPickKey = ImportGameKey;

extension ImportPickKeyOf on GameSearchSourceHit {
  /// The pick this result stands for.
  ImportPickKey get pickKey =>
      (gatewayId: source.id, externalId: hit.externalId);
}

/// With more games than this, an import's sections start folded, and a
/// picked game's expansions are read only once its section is unfolded
/// (#1047). Any number of games can be picked: they are imported by one
/// request, but each game's expansions are a read of their own, which the
/// server allows 20 of a minute.
const int sectionsOpenUpTo = 10;

/// The Select mode of the search screen and what it has picked (#595).
final class ImportPicksState extends Equatable {
  const ImportPicksState({
    this.selecting = false,
    this.picks = const [],
    this.folded = const {},
  });

  /// Whether the search results are in Select mode.
  final bool selecting;

  /// The picked results, in the order they were picked.
  final List<GameSearchSourceHit> picks;

  /// The pop-up's folded sections: those the user folded, and those folded
  /// unread as the pop-up opened, past [sectionsOpenUpTo] games.
  final Set<ImportPickKey> folded;

  /// Whether [hit], or an instance of the same game, is picked.
  bool isPicked(GameSearchSourceHit hit) {
    final key = hit.pickKey;
    return picks.any((pick) => pick.pickKey == key);
  }

  @override
  List<Object?> get props => [selecting, picks, folded];
}
