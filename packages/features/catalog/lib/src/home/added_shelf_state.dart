import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show protected;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

/// What a shelf the user added to Home holds (#1481).
sealed class AddedShelfState extends Equatable {
  const AddedShelfState();

  @override
  List<Object?> get props => [];
}

/// A read is running, with nothing to show yet.
final class AddedShelfLoading extends AddedShelfState {
  const AddedShelfLoading();
}

/// The server refused this user the shelf's games.
final class AddedShelfRefused extends AddedShelfState {
  const AddedShelfRefused();
}

/// The shelf's source answered, and there is nothing to show for [reason].
final class AddedShelfEmpty extends AddedShelfState {
  const AddedShelfEmpty(this.reason);

  final AddedShelfEmptyReason reason;

  @override
  List<Object?> get props => [reason];
}

/// There is nothing to show and the source could not say why.
final class AddedShelfFailed extends AddedShelfState {
  const AddedShelfFailed({this.retrying = false});

  /// Whether a read that the user asked for is running.
  final bool retrying;

  @override
  List<Object?> get props => [retrying];
}

/// The games to show.
final class AddedShelfReady extends AddedShelfState {
  const AddedShelfReady({
    required this.games,
    required this.draw,
    this.drawing = false,
    this.offlineKept = 0,
  });

  final List<GameSummary> games;

  /// Counts the draws that have reached the screen, from 1. A new value is a
  /// new set of games, and a game coming down keeps it. A shelf that isn't a
  /// draw stays at 1.
  final int draw;

  /// Whether a draw the user asked for is running.
  final bool drawing;

  /// How many of the user's presses in a row have left the games as they were
  /// because the app is offline.
  final int offlineKept;

  /// These rows, with what is said about them changed.
  AddedShelfReady copyWith({
    List<GameSummary>? games,
    bool? drawing,
    int? offlineKept,
  }) => AddedShelfReady(
    games: games ?? this.games,
    draw: draw,
    drawing: drawing ?? this.drawing,
    offlineKept: offlineKept ?? this.offlineKept,
  );

  @override
  List<Object?> get props => [games, draw, drawing, offlineKept];
}

/// Why a shelf that was answered has nothing to show.
enum AddedShelfEmptyReason {
  /// The source holds no games.
  noGames,

  /// No sync has landed on this device, so why the shelf has nothing to show
  /// can't be said yet.
  notSynced,

  /// No game in the collection fits what the shelf narrows by.
  nothingFits,

  /// Every game owned is rated.
  allRated,

  /// No game owned is rated.
  noneRated,
}

/// Reads what one added shelf shows, for one set of its settings: new ones
/// are a new cubit.
///
/// A game named by `gone` comes down, and stays down for as long as the cubit
/// lives. The user's collection can still hold it, so a cubit that takes over
/// from another is given the same `goneIds`, and leaves out what that one was
/// told of too.
abstract class AddedShelfCubit extends Cubit<AddedShelfState> {
  AddedShelfCubit({
    Stream<String>? gone,
    Set<String>? goneIds,
    BgeLogger? logger,
  }) : goneIds = goneIds ?? {},
       logger = logger ?? BgeLogger('bge.catalog.added_shelf'),
       super(const AddedShelfLoading()) {
    _goneUpdates = gone?.listen((gameId) {
      if (closing) return;
      this.goneIds.add(gameId);
      onGone(gameId);
    });
  }

  /// How long [retry]'s state stays up before an answer replaces it, so that
  /// an answer known at once, such as one made offline, still has the press
  /// seen and heard.
  static const Duration retryDwell = Duration(milliseconds: 300);

  @protected
  final BgeLogger logger;

  /// Games found gone, never shown again. The caller's own set where it gave
  /// one, added to here.
  @protected
  final Set<String> goneIds;

  StreamSubscription<String>? _goneUpdates;
  Completer<void> _dwell = Completer<void>()..complete();
  Timer? _dwellTimer;
  bool _closing = false;

  /// Draws again, for a shelf that is a random one with rows up.
  void reshuffle();

  /// Reads again because the user asked, from [AddedShelfFailed], and says so
  /// while it runs. A second press is ignored.
  void retry();

  /// The page has been uncovered: reads again where there are no rows.
  void uncovered();

  /// [gameId], already in [goneIds], has been found gone.
  @protected
  void onGone(String gameId);

  /// Cancels what the shelf is read from, as the cubit closes.
  @protected
  Future<void> cancelSources();

  /// Whether [close] has been called, after which nothing is emitted.
  @protected
  bool get closing => _closing || isClosed;

  /// Shows [AddedShelfFailed.retrying] and starts its dwell, and says whether
  /// it did: only from a failure that isn't retrying already.
  @protected
  bool holdRetry() {
    final shown = state;
    if (closing || shown is! AddedShelfFailed || shown.retrying) return false;
    emit(const AddedShelfFailed(retrying: true));
    _dwell = Completer<void>();
    _dwellTimer = Timer(retryDwell, _dwell.complete);
    return true;
  }

  /// Whether the retrying state has not yet had its time on screen.
  @protected
  bool get dwelling => !_dwell.isCompleted;

  /// Completes when it has.
  @protected
  Future<void> get dwelt => _dwell.future;

  @override
  Future<void> close() async {
    // First, and in one turn: nothing should land, or start, while the
    // subscriptions are cancelled.
    _closing = true;
    _dwellTimer?.cancel();
    if (!_dwell.isCompleted) _dwell.complete();
    await Future.wait([?_goneUpdates?.cancel(), cancelSources()]);
    return super.close();
  }
}
