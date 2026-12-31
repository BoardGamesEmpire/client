import 'dart:async';

import 'package:bge_test_support/live_topics.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_games_remote.dart';

const _list = 'fetchImports(${GamesRemoteDataSource.importsPageSize})';
const _joined = LiveTopicJoined(state: null, resumed: false);
const _rejoined = LiveTopicJoined(state: null, resumed: true);
const _batchCompleted = LiveTopicFrame(
  event: 'import:batch-completed',
  data: {'status': 'Completed'},
);

LiveTopicFrame _started(String jobId) =>
    LiveTopicFrame(event: 'import:job-started', data: {'jobId': jobId});

LiveTopicFrame _completed(String jobId) => LiveTopicFrame(
  event: 'import:job-completed',
  data: {'jobId': jobId, 'gameId': 'g_$jobId'},
);

LiveTopicFrame _failed(String jobId) =>
    LiveTopicFrame(event: 'import:job-failed', data: {'jobId': jobId});

/// The job [id] of a requested game.
ImportJob _job(String id, ImportJobStatus status) => ImportJob(
  jobId: id,
  status: status,
  origin: ImportJobOrigin.requested,
  gatewayId: 'dg_bgg',
  externalId: id,
);

Duration _seconds(num seconds) => Duration(milliseconds: (seconds * 1000) ~/ 1);

/// A poller over live topics and a server the test speaks for, on fake time.
class _Live {
  _Live(this.async) {
    ImportBatch answered(String batchId) {
      requests.add((at: _now, call: remote.calls.last));
      return _batch(batchId);
    }

    remote
      ..onFetchImport = ((batchId) async => answered(batchId))
      ..onFetchImports = ((_) async {
        requests.add((at: _now, call: remote.calls.last));
        return [for (final batchId in jobs.keys) _batch(batchId)];
      });
  }

  final FakeAsync async;
  final FakeGamesRemote remote = FakeGamesRemote();
  final FakeLiveTopics topics = FakeLiveTopics();
  late final ImportBatchPoller poller = ImportBatchPoller(
    remote: remote,
    liveTopics: topics,
    elapsed: () => async.elapsed,
  );

  /// The jobs each batch answers, by its id.
  final Map<String, List<ImportJob>> jobs = {
    'b1': [
      _job('j1', ImportJobStatus.running),
      _job('j2', ImportJobStatus.running),
    ],
  };

  /// The requests the scripted server answered, with when each came in.
  final List<({double at, String call})> requests = [];

  /// When each follower's pause ended, and what it read then; null where it
  /// was told nothing, a failed read included.
  final Map<String, List<({double at, ImportBatchReport? report})>> seen = {};

  double get _now => async.elapsed.inMilliseconds / 1000;

  List<double> get requestedAt => [for (final (:at, call: _) in requests) at];

  List<double> seenAt(String batchId) => [
    for (final (:at, report: _) in seen[batchId]!) at,
  ];

  ImportBatch _batch(String batchId) => ImportBatch(
    batchId: batchId,
    correlationId: 'corr',
    status: ImportBatchStatus.running,
    jobs: jobs[batchId]!,
  );

  /// Follows [batchId], and pauses and reads by turns, as an import's bloc
  /// does, until the poller closes.
  void watch(String batchId) {
    poller.follow(batchId);
    final heard = seen[batchId] = [];
    unawaited(() async {
      while (true) {
        await poller.pause(batchId, ImportBatchPoller.defaultMaxAge);
        ImportBatchReport? report;
        final at = _now;
        try {
          report = await poller.read(batchId);
        } on GamesRemoteTransientException {
          report = null;
          // The poller has closed.
          // ignore: avoid_catching_errors
        } on StateError {
          return;
        }
        heard.add((at: at, report: report));
      }
    }());
    async.flushMicrotasks();
  }

  void hear(LiveTopicEvent event, {String batchId = 'b1'}) {
    topics.followOf('import:$batchId').hear(event);
    async.flushMicrotasks();
  }

  void elapse(num seconds) => async.elapse(_seconds(seconds));

  /// Lets what is due now happen.
  void settle() => async.elapse(Duration.zero);

  /// What a read of [batchId] answers without any time passing.
  ImportBatchReport? read([String batchId = 'b1']) {
    ImportBatchReport? report;
    var answered = false;
    unawaited(
      poller.read(batchId).then((said) {
        report = said;
        answered = true;
      }),
    );
    async.flushMicrotasks();
    expect(answered, isTrue, reason: 'the read waits on a request');
    return report;
  }

  ImportJobStatus? statusOf(String jobId, {String batchId = 'b1'}) => read(
    batchId,
  )?.batch.jobs.singleWhere((job) => job.jobId == jobId).status;
}

/// A test of [body] on fake time, which leaves no timer once its poller has
/// closed.
void _live(String name, void Function(_Live live) body) => test(name, () {
  fakeAsync((async) {
    final live = _Live(async);
    body(live);
    live.poller.close();
    async.flushMicrotasks();
    expect(async.pendingTimers, isEmpty, reason: 'a timer outlived the poller');
    expect(live.topics.isFollowed, isFalse);
  });
});

void main() {
  _live('reads as soon as the topic joins, then answers from what it '
      'holds', (live) {
    live.watch('b1');
    expect(live.topics.follows.single.topic, 'import:b1');
    live
      ..elapse(1)
      ..hear(_joined)
      ..settle();
    expect(live.requests, [(at: 1, call: 'fetchImport(b1)')]);

    for (var second = 1; second < 30; second++) {
      live.elapse(1);
      expect(live.read(), isNotNull);
      expect(live.requests, hasLength(1), reason: 'after $second s');
    }

    live.elapse(1);
    expect(live.read(), isNotNull);
    expect(live.requestedAt, [1, 31]);
  });

  group('polls every 4 seconds', () {
    _live('until joined', (live) {
      live
        ..watch('b1')
        ..elapse(12);

      expect(live.requestedAt, [4, 8, 12]);
      expect(live.seen['b1']!.last.report!.unconfirmed, isEmpty);
    });

    _live('while interrupted', (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(1)
        ..hear(const LiveTopicInterrupted(statusCode: 503))
        ..elapse(11);

      expect(live.requestedAt, [0, 4, 8, 12]);
    });

    for (final lost in const [
      // The live topic can refuse a batch REST still serves.
      LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404),
      LiveTopicLost(),
    ]) {
      _live('after $lost', (live) {
        live
          ..watch('b1')
          ..hear(_joined)
          ..elapse(1)
          ..hear(lost)
          ..elapse(11);

        expect(live.requestedAt, [0, 4, 8, 12]);
      });
    }

    _live('after the live topics end', (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(1);
      unawaited(live.topics.close());
      live.elapse(11);

      expect(live.requestedAt, [0, 4, 8, 12]);
    });
  });

  // A game can finish in the gap, with nobody to tell of it.
  _live('a rejoin reads again', (live) {
    live
      ..watch('b1')
      ..hear(_joined)
      ..elapse(9)
      ..hear(const LiveTopicInterrupted())
      ..elapse(0.5)
      ..hear(_rejoined)
      ..settle();

    expect(live.requestedAt, [0, 9.5]);
  });

  _live("a read answered from what is held doesn't put off the next "
      'wake', (live) {
    live
      ..watch('b1')
      ..hear(_joined)
      ..elapse(9)
      ..hear(_started('j1'))
      ..hear(_completed('j1'))
      ..settle();
    final woken = live.seenAt('b1').length;
    expect(live.seenAt('b1').last, 9);

    live
      ..hear(_completed('j2'))
      ..elapse(1);
    expect(live.read(), isNotNull);
    live.elapse(1);

    expect(live.seenAt('b1').skip(woken), [11]);
  });

  _live('a batch followed again starts with nothing held from before', (live) {
    live.poller.follow('b1');
    live.hear(_joined);
    expect(live.read(), isNotNull);
    live.hear(_completed('j1'));
    expect(live.statusOf('j1'), ImportJobStatus.completed);
    final first = live.topics.follows.single;

    live.poller.unfollow('b1');
    expect(first.cancelled, isTrue);
    live.poller.follow('b1');

    expect(live.topics.follows, hasLength(2));
    // The answer is still young, and is taken as of when it was asked for.
    final again = live.read()!;
    expect(again.unconfirmed, isEmpty);
    expect(again.batch.jobs.first.status, ImportJobStatus.running);
    expect(live.requests, hasLength(1));

    // Not joined yet, so it polls.
    live
      ..elapse(4)
      ..read();
    expect(live.requests, hasLength(2));
  });

  _live('following a batch again while it is followed changes nothing', (live) {
    live.poller
      ..follow('b1')
      ..follow('b1');

    expect(live.topics.follows, hasLength(1));
  });

  _live('a frame wakes a pause at once, and the next no sooner than 2 seconds '
      'later', (live) {
    live.jobs['b1'] = [
      _job('j1', ImportJobStatus.pending),
      _job('j2', ImportJobStatus.pending),
    ];
    live
      ..watch('b1')
      ..hear(_joined)
      ..elapse(9);
    final before = live.seenAt('b1').length;

    live
      ..hear(_started('j1'))
      ..settle();
    expect(live.seenAt('b1').skip(before), [9]);
    expect(live.seen['b1']!.last.report!.unconfirmed, {'j1'});

    // Said again, it is no news.
    live
      ..hear(_started('j1'))
      ..elapse(2.5);
    expect(live.seenAt('b1').skip(before), [9]);

    live
      ..hear(_started('j2'))
      ..settle();
    expect(live.seenAt('b1').skip(before), [9, 11.5]);
    live
      ..elapse(0.5)
      ..hear(_completed('j2'))
      ..elapse(1.4);
    expect(live.seenAt('b1').skip(before), [9, 11.5]);

    live.elapse(0.1);
    expect(live.seenAt('b1').skip(before), [9, 11.5, 13.5]);
  });

  _live('a frame heard before anyone waits wakes the first pause', (live) {
    live.poller.follow('b1');
    live
      ..hear(_completed('j1'))
      ..elapse(3);
    Duration? waited;
    unawaited(
      live.poller
          .pause('b1', ImportBatchPoller.defaultMaxAge)
          .then((said) => waited = said),
    );
    live.async.flushMicrotasks();
    expect(waited, isNull, reason: 'every bloc of the batch waits first');

    live.settle();
    expect(waited, Duration.zero);
  });

  // A press on Check again polls before the group has followed its batch.
  _live('a pause begun before its batch is followed is woken all the '
      'same', (live) {
    Duration? waited;
    unawaited(
      live.poller
          .pause('b1', ImportBatchPoller.defaultMaxAge)
          .then((said) => waited = said),
    );
    live.poller.follow('b1');
    live
      ..elapse(1)
      ..hear(_completed('j1'))
      ..settle();

    expect(waited, const Duration(seconds: 1));
  });

  _live('a pause nothing wakes lasts as long as it was given', (live) {
    live.poller.follow('b1');
    Duration? waited;
    unawaited(
      live.poller
          .pause('b1', const Duration(seconds: 3))
          .then((said) => waited = said),
    );
    live.elapse(2.9);
    expect(waited, isNull);

    live.elapse(0.1);
    expect(waited, const Duration(seconds: 3));
  });

  group('batch-completed', () {
    _live('reads within the 4 seconds', (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(1)
        ..hear(_batchCompleted)
        ..elapse(1);

      expect(live.requestedAt, [0, 2]);
    });

    _live('reads past an older request still out, whose late answer changes '
        'nothing', (live) {
      final older = Completer<ImportBatch>();
      final newer = Completer<ImportBatch>();
      final answers = [older, newer];
      live.remote.onFetchImport = (_) => answers.removeAt(0).future;
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(1);
      expect(live.remote.calls, hasLength(1));
      live.hear(_batchCompleted);

      ImportBatchReport? read;
      unawaited(live.poller.read('b1').then((said) => read = said));
      live.async.flushMicrotasks();
      expect(live.remote.calls, hasLength(2));

      live.jobs['b1'] = [_job('j1', ImportJobStatus.completed)];
      newer.complete(live._batch('b1'));
      live.async.flushMicrotasks();
      expect(read!.batch.jobs.single.status, ImportJobStatus.completed);

      live.jobs['b1'] = [_job('j1', ImportJobStatus.running)];
      older.complete(live._batch('b1'));
      live.async.flushMicrotasks();
      expect(live.statusOf('j1'), ImportJobStatus.completed);
      expect(live.remote.calls, hasLength(2));
    });

    _live('whose read fails is tried again 4 seconds later, not at '
        'once', (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(9);
      final sent = <double>[];
      live.remote.onFetchImport = (_) async {
        sent.add(live._now);
        throw unreachable();
      };
      live
        ..hear(_batchCompleted)
        ..elapse(8);

      expect(sent, [9, 13, 17]);
    });

    _live("isn't delayed by an older request that fails before the read at "
        'once goes out', (live) {
      final older = Completer<ImportBatch>();
      live.remote.onFetchImport = (_) => older.future;
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(3)
        ..hear(_batchCompleted)
        ..elapse(0.5);
      expect(live.remote.calls, hasLength(1));

      final sent = <double>[];
      live.remote.onFetchImport = (_) async {
        sent.add(live._now);
        return live._batch('b1');
      };
      older.completeError(unreachable());
      live.settle();

      expect(sent, [3.5]);
    });

    _live("isn't delayed by an older request that fails while the read at "
        'once is out', (live) {
      final older = Completer<ImportBatch>();
      final newer = Completer<ImportBatch>();
      final answers = [older, newer];
      live.remote.onFetchImport = (_) => answers.removeAt(0).future;
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(3)
        ..hear(_batchCompleted);
      unawaited(live.poller.read('b1'));
      live.async.flushMicrotasks();
      expect(live.remote.calls, hasLength(2));

      // The follower that waited on the older one joins the newer.
      older.completeError(unreachable());
      live.settle();
      live.jobs['b1'] = [_job('j1', ImportJobStatus.completed)];
      newer.complete(live._batch('b1'));
      live.async.flushMicrotasks();

      expect(live.remote.calls, hasLength(2));
      expect(
        live.seen['b1']!.last.report!.batch.jobs.single.status,
        ImportJobStatus.completed,
      );
      expect(live.seenAt('b1').last, 3);
    });
  });

  group("a job's frame that lands during the read at once sends no second "
      'one', () {
    void landing(
      String name,
      List<ImportJob> answer, {
      required List<double> thenAt,
    }) => _live(name, (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(9);
      final sent = <double>[];
      final atOnce = Completer<ImportBatch>();
      live.remote.onFetchImport = (_) {
        sent.add(live._now);
        return sent.length == 1 ? atOnce.future : Future.value(_answer(answer));
      };
      live
        ..hear(_batchCompleted)
        ..settle()
        ..elapse(0.5)
        ..hear(_failed('j2'));
      atOnce.complete(_answer(answer));
      live.elapse(8);

      expect(sent, [9, ...thenAt]);
    });

    landing(
      'where the batch has ended',
      [
        _job('j1', ImportJobStatus.completed),
        _job('j2', ImportJobStatus.failed),
      ],
      thenAt: const [],
    );
    landing(
      'where it has not, and the frame is read 4 seconds on',
      [
        _job('j1', ImportJobStatus.completed),
        _job('j2', ImportJobStatus.running),
      ],
      thenAt: const [13.5],
    );
  });

  _live('300 games finishing 5 a second make at most 15 requests a minute, and '
      'wake at most every 2 seconds', (live) {
    final jobs = live.jobs['b1'] = [
      for (var n = 0; n < 300; n++) _job('j$n', ImportJobStatus.running),
    ];
    live
      ..watch('b1')
      ..hear(_joined);
    for (var n = 0; n < 300; n++) {
      live.elapse(0.2);
      jobs[n] = _job('j$n', ImportJobStatus.completed);
      live.hear(_completed('j$n'));
    }
    live
      ..hear(_batchCompleted)
      ..elapse(4);

    final at = live.requestedAt;
    for (final start in at) {
      expect(
        at.where((time) => time >= start && time < start + 60).length,
        lessThanOrEqualTo(16),
        reason: '15, and the one at the end that skips the gap',
      );
    }
    expect(at.where((time) => time < 60).length, lessThanOrEqualTo(15));
    final woken = live.seenAt('b1');
    for (var n = 1; n < woken.length; n++) {
      expect(woken[n] - woken[n - 1], greaterThanOrEqualTo(2));
    }
    expect(woken.length, greaterThan(25), reason: 'and no less often');
    expect(
      live.seen['b1']!.last.report!.batch.jobs.map((job) => job.status),
      everyElement(ImportJobStatus.completed),
    );
  });

  // Each game tried again alone is a batch of its own, and they all share the
  // list route.
  _live('25 batches ending 2 seconds apart stay under 20 requests a '
      'minute', (live) {
    live.jobs.clear();
    for (var n = 0; n < 25; n++) {
      live.jobs['b$n'] = [_job('j$n', ImportJobStatus.running)];
    }
    for (var n = 0; n < 25; n++) {
      live.watch('b$n');
    }
    for (var n = 0; n < 25; n++) {
      live.hear(_joined, batchId: 'b$n');
    }
    live.elapse(9);
    for (var n = 0; n < 25; n++) {
      live.jobs['b$n'] = [_job('j$n', ImportJobStatus.completed)];
      live
        ..hear(_batchCompleted, batchId: 'b$n')
        ..elapse(2);
    }
    live.elapse(20);

    expect({for (final (at: _, :call) in live.requests) call}, {_list});
    final at = live.requestedAt;
    for (final start in at) {
      expect(
        at.where((time) => time >= start && time < start + 60).length,
        lessThan(20),
      );
    }
    for (var n = 0; n < 25; n++) {
      final ended = 9 + 2 * n;
      final seen = live.seen['b$n']!.firstWhere(
        (seen) =>
            seen.report?.batch.jobs.single.status == ImportJobStatus.completed,
      );
      // The 4 seconds to the read, and to its follower's next one.
      expect(seen.at - ended, lessThanOrEqualTo(8), reason: 'b$n');
    }
  });

  _live('a second batch that ends within 15 seconds of the first waits out the '
      '4 seconds, and one after them does not', (live) {
    for (final batchId in ['b2', 'b3']) {
      live.jobs[batchId] = [_job('j_$batchId', ImportJobStatus.running)];
    }
    ['b1', 'b2', 'b3'].forEach(live.watch);
    for (final batchId in ['b1', 'b2', 'b3']) {
      live.hear(_joined, batchId: batchId);
    }
    live
      ..elapse(1)
      ..hear(_batchCompleted)
      ..elapse(2)
      ..hear(_batchCompleted, batchId: 'b2')
      ..elapse(13)
      ..hear(_rejoined, batchId: 'b3')
      ..elapse(1.5)
      ..hear(_batchCompleted, batchId: 'b3')
      ..elapse(1);

    // b1's end at 2, not 4; b2's at 6, not 5; b3's at 18, not 20.
    expect(live.requestedAt, [0, 2, 6, 16, 18]);
  });

  group('looking again', () {
    _live('reads a joined batch again, which had asked for nothing', (live) {
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(9);
      expect(live.requestedAt, [0]);

      live.poller.lookAgain();
      live.settle();
      expect(live.requestedAt, [0, 9]);

      // Nothing is left to ask for.
      live.elapse(20);
      expect(live.requestedAt, [0, 9]);
    });

    _live('over and over keeps the 4 seconds', (live) {
      live
        ..watch('b1')
        ..hear(_joined);
      for (var n = 0; n < 16; n++) {
        live
          ..elapse(0.5)
          ..poller.lookAgain();
      }

      expect(live.requestedAt, [0, 4, 8]);
    });

    _live('at a batch that has ended reads nothing', (live) {
      live.jobs['b1'] = [_job('j1', ImportJobStatus.completed)];
      live
        ..watch('b1')
        ..hear(_joined)
        ..elapse(9)
        ..poller.lookAgain()
        ..elapse(4);

      expect(live.requestedAt, [0]);
    });

    _live('does nothing once closed', (live) {
      live
        ..watch('b1')
        ..poller.close()
        ..poller.lookAgain()
        ..elapse(9);

      expect(live.requests, isEmpty);
    });
  });

  group('the last read', () {
    /// Asks for one, and answers what it read once it has.
    List<ImportBatchReport?> last(_Live live) {
      final read = <ImportBatchReport?>[];
      unawaited(live.poller.read('b1', last: true).then(read.add));
      live.async.flushMicrotasks();
      return read;
    }

    _live('goes past what is held', (live) {
      live.poller.follow('b1');
      live
        ..hear(_joined)
        ..read()
        ..elapse(20)
        ..read();
      expect(live.requestedAt, [0]);

      live.jobs['b1'] = [_job('j1', ImportJobStatus.completed)];
      final read = last(live);
      expect(live.requestedAt, [0, 20]);
      expect(
        read.single!.batch.jobs.single.status,
        ImportJobStatus.completed,
      );
    });

    _live('reuses an answer under 4 seconds old that nothing has been heard '
        'since', (live) {
      live.poller.follow('b1');
      live
        ..hear(_joined)
        ..read()
        ..elapse(3);

      expect(last(live), hasLength(1));
      expect(live.requestedAt, [0]);
    });

    _live('waits out the 4 seconds for what a frame has asked since', (live) {
      live.poller.follow('b1');
      live
        ..hear(_joined)
        ..read()
        ..elapse(1)
        ..hear(_failed('j1'));
      live.jobs['b1'] = [_job('j1', ImportJobStatus.failed)];

      final read = last(live);
      // Another frame wakes it, and it waits on.
      live
        ..elapse(1.5)
        ..hear(_completed('j2'))
        ..elapse(1.4);
      expect(read, isEmpty);
      expect(live.requestedAt, [0]);

      live.elapse(0.1);
      expect(read.single!.unconfirmed, isEmpty);
      expect(live.requestedAt, [0, 4]);
    });

    _live('ends with no answer where the poller closes under it', (live) {
      live.poller.follow('b1');
      live
        ..hear(_joined)
        ..read()
        ..elapse(1)
        ..hear(_failed('j1'));
      final read = last(live);
      expect(read, isEmpty);

      live.poller.close();
      live.async.flushMicrotasks();
      expect(read, [null]);
      expect(live.requestedAt, [0]);
    });
  });

  _live('a batch the list lacks still shows its frames, and is asked for '
      'again', (live) {
    live.poller.follow('b1');
    live
      ..hear(_joined)
      ..read();
    live.poller.follow('b2');
    live.hear(_joined, batchId: 'b2');
    // Pushed off the page by newer imports.
    final pushed = live.jobs.remove('b1')!;
    live.jobs['b2'] = [_job('k1', ImportJobStatus.running)];
    live
      ..elapse(4)
      ..hear(_failed('j1'));

    expect(live.statusOf('j1'), ImportJobStatus.failed);
    expect(live.requests.last, (at: 4, call: _list));
    // The answer is young, so it isn't asked for again yet.
    expect(live.read()!.unconfirmed, {'j1'});
    expect(live.requests, hasLength(2));

    live
      ..jobs['b1'] = pushed
      ..elapse(4);
    expect(live.read()!.unconfirmed, isEmpty);
    expect(live.requests.last, (at: 8, call: 'fetchImports(40)'));
  });

  _live('two batches share the list request, and a frame for one leaves the '
      'other alone', (live) {
    live.jobs['b1']![0] = _job('j1', ImportJobStatus.pending);
    live.jobs['b2'] = [_job('k1', ImportJobStatus.running)];
    live
      ..watch('b1')
      ..watch('b2')
      ..hear(_joined)
      ..hear(_joined, batchId: 'b2')
      ..settle();
    expect(live.requests, [(at: 0, call: _list)]);

    live.elapse(9);
    final [b1, b2] = [live.seenAt('b1').length, live.seenAt('b2').length];
    final before = live.read('b2')!.batch;
    live
      ..hear(_started('j1'))
      ..settle();

    expect(live.seenAt('b1').skip(b1), [9]);
    expect(live.seenAt('b2').skip(b2), isEmpty);
    expect(live.read('b2')!.batch, same(before));
    expect(live.requests, hasLength(1));
  });

  _live('a new follow after an interruption retries the live topics; the first '
      "one doesn't", (live) {
    live.poller.follow('b1');
    expect(live.topics.retries, 0);

    live.hear(const LiveTopicInterrupted());
    // Not a new follow.
    live.poller.follow('b1');
    expect(live.topics.retries, 0);

    live.poller.follow('b2');
    expect(live.topics.retries, 1);

    // Heard again since, on another topic.
    live.hear(_joined, batchId: 'b2');
    live.poller.follow('b3');
    expect(live.topics.retries, 1);
  });

  _live("follow after the session's topics closed polls", (live) {
    unawaited(live.topics.close());
    live
      ..watch('b1')
      ..elapse(8);

    expect(live.requestedAt, [4, 8]);
  });

  _live('close and unfollow end the pauses, cancel the topic and leave no '
      'timer', (live) {
    final waited = <String, Duration>{};
    for (final batchId in ['b1', 'b2']) {
      live.poller.follow(batchId);
      unawaited(
        live.poller
            .pause(batchId, ImportBatchPoller.defaultMaxAge)
            .then((said) => waited[batchId] = said),
      );
    }
    live
      ..hear(_joined)
      ..elapse(1);
    live.poller.unfollow('b1');
    live.async.flushMicrotasks();
    expect(live.topics.follows.first.cancelled, isTrue);
    expect(waited.keys, ['b1']);

    live.elapse(1);
    live.poller.close();
    live.async.flushMicrotasks();
    expect(live.topics.isFollowed, isFalse);
    expect(waited['b2'], const Duration(seconds: 2));
    expect(live.async.pendingTimers, isEmpty);

    // Nothing starts again, for a start answered after the pop-up closed.
    live.poller
      ..follow('b3')
      ..unfollow('b2')
      ..close();
    expect(live.topics.isFollowed, isFalse);
  });

  _live('a request in flight at close leaves nothing running', (live) {
    final answer = Completer<ImportBatch>();
    live.remote.onFetchImport = (_) => answer.future;
    live
      ..watch('b1')
      ..hear(_joined)
      ..settle();
    expect(live.remote.calls, hasLength(1));

    live.poller.close();
    answer.complete(live._batch('b1'));
    live.async.flushMicrotasks();

    expect(live.async.pendingTimers, isEmpty);
  });

  test('says whether it follows live', () {
    final remote = FakeGamesRemote();
    final polling = ImportBatchPoller(remote: remote);
    final live = ImportBatchPoller(
      remote: remote,
      liveTopics: FakeLiveTopics(),
    );
    addTearDown(polling.close);
    addTearDown(live.close);

    expect(polling.followsLive, isFalse);
    expect(live.followsLive, isTrue);
  });
}

ImportBatch _answer(List<ImportJob> jobs) => ImportBatch(
  batchId: 'b1',
  correlationId: 'corr',
  status: ImportBatchStatus.running,
  jobs: jobs,
);
