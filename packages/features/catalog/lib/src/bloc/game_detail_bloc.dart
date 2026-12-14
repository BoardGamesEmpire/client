import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/src/bloc/game_detail_event.dart';
import 'package:game_catalog/src/bloc/game_detail_state.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Drives the game detail screen (#42): one game, read from the server, with
/// the platform games a collection add picks from.
///
/// ## Online
///
/// The game `GET /games/:id` returns is written to the games cache
/// ([GameRepository.cacheGame]) before it is shown, and then its platform
/// games ([GameRepository.cachePlatformGames]), so an add from this screen
/// finds its row (#45). A failed write is logged and otherwise ignored. A
/// failed game write skips the platform games, whose rows need the game's.
///
/// Nothing is written once the detail has closed: by then a later visit may
/// have found the game gone and forgotten it, and this older answer would
/// make it readable again. That holds between the two writes as well.
///
/// ## Unavailable
///
/// A missing game (404) and one this user may not read (403) are both
/// [GameDetailUnavailable], whatever the cache holds: the server's answer
/// wins over an old copy.
///
/// Either way the game is also forgotten on this device for this user
/// ([GameRepository.forgetGame]), so offline browse and search stop listing
/// it. A failed forget is logged and otherwise ignored. Then [onGone] hears
/// of it, so the lists already open can take it down, unless the detail
/// closed before the server answered.
///
/// An id that cannot name a game at all is unavailable too, and forgets
/// nothing: the remote refuses it before sending (it arrives from a path,
/// unvalidated), so the server has said nothing about it.
///
/// ## When the read fails
///
/// Any other failure reads the cached copy instead, as
/// [GameDetailReady.fromCache], with the platform games cached for it
/// ([GameRepository.getPlatformGamesForGame]), so the page can still say what
/// the user owns and offer an add (#708). A failed read of those is logged
/// and shows the game without them. Without a cached game,
/// [GameDetailFailed].
///
/// ## A refresh
///
/// [GameDetailRefreshRequested] reads the game again where it is shown, as
/// after a saved edit (#1290), without [GameDetailLoading] in between, so the
/// page and the user's place on it stay. Its answer is cached and shown as
/// a load's is, and a 404 or 403 makes the game unavailable as on a load.
/// Any other failure keeps what is shown, and is logged: the edit was saved,
/// and the page's next visit reads it. While a load is still in flight
/// there is nothing shown to keep, so the cached copy is read instead, as
/// on a load.
///
/// ## Overlapping reads
///
/// Only the latest read, load or refresh, is shown or cached. One that a
/// later read has overtaken is dropped wherever it has got to, so a load
/// sent before a save, answering after the save's refresh, can't put the
/// old game back, on the page or in the cache.
class GameDetailBloc extends Bloc<GameDetailEvent, GameDetailState> {
  GameDetailBloc({
    required this.gameId,
    required this._remote,
    this._cache,
    this.onGone,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.catalog.detail'),
       super(const GameDetailLoading()) {
    on<GameDetailLoadRequested>(_onLoadRequested, transformer: droppable());
    // One after another: a second save's refresh must read after the first
    // one's, not be dropped, and a cancelled read's cache write would still
    // run.
    on<GameDetailRefreshRequested>(
      _onRefreshRequested,
      transformer: sequential(),
    );
  }

  final String gameId;

  /// Told [gameId] when the server says the game is gone: see
  /// "Unavailable". Null tells no one.
  final void Function(String gameId)? onGone;

  final GamesRemoteDataSource _remote;
  final GameRepository? _cache;
  final BgeLogger _logger;

  /// How many reads have started: see "Overlapping reads". A read whose
  /// number is no longer this has been overtaken.
  int _reads = 0;

  bool _overtaken(int read) => read != _reads;

  Future<void> _onLoadRequested(
    GameDetailLoadRequested event,
    Emitter<GameDetailState> emit,
  ) async {
    emit(const GameDetailLoading());
    await _read(
      emit,
      onFailure: (read, error, stackTrace) {
        _logger.warn(
          'Game read failed; reading this device instead',
          error: error,
          stackTrace: stackTrace,
        );
        return _loadFromCache(emit, read);
      },
    );
  }

  Future<void> _onRefreshRequested(
    GameDetailRefreshRequested event,
    Emitter<GameDetailState> emit,
  ) => _read(
    emit,
    onFailure: (read, error, stackTrace) async {
      // A load still in flight was overtaken by this read: there is no game
      // shown to keep.
      if (state is GameDetailLoading) {
        _logger.warn(
          'Game re-read failed during a load; reading this device instead',
          error: error,
          stackTrace: stackTrace,
        );
        return _loadFromCache(emit, read);
      }
      _logger.warn(
        'Game re-read failed; keeping the game shown',
        error: error,
        stackTrace: stackTrace,
      );
    },
  );

  /// Reads the game from the server, caches it and shows it. A game gone or
  /// refused is unavailable; any other failure goes to [onFailure], with
  /// this read's number. A read overtaken by a later one stops where it is:
  /// see "Overlapping reads".
  Future<void> _read(
    Emitter<GameDetailState> emit, {
    required Future<void> Function(int read, Object error, StackTrace stack)
    onFailure,
  }) async {
    final read = ++_reads;
    final GameWithPlatformGames fetched;
    try {
      fetched = await _remote.fetchGame(gameId);
    } on GameNotFoundException {
      return _unavailable(emit, read);
    } on GamesForbiddenException {
      return _unavailable(emit, read);
      // fetchGame throws ArgumentError for an id it cannot send, which is
      // a game that cannot be shown, not a failed read to fall back from.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return emit(const GameDetailUnavailable());
    } on Object catch (error, stackTrace) {
      if (_overtaken(read)) return;
      return onFailure(read, error, stackTrace);
    }

    if (isClosed || _overtaken(read)) return;
    await _write(fetched, read);
    if (_overtaken(read)) return;
    emit(
      GameDetailReady(game: fetched.game, platformGames: fetched.platformGames),
    );
  }

  /// Shows the cached copy, unless a later read overtakes [read] first.
  Future<void> _loadFromCache(Emitter<GameDetailState> emit, int read) async {
    final cache = _cache;
    if (cache == null) return emit(const GameDetailFailed());
    try {
      final game = await cache.getGame(gameId);
      if (_overtaken(read)) return;
      if (game == null) return emit(const GameDetailFailed());
      final platformGames = await _cachedPlatformGames(cache);
      if (_overtaken(read)) return;
      emit(
        GameDetailReady(
          game: game,
          platformGames: platformGames,
          fromCache: true,
        ),
      );
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Reading the cached game failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_overtaken(read)) emit(const GameDetailFailed());
    }
  }

  Future<List<PlatformGame>> _cachedPlatformGames(GameRepository cache) async {
    try {
      return await cache.getPlatformGamesForGame(gameId);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Reading the cached platform games failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const [];
    }
  }

  /// Forgets the game, then says it is gone and shows it unavailable: a
  /// list told first could read it back from the cache.
  ///
  /// Says nothing once the detail has closed: its answer may arrive after
  /// a sign-out, and the lists open then may be another user's, who can
  /// read the game. The game is still forgotten, for this user only.
  ///
  /// Nor once a later read has overtaken [read] during the forget: that
  /// read's answer is the one to show, and a list told the game is gone
  /// would keep it down after the later read found it.
  Future<void> _unavailable(Emitter<GameDetailState> emit, int read) async {
    if (_overtaken(read)) return;
    await _forget();
    if (isClosed || _overtaken(read)) return;
    onGone?.call(gameId);
    emit(const GameDetailUnavailable());
  }

  Future<void> _forget() async {
    final cache = _cache;
    if (cache == null) return;
    try {
      await cache.forgetGame(gameId);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Forgetting the unavailable game failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Caches the game, then its platform games, whose rows need the game's.
  /// The platform games are skipped once a later read has overtaken [number]:
  /// that read writes its own.
  Future<void> _write(GameWithPlatformGames read, int number) async {
    final cache = _cache;
    if (cache == null) return;
    try {
      await cache.cacheGame(read.game);
    } on Object catch (error, stackTrace) {
      return _logger.warn(
        'Caching the game failed',
        error: error,
        stackTrace: stackTrace,
      );
    }

    // The game's write may have outlived the detail: see "Online". Or have
    // been overtaken: see "Overlapping reads".
    if (isClosed || _overtaken(number) || read.platformGames.isEmpty) return;
    try {
      await cache.cachePlatformGames(read.platformGames);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Caching the platform games failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
