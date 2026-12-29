import 'package:equatable/equatable.dart';

/// How much a collection holds (#1210): its games, and its expansions apart
/// from them.
final class CollectionCounts extends Equatable {
  const CollectionCounts({required this.games, required this.expansions});

  /// The games that aren't expansions, standalone expansions included.
  final int games;

  /// The expansions and DLC.
  final int expansions;

  int get total => games + expansions;

  @override
  List<Object?> get props => [games, expansions];
}
