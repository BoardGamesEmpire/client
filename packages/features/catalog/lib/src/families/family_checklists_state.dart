import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What a game's family checklists hold (#1047).
sealed class FamilyChecklistsState extends Equatable {
  const FamilyChecklistsState();

  @override
  List<Object?> get props => [];
}

/// The families are being read.
final class FamilyChecklistsLoading extends FamilyChecklistsState {
  const FamilyChecklistsLoading();
}

/// The server refused a read: this user may not read DataGateways. The
/// families draw nothing, and the search grant remembers the refusal.
final class FamilyChecklistsRefused extends FamilyChecklistsState {
  const FamilyChecklistsRefused();
}

/// The families couldn't be read, so which the game is in isn't known.
/// Reading again may recover.
final class FamilyChecklistsFailed extends FamilyChecklistsState {
  const FamilyChecklistsFailed({required this.unanswered});

  /// Whether the server answered, and it was the DataGateway that couldn't
  /// say. False where the read itself failed.
  final bool unanswered;

  @override
  List<Object?> get props => [unanswered];
}

/// The server answered: the game's [families], none where it is in none, and
/// the games [ticked] in them.
final class FamilyChecklistsReady extends FamilyChecklistsState {
  const FamilyChecklistsReady({required this.families, required this.ticked});

  /// The families, in the DataGateway's order, without the games left out of
  /// them: the searched game and those listed as its expansions.
  final List<FamilyChecklist> families;

  /// The External IDs ticked, one set for all the families, so a game in two
  /// of them has one tick.
  final Set<String> ticked;

  @override
  List<Object?> get props => [families, ticked];
}

/// Where the reading of one family's pages stands.
enum FamilyPaging {
  /// Read to its end.
  complete,

  /// More games follow the ones listed.
  more,

  /// The next page is being read.
  loading,

  /// The last page asked for failed or was cut short. It is asked for again.
  failed,
}

/// One family's checklist: what is listed of it so far.
final class FamilyChecklist extends Equatable {
  const FamilyChecklist({
    required this.externalId,
    required this.name,
    required this.kind,
    required this.games,
    required this.paging,
  });

  /// The family's id at the DataGateway.
  final String externalId;

  /// Null where the server sent none.
  final String? name;
  final GameFamilyKind kind;

  /// The games listed, in the order read, each once.
  final List<GameSearchHit> games;
  final FamilyPaging paging;

  FamilyChecklist copyWith({
    List<GameSearchHit>? games,
    FamilyPaging? paging,
  }) => FamilyChecklist(
    externalId: externalId,
    name: name,
    kind: kind,
    games: games ?? this.games,
    paging: paging ?? this.paging,
  );

  @override
  List<Object?> get props => [externalId, name, kind, games, paging];
}
