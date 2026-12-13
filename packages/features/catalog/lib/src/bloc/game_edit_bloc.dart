import 'dart:async';

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/src/bloc/game_edit_event.dart';
import 'package:game_catalog/src/bloc/game_edit_state.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Drives the game edit screen (#1290): one game, read live from the server,
/// then saved as a `GameEditPatch`.
///
/// ## Load
///
/// The game always comes from `GET /games/:id`, never the cache: a form must
/// start from the values the server holds. A missing game (404), one this
/// user may not read (403) and an id that cannot name a game are all
/// [GameEditUnavailable]. Any other failure is [GameEditLoadFailed], and
/// another [GameEditLoadRequested] retries.
///
/// ## Access
///
/// Whether the user may edit the game is [mayEditGame], on what the
/// session's access answers now, with the user `userId` names, asked as the
/// game arrives. A game it refuses is [GameEditNotAllowed], as is any game
/// with no access to ask.
///
/// An answer not yet known is no refusal: the session asks its first
/// unawaited, so a link straight to this page can arrive first. The bloc
/// asks again and stays [GameEditLoading] while it waits. An ask that comes
/// back with the answer still unknown, as one that failed does, is
/// [GameEditAccessUnknown], which another [GameEditLoadRequested] retries.
///
/// While it waits, and while it shows either of those, each new answer
/// decides again, so the form opens as soon as the access allows it. An
/// open form stays open whatever the access does: the save answers for
/// itself. A refused save asks the access again, as the answer that allowed
/// it is out of date.
///
/// ## Save
///
/// A patch that changes nothing is [GameEditSaved] with `changed: false`,
/// and sends nothing. Otherwise the bloc sends it and ends in
/// [GameEditSaved] with `changed: true`. A save sent while another is under
/// way is dropped.
///
/// The server answers a save with the bare game row, with none of its
/// categories, mechanics or platform games. This bloc touches no cache, so
/// that row is never stored: whoever shows the game next reads it again.
///
/// A save fails as [GameEditFailure.unreachable] for a transient failure,
/// [GameEditFailure.refused] for a 403 and [GameEditFailure.invalid] for any
/// other refusal of the values. A 404 means the game went away since it was
/// loaded, and is [GameEditUnavailable]. Anything else is
/// [GameEditFailure.unexpected], and logged. [GameEditEdited] after a failure
/// goes back to [GameEditEditing], so the form can offer Save again.
class GameEditBloc extends Bloc<GameEditEvent, GameEditState> {
  GameEditBloc({
    required this.gameId,
    required this._remote,
    this._access,
    this._userId,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.catalog.edit'),
       super(const GameEditLoading()) {
    on<GameEditLoadRequested>(_onLoadRequested, transformer: droppable());
    on<GameEditSubmitted>(_onSubmitted, transformer: droppable());
    on<GameEditEdited>(_onEdited);
    on<GameEditAccessChanged>(_onAccessChanged);
    _accessChanges = _access?.changes.listen((_) {
      if (!isClosed) add(const GameEditAccessChanged());
    });
  }

  final String gameId;

  final GamesRemoteDataSource _remote;
  final CallerAccessRepository? _access;
  final String? Function()? _userId;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// The game read while the access is asked again, which an answer that
  /// lands meanwhile decides for. Null once decided.
  Game? _awaitingAccess;

  /// What the access says of [game] now: [GameEditEditing] or
  /// [GameEditNotAllowed], or null while it is unknown.
  GameEditState? _gate(Game game) {
    final access = _access;
    if (access == null) return GameEditNotAllowed(game);
    final current = access.current;
    if (!current.isKnown) return null;
    return mayEditGame(current, game, userId: _userId?.call())
        ? GameEditEditing(game)
        : GameEditNotAllowed(game);
  }

  Future<void> _onLoadRequested(
    GameEditLoadRequested event,
    Emitter<GameEditState> emit,
  ) async {
    emit(const GameEditLoading());

    final Game game;
    try {
      game = (await _remote.fetchGame(gameId)).game;
    } on GameNotFoundException {
      return emit(const GameEditUnavailable());
    } on GamesForbiddenException {
      return emit(const GameEditUnavailable());
      // fetchGame throws ArgumentError for an id it cannot send, which is a
      // game that cannot be edited, not a failed read to retry.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return emit(const GameEditUnavailable());
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Game read failed',
        error: error,
        stackTrace: stackTrace,
      );
      return emit(const GameEditLoadFailed());
    }

    if (_gate(game) case final decided?) return emit(decided);

    // Not yet known: ask again, still loading. See Access in the class doc.
    _awaitingAccess = game;
    await _access?.refresh();
    // An answer that landed meanwhile has decided already.
    if (!identical(_awaitingAccess, game)) return;
    _awaitingAccess = null;
    emit(_gate(game) ?? GameEditAccessUnknown(game));
  }

  void _onAccessChanged(
    GameEditAccessChanged event,
    Emitter<GameEditState> emit,
  ) {
    final game = switch (state) {
      GameEditNotAllowed(:final game) ||
      GameEditAccessUnknown(:final game) => game,
      GameEditLoading() => _awaitingAccess,
      _ => null,
    };
    if (game == null) return;
    final decided = _gate(game);
    if (decided == null) return;
    _awaitingAccess = null;
    emit(decided);
  }

  Future<void> _onSubmitted(
    GameEditSubmitted event,
    Emitter<GameEditState> emit,
  ) async {
    final game = switch (state) {
      GameEditEditing(:final game) => game,
      GameEditFailed(:final game) => game,
      _ => null,
    };
    if (game == null) return;

    final patch = event.patch;
    if (patch.isEmpty) return emit(const GameEditSaved(changed: false));

    emit(GameEditSaving(game));

    try {
      await _remote.updateGame(
        gameId,
        title: patch.title,
        subtitle: patch.subtitle,
        description: patch.description,
        image: patch.image,
        thumbnail: patch.thumbnail,
        publishYear: patch.publishYear,
        minPlayers: patch.minPlayers,
        maxPlayers: patch.maxPlayers,
        minPlayTime: patch.minPlayTime,
        maxPlayTime: patch.maxPlayTime,
        minAge: patch.minAge,
        complexity: patch.complexity,
        clear: patch.clear,
      );
    } on GameNotFoundException {
      return emit(const GameEditUnavailable());
    } on GamesForbiddenException {
      // The answer that allowed the save is out of date.
      unawaited(_access?.refresh());
      return emit(GameEditFailed(game, GameEditFailure.refused));
    } on GamesRemoteTransientException {
      return emit(GameEditFailed(game, GameEditFailure.unreachable));
    } on GamesRemotePermanentException {
      return emit(GameEditFailed(game, GameEditFailure.invalid));
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Game save failed',
        error: error,
        stackTrace: stackTrace,
      );
      return emit(GameEditFailed(game, GameEditFailure.unexpected));
    }

    emit(const GameEditSaved(changed: true));
  }

  void _onEdited(GameEditEdited event, Emitter<GameEditState> emit) {
    if (state case GameEditFailed(:final game)) emit(GameEditEditing(game));
  }

  @override
  Future<void> close() async {
    await _accessChanges?.cancel();
    return super.close();
  }
}
