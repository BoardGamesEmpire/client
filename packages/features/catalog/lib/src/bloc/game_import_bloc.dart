import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/src/bloc/game_import_event.dart';
import 'package:game_catalog/src/bloc/game_import_state.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// A batch as one game sees it, how many jobs the whole batch has, how many
/// of those have ended ([GameImportBloc.endedOf]), and the ids of the jobs
/// whose status only a live frame has given, which no read has confirmed.
typedef ImportBatchReading = ({
  ImportBatch batch,
  int jobsInBatch,
  int endedInBatch,
  Set<String> unconfirmed,
});

/// How a [GameImportBloc] reads its batch: the batch [batchId] as it stands,
/// or null when there is no news this round. [last] says the bloc gives up
/// after this one, unless it says otherwise, so it must be the server's word.
typedef ImportBatchRead = Future<ImportBatchReading?> Function(
  String batchId, {
  required bool last,
});

/// What a [GameImportBloc]'s host holds of the batch [batchId] with nothing
/// sent, or null: what live frames have said, for a read that failed.
typedef ImportBatchHeld = ImportBatchReading? Function(String batchId);

/// How a [GameImportBloc] waits between two reads of the batch [batchId]:
/// until there is news of it, or for [atMost]. Answers how long it waited.
typedef ImportBatchPause = Future<Duration> Function(
  String batchId,
  Duration atMost,
);

/// Starts the import, for a bloc whose host sends the request.
typedef GameImportStart = Future<GameImportReceipt> Function();

/// Imports one DataGateway result into the server, with the expansions chosen
/// for it, and follows the import until every job in its batch has ended
/// (#43, #896, #824).
///
/// ## Starting
///
/// [GameImportRequested] sends `POST /games/import` with a correlation id for
/// this attempt, a UUID v4, and the [expansionExternalIds] chosen with the
/// game. The first request starts the import, and one after a failure tries
/// again. Any other is ignored, as is every event that arrives while one is
/// being handled.
///
/// A start that got no answer ([GameImportFailure.unreachable]), a server
/// error included, keeps its correlation id, so trying again sends the same
/// one: the server may have queued that start, and then answers with that
/// batch and starts nothing (#1442). A start the server answered, by queuing
/// the import or by refusing it, drops the id, so the next attempt takes a
/// new one.
///
/// A start refused for its number of games ([GameImportTooLarge]) isn't tried
/// again: the host goes back to choosing, and makes another bloc.
///
/// A host that imports several games in one request (#1047) gives the bloc
/// its own [GameImportStart], which answers for the bloc's game. The bloc
/// then sends nothing to start, mints no correlation id and keeps none, and
/// doesn't log a start that failed: many blocs share one, so whoever sends it
/// logs it once.
///
/// ## Following
///
/// Once queued, the batch is polled every [pollInterval], 4 seconds, until
/// its jobs have ended, or until [deadlineFor] the batch's job count has
/// passed, because the server sets no deadline of its own. The count is the
/// latest poll's, and one job before the first. A large batch is also given
/// up once [longestQuiet] has passed with no job of it ending, so one the
/// server gets through is followed to its end, and one it is stuck on isn't
/// followed for hours.
///
/// The batch is read by `GamesRemoteDataSource.fetchImport`, or by the
/// `readBatch` the bloc is given, which may answer null for no news this round:
/// that keeps polling, and counts toward the deadline, as a poll that got no
/// answer does. A null is not an unknown batch. A failure of a `readBatch`
/// isn't logged here: many blocs read through one request, so whoever sends it
/// logs it once. A `readBatch` may answer one game's view of a batch of many:
/// the deadline is still by the whole batch's jobs (the `jobsInBatch` of an
/// [ImportBatchReading]), which the server works through together.
///
/// Given `liveTopics` and no `readBatch`, the bloc follows the batch live
/// through an [ImportBatchPoller] of its own, from the first wait to the last
/// read, which polls wherever it can't be live (#1131). A host that reads for
/// it may give it a `pause` and a `heldBatch` instead. Either pause can end a
/// wait early, and the deadline counts only the time that was waited. The last
/// read before giving up is always a request's answer, where live reads may be
/// answered from what is held: an import whose end no frame told of isn't said
/// to be running. A host calls [lookAgain] as the app comes back to the
/// foreground.
///
/// A live frame says how a job stands before any read does, and the bloc
/// shows it, but only a read ends an import. The server adds jobs to a batch
/// and cancels them without a frame, and a frame doesn't say why a job
/// failed. So a job that has ended by a frame alone counts as running here,
/// and a requested game that has failed by one has no failure yet: at the
/// deadline it is still running, and a poll that fails says its own reason. A
/// game a frame says has completed is on the server, though, and keeps its
/// id.
///
/// A frame can be what sends a read, so a read that fails may be the first
/// the bloc hears of it. Whatever the failure, the bloc then takes what is
/// held live before it says where the import stands.
///
/// The import ends when no job of the batch is pending or running (#824).
/// Until then the batch's jobs say where it stands:
///
/// - **No requested job listed:** keep polling.
/// - **Any job pending, running, or in a status this client does not know:**
///   keep polling, whatever the requested game's job says. An unknown status
///   may be one a newer server still runs. A failed requested game is no
///   exception: the server cancels only the pending jobs that needed it, and
///   a running one goes on to its own end.
/// - **The requested game failed or was cancelled:** [GameImportFailed]. A
///   failure is by its error code: the DataGateway no longer has the game,
///   did not answer, or stayed busy. Any other code, or none, is a server
///   failure.
///   **Cancelled** is [GameImportFailure.cancelled].
/// - **The requested game completed without a game id:** a server failure.
/// - **Every job completed:** [GameImportCompleted], with the requested
///   game's id.
/// - **Another job did not complete:** [GameImportPartlyCompleted], with the
///   requested game's id.
/// - **A poll that got no answer from the API keeps polling.** A 403 with
///   the API's envelope is [GameImportFailure.forbidden], and any other
///   failure, an unknown batch included, is a server failure. Once a poll
///   has seen the requested game completed, though, either is
///   [GameImportStillRunning] with its id: that game is on the server, and
///   only the rest of the batch can't be followed. Once one has seen it
///   fail or be cancelled, either is [GameImportFailed] for that, since the
///   game's own outcome is known.
///
/// Every state after a poll carries that poll's jobs.
///
/// When the polls run out, [GameImportStillRunning]: the server may still
/// finish. A requested game whose own job has completed by then is on the
/// server, so the state carries its id, and the game can be opened while the
/// rest run on. [GameImportCheckAgainRequested] polls the same batch again,
/// with a fresh count, and starts nothing. A requested game that has failed,
/// been cancelled, or completed without a game id by then is
/// [GameImportFailed] as above instead: its outcome is known, whatever the
/// other jobs are still doing.
///
/// Trying again after that failure queues a new batch beside the one whose
/// jobs still run, and both may import the same games. That does no harm:
/// the server makes one game of two imports of it that race, and updates
/// it with the later.
///
/// ## Closing
///
/// No poll is sent, and nothing emitted, once the bloc has closed. The
/// server finishes the import anyway, and the next search shows the game as
/// one it holds.
class GameImportBloc extends Bloc<GameImportEvent, GameImportState> {
  GameImportBloc({
    required this._remote,
    required this.gatewayId,
    required this.externalId,
    this.expansionExternalIds = const [],
    String Function()? newCorrelationId,
    Future<void> Function(Duration)? wait,
    this.pollInterval = const Duration(seconds: 4),
    this.baseDeadline = defaultBaseDeadline,
    this._start,
    this._readBatch,
    this._heldBatch,
    this._pause,
    LiveTopics? liveTopics,
    BgeLogger? logger,
  }) : _newCorrelationId = newCorrelationId ?? uuidV4,
       _wait = wait ?? Future<void>.delayed,
       _poller = liveTopics == null || _readBatch != null
           ? null
           : ImportBatchPoller(
               remote: _remote,
               liveTopics: liveTopics,
               maxAge: pollInterval,
               logger: logger,
             ),
       _logger = logger ?? BgeLogger('bge.catalog.import'),
       super(const GameImportStarting()) {
    // One handler for both, so an event that arrives mid-import is dropped.
    on<GameImportEvent>(_onEvent, transformer: droppable());
  }

  /// The DataGateway the game is imported from.
  final String gatewayId;

  /// The game's id at [gatewayId].
  final String externalId;

  /// The expansions imported with the game, by their ids at [gatewayId].
  final List<String> expansionExternalIds;

  /// How long each poll waits before it is sent: 4 seconds, 15 polls a minute
  /// where the server allows 20 on a route. Every 2 seconds was past that, and
  /// a long import's polls were refused (#595). The deadline counts time, so
  /// it is the same whatever this is.
  final Duration pollInterval;

  /// How long the polls run for a one-job batch before the import is said to
  /// be still running: the 90 seconds #43 settles on. A bigger batch gets
  /// longer: see [deadlineFor].
  ///
  /// It counts each wait as its [pollInterval] and each poll as long as it
  /// took, so a poll that waits out its timeouts uses up the deadline too.
  final Duration baseDeadline;

  /// The deadline of a one-job batch: the 90 seconds #43 settles on.
  static const Duration defaultBaseDeadline = Duration(seconds: 90);

  static const _perExtraJob = Duration(seconds: 30);

  /// How long the polls run with no job of the batch ending: 10 minutes. It
  /// says nothing of a batch of up to 18 jobs, whose [deadlineFor] is no
  /// longer.
  static const Duration longestQuiet = Duration(minutes: 10);

  /// How long the polls run for a batch of [jobCount] jobs: [base], and 30
  /// seconds more for each job after the first (#824), while its jobs go on
  /// ending ([longestQuiet]).
  static Duration deadlineFor(
    int jobCount, {
    Duration base = defaultBaseDeadline,
  }) {
    final extra = _perExtraJob * (jobCount < 1 ? 0 : jobCount - 1);
    return base + extra;
  }

  /// How many jobs of [batch] have ended, however they did.
  static int endedOf(ImportBatch batch) => batch.jobs.where(_hasEnded).length;

  static bool _hasEnded(ImportJob job) => switch (job.status) {
    ImportJobStatus.completed ||
    ImportJobStatus.failed ||
    ImportJobStatus.cancelled => true,
    _ => false,
  };

  final GamesRemoteDataSource _remote;
  final String Function() _newCorrelationId;
  final Future<void> Function(Duration) _wait;

  /// The host's read, or null where the bloc reads for itself.
  final ImportBatchRead? _readBatch;

  /// What the host holds live, or null where it holds nothing or the bloc
  /// reads for itself.
  final ImportBatchHeld? _heldBatch;

  /// The host's pause, or null where the bloc waits for itself.
  final ImportBatchPause? _pause;

  /// What follows the batch live, where the bloc does that for itself.
  final ImportBatchPoller? _poller;
  final BgeLogger _logger;

  /// The host's start, or null where the bloc sends its own.
  final GameImportStart? _start;

  /// Whether the first [GameImportRequested] has arrived.
  bool _requested = false;

  /// The correlation id of an attempt whose start got no answer: see
  /// "Starting".
  String? _correlationId;

  /// The batch the server queued, which checking again polls.
  String? _batchId;

  /// The jobs of the latest poll that answered; empty before one has.
  List<ImportJob> _jobs = const [];

  /// How many jobs the whole batch had at that poll.
  int _jobsInBatch = 0;

  /// How many of those had ended.
  int _endedInBatch = 0;

  /// The requested game's job in [_jobs], once a poll has listed it.
  ImportJob? _requestedJob;

  /// Which of [_jobs] stand as they do by a live frame alone.
  Set<String> _unconfirmed = const {};

  Future<void> _onEvent(GameImportEvent event, Emitter<GameImportState> emit) =>
      switch (event) {
        GameImportRequested() => _onRequested(emit),
        GameImportCheckAgainRequested() => _onCheckAgain(emit),
      };

  Future<void> _onRequested(Emitter<GameImportState> emit) async {
    if (_requested && state is! GameImportFailed) return;
    _requested = true;
    emit(const GameImportStarting());

    final GameImportReceipt receipt;
    try {
      receipt = await (_start ?? _sendOwn)();
    } on GamesRemoteTransientException {
      // The correlation id stays: the server may have queued this start (see
      // "Starting").
      return emit(
        const GameImportFailed(failure: GameImportFailure.unreachable),
      );
    } on GamesForbiddenException {
      _correlationId = null;
      return emit(const GameImportFailed(failure: GameImportFailure.forbidden));
    } on GamesImportTooLargeException catch (error) {
      _correlationId = null;
      return emit(GameImportTooLarge(max: error.max));
    } on Object catch (error, stackTrace) {
      _correlationId = null;
      // A host's start is one request for many blocs, which it logs once.
      if (_start == null) {
        _logger.warn(
          'Starting the import failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
      return emit(const GameImportFailed(failure: GameImportFailure.server));
    }
    if (isClosed) return;

    _correlationId = null;
    _batchId = receipt.batchId;
    _jobs = const [];
    _jobsInBatch = 0;
    _endedInBatch = 0;
    _requestedJob = null;
    _unconfirmed = const {};
    emit(const GameImportInProgress(running: false));
    await _follow(receipt.batchId, emit);
  }

  /// Sends this bloc's own start: see "Starting".
  Future<GameImportReceipt> _sendOwn() => _remote.startImport(
    games: [
      ImportGame(
        gatewayId: gatewayId,
        externalId: externalId,
        expansionExternalIds: expansionExternalIds,
      ),
    ],
    correlationId: _correlationId ??= _newCorrelationId(),
  );

  Future<void> _onCheckAgain(Emitter<GameImportState> emit) async {
    final batchId = _batchId;
    if (state is! GameImportStillRunning || batchId == null) return;

    emit(GameImportInProgress(running: true, jobs: _jobs));
    await _follow(batchId, emit);
  }

  /// Polls [batchId], followed live meanwhile where the bloc does that.
  Future<void> _follow(String batchId, Emitter<GameImportState> emit) async {
    _poller?.follow(batchId);
    try {
      await _poll(batchId, emit);
    } finally {
      _poller?.unfollow(batchId);
    }
  }

  /// Waits for the next read of [batchId], and answers how long it did.
  Future<Duration> _waitFor(String batchId) async {
    if (_pause ?? _poller?.pause case final pause?) {
      return pause(batchId, pollInterval);
    }
    await _wait(pollInterval);
    return pollInterval;
  }

  /// The batch [batchId] as the host, the live follower or the server has it.
  Future<ImportBatchReading?> _read(
    String batchId, {
    required bool last,
  }) async {
    if (_readBatch case final read?) return read(batchId, last: last);
    final report = switch (_poller) {
      final poller? => await poller.read(batchId, last: last),
      null => (
        batch: await _remote.fetchImport(batchId),
        unconfirmed: const <String>{},
      ),
    };
    return report == null ? null : _readingOf(report);
  }

  /// What is held live of the batch [batchId], or null: for a read that
  /// failed.
  ImportBatchReading? _held(String batchId) {
    if (_heldBatch case final held?) return held(batchId);
    final report = _poller?.held(batchId);
    return report == null ? null : _readingOf(report);
  }

  /// [report] of a batch that is all this bloc's.
  static ImportBatchReading _readingOf(ImportBatchReport report) => (
    batch: report.batch,
    jobsInBatch: report.batch.jobs.length,
    endedInBatch: endedOf(report.batch),
    unconfirmed: report.unconfirmed,
  );

  /// Keeps [reading] as the latest.
  void _take(ImportBatchReading reading) {
    _jobs = reading.batch.jobs;
    _jobsInBatch = reading.jobsInBatch;
    _endedInBatch = reading.endedInBatch;
    _requestedJob = reading.batch.requestedJob;
    _unconfirmed = reading.unconfirmed;
  }

  /// Polls [batchId] until its jobs end, the deadline for the batch's job
  /// count passes, or [longestQuiet] does with none of them ending.
  Future<void> _poll(String batchId, Emitter<GameImportState> emit) async {
    var elapsed = Duration.zero;
    var lastEnd = Duration.zero;
    var deadline = deadlineFor(_jobsInBatch, base: baseDeadline);
    bool runsOn() => elapsed < deadline && elapsed - lastEnd < longestQuiet;
    while (runsOn()) {
      elapsed += await _waitFor(batchId);
      if (isClosed) return;

      ImportBatchReading? read;
      final request = Stopwatch()..start();
      try {
        read = await _read(batchId, last: !runsOn());
      } on GamesRemoteTransientException {
        // No answer from the API says nothing about the import, but a frame
        // may have.
        read = _held(batchId);
      } on GamesForbiddenException {
        return emit(_unfollowable(batchId, GameImportFailure.forbidden));
      } on Object catch (error, stackTrace) {
        // A host's read is one request for many blocs, which it logs once, as
        // the poller logs its own.
        if (_readBatch == null && _poller == null) {
          _logger.warn(
            'Polling the import failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
        return emit(_unfollowable(batchId, GameImportFailure.server));
      } finally {
        elapsed += request.elapsed;
      }
      if (isClosed) return;

      // No news this round: time passes.
      if (read == null) continue;
      if (read.endedInBatch > _endedInBatch) lastEnd = elapsed;
      _take(read);
      deadline = deadlineFor(_jobsInBatch, base: baseDeadline);
      final next = _stateOf(read.batch, _unconfirmed);
      emit(next);
      if (next is! GameImportInProgress) return;
    }
    if (isClosed) return;
    final requested = _requestedJob;
    final failure = _failureOf(requested, _unconfirmed);
    emit(
      failure == null
          ? GameImportStillRunning(
              gameId: switch (requested) {
                ImportJob(status: ImportJobStatus.completed, :final gameId) =>
                  gameId,
                _ => null,
              },
              jobs: _jobs,
            )
          : GameImportFailed(failure: failure, jobs: _jobs),
    );
  }

  /// Where the import stands after a poll of [batchId] that failed for
  /// [failure], by what is held live of it, if anything is: see "Following".
  /// A requested game an earlier poll or a frame saw completed is on the
  /// server whatever this poll says, so its id is kept, and the batch is
  /// still running, to be checked again. One an earlier poll saw end
  /// without its game failed for that reason, not this poll's, unless only a
  /// live frame said so, which gives no reason. Otherwise, the import failed
  /// for [failure].
  GameImportState _unfollowable(String batchId, GameImportFailure failure) {
    if (_held(batchId) case final held?) _take(held);
    return switch (_requestedJob) {
      ImportJob(status: ImportJobStatus.completed, :final gameId?) =>
        GameImportStillRunning(gameId: gameId, jobs: _jobs),
      final requested => GameImportFailed(
        failure: _failureOf(requested, _unconfirmed) ?? failure,
        jobs: _jobs,
      ),
    };
  }

  /// Where the import stands, by the jobs of its batch, of which those in
  /// [unconfirmed] haven't ended whatever they say: see "Following".
  static GameImportState _stateOf(ImportBatch batch, Set<String> unconfirmed) {
    final jobs = batch.jobs;
    final requested = batch.requestedJob;
    if (requested == null) {
      return GameImportInProgress(running: true, jobs: jobs);
    }

    if (!jobs.every(
      (job) => _hasEnded(job) && !unconfirmed.contains(job.jobId),
    )) {
      return GameImportInProgress(
        running: requested.status != ImportJobStatus.pending,
        jobs: jobs,
      );
    }

    final failure = _failureOf(requested, unconfirmed);
    if (failure != null) return GameImportFailed(failure: failure, jobs: jobs);

    final gameId = requested.gameId;
    if (gameId == null) {
      return GameImportFailed(failure: GameImportFailure.server, jobs: jobs);
    }
    return jobs.every((job) => job.status == ImportJobStatus.completed)
        ? GameImportCompleted(gameId: gameId, jobs: jobs)
        : GameImportPartlyCompleted(gameId: gameId, jobs: jobs);
  }

  /// Why the [requested] game's job ended without its game, or null while it
  /// hasn't, or while no read has confirmed it: see "Following". A job
  /// completed without a game id is a server failure here, so the deadline and
  /// the batch's end judge it alike.
  static GameImportFailure? _failureOf(
    ImportJob? requested,
    Set<String> unconfirmed,
  ) => unconfirmed.contains(requested?.jobId)
      ? null
      : switch (requested?.status) {
          ImportJobStatus.failed => switch (requested?.errorCode) {
            ImportErrorCode.notFound => GameImportFailure.notOnDataGateway,
            ImportErrorCode.gatewayError => GameImportFailure.dataGateway,
            ImportErrorCode.gatewayThrottled =>
              GameImportFailure.dataGatewayBusy,
            _ => GameImportFailure.server,
          },
          ImportJobStatus.cancelled => GameImportFailure.cancelled,
          ImportJobStatus.completed when requested?.gameId == null =>
            GameImportFailure.server,
          _ => null,
        };

  /// Has the batch read again soon, where the bloc follows it live for itself:
  /// see [ImportBatchPoller.lookAgain].
  void lookAgain() => _poller?.lookAgain();

  /// Stops following the import, for good. The server finishes it anyway.
  @override
  Future<void> close() async {
    // Closed before its pause ends, so the poll that goes on from it reads
    // nothing.
    final closing = super.close();
    _poller?.close();
    await closing;
  }
}
