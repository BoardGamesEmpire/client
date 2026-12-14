import 'package:equatable/equatable.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';

/// Events of `GameEditBloc`.
sealed class GameEditEvent extends Equatable {
  const GameEditEvent();

  @override
  List<Object?> get props => [];
}

/// Read the game from the server: on entry, and on a retry.
final class GameEditLoadRequested extends GameEditEvent {
  const GameEditLoadRequested();
}

/// Save [patch].
final class GameEditSubmitted extends GameEditEvent {
  const GameEditSubmitted(this.patch);

  final GameEditPatch patch;

  @override
  List<Object?> get props => [patch];
}

/// The user changed the form. After a failed save, this clears the failure.
final class GameEditEdited extends GameEditEvent {
  const GameEditEdited();
}

/// The session's access gave another answer.
final class GameEditAccessChanged extends GameEditEvent {
  const GameEditAccessChanged();
}
