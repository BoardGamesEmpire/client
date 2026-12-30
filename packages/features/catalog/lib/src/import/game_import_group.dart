import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/src/bloc/game_import_bloc.dart';
import 'package:game_catalog/src/bloc/game_import_event.dart';
import 'package:game_catalog/src/bloc/game_import_state.dart';
import 'package:game_catalog/src/import/game_import_group_state.dart';
import 'package:game_catalog/src/import/game_import_press.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

export 'package:game_catalog/src/import/game_import_group_state.dart';
export 'package:game_catalog/src/import/game_import_press.dart';

/// One game to import, with the titles its progress shows until the server
/// names its games.
typedef GroupedGame = ({
  ImportGame game,
  String title,
  Map<String, String> titlesByExternalId,
});

/// Several games imported as one (#1047): one `POST /games/import` for them
/// all, one batch followed for them all, and a [GameImportBloc] for each, so
/// each game's import stands as it would alone.
///
/// Its host draws each game from [blocOf] and [pressOf], and the whole from
/// the state. [games] lists each game once.
///
/// ## Sending
///
/// [start] sends every game in one request. A game's own bloc can send it
/// again alone, and [tryAgainAll] sends every game that may be tried again in
/// one request.
///
/// A send that got no answer keeps its correlation id, by the set of games it
/// sent: the server may have queued it. The same set sent again reuses the
/// id, and the server then answers with that batch and starts nothing
/// (#1442). Any other set takes a new id, as does a set the server has
/// answered. Queuing a set answers every lost send of games all in it too: the
/// server has since run those games again, and the old id would only be
/// answered with the old batch, importing nothing.
///
/// While such a send of two or more games stands, the server can be asked
/// for them only all together, with that id
/// ([GameImportGroupState.resendsAll]), so [tryAgainAll] sends exactly them.
///
/// ## Following
///
/// Each batch is followed while a game whose latest batch it is still runs,
/// through one [ImportBatchPoller]. Each bloc reads its own view of its batch
/// (see [importBatchViews]), split once for each change of it.
///
/// Given `liveTopics`, the poller follows each batch live, one topic for all
/// its games, and polls wherever it can't be live (#1131). The blocs then wait
/// through it, so all of a batch's games redraw together, at once on the first
/// news and at most every 2 seconds after. [GameImportGroupState] counts a
/// game only once a read has confirmed it, so the summary changes no more
/// often than the reads.
///
/// ## Too many games
///
/// A start refused for asking for more games than the server takes sets
/// [GameImportGroupState.tooManyMax]. From then on the group says nothing of
/// its blocs: nothing was imported, and the host goes back to choosing.
class GameImportGroup extends Cubit<GameImportGroupState> {
  GameImportGroup({
    required this._remote,
    required List<GroupedGame> games,
    String Function()? newCorrelationId,
    ImportBatchPoller Function()? newPoller,
    LiveTopics? liveTopics,
    Future<void> Function(Duration)? wait,
    BgeLogger? logger,
  }) : assert(
         liveTopics == null || newPoller == null,
         'the live topics are for the poller the group makes',
       ),
       games = List.unmodifiable(games),
       _newCorrelationId = newCorrelationId ?? uuidV4,
       _logger = logger ?? BgeLogger('bge.catalog.import'),
       _poller =
           newPoller?.call() ??
           ImportBatchPoller(
             remote: _remote,
             liveTopics: liveTopics,
             logger: logger,
           ),
       super(GameImportGroupState(total: games.length)) {
    for (final grouped in this.games) {
      final ImportGame(:gatewayId, :externalId, :expansionExternalIds) =
          grouped.game;
      final key = (gatewayId: gatewayId, externalId: externalId);
      final bloc = GameImportBloc(
        remote: _remote,
        gatewayId: gatewayId,
        externalId: externalId,
        expansionExternalIds: expansionExternalIds,
        wait: wait,
        start: () => _shared.remove(key) ?? _send([key]),
        readBatch: (batchId, {required last}) =>
            _read(key, batchId, last: last),
        heldBatch: (batchId) => _viewOf(key, batchId, _poller.held(batchId)),
        pause: _poller.followsLive ? _poller.pause : null,
        logger: logger,
      );
      _members[key] = (game: grouped, bloc: bloc, press: GameImportPress());
      _subscriptions.add(bloc.stream.listen(_onImportState));
    }
    assert(_members.length == this.games.length, 'each game once');
  }

  /// The games, in the order given.
  final List<GroupedGame> games;

  final GamesRemoteDataSource _remote;
  final String Function() _newCorrelationId;
  final BgeLogger _logger;
  final ImportBatchPoller _poller;

  /// Each game with its bloc and press, in the order of [games].
  final Map<
    ImportGameKey,
    ({GroupedGame game, GameImportBloc bloc, GameImportPress press})
  >
  _members = {};

  final List<StreamSubscription<GameImportState>> _subscriptions = [];

  /// The send made for several games at once, by each game whose bloc is
  /// still to take it.
  final Map<ImportGameKey, Future<GameImportReceipt>> _shared = {};

  /// The sends that got no answer, each with the id to send its games with
  /// again.
  final List<({Set<ImportGameKey> games, String correlationId})> _unanswered =
      [];

  /// Each game's latest batch.
  final Map<ImportGameKey, String> _latestBatch = {};

  /// The batches the poller follows.
  final Set<String> _followed = {};

  /// Each batch as last read, split into its games' views.
  final Map<
    String,
    ({ImportBatch batch, int ended, Map<ImportGameKey, ImportBatch> views})
  >
  _views = {};

  int? _tooManyMax;
  bool _started = false;

  /// Whether [close] has been called, which [isClosed] says only once the
  /// blocs have closed.
  bool _closing = false;

  /// The bloc of the game [key]'s import.
  GameImportBloc blocOf(ImportGameKey key) => _members[key]!.bloc;

  /// The press the game [key]'s progress keeps.
  GameImportPress pressOf(ImportGameKey key) => _members[key]!.press;

  /// The id of every game the server holds by now, by the game asked for.
  Map<ImportGameKey, String> get heldGameIds => {
    for (final MapEntry(:key, value: member) in _members.entries)
      key: ?member.bloc.state.heldGameId,
  };

  /// Starts every game's import, in one request. Once only.
  void start() {
    if (_closing || _started) return;
    _started = true;
    _sendTogether([..._members.keys]);
  }

  /// Sends again, in one request, every game that may be tried again, or,
  /// while [GameImportGroupState.resendsAll], the games of the send that got
  /// no answer. Does nothing while any import runs.
  void tryAgainAll() {
    if (!_mayAct) return;
    final keys = _retryKeys();
    if (keys.isEmpty) return;
    for (final key in keys) {
      pressOf(key).clear();
    }
    _sendTogether(keys);
  }

  /// Polls every import still running as its polls ran out, and sends no
  /// start. Does nothing while any import runs.
  void checkAgainAll() {
    if (!_mayAct) return;
    final still = [
      for (final MapEntry(:key, value: member) in _members.entries)
        if (member.bloc.state is GameImportStillRunning) key,
    ];
    // Followed before the first read, which the blocs' states come after.
    _refollow(resuming: still.toSet());
    for (final key in still) {
      final member = _members[key]!;
      // What the section's Open offered, so it stays through the poll.
      member.press.checkingAgain(member.bloc.state.heldGameId);
      member.bloc.add(const GameImportCheckAgainRequested());
    }
  }

  /// Has every batch followed live read again soon, as the app comes back to
  /// the foreground: see [ImportBatchPoller.lookAgain].
  void lookAgain() => _poller.lookAgain();

  /// Whether a press for every game would be taken: not once closed or
  /// refused, and not while an import runs, or a send is still to be taken.
  bool get _mayAct =>
      !_closing &&
      _tooManyMax == null &&
      _shared.isEmpty &&
      !_members.values.any((member) => _runs(member.bloc.state));

  /// Makes one send for [keys], and has each game's bloc take it.
  void _sendTogether(List<ImportGameKey> keys) {
    // Ignored here too: a bloc closed before it asks never hears it fail.
    final send = _send(keys)..ignore();
    for (final key in keys) {
      _shared[key] = send;
    }
    for (final key in keys) {
      blocOf(key).add(const GameImportRequested());
    }
  }

  /// Sends one start for the games of [keys]: see "Sending".
  Future<GameImportReceipt> _send(List<ImportGameKey> keys) async {
    final sent = keys.toSet();
    final correlationId =
        _unanswered
            .where((send) => setEquals(send.games, sent))
            .firstOrNull
            ?.correlationId ??
        _newCorrelationId();
    void answered() =>
        _unanswered.removeWhere((send) => setEquals(send.games, sent));

    try {
      final receipt = await _remote.startImport(
        games: [for (final key in keys) _members[key]!.game.game],
        correlationId: correlationId,
      );
      _unanswered.removeWhere((send) => sent.containsAll(send.games));
      for (final key in keys) {
        _latestBatch[key] = receipt.batchId;
      }
      _refollow(resuming: sent);
      return receipt;
    } on GamesRemoteTransientException {
      answered();
      _unanswered.add((games: sent, correlationId: correlationId));
      rethrow;
    } on GamesForbiddenException {
      answered();
      rethrow;
    } on GamesImportTooLargeException catch (error) {
      answered();
      // Said before the blocs hear the failure, so it reaches no count.
      _tooManyMax = error.max;
      if (!_closing) emit(_current());
      rethrow;
    } on Object catch (error, stackTrace) {
      answered();
      // Once, however many games it was for.
      _logger.warn(
        'Starting the import failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// The game [key]'s view of the batch [batchId], or null where there is no
  /// news of it.
  Future<ImportBatchReading?> _read(
    ImportGameKey key,
    String batchId, {
    required bool last,
  }) async => _viewOf(key, batchId, await _poller.read(batchId, last: last));

  /// The game [key]'s view of [report], which is of the batch [batchId], or
  /// null where that says nothing of it.
  ImportBatchReading? _viewOf(
    ImportGameKey key,
    String batchId,
    ImportBatchReport? report,
  ) {
    if (report == null) return null;
    final (:batch, :unconfirmed) = report;
    var split = _views[batchId];
    if (split == null || !identical(split.batch, batch)) {
      split = (
        batch: batch,
        ended: GameImportBloc.endedOf(batch),
        views: importBatchViews(batch),
      );
      _views[batchId] = split;
    }
    final view = split.views[key];
    return view == null
        ? null
        : (
            batch: view,
            jobsInBatch: batch.jobs.length,
            endedInBatch: split.ended,
            unconfirmed: unconfirmed,
          );
  }

  /// Follows the latest batch of each game that runs, or is about to
  /// ([resuming]), and no other.
  void _refollow({Set<ImportGameKey> resuming = const {}}) {
    final live = {
      for (final MapEntry(:key, value: batchId) in _latestBatch.entries)
        if (resuming.contains(key) || _runs(blocOf(key).state)) batchId,
    };
    for (final batchId in _followed.difference(live)) {
      _poller.unfollow(batchId);
      _views.remove(batchId);
    }
    live.forEach(_poller.follow);
    _followed
      ..clear()
      ..addAll(live);
  }

  void _onImportState(GameImportState _) {
    if (_closing) return;
    _refollow();
    if (_tooManyMax == null) emit(_current());
  }

  /// The games [tryAgainAll] would send, were no import running.
  List<ImportGameKey> _retryKeys() {
    final unanswered = _unansweredSeveral;
    return [
      for (final MapEntry(:key, value: member) in _members.entries)
        if (unanswered?.contains(key) ?? _mayTryAgain(member.bloc.state)) key,
    ];
  }

  /// The games of the send of two or more that got no answer, or null.
  Set<ImportGameKey>? get _unansweredSeveral =>
      _unanswered.where((send) => send.games.length > 1).firstOrNull?.games;

  GameImportGroupState _current() {
    if (_tooManyMax case final max?) {
      return GameImportGroupState(total: games.length, tooManyMax: max);
    }
    var done = 0;
    var imported = 0;
    var incomplete = 0;
    var stillRunning = 0;
    for (final member in _members.values) {
      final state = member.bloc.state;
      // One under way isn't counted, whether or not the server holds its
      // game yet, as its section offers no Open until it is done.
      if (_runs(state)) continue;
      done++;
      if (state.heldGameId != null) imported++;
      if (_incomplete(state)) incomplete++;
      if (state is GameImportStillRunning) stillRunning++;
    }
    final ended = done == games.length;
    return GameImportGroupState(
      total: games.length,
      done: done,
      imported: imported,
      incomplete: incomplete,
      retryable: ended ? _retryKeys().length : 0,
      stillRunning: ended ? stillRunning : 0,
      resendsAll: _unansweredSeveral != null,
    );
  }

  /// Whether an import is under way in [state].
  static bool _runs(GameImportState state) =>
      state is GameImportStarting || state is GameImportInProgress;

  /// Whether [state] left its game on the server without everything else in
  /// its import.
  static bool _incomplete(GameImportState state) => switch (state) {
    GameImportPartlyCompleted() => true,
    GameImportStillRunning(:final gameId) => gameId != null,
    GameImportStarting() ||
    GameImportInProgress() ||
    GameImportCompleted() ||
    GameImportTooLarge() ||
    GameImportFailed() => false,
  };

  static bool _mayTryAgain(GameImportState state) =>
      state is GameImportFailed && state.failure.mayTryAgain;

  /// Stops following the imports, for good. The server finishes them anyway.
  @override
  Future<void> close() async {
    _closing = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    // The blocs first: once closed, none reads its batch again.
    final closed = [
      for (final member in _members.values) member.bloc.close(),
    ];
    _poller.close();
    await Future.wait(closed);
    await super.close();
  }
}
