import 'dart:async';
import 'dart:collection';

import 'package:bge_test_support/live_topics.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/fake_games_remote.dart';

/// The batch every scripted start queues.
const _batchId = '0b7c2f9e-3a41-4c8e-9d2a-5f6b7c8d9e0f';

/// The batch a second start queues, where a test tells them apart.
const _secondBatchId = '7e1d4a2b-9c3f-4b6e-8a5d-2f1e0c9b8a7d';

/// The requested game's job, [status] as given.
ImportJob _req(
  ImportJobStatus status, {
  String? gameId,
  ImportErrorCode? errorCode,
}) => ImportJob(
  jobId: 'job_base',
  status: status,
  origin: ImportJobOrigin.requested,
  gatewayId: 'dg_bgg',
  externalId: '926',
  gameId: gameId,
  errorCode: errorCode,
);

/// A job chosen with the requested game, or added for it.
ImportJob _other(
  ImportJobStatus status, {
  String id = 'job_exp',
  String externalId = '21',
  ImportJobOrigin origin = ImportJobOrigin.chosenExpansion,
  String? gameId,
  ImportErrorCode? errorCode,
}) => ImportJob(
  jobId: id,
  status: status,
  origin: origin,
  parentJobId: 'job_base',
  gatewayId: 'dg_bgg',
  externalId: externalId,
  gameId: gameId,
  errorCode: errorCode,
);

/// A poll's answer listing [jobs], the requested game's first.
ImportBatch _batchOf(
  List<ImportJob> jobs, {
  ImportBatchStatus rollup = ImportBatchStatus.running,
}) => ImportBatch(
  batchId: _batchId,
  correlationId: 'corr-1',
  status: rollup,
  jobs: jobs,
);

/// A poll's answer whose only job is the requested game's, [status].
ImportBatch _batch(
  ImportJobStatus status, {
  String? gameId,
  ImportErrorCode? errorCode,
  ImportBatchStatus rollup = ImportBatchStatus.running,
}) => _batchOf([
  _req(status, gameId: gameId, errorCode: errorCode),
], rollup: rollup);

/// A logger that keeps the errors it is warned of.
class _WarnedLogger extends BgeLogger {
  _WarnedLogger() : super('test.catalog.import');

  final List<Object?> warned = [];

  @override
  void warn(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => warned.add(error);
}

void main() {
  late FakeGamesRemote remote;

  setUp(() => remote = FakeGamesRemote());

  /// Every start is queued: the first as batch [_batchId], and each after it
  /// as the next of [later], or as [_batchId] again once they run out.
  void queues({List<String> later = const []}) {
    final next = Queue.of([_batchId, ...later]);
    remote.onStartImport = (_, correlationId) async => GameImportReceipt(
      batchId: next.length > 1 ? next.removeFirst() : next.first,
      jobs: const [
        ImportGameJob(
          gatewayId: 'dg_bgg',
          externalId: '926',
          jobId: 'job_base',
        ),
      ],
      correlationId: correlationId,
    );
  }

  /// Answers each poll with the next of [answers]: a batch to return, or
  /// an [Exception] to throw.
  void polls(List<Object> answers) {
    final queue = Queue.of(answers);
    remote.onFetchImport = (_) async => switch (queue.removeFirst()) {
      final ImportBatch batch => batch,
      final Exception failure => throw failure,
      final other => throw StateError(
        'polls answers a batch or an Exception: $other',
      ),
    };
  }

  /// Every poll from now on answers [batch].
  void pollsOnly(ImportBatch batch) =>
      remote.onFetchImport = (_) async => batch;

  /// A bloc whose polls wait for nothing and run out after three, six
  /// seconds of two-second intervals, minting `corr-1`, `corr-2`, … as its
  /// correlation ids.
  GameImportBloc build({Future<void> Function(Duration)? wait}) {
    var minted = 0;
    return GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      newCorrelationId: () => 'corr-${++minted}',
      wait: wait ?? (_) async {},
      pollInterval: const Duration(seconds: 2),
      baseDeadline: const Duration(seconds: 6),
    );
  }

  const started = 'startImport(dg_bgg/926 corr-1)';
  const startedAgain = 'startImport(dg_bgg/926 corr-2)';
  const polled = 'fetchImport($_batchId)';

  // The first emit lands even though it equals the initial state: a bloc
  // drops a repeat only once it has emitted something.
  blocTest<GameImportBloc, GameImportState>(
    'imports, polls, and completes with the game',
    setUp: () {
      queues();
      polls([
        _batch(ImportJobStatus.pending),
        _batch(ImportJobStatus.running),
        _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: false,
        jobs: [_req(ImportJobStatus.pending)],
      ),
      GameImportInProgress(
        running: true,
        jobs: [_req(ImportJobStatus.running)],
      ),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'sends the chosen expansions',
    setUp: () {
      queues();
      polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
    },
    build: () => GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      expansionExternalIds: const ['21'],
      newCorrelationId: () => 'corr-1',
      wait: (_) async {},
    ),
    act: (bloc) => bloc.add(const GameImportRequested()),
    verify: (_) => expect(remote.importedExpansions, [
      ['21'],
    ]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'waits for a chosen expansion after the requested game completes',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(ImportJobStatus.running),
        ]),
        _batchOf([
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(ImportJobStatus.running),
        ],
      ),
      GameImportCompleted(
        gameId: 'g1',
        jobs: [
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'a pending requested job reads as not yet running',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(ImportJobStatus.pending),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ]),
        _batch(ImportJobStatus.completed, gameId: 'g1'),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: false,
        jobs: [
          _req(ImportJobStatus.pending),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ],
      ),
      GameImportCompleted(
        gameId: 'g1',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g1')],
      ),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    'a chosen expansion that fails leaves the import partly completed',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
        ], rollup: ImportBatchStatus.partiallyCompleted),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportPartlyCompleted(
        gameId: 'g1',
        jobs: [
          _req(ImportJobStatus.completed, gameId: 'g1'),
          _other(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
        ],
      ),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    'an added base game that fails leaves the import partly completed',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _other(
            ImportJobStatus.failed,
            id: 'job_base_game',
            externalId: '13',
            origin: ImportJobOrigin.addedBaseGame,
            errorCode: ImportErrorCode.gatewayError,
          ),
          _req(ImportJobStatus.completed, gameId: 'g1'),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportPartlyCompleted(
        gameId: 'g1',
        jobs: [
          _other(
            ImportJobStatus.failed,
            id: 'job_base_game',
            externalId: '13',
            origin: ImportJobOrigin.addedBaseGame,
            errorCode: ImportErrorCode.gatewayError,
          ),
          _req(ImportJobStatus.completed, gameId: 'g1'),
        ],
      ),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    'a failed requested game with no other job open ends the import at once',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(
            ImportJobStatus.cancelled,
            errorCode: ImportErrorCode.baseImportFailed,
          ),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportFailed(
        failure: GameImportFailure.notOnDataGateway,
        jobs: [
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(
            ImportJobStatus.cancelled,
            errorCode: ImportErrorCode.baseImportFailed,
          ),
        ],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled]),
  );

  // The server cancels only a pending job of a failed one; a running job
  // goes on, and the rows would freeze at a state the server then left
  // (#824).
  blocTest<GameImportBloc, GameImportState>(
    'a failed requested game waits for the jobs still open',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(ImportJobStatus.pending),
        ]),
        _batchOf([
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(
            ImportJobStatus.cancelled,
            errorCode: ImportErrorCode.baseImportFailed,
          ),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(ImportJobStatus.pending),
        ],
      ),
      GameImportFailed(
        failure: GameImportFailure.notOnDataGateway,
        jobs: [
          _req(
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.notFound,
          ),
          _other(
            ImportJobStatus.cancelled,
            errorCode: ImportErrorCode.baseImportFailed,
          ),
        ],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled]),
  );

  // The requested game's outcome is known, so it is not still running.
  blocTest<GameImportBloc, GameImportState>(
    'a failed requested game ends as failed once the deadline passes',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 40; i++)
          _batchOf([
            _req(
              ImportJobStatus.failed,
              errorCode: ImportErrorCode.gatewayError,
            ),
            _other(ImportJobStatus.running),
          ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () {
      final jobs = [
        _req(ImportJobStatus.failed, errorCode: ImportErrorCode.gatewayError),
        _other(ImportJobStatus.running),
      ];
      return [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportInProgress(running: true, jobs: jobs),
        GameImportFailed(failure: GameImportFailure.dataGateway, jobs: jobs),
      ];
    },
    // Two jobs: 6 s and 30 more, of two-second waits.
    verify: (_) => expect(
      remote.calls.where((call) => call == polled).length,
      18,
    ),
  );

  // The first batch's other job still runs on the server. The second batch
  // may import the same games, which the server makes one game of.
  blocTest<GameImportBloc, GameImportState>(
    'trying again after a failure at the deadline queues a second batch',
    setUp: () {
      queues(later: [_secondBatchId]);
      polls([
        for (var i = 0; i < 18; i++)
          _batchOf([
            _req(
              ImportJobStatus.failed,
              errorCode: ImportErrorCode.gatewayError,
            ),
            _other(ImportJobStatus.running),
          ]),
        _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportRequested());
    },
    verify: (bloc) {
      expect(
        bloc.state,
        GameImportCompleted(
          gameId: 'g_seafarers',
          jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
        ),
      );
      // The second batch is the one followed now.
      expect(remote.calls, [
        started,
        for (var i = 0; i < 18; i++) polled,
        startedAgain,
        'fetchImport($_secondBatchId)',
      ]);
    },
  );

  // The game is on the server, so it can be opened while the others run on.
  blocTest<GameImportBloc, GameImportState>(
    'a completed requested game still running at the deadline carries its id',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 18; i++)
          _batchOf([
            _req(ImportJobStatus.completed, gameId: 'g_seafarers'),
            _other(ImportJobStatus.running),
          ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () {
      final jobs = [
        _req(ImportJobStatus.completed, gameId: 'g_seafarers'),
        _other(ImportJobStatus.running),
      ];
      return [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportInProgress(running: true, jobs: jobs),
        GameImportStillRunning(gameId: 'g_seafarers', jobs: jobs),
      ];
    },
  );

  // As the batch's end judges it: the game can't be opened without its id.
  blocTest<GameImportBloc, GameImportState>(
    'a completed requested job without a game id at the deadline fails',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 18; i++)
          _batchOf([
            _req(ImportJobStatus.completed),
            _other(ImportJobStatus.running),
          ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    verify: (bloc) => expect(
      bloc.state,
      GameImportFailed(
        failure: GameImportFailure.server,
        jobs: [
          _req(ImportJobStatus.completed),
          _other(ImportJobStatus.running),
        ],
      ),
    ),
  );

  blocTest<GameImportBloc, GameImportState>(
    'a completed requested job without a game id waits for the others',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(ImportJobStatus.completed),
          _other(ImportJobStatus.running),
        ]),
        _batchOf([
          _req(ImportJobStatus.completed),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [
          _req(ImportJobStatus.completed),
          _other(ImportJobStatus.running),
        ],
      ),
      GameImportFailed(
        failure: GameImportFailure.server,
        jobs: [
          _req(ImportJobStatus.completed),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'a cancelled requested game waits for a running job, then is cancelled',
    setUp: () {
      queues();
      polls([
        _batchOf([
          _req(ImportJobStatus.cancelled),
          _other(ImportJobStatus.running),
        ]),
        _batchOf([
          _req(ImportJobStatus.cancelled),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ]),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [
          _req(ImportJobStatus.cancelled),
          _other(ImportJobStatus.running),
        ],
      ),
      GameImportFailed(
        failure: GameImportFailure.cancelled,
        jobs: [
          _req(ImportJobStatus.cancelled),
          _other(ImportJobStatus.completed, gameId: 'g2'),
        ],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled]),
  );

  group('a failed requested job fails by its error code', () {
    for (final (code, failure) in [
      (ImportErrorCode.notFound, GameImportFailure.notOnDataGateway),
      (ImportErrorCode.gatewayError, GameImportFailure.dataGateway),
      (ImportErrorCode.gatewayThrottled, GameImportFailure.dataGatewayBusy),
      (ImportErrorCode.internalError, GameImportFailure.server),
      (ImportErrorCode.baseImportFailed, GameImportFailure.server),
      (ImportErrorCode.unknown, GameImportFailure.server),
      (null, GameImportFailure.server),
    ]) {
      blocTest<GameImportBloc, GameImportState>(
        '${code?.name ?? 'no code'} is ${failure.name}',
        setUp: () {
          queues();
          polls([
            _batch(
              ImportJobStatus.failed,
              errorCode: code,
              rollup: ImportBatchStatus.failed,
            ),
          ]);
        },
        build: build,
        act: (bloc) => bloc.add(const GameImportRequested()),
        expect: () => [
          const GameImportStarting(),
          const GameImportInProgress(running: false),
          GameImportFailed(
            failure: failure,
            jobs: [_req(ImportJobStatus.failed, errorCode: code)],
          ),
        ],
      );
    }

    blocTest<GameImportBloc, GameImportState>(
      'a cancelled requested job is cancelled',
      setUp: () {
        queues();
        polls([
          _batch(
            ImportJobStatus.cancelled,
            rollup: ImportBatchStatus.cancelled,
          ),
        ]);
      },
      build: build,
      act: (bloc) => bloc.add(const GameImportRequested()),
      expect: () => [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportFailed(
          failure: GameImportFailure.cancelled,
          jobs: [_req(ImportJobStatus.cancelled)],
        ),
      ],
    );
  });

  blocTest<GameImportBloc, GameImportState>(
    'a completed requested job without a game id is a server failure',
    setUp: () {
      queues();
      polls([
        _batch(ImportJobStatus.completed, rollup: ImportBatchStatus.completed),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportFailed(
        failure: GameImportFailure.server,
        jobs: [_req(ImportJobStatus.completed)],
      ),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    'a poll with no answer keeps polling',
    setUp: () {
      queues();
      polls([
        unreachable(),
        _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'an unknown status keeps polling until the deadline',
    setUp: () {
      queues();
      polls([for (var i = 0; i < 3; i++) _batch(ImportJobStatus.unknown)]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [_req(ImportJobStatus.unknown)],
      ),
      GameImportStillRunning(jobs: [_req(ImportJobStatus.unknown)]),
    ],
    verify: (_) => expect(remote.calls, [started, polled, polled, polled]),
  );

  // That a completed game still doesn't end the import shows the bloc never
  // followed it.
  blocTest<GameImportBloc, GameImportState>(
    'a batch with no requested job keeps polling until the deadline',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 3; i++)
          _batchOf([
            _other(
              ImportJobStatus.completed,
              id: 'job_base',
              externalId: '926',
              origin: ImportJobOrigin.unknown,
              gameId: 'g_seafarers',
            ),
          ], rollup: ImportBatchStatus.completed),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () {
      final jobs = [
        _other(
          ImportJobStatus.completed,
          id: 'job_base',
          externalId: '926',
          origin: ImportJobOrigin.unknown,
          gameId: 'g_seafarers',
        ),
      ];
      return [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportInProgress(running: true, jobs: jobs),
        GameImportStillRunning(jobs: jobs),
      ];
    },
    verify: (_) => expect(remote.calls, [started, polled, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'an unknown import ends it',
    setUp: () {
      queues();
      polls([const GameImportNotFoundException('404')]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => const [
      GameImportStarting(),
      GameImportInProgress(running: false),
      GameImportFailed(failure: GameImportFailure.server),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    'a refused poll ends it as forbidden',
    setUp: () {
      queues();
      polls([const GamesForbiddenException('403')]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => const [
      GameImportStarting(),
      GameImportInProgress(running: false),
      GameImportFailed(failure: GameImportFailure.forbidden),
    ],
  );

  blocTest<GameImportBloc, GameImportState>(
    "a refused poll after an answer keeps the last poll's jobs",
    setUp: () {
      queues();
      polls([
        _batch(ImportJobStatus.running),
        const GamesForbiddenException('403'),
      ]);
    },
    build: build,
    act: (bloc) => bloc.add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportInProgress(
        running: true,
        jobs: [_req(ImportJobStatus.running)],
      ),
      GameImportFailed(
        failure: GameImportFailure.forbidden,
        jobs: [_req(ImportJobStatus.running)],
      ),
    ],
  );

  // A poll that fails says nothing of a game an earlier poll saw imported.
  group('a failed poll after the requested game completed', () {
    final running = [
      _req(ImportJobStatus.completed, gameId: 'g1'),
      _other(ImportJobStatus.running),
    ];
    final done = [
      _req(ImportJobStatus.completed, gameId: 'g1'),
      _other(ImportJobStatus.completed, gameId: 'g2'),
    ];

    for (final failure in [
      const GamesForbiddenException('403'),
      const GamesRemotePermanentException('500'),
      const GameImportNotFoundException('404'),
    ]) {
      blocTest<GameImportBloc, GameImportState>(
        '${failure.runtimeType} keeps the game, and checking again polls '
        'the same batch',
        setUp: () {
          queues();
          polls([_batchOf(running), failure, _batchOf(done)]);
        },
        build: build,
        act: (bloc) async {
          bloc.add(const GameImportRequested());
          await pumpEventQueue();
          bloc.add(const GameImportCheckAgainRequested());
        },
        expect: () => [
          const GameImportStarting(),
          const GameImportInProgress(running: false),
          GameImportInProgress(running: true, jobs: running),
          GameImportStillRunning(gameId: 'g1', jobs: running),
          GameImportInProgress(running: true, jobs: running),
          GameImportCompleted(gameId: 'g1', jobs: done),
        ],
        verify: (_) => expect(remote.calls, [started, polled, polled, polled]),
      );
    }
  });

  // The requested game's outcome is known, so the failed poll can't hide
  // it: a server failure would offer Try again for a game the DataGateway
  // no longer has.
  group('a failed poll after the requested game failed', () {
    final running = [
      _req(ImportJobStatus.failed, errorCode: ImportErrorCode.notFound),
      _other(ImportJobStatus.running),
    ];

    for (final failure in [
      const GamesForbiddenException('403'),
      const GamesRemotePermanentException('500'),
      const GameImportNotFoundException('404'),
    ]) {
      blocTest<GameImportBloc, GameImportState>(
        "${failure.runtimeType} keeps the game's own failure",
        setUp: () {
          queues();
          polls([_batchOf(running), failure]);
        },
        build: build,
        act: (bloc) => bloc.add(const GameImportRequested()),
        expect: () => [
          const GameImportStarting(),
          const GameImportInProgress(running: false),
          GameImportInProgress(running: true, jobs: running),
          GameImportFailed(
            failure: GameImportFailure.notOnDataGateway,
            jobs: running,
          ),
        ],
        verify: (_) => expect(remote.calls, [started, polled, polled]),
      );
    }
  });

  blocTest<GameImportBloc, GameImportState>(
    'checking again polls the same batch and sends no new import',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 3; i++) _batch(ImportJobStatus.running),
        _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportCheckAgainRequested());
    },
    expect: () {
      final running = [_req(ImportJobStatus.running)];
      return [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportInProgress(running: true, jobs: running),
        GameImportStillRunning(jobs: running),
        GameImportInProgress(running: true, jobs: running),
        GameImportCompleted(
          gameId: 'g_seafarers',
          jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
        ),
      ];
    },
    verify: (_) =>
        expect(remote.calls, [started, polled, polled, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'once the deadline has passed, only checking again acts',
    setUp: () {
      queues();
      polls([for (var i = 0; i < 3; i++) _batch(ImportJobStatus.running)]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportRequested());
    },
    expect: () {
      final running = [_req(ImportJobStatus.running)];
      return [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportInProgress(running: true, jobs: running),
        GameImportStillRunning(jobs: running),
      ];
    },
    verify: (_) => expect(remote.calls, [started, polled, polled, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'once the import has completed, nothing acts',
    setUp: () {
      queues();
      polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc
        ..add(const GameImportRequested())
        ..add(const GameImportCheckAgainRequested());
    },
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled]),
  );

  test('deadlineFor grows 30 seconds a job', () {
    expect(GameImportBloc.deadlineFor(1), const Duration(seconds: 90));
    expect(GameImportBloc.deadlineFor(3), const Duration(seconds: 150));
    expect(
      GameImportBloc.deadlineFor(100),
      const Duration(minutes: 51),
    );
    expect(
      GameImportBloc.deadlineFor(3, base: const Duration(seconds: 4)),
      const Duration(seconds: 64),
    );
  });

  // A one-job batch runs out after two polls here, so a third poll can only
  // come from the deadline having grown with the three jobs.
  blocTest<GameImportBloc, GameImportState>(
    'the deadline grows with the batch',
    setUp: () {
      queues();
      polls([
        for (var i = 0; i < 40; i++)
          _batchOf([
            _req(ImportJobStatus.running),
            _other(ImportJobStatus.running, id: 'job_a'),
            _other(ImportJobStatus.running, id: 'job_b'),
          ]),
      ]);
    },
    build: () => GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      newCorrelationId: () => 'corr-1',
      wait: (_) async {},
      pollInterval: const Duration(seconds: 2),
      baseDeadline: const Duration(seconds: 4),
    ),
    act: (bloc) => bloc.add(const GameImportRequested()),
    verify: (bloc) {
      final polls = remote.calls.where((call) => call == polled).length;
      // 64 s of two-second waits.
      expect(polls, 32);
      expect(bloc.state, isA<GameImportStillRunning>());
    },
  );

  // A poll that waits out its timeouts takes far longer than its interval,
  // and the deadline is a time, not a count of polls.
  blocTest<GameImportBloc, GameImportState>(
    'a slow poll counts toward the deadline',
    setUp: () {
      queues();
      remote.onFetchImport = (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        throw const GamesRemoteTransientException('timed out');
      };
    },
    build: () => GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      newCorrelationId: () => 'corr-1',
      wait: (_) async {},
      pollInterval: const Duration(milliseconds: 10),
      baseDeadline: const Duration(milliseconds: 30),
    ),
    act: (bloc) => bloc.add(const GameImportRequested()),
    wait: const Duration(milliseconds: 200),
    expect: () => const [
      GameImportStarting(),
      GameImportInProgress(running: false),
      GameImportStillRunning(),
    ],
    verify: (_) => expect(remote.calls, [started, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'trying again after no answer re-sends the same correlation id',
    setUp: () {
      var starts = 0;
      remote.onStartImport = (_, correlationId) async {
        // The first start's answer is lost; the server may have queued it.
        if (starts++ == 0) throw unreachable();
        return GameImportReceipt(
          batchId: _batchId,
          jobs: const [
            ImportGameJob(
              gatewayId: 'dg_bgg',
              externalId: '926',
              jobId: 'job_base',
            ),
          ],
          correlationId: correlationId,
        );
      };
      polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportRequested());
    },
    expect: () => [
      const GameImportStarting(),
      const GameImportFailed(failure: GameImportFailure.unreachable),
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, started, polled]),
  );

  blocTest<GameImportBloc, GameImportState>(
    'trying again after a failed import sends a new correlation id',
    setUp: () {
      queues();
      polls([
        _batch(ImportJobStatus.failed, errorCode: ImportErrorCode.gatewayError),
        _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ]);
    },
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportRequested());
    },
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportFailed(
        failure: GameImportFailure.dataGateway,
        jobs: [
          _req(ImportJobStatus.failed, errorCode: ImportErrorCode.gatewayError),
        ],
      ),
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) =>
        expect(remote.calls, [started, polled, startedAgain, polled]),
  );

  group('a refused start drops the correlation id', () {
    for (final (refusal, failure) in [
      (const GamesForbiddenException('403'), GameImportFailure.forbidden),
      (const GamesRemotePermanentException('400'), GameImportFailure.server),
    ]) {
      blocTest<GameImportBloc, GameImportState>(
        '${refusal.runtimeType} is ${failure.name}',
        setUp: () => remote.onStartImport = (_, _) async => throw refusal,
        build: build,
        act: (bloc) async {
          bloc.add(const GameImportRequested());
          await pumpEventQueue();
          bloc.add(const GameImportRequested());
        },
        expect: () => [
          const GameImportStarting(),
          GameImportFailed(failure: failure),
          const GameImportStarting(),
          GameImportFailed(failure: failure),
        ],
        verify: (_) => expect(remote.calls, [started, startedAgain]),
      );
    }
  });

  blocTest<GameImportBloc, GameImportState>(
    'a start refused for too many games says the most, and is not sent again',
    setUp: () =>
        remote.onStartImport = (_, _) async =>
            throw const GamesImportTooLargeException('400', max: 1000),
    build: build,
    act: (bloc) async {
      bloc.add(const GameImportRequested());
      await pumpEventQueue();
      bloc.add(const GameImportRequested());
    },
    expect: () => const [
      GameImportStarting(),
      GameImportTooLarge(max: 1000),
    ],
    verify: (_) => expect(remote.calls, [started]),
  );

  // The server limits each route, and a poll every 2 s sat close to it (#595).
  test('polls every 4 seconds by default', () async {
    queues();
    polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
    final waits = <Duration>[];
    final bloc = GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      newCorrelationId: () => 'corr-1',
      wait: (duration) async => waits.add(duration),
    );
    addTearDown(bloc.close);

    bloc.add(const GameImportRequested());
    await pumpEventQueue();

    expect(waits.first, const Duration(seconds: 4));
  });

  group('a batch read elsewhere', () {
    var reads = 0;

    setUp(() => reads = 0);

    /// A bloc that reads its batch through [read] and sends no `fetchImport`.
    GameImportBloc readingThrough(
      Future<ImportBatch?> Function(String batchId) read, {
      Duration baseDeadline = GameImportBloc.defaultBaseDeadline,
    }) => GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      newCorrelationId: () => 'corr-1',
      wait: (_) async {},
      baseDeadline: baseDeadline,
      readBatch: (batchId, {required last}) async {
        final batch = await read(batchId);
        return batch == null
            ? null
            : (
                batch: batch,
                jobsInBatch: batch.jobs.length,
                endedInBatch: GameImportBloc.endedOf(batch),
                unconfirmed: const <String>{},
              );
      },
    );

    blocTest<GameImportBloc, GameImportState>(
      'a null read keeps polling',
      setUp: queues,
      build: () {
        final answers = Queue<ImportBatch?>.of([
          null,
          null,
          _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
        ]);
        return readingThrough((_) async {
          reads++;
          return answers.removeFirst();
        });
      },
      act: (bloc) => bloc.add(const GameImportRequested()),
      expect: () => [
        const GameImportStarting(),
        const GameImportInProgress(running: false),
        GameImportCompleted(
          gameId: 'g_seafarers',
          jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
        ),
      ],
      verify: (_) => expect(reads, 3),
    );

    blocTest<GameImportBloc, GameImportState>(
      'nulls until the deadline end as still running',
      setUp: queues,
      build: () => readingThrough(
        (_) async => null,
        baseDeadline: const Duration(seconds: 8),
      ),
      act: (bloc) => bloc.add(const GameImportRequested()),
      expect: () => const [
        GameImportStarting(),
        GameImportInProgress(running: false),
        GameImportStillRunning(),
      ],
    );

    blocTest<GameImportBloc, GameImportState>(
      'readBatch replaces fetchImport',
      setUp: queues,
      build: () => readingThrough(
        (_) async => _batch(ImportJobStatus.completed, gameId: 'g_seafarers'),
      ),
      act: (bloc) => bloc.add(const GameImportRequested()),
      verify: (_) => expect(remote.calls, [started]),
    );
  });

  group("a host's start", () {
    const receipt = GameImportReceipt(
      batchId: _batchId,
      correlationId: 'host-corr',
      jobs: [],
    );

    test("a host's start is used, and no correlation id is minted", () async {
      polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
      var starts = 0;
      var minted = 0;
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        newCorrelationId: () => 'corr-${++minted}',
        wait: (_) async {},
        start: () async {
          starts++;
          return receipt;
        },
      );
      addTearDown(bloc.close);

      bloc.add(const GameImportRequested());
      await pumpEventQueue();

      expect(bloc.state, isA<GameImportCompleted>());
      expect(starts, 1);
      expect(minted, 0);
      // The bloc sends nothing itself.
      expect(remote.calls, [polled]);
    });

    test("a host's failed start isn't logged by the bloc, and maps as the "
        "bloc's own does", () async {
      for (final (error, failure) in <(Object, GameImportFailure)>[
        (unreachable(), GameImportFailure.unreachable),
        (
          const GamesForbiddenException('403'),
          GameImportFailure.forbidden,
        ),
        (
          const GamesRemotePermanentException('400'),
          GameImportFailure.server,
        ),
        (StateError('boom'), GameImportFailure.server),
      ]) {
        final logger = _WarnedLogger();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          logger: logger,
          start: () => Future<GameImportReceipt>.error(error),
        );
        addTearDown(bloc.close);

        bloc.add(const GameImportRequested());
        await pumpEventQueue();

        expect(bloc.state, GameImportFailed(failure: failure));
        expect(logger.warned, isEmpty, reason: '$error');
      }
    });

    test("a failed read of a host's isn't logged by the bloc, whose host logs "
        'it once', () async {
      queues();
      final logger = _WarnedLogger();
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        wait: (_) async {},
        readBatch: (_, {required last}) async =>
            throw const GamesRemotePermanentException('500'),
        logger: logger,
      );
      addTearDown(bloc.close);

      bloc.add(const GameImportRequested());
      await pumpEventQueue();

      expect(
        bloc.state,
        const GameImportFailed(failure: GameImportFailure.server),
      );
      expect(logger.warned, isEmpty);
    });

    test('the bloc logs its own failed read', () async {
      queues();
      remote.onFetchImport = (_) async =>
          throw const GamesRemotePermanentException('500');
      final logger = _WarnedLogger();
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        wait: (_) async {},
        logger: logger,
      );
      addTearDown(bloc.close);

      bloc.add(const GameImportRequested());
      await pumpEventQueue();

      expect(logger.warned, hasLength(1));
    });

    test('the bloc logs its own failed start', () async {
      remote.onStartImport = (_, _) async =>
          throw const GamesRemotePermanentException('400');
      final logger = _WarnedLogger();
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        logger: logger,
      );
      addTearDown(bloc.close);

      bloc.add(const GameImportRequested());
      await pumpEventQueue();

      expect(logger.warned, hasLength(1));
    });
  });

  // A view of one game holds one job, and the server is working through the
  // whole batch (#1047).
  test("the deadline is by the whole batch's jobs", () async {
    queues();
    var reads = 0;
    final bloc = GameImportBloc(
      remote: remote,
      gatewayId: 'dg_bgg',
      externalId: '926',
      wait: (_) async {},
      readBatch: (_, {required last}) async {
        reads++;
        return (
          batch: _batch(ImportJobStatus.running),
          jobsInBatch: 10,
          endedInBatch: 0,
          unconfirmed: const <String>{},
        );
      },
    );
    addTearDown(bloc.close);

    bloc.add(const GameImportRequested());
    await pumpEventQueue(times: 1000);

    expect(bloc.state, isA<GameImportStillRunning>());
    // Ten jobs: 360 seconds of 4-second polls, where one job's 90 seconds
    // would have ended after 23.
    expect(reads, 90);
  });

  group('a batch of 300 jobs', () {
    /// The reads made of a batch of 300 before its polls ended, where
    /// [endedAt] says how many of its jobs have ended by each.
    Future<int> readsOf(int Function(int read) endedAt) async {
      queues();
      var reads = 0;
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        wait: (_) async {},
        readBatch: (_, {required last}) async {
          reads++;
          return (
            batch: _batch(ImportJobStatus.running),
            jobsInBatch: 300,
            endedInBatch: endedAt(reads),
            unconfirmed: const <String>{},
          );
        },
      );
      addTearDown(bloc.close);
      bloc.add(const GameImportRequested());
      await pumpEventQueue(times: 20000);
      expect(bloc.state, isA<GameImportStillRunning>());
      return reads;
    }

    // 10 minutes of 4-second polls.
    const quiet = 150;

    test('is given up after 10 minutes with none ending', () async {
      expect(await readsOf((_) => 0), quiet);
    });

    test('is followed past that while they go on ending', () async {
      // One every 100 seconds, until the 20th.
      expect(
        await readsOf((read) => read ~/ 25 > 20 ? 20 : read ~/ 25),
        20 * 25 + quiet,
      );
    });
  });

  // A frame says how a job stands before any read does (#1131). It can't say
  // why one failed, nor that the server has added no job since.
  group('followed live', () {
    const joined = LiveTopicJoined(state: null, resumed: false);
    const failed = LiveTopicFrame(
      event: 'import:job-failed',
      data: {'jobId': 'job_base'},
    );
    const completed = LiveTopicFrame(
      event: 'import:job-completed',
      data: {'jobId': 'job_base', 'gameId': 'g1'},
    );

    /// Runs [body] on fake time, with a bloc whose batch the test's poller
    /// follows, joined, and answered once as [first].
    void following(
      void Function(
        FakeAsync async,
        GameImportBloc bloc,
        void Function(LiveTopicEvent event) hear,
      )
      body, {
      required ImportBatch first,
    }) => fakeAsync((async) {
      queues();
      polls([first]);
      final topics = FakeLiveTopics();
      final poller = ImportBatchPoller(
        remote: remote,
        liveTopics: topics,
        elapsed: () => async.elapsed,
      )..follow(_batchId);
      ImportBatchReading? readingOf(ImportBatchReport? report) => report == null
          ? null
          : (
              batch: report.batch,
              jobsInBatch: report.batch.jobs.length,
              endedInBatch: GameImportBloc.endedOf(report.batch),
              unconfirmed: report.unconfirmed,
            );
      final bloc = GameImportBloc(
        remote: remote,
        gatewayId: 'dg_bgg',
        externalId: '926',
        newCorrelationId: () => 'corr-1',
        readBatch: (batchId, {required last}) async =>
            readingOf(await poller.read(batchId, last: last)),
        heldBatch: (batchId) => readingOf(poller.held(batchId)),
        pause: poller.pause,
      )..add(const GameImportRequested());
      void hear(LiveTopicEvent event) {
        topics.followOf('import:$_batchId').hear(event);
        async.elapse(Duration.zero);
      }

      hear(joined);
      expect(remote.calls, [started, polled]);
      body(async, bloc, hear);
      unawaited(bloc.close());
      poller.close();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });

    test('every job ended by frames alone stays in progress, and the read '
        'that confirms it completes', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        polls([_batch(ImportJobStatus.completed, gameId: 'g1')]);
        async.elapse(const Duration(seconds: 1));
        hear(completed);
        async.elapse(const Duration(seconds: 1));

        final jobs = [_req(ImportJobStatus.completed, gameId: 'g1')];
        expect(bloc.state, GameImportInProgress(running: true, jobs: jobs));
        expect(remote.calls, [started, polled]);

        async.elapse(const Duration(seconds: 2));
        expect(bloc.state, GameImportCompleted(gameId: 'g1', jobs: jobs));
        expect(remote.calls, [started, polled, polled]);
      });
    });

    test("a game failed by a frame ends with the read's reason", () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        polls([
          _batch(ImportJobStatus.failed, errorCode: ImportErrorCode.notFound),
        ]);
        async.elapse(const Duration(seconds: 1));
        hear(failed);
        async.elapse(const Duration(seconds: 1));
        expect(
          bloc.state,
          GameImportInProgress(
            running: true,
            jobs: [_req(ImportJobStatus.failed)],
          ),
        );

        async.elapse(const Duration(seconds: 2));
        expect(
          bloc.state,
          isA<GameImportFailed>().having(
            (state) => state.failure,
            'failure',
            GameImportFailure.notOnDataGateway,
          ),
        );
      });
    });

    test('the deadline with a failure only a frame told is still running', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        remote.onFetchImport = (_) async => throw unreachable();
        async.elapse(const Duration(seconds: 1));
        hear(failed);
        async.elapse(const Duration(seconds: 100));

        expect(
          bloc.state,
          GameImportStillRunning(jobs: [_req(ImportJobStatus.failed)]),
        );
      });
    });

    // The server drops a frame it fails to publish.
    test('an import that ended with no frame to say so ends at the deadline, '
        'not still running', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        pollsOnly(_batch(ImportJobStatus.running));
        async.elapse(const Duration(seconds: 66));
        pollsOnly(_batch(ImportJobStatus.completed, gameId: 'g1'));
        async.elapse(const Duration(seconds: 23));
        expect(bloc.state, isA<GameImportInProgress>());

        async.elapse(const Duration(seconds: 3));
        expect(bloc.state, isA<GameImportCompleted>());
      });
    });

    test('a failure a frame tells of just before the deadline is read for its '
        'reason', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        pollsOnly(_batch(ImportJobStatus.running));
        async.elapse(const Duration(milliseconds: 88500));
        final before = remote.calls.length;
        // Joined again, so it is read.
        hear(joined);
        expect(remote.calls, hasLength(before + 1));

        pollsOnly(
          _batch(ImportJobStatus.failed, errorCode: ImportErrorCode.notFound),
        );
        async.elapse(const Duration(milliseconds: 500));
        hear(failed);
        async.elapse(const Duration(milliseconds: 3400));
        expect(bloc.state, isA<GameImportInProgress>());
        expect(remote.calls, hasLength(before + 1));

        async.elapse(const Duration(milliseconds: 100));
        expect(
          bloc.state,
          isA<GameImportFailed>().having(
            (state) => state.failure,
            'failure',
            GameImportFailure.notOnDataGateway,
          ),
        );
      });
    });

    test('a 403 after a failure only a frame told is forbidden, not a server '
        'failure', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        polls([const GamesForbiddenException('403')]);
        async.elapse(const Duration(seconds: 1));
        hear(failed);
        async.elapse(const Duration(seconds: 3));

        expect(
          bloc.state,
          GameImportFailed(
            failure: GameImportFailure.forbidden,
            jobs: [_req(ImportJobStatus.failed)],
          ),
        );
      });
    });

    // The server writes the game before it says so.
    test('a 403 after a completion only a frame told keeps the game', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        polls([const GamesForbiddenException('403')]);
        async.elapse(const Duration(seconds: 1));
        hear(completed);
        async.elapse(const Duration(seconds: 3));

        expect(
          bloc.state,
          GameImportStillRunning(
            gameId: 'g1',
            jobs: [_req(ImportJobStatus.completed, gameId: 'g1')],
          ),
        );
      });
    });

    // Past the gap between reads, the frame's own wake sends the read.
    for (final (kind, refusal) in <(String, Exception)>[
      ('refused', const GamesForbiddenException('403')),
      ('failed', const GamesRemotePermanentException('500')),
    ]) {
      test('a completion whose confirming read is $kind before it was drawn '
          'keeps the game', () {
        following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
          polls([refusal]);
          async.elapse(const Duration(seconds: 5));
          expect(remote.calls, [started, polled]);
          hear(completed);

          expect(remote.calls, [started, polled, polled]);
          expect(
            bloc.state,
            GameImportStillRunning(
              gameId: 'g1',
              jobs: [_req(ImportJobStatus.completed, gameId: 'g1')],
            ),
          );
        });
      });
    }

    test('a completion is drawn though no read gets an answer, and keeps the '
        'game at the deadline', () {
      following(first: _batch(ImportJobStatus.running), (async, bloc, hear) {
        remote.onFetchImport = (_) async => throw unreachable();
        async.elapse(const Duration(seconds: 5));
        hear(completed);
        final jobs = [_req(ImportJobStatus.completed, gameId: 'g1')];
        expect(bloc.state, GameImportInProgress(running: true, jobs: jobs));

        async.elapse(const Duration(seconds: 100));
        expect(bloc.state, GameImportStillRunning(gameId: 'g1', jobs: jobs));
      });
    });

    test('an early wake counts only the time waited', () {
      fakeAsync((async) {
        queues();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          readBatch: (_, {required last}) async => (
            batch: _batch(ImportJobStatus.running),
            jobsInBatch: 1,
            endedInBatch: 0,
            unconfirmed: const <String>{},
          ),
          pause: (_, atMost) async {
            expect(atMost, const Duration(seconds: 4));
            const woken = Duration(seconds: 1);
            await Future<void>.delayed(woken);
            return woken;
          },
        )..add(const GameImportRequested());

        async.elapse(const Duration(seconds: 89));
        expect(bloc.state, isA<GameImportInProgress>());

        async.elapse(const Duration(seconds: 1));
        expect(bloc.state, isA<GameImportStillRunning>());
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test("with live topics, one game's import completes on batch-completed "
        'without waiting for a poll, and follows no more', () {
      fakeAsync((async) {
        queues();
        polls([
          _batch(ImportJobStatus.running),
          _batch(ImportJobStatus.completed, gameId: 'g1'),
        ]);
        final topics = FakeLiveTopics();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          newCorrelationId: () => 'corr-1',
          liveTopics: topics,
        );
        async.flushMicrotasks();
        expect(topics.follows, isEmpty);

        bloc.add(const GameImportRequested());
        async.flushMicrotasks();
        topics.current.hear(joined);
        async.elapse(Duration.zero);
        expect(topics.current.topic, 'import:$_batchId');
        expect(remote.calls, [started, polled]);

        topics.current.hear(
          const LiveTopicFrame(event: 'import:batch-completed', data: null),
        );
        async.elapse(const Duration(seconds: 2));

        expect(bloc.state, isA<GameImportCompleted>());
        expect(remote.calls, [started, polled, polled]);
        expect(topics.isFollowed, isFalse);
        expect(async.pendingTimers, isEmpty);
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test('its own poller keeps a completion whose confirming read is '
        'refused', () {
      fakeAsync((async) {
        queues();
        polls([
          _batch(ImportJobStatus.running),
          const GamesForbiddenException('403'),
        ]);
        final topics = FakeLiveTopics();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          newCorrelationId: () => 'corr-1',
          liveTopics: topics,
          // Its poller tells time by a real stopwatch, which has to pass this.
          pollInterval: const Duration(milliseconds: 1),
        )..add(const GameImportRequested());
        async.flushMicrotasks();
        topics.current.hear(joined);
        async.elapse(Duration.zero);
        expect(remote.calls, [started, polled]);

        final since = Stopwatch()..start();
        while (since.elapsedMilliseconds < 2) {}
        topics.current.hear(completed);
        async.elapse(const Duration(seconds: 2));

        expect(remote.calls, [started, polled, polled]);
        expect(bloc.state, isA<GameImportStillRunning>());
        expect(bloc.state.heldGameId, 'g1');
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test('looking again reads the batch of its own poller', () {
      fakeAsync((async) {
        queues();
        pollsOnly(_batch(ImportJobStatus.running));
        final topics = FakeLiveTopics();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          newCorrelationId: () => 'corr-1',
          liveTopics: topics,
          // Its poller tells time by a real stopwatch, which has to pass this.
          pollInterval: const Duration(milliseconds: 1),
        )..add(const GameImportRequested());
        async.flushMicrotasks();
        topics.current.hear(joined);
        async.elapse(Duration.zero);
        final before = remote.calls.length;

        bloc.lookAgain();
        async.elapse(const Duration(seconds: 2));
        expect(remote.calls, hasLength(before + 1));
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    // Each is a press, which a person makes to have it work now.
    test('Check again after an interruption retries the live topics', () {
      fakeAsync((async) {
        queues();
        pollsOnly(_batch(ImportJobStatus.running));
        final topics = FakeLiveTopics();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          liveTopics: topics,
        )..add(const GameImportRequested());
        async.flushMicrotasks();
        topics.current.hear(const LiveTopicInterrupted(statusCode: 503));
        async.elapse(const Duration(seconds: 95));
        expect(bloc.state, isA<GameImportStillRunning>());
        expect(topics.retries, 0);

        bloc.add(const GameImportCheckAgainRequested());
        async.flushMicrotasks();
        expect(topics.retries, 1);
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test('Try again after an interruption retries the live topics', () {
      fakeAsync((async) {
        queues();
        polls([const GamesForbiddenException('403')]);
        final topics = FakeLiveTopics();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          liveTopics: topics,
        )..add(const GameImportRequested());
        async.flushMicrotasks();
        topics.current.hear(const LiveTopicInterrupted(statusCode: 503));
        async.elapse(const Duration(seconds: 4));
        expect(bloc.state, isA<GameImportFailed>());
        expect(topics.retries, 0);

        bloc.add(const GameImportRequested());
        async.flushMicrotasks();
        expect(topics.retries, 1);
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test('a failed read of its own poller is logged once', () {
      fakeAsync((async) {
        queues();
        polls([const GamesRemotePermanentException('500')]);
        final logger = _WarnedLogger();
        final bloc = GameImportBloc(
          remote: remote,
          gatewayId: 'dg_bgg',
          externalId: '926',
          liveTopics: FakeLiveTopics(),
          logger: logger,
        )..add(const GameImportRequested());
        async.elapse(const Duration(seconds: 4));

        expect(
          bloc.state,
          const GameImportFailed(failure: GameImportFailure.server),
        );
        expect(logger.warned, hasLength(1));
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    for (final (moment, joins) in [('waits', false), ('reads', true)]) {
      test('closing while it $moment unfollows and emits nothing', () {
        fakeAsync((async) {
          queues();
          final answer = Completer<ImportBatch>();
          remote.onFetchImport = (_) => answer.future;
          final logger = _WarnedLogger();
          final topics = FakeLiveTopics();
          final bloc = GameImportBloc(
            remote: remote,
            gatewayId: 'dg_bgg',
            externalId: '926',
            newCorrelationId: () => 'corr-1',
            liveTopics: topics,
            logger: logger,
          )..add(const GameImportRequested());
          async.flushMicrotasks();
          if (joins) topics.current.hear(joined);
          async.elapse(Duration.zero);
          final sent = [started, if (joins) polled];
          expect(remote.calls, sent);
          final after = <GameImportState>[];
          bloc.stream.listen(after.add);

          unawaited(bloc.close());
          async.flushMicrotasks();
          expect(topics.isFollowed, isFalse);
          expect(async.pendingTimers, isEmpty);

          answer.complete(_batch(ImportJobStatus.completed, gameId: 'g1'));
          async.elapse(const Duration(minutes: 1));
          expect(after, isEmpty);
          expect(remote.calls, sent);
          expect(logger.warned, isEmpty);
        });
      });
    }
  });

  test('closing stops the polling', () async {
    queues();
    polls([_batch(ImportJobStatus.running)]);
    final waiting = Completer<void>();
    final bloc = build(wait: (_) => waiting.future);
    final states = <GameImportState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    bloc.add(const GameImportRequested());
    await pumpEventQueue();
    expect(bloc.state, const GameImportInProgress(running: false));

    await bloc.close();
    waiting.complete();
    await pumpEventQueue();

    expect(remote.calls, [started]);
    expect(states, const [
      GameImportStarting(),
      GameImportInProgress(running: false),
    ]);
  });

  blocTest<GameImportBloc, GameImportState>(
    'a request while importing is dropped',
    setUp: () {
      queues();
      polls([_batch(ImportJobStatus.completed, gameId: 'g_seafarers')]);
    },
    build: build,
    act: (bloc) => bloc
      ..add(const GameImportRequested())
      ..add(const GameImportRequested()),
    expect: () => [
      const GameImportStarting(),
      const GameImportInProgress(running: false),
      GameImportCompleted(
        gameId: 'g_seafarers',
        jobs: [_req(ImportJobStatus.completed, gameId: 'g_seafarers')],
      ),
    ],
    verify: (_) => expect(remote.calls, [started, polled]),
  );
}
