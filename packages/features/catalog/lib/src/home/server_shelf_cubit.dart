import 'dart:async';

import 'package:game_catalog/src/home/added_shelf_state.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What one read came to: the games it sent, or null with a refusal
/// or a failure.
typedef _Answer = ({List<GameSummary>? games, bool refused});

/// An added shelf of random games from the server or the user's households
/// (#1481).
///
/// The games stop here: nothing is written to any cache.
///
/// ## Reading again
///
/// The first read starts at once. After it, rows stay until the user
/// reshuffles. A shelf with none reads again on regaining a connection and on
/// being uncovered, and leaves what it says up until the answer lands, so a
/// refusal isn't final. A read still out when a connection returns is started
/// again, rows up or not. A newer read discards an older one.
///
/// A refusal replaces rows that are up. Any other failure keeps them, and
/// says, where a press made it offline, that they stay.
class ServerShelfCubit extends AddedShelfCubit {
  ServerShelfCubit({
    required this._read,
    required this._connectivity,
    super.gone,
    super.goneIds,
    super.logger,
  }) : _lastConnectivity = _connectivity?.current {
    _connectivityUpdates = _connectivity?.watch().listen(
      _onConnectivity,
      onError: (Object error, StackTrace stackTrace) => logger.warn(
        'Connectivity stream failed',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _begin();
  }

  /// Reads the shelf's games, as many as it shows.
  final Future<List<GameSummary>> Function() _read;

  /// Says when the server is worth asking. Null reads as connected.
  final ConnectivityService? _connectivity;

  StreamSubscription<ConnectivityState>? _connectivityUpdates;

  /// The state a change is measured from. The service replays its current
  /// state to a new subscriber, which is not a change.
  ConnectivityState? _lastConnectivity;

  /// Bumped to discard whatever read is in flight.
  int _generation = 0;
  bool _reading = false;

  /// How many answers with games have reached the screen.
  int _draws = 0;

  bool get _offline => _connectivity?.current == ConnectivityState.offline;

  @override
  void reshuffle() {
    final shown = state;
    if (closing || shown is! AddedShelfReady) return;
    emit(shown.copyWith(drawing: true));
    _begin();
  }

  @override
  void retry() {
    if (!holdRetry()) return;
    // A read the page began is what the retry then reports.
    if (!_reading) _begin();
  }

  @override
  void uncovered() {
    if (state is! AddedShelfReady && state is! AddedShelfLoading) _begin();
  }

  void _begin() {
    if (closing) return;
    final generation = ++_generation;
    _reading = true;
    unawaited(_load(generation));
  }

  Future<void> _load(int generation) async {
    final answer = await _ask();
    if (!_wanted(generation)) return;
    if (state case AddedShelfFailed(retrying: true)) {
      await dwelt;
      if (!_wanted(generation)) return;
    }
    _reading = false;
    emit(_after(answer));
  }

  Future<_Answer> _ask() async {
    if (_offline) return (games: null, refused: false);
    try {
      return (games: await _read(), refused: false);
    } on Object catch (error, stackTrace) {
      logger.warn(
        'Added shelf read failed',
        error: error,
        stackTrace: stackTrace,
      );
      return (games: null, refused: _isRefusal(error));
    }
  }

  /// The household client has no exception of its own for a refusal. A 403
  /// without the API's envelope arrives as a transient one.
  static bool _isRefusal(Object error) => switch (error) {
    GamesForbiddenException() ||
    HouseholdRemotePermanentException(statusCode: 403) => true,
    _ => false,
  };

  /// What [answer] leaves the shelf showing.
  AddedShelfState _after(_Answer answer) {
    if (answer.refused) return const AddedShelfRefused();
    final games = answer.games;
    if (games != null && games.isEmpty) {
      return const AddedShelfEmpty(AddedShelfEmptyReason.noGames);
    }
    final rows = _rows(games ?? const []);
    if (rows.isNotEmpty) return AddedShelfReady(games: rows, draw: ++_draws);
    // The read failed, or every game it sent is gone. Neither says what the
    // server holds.
    final shown = state;
    if (shown is! AddedShelfReady) return const AddedShelfFailed();
    return shown.copyWith(
      drawing: false,
      offlineKept: shown.drawing && _offline ? shown.offlineKept + 1 : null,
    );
  }

  /// [games] with one row per game, without those found gone.
  List<GameSummary> _rows(List<GameSummary> games) => [
    ...{
      for (final game in games)
        if (!goneIds.contains(game.id)) game.id: game,
    }.values,
  ];

  bool _wanted(int generation) => !closing && generation == _generation;

  void _onConnectivity(ConnectivityState next) {
    final previous = _lastConnectivity;
    _lastConnectivity = next;
    if (closing || next == previous || next != ConnectivityState.online) {
      return;
    }
    final shown = state;
    if (shown is AddedShelfReady) {
      // At once, so the row never says it is offline while it isn't.
      emit(shown.copyWith(offlineKept: 0));
      // With nothing being read, rows up are left as they are.
      if (!_reading) return;
    }
    // A read still out may have gone with the connection, and not yet said so.
    _begin();
  }

  @override
  void onGone(String gameId) {
    final shown = state;
    if (shown is! AddedShelfReady) return;
    final games = [
      for (final game in shown.games)
        if (game.id != gameId) game,
    ];
    if (games.length == shown.games.length) return;
    if (games.isNotEmpty) {
      emit(shown.copyWith(games: games));
    } else if (_offline) {
      emit(const AddedShelfFailed());
    } else {
      emit(const AddedShelfLoading());
      _begin();
    }
  }

  @override
  Future<void> cancelSources() async => _connectivityUpdates?.cancel();
}
