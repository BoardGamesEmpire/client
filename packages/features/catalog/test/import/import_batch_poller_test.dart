import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/fake_games_remote.dart';

const _first = '0b7c2f9e-3a41-4c8e-9d2a-5f6b7c8d9e0f';
const _second = '7e1d4a2b-9c3f-4b6e-8a5d-2f1e0c9b8a7d';
const _absent = '3c9a1e5d-2b4f-4d7a-8e6c-1a0b9f8e7d6c';

/// A listed batch, running.
ImportBatch _batch(String batchId) => ImportBatch(
  batchId: batchId,
  correlationId: 'corr-$batchId',
  status: ImportBatchStatus.running,
  jobs: const [],
);

/// A logger that keeps the errors it is warned of.
class _WarnedLogger extends BgeLogger {
  _WarnedLogger() : super('test.catalog.import_poller');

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
  late Duration elapsed;
  late ImportBatchPoller poller;

  setUp(() {
    remote = FakeGamesRemote();
    elapsed = const Duration(hours: 3);
    poller = ImportBatchPoller(remote: remote, elapsed: () => elapsed);
  });

  tearDown(() => poller.close());

  /// Every list request answers both batches at once.
  void listsBoth() {
    remote.onFetchImports = (_) async => [_batch(_first), _batch(_second)];
  }

  test('reads at the same moment share one request', () async {
    final answer = Completer<List<ImportBatch>>();
    remote.onFetchImports = (_) => answer.future;

    final first = poller.read(_first);
    final second = poller.read(_second);
    answer.complete([_batch(_first), _batch(_second)]);

    expect((await first)?.batch.batchId, _first);
    expect((await second)?.batch.batchId, _second);
    expect(remote.calls, [
      'fetchImports(${GamesRemoteDataSource.importsPageSize})',
    ]);
  });

  test('an answer is reused while it is younger than maxAge', () async {
    listsBoth();
    await poller.read(_first);

    elapsed += const Duration(seconds: 3);
    final reused = await poller.read(_second);

    expect(reused?.batch.batchId, _second);
    expect(remote.calls, hasLength(1));
  });

  test('an older answer asks again', () async {
    listsBoth();
    await poller.read(_first);

    elapsed += ImportBatchPoller.defaultMaxAge;
    await poller.read(_first);

    expect(remote.calls, hasLength(2));
  });

  // Its own time is a stopwatch's, not the device clock's, which can be set
  // back and would then keep an answer young for as long as it was set back.
  test('with no time source given, an answer still ages', () async {
    listsBoth();
    final timed = ImportBatchPoller(
      remote: remote,
      maxAge: const Duration(milliseconds: 20),
    );
    addTearDown(timed.close);
    await timed.read(_first);

    await Future<void>.delayed(const Duration(milliseconds: 60));
    await timed.read(_first);

    expect(remote.calls, hasLength(2));
  });

  test('absent batch answers null', () async {
    listsBoth();

    expect(await poller.read(_absent), isNull);
  });

  test(
    'a failed request reaches every joined read, and is held to maxAge as an '
    'answer is',
    () async {
      final answer = Completer<List<ImportBatch>>();
      remote.onFetchImports = (_) => answer.future;

      // Both expectations listen before the error lands, so neither read's
      // error goes unawaited.
      final first = expectLater(
        poller.read(_first),
        throwsA(isA<GamesRemoteTransientException>()),
      );
      final second = expectLater(
        poller.read(_second),
        throwsA(isA<GamesRemoteTransientException>()),
      );
      answer.completeError(unreachable());
      await first;
      await second;
      expect(remote.calls, hasLength(1));

      // Followers poll each at its own moment. In an outage each would send
      // its own request, past the limit the poller is there to stay under.
      listsBoth();
      elapsed += const Duration(seconds: 3);
      await expectLater(
        poller.read(_first),
        throwsA(isA<GamesRemoteTransientException>()),
      );
      expect(remote.calls, hasLength(1));

      elapsed += const Duration(seconds: 1);
      expect((await poller.read(_first))?.batch.batchId, _first);
      expect(remote.calls, hasLength(2));
    },
  );

  test('forbidden propagates', () async {
    remote.onFetchImports = (_) async =>
        throw const GamesForbiddenException('forbidden', statusCode: 403);

    await expectLater(
      poller.read(_first),
      throwsA(isA<GamesForbiddenException>()),
    );
  });

  test('read after close throws StateError', () async {
    listsBoth();
    poller.close();

    await expectLater(poller.read(_first), throwsStateError);
    expect(remote.calls, isEmpty);
  });

  test('a read in flight at close still gets its answer', () async {
    final answer = Completer<List<ImportBatch>>();
    remote.onFetchImports = (_) => answer.future;

    final pending = poller.read(_first);
    poller.close();
    answer.complete([_batch(_first)]);

    expect((await pending)?.batch.batchId, _first);
  });

  group('routes', () {
    /// Both routes answer the batch asked for, at once.
    setUp(() {
      listsBoth();
      remote.onFetchImport = (batchId) async => _batch(batchId);
    });

    /// Reads [batchId] once the last answer has aged out.
    Future<ImportBatchReport?> next(String batchId) {
      elapsed += ImportBatchPoller.defaultMaxAge;
      return poller.read(batchId);
    }

    const list = 'fetchImports(${GamesRemoteDataSource.importsPageSize})';

    test('one followed batch is read on its own route', () async {
      poller.follow(_first);

      expect((await poller.read(_first))?.batch.batchId, _first);
      expect(remote.calls, ['fetchImport($_first)']);
    });

    test('two are read by one list request', () async {
      poller
        ..follow(_first)
        ..follow(_second);

      expect((await poller.read(_first))?.batch.batchId, _first);
      expect((await poller.read(_second))?.batch.batchId, _second);
      expect(remote.calls, [list]);
    });

    // The list is newest first, and holds batches that have ended too, so the
    // number followed doesn't say how far down one is.
    test('a followed batch off the list has the next one ask for more, up to '
        'the most the server sends', () async {
      final newer = [for (var n = 0; n < 45; n++) _batch('newer_$n')];
      remote.onFetchImports = (limit) async => [
        ...[_batch(_second), ...newer, _batch(_first)].take(limit),
      ];
      poller
        ..follow(_first)
        ..follow(_second);

      expect(await next(_first), isNull);
      expect(await next(_first), isNull);
      expect((await next(_first))?.batch.batchId, _first);
      // Found, it asks for no more, and for no fewer.
      expect((await next(_first))?.batch.batchId, _first);
      expect(remote.calls, [
        list,
        'fetchImports(40)',
        'fetchImports(80)',
        'fetchImports(80)',
      ]);

      poller.follow(_absent);
      await next(_absent);
      await next(_absent);
      await next(_absent);
      expect(remote.calls.sublist(4), [
        'fetchImports(80)',
        'fetchImports(${GamesRemoteDataSource.maxPageSize})',
        'fetchImports(${GamesRemoteDataSource.maxPageSize})',
      ]);
    });

    test('a batch followed since the list was asked for has it ask for no '
        'more', () async {
      final listed = Completer<List<ImportBatch>>();
      remote.onFetchImports = (_) => listed.future;
      poller
        ..follow(_first)
        ..follow(_second);
      final read = poller.read(_first);
      poller.follow(_absent);
      listed.complete([_batch(_first), _batch(_second)]);
      await read;

      listsBoth();
      await next(_first);
      expect(remote.calls, [list, list]);
    });

    test('back to one, its own route again', () async {
      poller
        ..follow(_first)
        ..follow(_second);
      await poller.read(_first);

      poller.unfollow(_first);

      expect((await next(_second))?.batch.batchId, _second);
      expect(remote.calls, [list, 'fetchImport($_second)']);
    });

    test('a change of route asks again, however young the answer', () async {
      poller.follow(_first);
      await poller.read(_first);
      poller.follow(_second);

      expect((await poller.read(_second))?.batch.batchId, _second);
      expect(remote.calls, ['fetchImport($_first)', list]);
    });

    test('ten followers of one batch cost one request an interval', () async {
      poller.follow(_first);

      for (var interval = 0; interval < 3; interval++) {
        // The first is past the last answer's age and asks. The other nine
        // join its request.
        await Future.wait([for (var i = 0; i < 10; i++) next(_first)]);
      }

      expect(remote.calls, List.filled(3, 'fetchImport($_first)'));
    });

    test('a failure on the batch route reaches every read, and is held as an '
        'answer is', () async {
      remote.onFetchImport = (_) async => throw unreachable();
      poller.follow(_first);

      await expectLater(
        poller.read(_first),
        throwsA(isA<GamesRemoteTransientException>()),
      );
      await expectLater(
        poller.read(_first),
        throwsA(isA<GamesRemoteTransientException>()),
      );

      expect(remote.calls, hasLength(1));
    });

    // The request left behind can end after the one that replaced it was
    // sent, and must not age that one.
    test('a request for the route left behind does not age the new '
        'one', () async {
      final own = Completer<ImportBatch>();
      final listed = Completer<List<ImportBatch>>();
      remote
        ..onFetchImport = ((_) => own.future)
        ..onFetchImports = ((_) => listed.future);
      poller.follow(_first);
      final first = poller.read(_first);
      poller.follow(_second);
      final second = poller.read(_second);

      own.complete(_batch(_first));
      await first;
      elapsed += ImportBatchPoller.defaultMaxAge * 2;
      final joined = poller.read(_first);
      listed.complete([_batch(_first), _batch(_second)]);

      expect((await second)?.batch.batchId, _second);
      expect((await joined)?.batch.batchId, _first);
      expect(remote.calls, ['fetchImport($_first)', list]);
    });
  });

  // Many followers read one request (#1047), so whoever makes it logs how it
  // failed, once: a warning from each would flush the breadcrumbs.
  group('logging', () {
    late _WarnedLogger logger;
    late ImportBatchPoller logged;

    setUp(() {
      logger = _WarnedLogger();
      logged = ImportBatchPoller(
        remote: remote,
        elapsed: () => elapsed,
        logger: logger,
      );
      addTearDown(logged.close);
    });

    /// Reads [_first] through [logged], and takes its failure.
    Future<void> failingRead() =>
        expectLater(logged.read(_first), throwsA(anything));

    test('a failed request is logged once, however many reads join or reuse '
        'it', () async {
      const failure = GamesRemotePermanentException('500');
      remote.onFetchImports = (_) async => throw failure;

      await Future.wait([failingRead(), failingRead()]);
      await failingRead();

      expect(remote.calls, hasLength(1));
      expect(logger.warned, [failure]);

      elapsed += ImportBatchPoller.defaultMaxAge;
      await failingRead();

      expect(logger.warned, hasLength(2), reason: 'a request of its own');
    });

    test("so is one on a single batch's own route", () async {
      remote.onFetchImport = (_) async =>
          throw const GameImportNotFoundException('404');
      logged.follow(_first);

      await Future.wait([failingRead(), failingRead()]);

      expect(logger.warned, hasLength(1));
    });

    test('a 403 and a request with no answer are not logged', () async {
      for (final error in <Object>[
        const GamesForbiddenException('403'),
        unreachable(),
      ]) {
        // The fake's failures are an Exception or an Error.
        // ignore: only_throw_errors
        remote.onFetchImports = (_) async => throw error;

        await failingRead();
        elapsed += ImportBatchPoller.defaultMaxAge;
      }

      expect(logger.warned, isEmpty);
    });
  });
}
