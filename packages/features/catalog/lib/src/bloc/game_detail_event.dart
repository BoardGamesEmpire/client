import 'package:equatable/equatable.dart';

/// Events of `GameDetailBloc`.
sealed class GameDetailEvent extends Equatable {
  const GameDetailEvent();

  @override
  List<Object?> get props => [];
}

/// Read the game: on entry, and on a retry.
final class GameDetailLoadRequested extends GameDetailEvent {
  const GameDetailLoadRequested();
}

/// Read the game again while it is shown, as after a saved edit (#1290):
/// the page stays as it is until the server answers. See
/// `GameDetailBloc`'s "A refresh".
final class GameDetailRefreshRequested extends GameDetailEvent {
  const GameDetailRefreshRequested();
}
