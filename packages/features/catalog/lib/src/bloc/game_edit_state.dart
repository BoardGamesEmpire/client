import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Why a save failed (#1290).
enum GameEditFailure {
  /// The server could not be reached, or was down or too busy to answer:
  /// a transient failure, which another try may get past.
  unreachable,

  /// The server refused the caller.
  refused,

  /// The server refused the values. None of its 400s names a field, so this
  /// is a failure of the whole form.
  invalid,

  /// Anything else.
  unexpected,
}

/// What the game edit screen is showing (#1290).
sealed class GameEditState extends Equatable {
  const GameEditState();

  @override
  List<Object?> get props => [];
}

/// The game has not arrived.
final class GameEditLoading extends GameEditState {
  const GameEditLoading();
}

/// The server has no such game, or this user may not read it.
final class GameEditUnavailable extends GameEditState {
  const GameEditUnavailable();
}

/// The game arrived, and this user may not change it.
final class GameEditNotAllowed extends GameEditState {
  const GameEditNotAllowed(this.game);

  final Game game;

  @override
  List<Object?> get props => [game];
}

/// The game arrived, and whether this user may change it is still
/// unknown: the session's access was asked again and has no answer yet.
/// Another `GameEditLoadRequested` tries again, and an answer that lands
/// meanwhile decides.
final class GameEditAccessUnknown extends GameEditState {
  const GameEditAccessUnknown(this.game);

  final Game game;

  @override
  List<Object?> get props => [game];
}

/// The server could not be read, or answered in a way that says nothing
/// about the game. Another `GameEditLoadRequested` tries again.
final class GameEditLoadFailed extends GameEditState {
  const GameEditLoadFailed();
}

/// The live [game], for the form to start from.
final class GameEditEditing extends GameEditState {
  const GameEditEditing(this.game);

  final Game game;

  @override
  List<Object?> get props => [game];
}

/// A save is under way for [game], as it was loaded.
final class GameEditSaving extends GameEditState {
  const GameEditSaving(this.game);

  final Game game;

  @override
  List<Object?> get props => [game];
}

/// The save is over. [changed] is false when there was nothing to send.
final class GameEditSaved extends GameEditState {
  const GameEditSaved({required this.changed});

  final bool changed;

  @override
  List<Object?> get props => [changed];
}

/// The save failed for [reason]. [game] is the one that was loaded.
final class GameEditFailed extends GameEditState {
  const GameEditFailed(this.game, this.reason);

  final Game game;
  final GameEditFailure reason;

  @override
  List<Object?> get props => [game, reason];
}
