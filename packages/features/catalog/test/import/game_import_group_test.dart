import 'dart:async';
import 'dart:collection';

import 'package:bge_test_support/live_topics.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/fake_games_remote.dart';

const _gateway = 'dg_bgg';

GroupedGame _game(String id, {List<String> expansions = const []}) => (
  game: ImportGame(
    gatewayId: _gateway,
    externalId: id,
    expansionExternalIds: expansions,
  ),
  title: 'Game $id',
  titlesByExternalId: const {},
);

ImportGameKey _key(String id) => (gatewayId: _gateway, externalId: id);

/// The job of the game [id], asked for with [expansions].
ImportJob _job(
  String id,
  ImportJobStatus status, {
  ImportErrorCode? errorCode,
  List<String> expansions = const [],
}) => ImportJob(
  jobId: 'j_$id',
  status: status,
  origin: ImportJobOrigin.requested,
  gatewayId: _gateway,
  externalId: id,
  gameId: status == ImportJobStatus.completed ? 'g_$id' : null,
  errorCode: errorCode,
  requestedExpansions: expansions,
);

/// An expansion chosen with the game [of].
ImportJob _chosen(String id, String of, ImportJobStatus status) => ImportJob(
  jobId: 'j_$id',
  status: status,
  origin: ImportJobOrigin.chosenExpansion,
  parentJobId: 'j_$of',
  gatewayId: _gateway,
  externalId: id,
);

/// A logger that keeps the errors it is warned of.
class _WarnedLogger extends BgeLogger {
  _WarnedLogger() : super('test.catalog.import_group');

  final List<Object?> warned = [];

  @override
  void warn(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => warned.add(error);
}

/// Jobs that count how often they are walked from the start.
class _CountedJobs extends ListBase<ImportJob> {
  _CountedJobs(this._jobs);

  final List<ImportJob> _jobs;

  int walks = 0;

  @override
  int get length => _jobs.length;

  @override
  set length(int value) => throw UnsupportedError('unmodifiable');

  @override
  ImportJob operator [](int index) {
    if (index == 0) walks++;
    return _jobs[index];
  }

  @override
  void operator []=(int index, ImportJob value) =>
      throw UnsupportedError('unmodifiable');
}

void main() {
  late FakeGamesRemote remote;
  late _WarnedLogger logger;

  /// The jobs each batch answers, by its id. A batch with none answers none.
  late Map<String, List<ImportJob>> jobs;

  /// The id each start was sent with, in order.
  late List<String> ids;

  setUp(() {
    remote = FakeGamesRemote();
    logger = _WarnedLogger();
    jobs = {};
    ids = [];
    ImportBatch batch(String batchId) => ImportBatch(
      batchId: batchId,
      correlationId: 'corr',
      status: ImportBatchStatus.running,
      jobs: jobs[batchId] ?? const [],
    );
    remote
      ..onFetchImport = ((batchId) async => batch(batchId))
      ..onFetchImports = ((_) async => [...jobs.keys.map(batch)]);
  });

  /// Every start is queued, each as `batch_<n>`, counting from 1.
  void queues() => remote.onStartImport = (games, correlationId) async {
    ids.add(correlationId);
    return GameImportReceipt(
      batchId: 'batch_${ids.length}',
      correlationId: correlationId,
      jobs: [
        for (final game in games)
          ImportGameJob(
            gatewayId: game.gatewayId,
            externalId: game.externalId,
            jobId: 'j_${game.externalId}',
          ),
      ],
    );
  };

  /// Every start fails with [error].
  void refuses(Object error) =>
      remote.onStartImport = (_, correlationId) async {
        ids.add(correlationId);
        // The fake's failures are an Exception or an Error.
        // ignore: only_throw_errors
        throw error;
      };

  /// A group of [games] whose correlation ids are `corr-1` on. Its polls wait
  /// for nothing, unless [wait] says otherwise, and every read asks again.
  GameImportGroup importOf(
    List<GroupedGame> games, {
    Future<void> Function(Duration)? wait,
  }) {
    var minted = 0;
    final built = GameImportGroup(
      remote: remote,
      games: games,
      newCorrelationId: () => 'corr-${++minted}',
      newPoller: () => ImportBatchPoller(remote: remote, maxAge: Duration.zero),
      wait: wait ?? (_) async {},
      logger: logger,
    );
    addTearDown(built.close);
    return built;
  }

  /// Runs everything that waits for nothing, the polls to their deadline
  /// included.
  Future<void> settle() => pumpEventQueue(times: 2000);

  GameImportState stateOf(GameImportGroup group, String id) =>
      group.blocOf(_key(id)).state;

  List<List<String>> startedIds() => [
    for (final games in remote.startedGames)
      [for (final game in games) game.externalId],
  ];

  List<String> reads() => [
    for (final call in remote.calls)
      if (!call.startsWith('startImport(')) call,
  ];

  test('start sends every game in one request, in order, with one '
      'correlation id', () async {
    queues();
    final import = importOf([
      _game('2', expansions: ['21']),
      _game('1'),
      _game('3'),
    ])..start();
    await settle();

    expect(startedIds(), [
      ['2', '1', '3'],
    ]);
    expect(remote.startedGames.single.first.expansionExternalIds, ['21']);
    expect(ids, ['corr-1']);
    expect(import.games.map((grouped) => grouped.title), [
      'Game 2',
      'Game 1',
      'Game 3',
    ]);

    // Started once only.
    import.start();
    await settle();
    expect(ids, hasLength(1));
  });

  test("each game's bloc reads its own jobs from the one batch", () async {
    queues();
    jobs['batch_1'] = [
      _job('1', ImportJobStatus.completed),
      _job('2', ImportJobStatus.failed, errorCode: ImportErrorCode.notFound),
    ];
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    expect(
      stateOf(import, '1'),
      GameImportCompleted(gameId: 'g_1', jobs: [jobs['batch_1']![0]]),
    );
    expect(
      stateOf(import, '2'),
      GameImportFailed(
        failure: GameImportFailure.notOnDataGateway,
        jobs: [jobs['batch_1']![1]],
      ),
    );
    expect(import.heldGameIds, {_key('1'): 'g_1'});
    expect(
      import.state,
      const GameImportGroupState(total: 2, done: 2, imported: 1),
    );
    // One followed batch: its own route, never the list.
    expect(reads(), everyElement('fetchImport(batch_1)'));
    expect(reads(), isNotEmpty);
  });

  test('a lost start leaves every game unreachable and resendsAll; '
      'tryAgainAll sends the same games with the same id', () async {
    refuses(unreachable());
    final import = importOf([_game('1'), _game('2'), _game('3')])..start();
    await settle();

    for (final id in ['1', '2', '3']) {
      expect(
        stateOf(import, id),
        const GameImportFailed(failure: GameImportFailure.unreachable),
      );
    }
    expect(
      import.state,
      const GameImportGroupState(
        total: 3,
        done: 3,
        retryable: 3,
        resendsAll: true,
      ),
    );

    // Lost again: the same games and the same id still.
    import.tryAgainAll();
    await settle();
    expect(import.state.resendsAll, isTrue);

    queues();
    import.tryAgainAll();
    await settle();

    expect(startedIds(), List.filled(3, ['1', '2', '3']));
    expect(ids, ['corr-1', 'corr-1', 'corr-1']);
    expect(import.state.resendsAll, isFalse);
    expect(logger.warned, isEmpty, reason: 'no answer is expected');
  });

  test('a set the server has answered takes a new id', () async {
    queues();
    for (final batchId in ['batch_1', 'batch_2']) {
      jobs[batchId] = [
        for (final id in ['1', '2'])
          _job(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
      ];
    }
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    import.tryAgainAll();
    await settle();

    expect(startedIds(), List.filled(2, ['1', '2']));
    expect(ids, ['corr-1', 'corr-2']);
  });

  test('only the set that got no answer reuses its id', () async {
    queues();
    jobs['batch_1'] = [
      for (final id in ['1', '2'])
        _job(
          id,
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
    ];
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    Future<void> tryAgain(String id) async {
      import.blocOf(_key(id)).add(const GameImportRequested());
      await settle();
    }

    refuses(unreachable());
    await tryAgain('1');
    // Another game, while the first one's start is unanswered.
    await tryAgain('2');
    await tryAgain('1');

    expect(ids, ['corr-1', 'corr-2', 'corr-3', 'corr-2']);

    // Both together are another set again.
    queues();
    import.tryAgainAll();
    await settle();
    expect(ids.last, 'corr-4');
    expect(startedIds().last, ['1', '2']);
  });

  // The server answers an id it has queued with that batch, ended or not, and
  // imports nothing (#1442).
  test('an answered send drops the id of a lost send of fewer of its '
      'games', () async {
    queues();
    for (final batchId in ['batch_1', 'batch_2', 'batch_3', 'batch_4']) {
      jobs[batchId] = [
        for (final id in ['1', '2'])
          _job(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
      ];
    }
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    Future<void> tryAgain() async {
      import.blocOf(_key('1')).add(const GameImportRequested());
      await settle();
    }

    refuses(unreachable());
    await tryAgain();

    queues();
    import.tryAgainAll();
    await settle();
    await tryAgain();

    expect(startedIds(), [
      ['1', '2'],
      ['1'],
      ['1', '2'],
      ['1'],
    ]);
    expect(ids, ['corr-1', 'corr-2', 'corr-3', 'corr-4']);
  });

  test(
    "a single game's lost start keeps its id for its own Try again",
    () async {
      refuses(unreachable());
      final import = importOf([_game('1')])..start();
      await settle();
      expect(import.state.resendsAll, isFalse);

      queues();
      import.blocOf(_key('1')).add(const GameImportRequested());
      await settle();

      expect(ids, ['corr-1', 'corr-1']);
    },
  );

  test('trying one failed game again sends it alone, with its expansions and '
      'a new id, and the others keep their states', () async {
    queues();
    jobs['batch_1'] = [
      _job('1', ImportJobStatus.completed),
      _job(
        '2',
        ImportJobStatus.failed,
        errorCode: ImportErrorCode.gatewayError,
        expansions: ['21'],
      ),
      _job('3', ImportJobStatus.completed),
    ];
    jobs['batch_2'] = [_job('2', ImportJobStatus.completed)];
    final import = importOf([
      _game('1'),
      _game('2', expansions: ['21']),
      _game('3'),
    ])..start();
    await settle();
    final others = [stateOf(import, '1'), stateOf(import, '3')];
    final before = remote.calls.length;

    import.blocOf(_key('2')).add(const GameImportRequested());
    await settle();

    expect(remote.startedGames.last, [
      const ImportGame(
        gatewayId: _gateway,
        externalId: '2',
        expansionExternalIds: ['21'],
      ),
    ]);
    expect(ids, ['corr-1', 'corr-2']);
    expect(stateOf(import, '1'), same(others[0]));
    expect(stateOf(import, '3'), same(others[1]));
    expect(stateOf(import, '2'), isA<GameImportCompleted>());
    // The first batch has no game running: only the new one is followed.
    expect(remote.calls.skip(before + 1), ['fetchImport(batch_2)']);
    expect(
      import.state,
      const GameImportGroupState(total: 3, done: 3, imported: 3),
    );
  });

  test(
    'a game tried again while others run is read by the list route',
    () async {
      queues();
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job(
          '2',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      jobs['batch_2'] = [_job('2', ImportJobStatus.completed)];
      final waits = <Completer<void>>[];
      final import = importOf(
        [_game('1'), _game('2')],
        wait: (_) {
          final next = Completer<void>();
          waits.add(next);
          return next.future;
        },
      );

      Future<void> tick() async {
        for (final wait in waits.toList()) {
          waits.remove(wait);
          wait.complete();
        }
        await settle();
      }

      import.start();
      await settle();
      await tick();
      expect(stateOf(import, '2'), isA<GameImportFailed>());
      expect(reads(), ['fetchImport(batch_1)']);

      import.blocOf(_key('2')).add(const GameImportRequested());
      await settle();
      await tick();

      expect(reads().skip(1), [
        'fetchImports(${GamesRemoteDataSource.importsPageSize})',
      ]);
      expect(stateOf(import, '2'), isA<GameImportCompleted>());
    },
  );

  test('tryAgainAll sends only the games that may be tried again', () async {
    queues();
    jobs['batch_1'] = [
      _job('1', ImportJobStatus.failed, errorCode: ImportErrorCode.notFound),
      for (final id in ['2', '3'])
        _job(
          id,
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayThrottled,
        ),
    ];
    final import = importOf([_game('1'), _game('2'), _game('3')])..start();
    await settle();
    expect(import.state.retryable, 2);

    import.tryAgainAll();
    await settle();

    expect(startedIds().last, ['2', '3']);
    expect(ids, ['corr-1', 'corr-2']);
  });

  // The blocs hear of a press a turn later, so none of them runs yet.
  test('a second press before the blocs have taken the first sends '
      'nothing', () async {
    refuses(const GamesRemotePermanentException('400'));
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    import
      ..tryAgainAll()
      ..tryAgainAll();
    await settle();

    expect(ids, hasLength(2));
  });

  test('retryable and stillRunning are 0 while any import runs', () async {
    queues();
    jobs['batch_1'] = [
      _job(
        '1',
        ImportJobStatus.failed,
        errorCode: ImportErrorCode.gatewayError,
      ),
      _job('2', ImportJobStatus.running),
    ];
    final waits = <Completer<void>>[];
    final import = importOf(
      [_game('1'), _game('2')],
      wait: (_) {
        final next = Completer<void>();
        waits.add(next);
        return next.future;
      },
    )..start();
    await settle();

    Future<void> tick() async {
      for (final wait in waits.toList()) {
        waits.remove(wait);
        wait.complete();
      }
      await settle();
    }

    await tick();
    expect(stateOf(import, '1'), isA<GameImportFailed>());
    expect(
      import.state,
      const GameImportGroupState(total: 2, done: 1),
    );
    // Nothing is sent again while an import runs.
    import
      ..tryAgainAll()
      ..checkAgainAll();
    await settle();
    expect(ids, hasLength(1));

    // Two jobs: 120 seconds of polls.
    for (var i = 0; i < 40 && waits.isNotEmpty; i++) {
      await tick();
    }

    expect(
      import.state,
      const GameImportGroupState(
        total: 2,
        done: 2,
        retryable: 1,
        stillRunning: 1,
      ),
    );
  });

  test('checkAgainAll polls the games still running, and sends no '
      'start', () async {
    queues();
    jobs['batch_1'] = [
      _job('1', ImportJobStatus.completed, expansions: ['11']),
      _chosen('11', '1', ImportJobStatus.running),
      _job('2', ImportJobStatus.running),
    ];
    final import = importOf([
      _game('1', expansions: ['11']),
      _game('2'),
    ])..start();
    await settle();
    expect(import.state.stillRunning, 2);
    expect(import.state.imported, 1);
    expect(import.state.incomplete, 1);
    final before = remote.calls.length;

    jobs['batch_1'] = [
      _job('1', ImportJobStatus.completed, expansions: ['11']),
      _chosen('11', '1', ImportJobStatus.completed),
      _job('2', ImportJobStatus.completed),
    ];
    import.checkAgainAll();

    // What each section's Open offered, so it stays through the poll.
    expect(import.pressOf(_key('1')).openedBeforeCheck, 'g_1');
    expect(import.pressOf(_key('2')).openedBeforeCheck, isNull);
    expect(import.pressOf(_key('2')).retry, GameImportRetry.checkAgain);
    await settle();

    expect(remote.calls.skip(before), everyElement('fetchImport(batch_1)'));
    expect(stateOf(import, '1'), isA<GameImportCompleted>());
    expect(stateOf(import, '2'), isA<GameImportCompleted>());
    expect(
      import.state,
      const GameImportGroupState(total: 2, done: 2, imported: 2),
    );
  });

  test("too many games sets tooManyMax, logs nothing, and is the group's "
      'last state', () async {
    refuses(const GamesImportTooLargeException('too many', max: 1000));
    final import = importOf([_game('1'), _game('2'), _game('3')]);
    final states = <GameImportGroupState>[];
    final subscription = import.stream.listen(states.add);
    addTearDown(subscription.cancel);

    import.start();
    await settle();

    // Every bloc was refused, and none of it reached the group's counts.
    for (final id in ['1', '2', '3']) {
      expect(stateOf(import, id), const GameImportTooLarge(max: 1000));
    }
    expect(
      states.last,
      const GameImportGroupState(total: 3, tooManyMax: 1000),
    );
    expect(import.state, states.last);
    expect(states.map((state) => state.done), everyElement(0));
    expect(logger.warned, isEmpty);
    expect(ids, hasLength(1), reason: 'one start for the three');
  });

  test('a start refused for another reason is logged once for three '
      'games', () async {
    const refusal = GamesRemotePermanentException('400');
    refuses(refusal);
    final import = importOf([_game('1'), _game('2'), _game('3')])..start();
    await settle();

    expect(logger.warned, [refusal]);
    expect(import.state.resendsAll, isFalse);
    expect(import.state.retryable, 3);

    queues();
    import.tryAgainAll();
    await settle();
    expect(ids, ['corr-1', 'corr-2']);
  });

  test('a refusal for want of access is not logged', () async {
    refuses(const GamesForbiddenException('403'));
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    expect(logger.warned, isEmpty);
    expect(import.state, const GameImportGroupState(total: 2, done: 2));
  });

  test('a lost start the server then refuses is no longer owed: its id is '
      'dropped', () async {
    refuses(unreachable());
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();
    expect(import.state.resendsAll, isTrue);

    refuses(const GamesRemotePermanentException('400'));
    import.tryAgainAll();
    await settle();
    expect(import.state.resendsAll, isFalse);

    queues();
    import.tryAgainAll();
    await settle();
    expect(ids, ['corr-1', 'corr-1', 'corr-2']);
  });

  // A 403 leaves no game to try again, so the set comes around by a lost
  // single send of each game, which leaves the two free to be sent alone.
  test('a lost start the server then refuses for want of access drops its id '
      'too', () async {
    queues();
    jobs['batch_1'] = [
      for (final id in ['1', '2'])
        _job(
          id,
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
    ];
    final import = importOf([_game('1'), _game('2')])..start();
    await settle();

    refuses(unreachable());
    import.tryAgainAll();
    await settle();
    expect(import.state.resendsAll, isTrue);

    refuses(const GamesForbiddenException('403'));
    import.tryAgainAll();
    await settle();

    expect(ids, ['corr-1', 'corr-2', 'corr-2']);
    expect(import.state.resendsAll, isFalse);
  });

  // The server works through the whole batch, so the deadline is by all its
  // jobs, not by the one a game's view holds (#1047).
  test('many games of one job each are polled by the deadline of the whole '
      'batch', () async {
    queues();
    final games = ['1', '2', '3', '4', '5'];
    jobs['batch_1'] = [
      for (final id in games) _job(id, ImportJobStatus.running),
    ];
    final waits = <Completer<void>>[];
    final import = importOf(
      [for (final id in games) _game(id)],
      wait: (_) {
        final next = Completer<void>();
        waits.add(next);
        return next.future;
      },
    )..start();
    await settle();

    Future<void> tick() async {
      for (final wait in waits.toList()) {
        waits.remove(wait);
        wait.complete();
      }
      await settle();
    }

    // Past one job's 90 seconds, at 4 seconds a poll.
    for (var i = 0; i < 30; i++) {
      await tick();
    }

    expect(import.state.done, 0);
    expect(stateOf(import, '1'), isA<GameImportInProgress>());

    // Five jobs: 210 seconds.
    for (var i = 0; i < 40 && waits.isNotEmpty; i++) {
      await tick();
    }

    expect(import.state.stillRunning, 5);
  });

  // With the breadcrumbs holding 100 entries, one warning for each game would
  // leave none of anything else.
  test('a failed poll is logged once, however many games read it', () async {
    queues();
    const failure = GamesRemotePermanentException('500');
    remote.onFetchImport = (_) async => throw failure;
    final import = GameImportGroup(
      remote: remote,
      games: [_game('1'), _game('2'), _game('3')],
      wait: (_) async {},
      logger: logger,
    );
    addTearDown(import.close);

    import.start();
    await settle();

    expect(import.state.done, 3);
    expect(logger.warned, [failure]);
  });

  // The views of 1,000 games must not be split 1,000 times for one answer.
  test('each answer is split into views once, however many games read '
      'it', () async {
    queues();
    final done = [
      for (final id in ['1', '2', '3']) _job(id, ImportJobStatus.completed),
    ];
    ImportBatch counting(_CountedJobs counted) => ImportBatch(
      batchId: 'batch_1',
      correlationId: 'corr',
      status: ImportBatchStatus.completed,
      jobs: counted,
    );
    final once = _CountedJobs(done);
    GameImportBloc.endedOf(counting(once));
    importBatchViews(counting(once));
    final read = _CountedJobs(done);
    final answer = counting(read);
    remote.onFetchImport = (_) async => answer;
    final import = GameImportGroup(
      remote: remote,
      games: [_game('1'), _game('2'), _game('3')],
      wait: (_) async {},
      logger: logger,
    );
    addTearDown(import.close);

    import.start();
    await settle();

    expect(import.state.done, 3);
    expect(read.walks, once.walks);
  });

  test('a shared expansion that failed makes both games '
      'incomplete', () async {
    queues();
    jobs['batch_1'] = [
      _job('1', ImportJobStatus.completed, expansions: ['50']),
      _job('2', ImportJobStatus.completed, expansions: ['50']),
      _chosen('50', '1', ImportJobStatus.failed),
    ];
    final import = importOf([
      _game('1', expansions: ['50']),
      _game('2', expansions: ['50']),
    ])..start();
    await settle();

    expect(stateOf(import, '1'), isA<GameImportPartlyCompleted>());
    expect(stateOf(import, '2'), isA<GameImportPartlyCompleted>());
    expect(
      import.state,
      const GameImportGroupState(
        total: 2,
        done: 2,
        imported: 2,
        incomplete: 2,
      ),
    );
  });

  // One live topic a batch, however many games it holds (#1131).
  group('followed live', () {
    late FakeLiveTopics topics;

    setUp(() {
      queues();
      topics = FakeLiveTopics();
    });

    /// Runs [body] on fake time, with a group of [games] started.
    void live(
      List<GroupedGame> games,
      void Function(FakeAsync async, GameImportGroup import) body,
    ) => fakeAsync((async) {
      var minted = 0;
      final import = GameImportGroup(
        remote: remote,
        games: games,
        newCorrelationId: () => 'corr-${++minted}',
        newPoller: () => ImportBatchPoller(
          remote: remote,
          liveTopics: topics,
          elapsed: () => async.elapsed,
        ),
        logger: logger,
      )..start();
      async.flushMicrotasks();
      body(async, import);
      unawaited(import.close());
      async.flushMicrotasks();
      expect(topics.isFollowed, isFalse);
      expect(async.pendingTimers, isEmpty);
    });

    void hear(FakeAsync async, LiveTopicEvent event, {int batch = 1}) {
      topics.followOf('import:batch_$batch').hear(event);
      async.elapse(Duration.zero);
    }

    const joined = LiveTopicJoined(state: null, resumed: false);

    LiveTopicFrame frame(String event, String id) => LiveTopicFrame(
      event: 'import:job-$event',
      data: {
        'jobId': 'j_$id',
        if (event == 'completed') 'gameId': 'g_$id',
      },
    );

    // The server adds a game's expansions just before it completes the game,
    // and sends no frame for one it adds.
    test('a requested game completed by a frame, with an expansion the server '
        "has just added, isn't done until the expansion is", () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running, expansions: ['11']),
        _job('2', ImportJobStatus.running),
      ];
      live(
        [
          _game('1', expansions: ['11']),
          _game('2'),
        ],
        (async, import) {
          hear(async, joined);
          expect(reads(), hasLength(1));

          async.elapse(const Duration(seconds: 1));
          jobs['batch_1'] = [
            _job('1', ImportJobStatus.completed, expansions: ['11']),
            _job('2', ImportJobStatus.running),
            _chosen('11', '1', ImportJobStatus.running),
          ];
          hear(async, frame('completed', '1'));
          async.elapse(const Duration(seconds: 1));
          expect(reads(), hasLength(1));
          expect(stateOf(import, '1'), isA<GameImportInProgress>());

          async.elapse(const Duration(seconds: 2));
          expect(reads(), hasLength(2));
          expect(stateOf(import, '1'), isA<GameImportInProgress>());
          expect(import.state.done, 0);

          jobs['batch_1'] = [
            _job('1', ImportJobStatus.completed, expansions: ['11']),
            _job('2', ImportJobStatus.running),
            _chosen('11', '1', ImportJobStatus.completed),
          ];
          hear(async, frame('completed', '11'));
          async.elapse(const Duration(seconds: 4));
          expect(reads(), hasLength(3));
          expect(stateOf(import, '1'), isA<GameImportCompleted>());
          expect(import.state.done, 1);
        },
      );
    });

    test("frames redraw a game's jobs at most every 2 seconds, and the "
        "summary's count moves only once a read confirms", () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.pending),
        _job('2', ImportJobStatus.pending),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, joined);
        expect(reads(), hasLength(1));
        // What each change drew, by the second it came at.
        final drawn = {'1': <String>[], '2': <String>[]};
        String said(GameImportState state) =>
            '${async.elapsed.inMilliseconds / 1000} ${state.runtimeType} '
            '${state.jobs.single.status.name}';
        for (final MapEntry(key: id, value: draws) in drawn.entries) {
          import
              .blocOf(_key(id))
              .stream
              .listen((state) => draws.add(said(state)));
        }
        void elapse(num seconds) =>
            async.elapse(Duration(milliseconds: (seconds * 1000).round()));

        elapse(3);
        hear(async, frame('started', '1'));
        elapse(0.5);
        hear(async, frame('started', '2'));
        elapse(2);
        expect(drawn, {
          '1': ['3.0 GameImportInProgress running'],
          '2': ['5.0 GameImportInProgress running'],
        });
        expect(reads(), hasLength(1), reason: 'the frames said it all');

        // Drawn 2 seconds on, with a read, which was due.
        jobs['batch_1'] = [
          _job('1', ImportJobStatus.completed),
          _job('2', ImportJobStatus.running),
        ];
        hear(async, frame('completed', '1'));
        elapse(1.5);
        expect(drawn['1'], hasLength(2));
        expect(drawn['1']!.last, '7.0 GameImportCompleted completed');
        expect(import.state.done, 1);

        // Drawn before the read that confirms it, which waits its 4 seconds.
        elapse(1);
        jobs['batch_1'] = [
          _job('1', ImportJobStatus.completed),
          _job('2', ImportJobStatus.completed),
        ];
        hear(async, frame('completed', '2'));
        elapse(2.9);
        expect(drawn['2'], hasLength(2));
        expect(drawn['2']!.last, '9.0 GameImportInProgress completed');
        expect(import.state.done, 1);

        elapse(0.1);
        expect(drawn['2']!.last, '11.0 GameImportCompleted completed');
        expect(import.state.done, 2);
        expect(reads(), hasLength(3));
      });
    });

    test('a completion whose confirming read is refused before it was drawn '
        'keeps its game, and no other', () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job('2', ImportJobStatus.running),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, joined);
        async.elapse(const Duration(seconds: 5));
        expect(reads(), hasLength(1));

        remote.onFetchImport = (_) async =>
            throw const GamesForbiddenException('403');
        hear(async, frame('completed', '1'));
        expect(reads(), hasLength(2));
        expect(stateOf(import, '1'), isA<GameImportStillRunning>());
        expect(import.heldGameIds, {_key('1'): 'g_1'});
        expect(
          stateOf(import, '2'),
          isA<GameImportFailed>().having(
            (state) => state.failure,
            'failure',
            GameImportFailure.forbidden,
          ),
        );
      });
    });

    test('Try again on one game while the rest run follows both batches', () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job(
          '2',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      jobs['batch_2'] = [_job('2', ImportJobStatus.running)];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, joined);
        expect(stateOf(import, '2'), isA<GameImportFailed>());

        import.blocOf(_key('2')).add(const GameImportRequested());
        async.flushMicrotasks();
        hear(async, joined, batch: 2);
        async.elapse(const Duration(seconds: 4));
        expect(
          [
            for (final follow in topics.follows)
              if (!follow.cancelled) follow.topic,
          ],
          ['import:batch_1', 'import:batch_2'],
        );
        expect(reads().skip(1), [
          'fetchImports(${GamesRemoteDataSource.importsPageSize})',
        ]);

        // Its end is its own, and its topic goes with it.
        jobs['batch_2'] = [_job('2', ImportJobStatus.completed)];
        hear(
          async,
          const LiveTopicFrame(event: 'import:batch-completed', data: null),
          batch: 2,
        );
        async.elapse(const Duration(seconds: 2));
        expect(stateOf(import, '2'), isA<GameImportCompleted>());
        expect(stateOf(import, '1'), isA<GameImportInProgress>());
        expect(topics.current.topic, 'import:batch_1');
        expect(topics.follows.last.cancelled, isTrue);
      });
    });

    test('Check again after an interruption retries the live topics', () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job('2', ImportJobStatus.running),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, const LiveTopicInterrupted(statusCode: 503));
        // Two jobs: 120 seconds of polls.
        async.elapse(const Duration(seconds: 125));
        expect(import.state.stillRunning, 2);
        expect(topics.isFollowed, isFalse);
        expect(topics.retries, 0);

        import.checkAgainAll();
        async.flushMicrotasks();
        expect(topics.retries, 1);
        expect(topics.current.topic, 'import:batch_1');
      });
    });

    test('Try again for all after an interruption retries the live topics', () {
      jobs['batch_1'] = [
        for (final id in ['1', '2'])
          _job(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, const LiveTopicInterrupted(statusCode: 503));
        async.elapse(const Duration(seconds: 4));
        expect(import.state.retryable, 2);
        expect(topics.retries, 0);

        import.tryAgainAll();
        async.flushMicrotasks();
        expect(topics.retries, 1);
        expect(topics.current.topic, 'import:batch_2');
      });
    });

    test('looking again reads the batch once for all its games', () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job('2', ImportJobStatus.running),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, joined);
        async.elapse(const Duration(seconds: 9));
        expect(reads(), hasLength(1));

        jobs['batch_1'] = [
          _job('1', ImportJobStatus.completed),
          _job('2', ImportJobStatus.completed),
        ];
        import.lookAgain();
        async.elapse(Duration.zero);
        expect(reads(), hasLength(2));
        expect(import.state.imported, 2);
      });
    });

    test("one game's own Check again follows its batch live", () {
      jobs['batch_1'] = [_job('1', ImportJobStatus.running)];
      live([_game('1')], (async, import) {
        async.elapse(const Duration(seconds: 95));
        expect(stateOf(import, '1'), isA<GameImportStillRunning>());
        expect(topics.isFollowed, isFalse);

        jobs['batch_1'] = [_job('1', ImportJobStatus.completed)];
        import.blocOf(_key('1')).add(const GameImportCheckAgainRequested());
        async.flushMicrotasks();
        expect(topics.current.topic, 'import:batch_1');
        hear(async, joined);
        // Once 4 seconds are past the last of the reads before.
        async.elapse(const Duration(seconds: 4));
        expect(stateOf(import, '1'), isA<GameImportCompleted>());
      });
    });

    test('closing the group unfollows every batch, and a start answered '
        'later follows none', () {
      jobs['batch_1'] = [
        _job('1', ImportJobStatus.running),
        _job(
          '2',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      live([_game('1'), _game('2')], (async, import) {
        hear(async, joined);
        final start = Completer<GameImportReceipt>();
        remote.onStartImport = (_, _) => start.future;
        import.blocOf(_key('2')).add(const GameImportRequested());
        async.flushMicrotasks();
        expect(topics.isFollowed, isTrue);

        unawaited(import.close());
        async.flushMicrotasks();
        expect(topics.isFollowed, isFalse);
        expect(async.pendingTimers, isEmpty);

        start.complete(
          const GameImportReceipt(
            batchId: 'batch_2',
            correlationId: 'corr-2',
            jobs: [],
          ),
        );
        async.flushMicrotasks();
        expect(topics.follows, hasLength(1));
      });
    });

    test('the group makes a poller that follows the live topics it is '
        'given', () {
      fakeAsync((async) {
        jobs['batch_1'] = [_job('1', ImportJobStatus.running)];
        final import = GameImportGroup(
          remote: remote,
          games: [_game('1')],
          liveTopics: topics,
        )..start();
        async.flushMicrotasks();
        hear(async, joined);

        expect(topics.current.topic, 'import:batch_1');
        expect(reads(), ['fetchImport(batch_1)']);
        unawaited(import.close());
        async.flushMicrotasks();
        expect(topics.isFollowed, isFalse);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  group('closing', () {
    test('stops the polling', () async {
      queues();
      jobs['batch_1'] = [_job('1', ImportJobStatus.running)];
      final waits = <Completer<void>>[];
      final import = importOf(
        [_game('1')],
        wait: (_) {
          final next = Completer<void>();
          waits.add(next);
          return next.future;
        },
      )..start();
      await settle();
      waits.single.complete();
      await settle();
      expect(reads(), hasLength(1));

      await import.close();
      for (final wait in waits.where((wait) => !wait.isCompleted)) {
        wait.complete();
      }
      await settle();

      expect(reads(), hasLength(1));
      expect(import.blocOf(_key('1')).isClosed, isTrue);
      // Nothing is asked of a closed group.
      import
        ..tryAgainAll()
        ..checkAgainAll()
        ..start();
    });

    test('takes no press: a game that could be tried again is not', () async {
      queues();
      jobs['batch_1'] = [
        _job(
          '1',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      final import = importOf([_game('1')])..start();
      await settle();

      await import.close();
      import
        ..tryAgainAll()
        ..checkAgainAll();
      await settle();

      expect(ids, hasLength(1));
    });

    test('ends a start still out quietly', () async {
      final start = Completer<GameImportReceipt>();
      remote.onStartImport = (_, _) => start.future;
      final import = importOf([_game('1'), _game('2')])..start();
      await settle();

      await import.close();
      start.completeError(unreachable());
      await settle();

      expect(reads(), isEmpty);
      expect(import.state.done, 0);
    });

    // No bloc has asked for the shared start by then, so only the group
    // hears it fail.
    test('before any bloc has asked leaves no error uncaught', () async {
      refuses(unreachable());
      final import = importOf([_game('1'), _game('2')])..start();

      await import.close();
      await settle();
    });
  });
}
