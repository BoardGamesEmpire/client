import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:game_catalog/src/import/import_live_frame.dart';
import 'package:models/domain.dart';

const ImportJobStatus _pending = ImportJobStatus.pending;
const ImportJobStatus _running = ImportJobStatus.running;
const ImportJobStatus _completed = ImportJobStatus.completed;
const ImportJobStatus _failed = ImportJobStatus.failed;
const ImportJobStatus _cancelled = ImportJobStatus.cancelled;

/// The job of the requested game [id].
ImportJob _job(
  String id,
  ImportJobStatus status, {
  List<String> expansions = const [],
}) => ImportJob(
  jobId: 'j_$id',
  status: status,
  origin: ImportJobOrigin.requested,
  gatewayId: 'dg_bgg',
  externalId: id,
  requestedExpansions: expansions,
);

/// The expansion [id] chosen with the game [of].
ImportJob _expansion(String id, String of, ImportJobStatus status) => ImportJob(
  jobId: 'j_$id',
  status: status,
  origin: ImportJobOrigin.chosenExpansion,
  parentJobId: 'j_$of',
  gatewayId: 'dg_bgg',
  externalId: id,
);

ImportBatch _batch(List<ImportJob> jobs) => ImportBatch(
  batchId: 'b1',
  correlationId: 'corr',
  status: ImportBatchStatus.running,
  jobs: jobs,
);

ImportJobFrame _frame(String id, ImportJobStatus status, {String? gameId}) =>
    ImportJobFrame(jobId: 'j_$id', status: status, gameId: gameId);

const _batchCompleted = ImportBatchCompletedFrame();

void main() {
  late ImportLiveBatch live;

  setUp(() => live = ImportLiveBatch());

  ImportJobStatus statusOf(String id) =>
      live.report!.batch.jobs.singleWhere((job) => job.jobId == 'j_$id').status;

  test('holds nothing, and asks for nothing, before it hears anything', () {
    expect(live.joined, isFalse);
    expect(live.report, isNull);
    expect(live.cue, ImportReadCue.none);
    expect(live.atOnceAt, 0);
  });

  test('a join asks for a read, which an answer sent since satisfies', () {
    live.join(1);
    expect(live.joined, isTrue);
    expect(live.cue, ImportReadCue.spaced);

    live.answer(_batch([_job('1', _running)]), sentAt: 0);
    expect(live.cue, ImportReadCue.spaced, reason: 'sent before the join');

    live.answer(_batch([_job('1', _running)]), sentAt: 1);
    expect(live.cue, ImportReadCue.none);
  });

  test('a frame moves its job forward, with its game', () {
    live.answer(_batch([_job('1', _pending), _job('2', _pending)]), sentAt: 0);

    expect(live.hear(_frame('1', _running), 1), isTrue);
    expect(statusOf('1'), _running);

    expect(live.hear(_frame('1', _completed, gameId: 'g_1'), 2), isTrue);
    expect(live.report!.batch.jobs.first.status, _completed);
    expect(live.report!.batch.jobs.first.gameId, 'g_1');
    expect(live.report!.unconfirmed, {'j_1'});
    expect(statusOf('2'), _pending);
  });

  test('a started frame after a completed one changes nothing', () {
    live
      ..answer(_batch([_job('1', _pending), _job('2', _pending)]), sentAt: 0)
      ..hear(_frame('1', _completed), 1);
    final before = live.report;

    expect(live.hear(_frame('1', _running), 2), isFalse);
    expect(live.report!.batch, same(before!.batch));
    expect(statusOf('1'), _completed);
  });

  test('a frame no further on than the answer changes nothing', () {
    live.answer(
      _batch([_job('1', _cancelled), _job('2', _running)]),
      sentAt: 0,
    );

    expect(live.hear(_frame('1', _failed), 1), isFalse);
    expect(live.hear(_frame('2', _running), 2), isFalse);
    expect(live.report!.unconfirmed, isEmpty);
    expect(live.cue, ImportReadCue.none);
  });

  test('a frame heard before the first answer is applied to it', () {
    expect(live.hear(_frame('1', _running), 1), isTrue);
    expect(live.report, isNull);

    live.answer(_batch([_job('1', _pending)]), sentAt: 0);

    expect(statusOf('1'), _running);
    expect(live.report!.unconfirmed, {'j_1'});
  });

  test('a started frame heard after a completed one, both before the first '
      'answer, leaves it completed', () {
    live
      ..hear(_frame('1', _completed, gameId: 'g_1'), 1)
      ..hear(_frame('1', _running), 2)
      ..answer(_batch([_job('1', _pending), _job('2', _running)]), sentAt: 0);

    expect(statusOf('1'), _completed);
    expect(live.report!.batch.jobs.first.gameId, 'g_1');
  });

  // The started frame lends the completed one no later sequence: an answer
  // sent between the two already has the completion.
  test('a kept frame keeps its own sequence', () {
    live
      ..hear(_frame('1', _completed), 1)
      ..hear(_frame('1', _running), 3)
      ..answer(_batch([_job('1', _completed), _job('2', _running)]), sentAt: 2);

    expect(live.report!.unconfirmed, isEmpty);
  });

  group('a frame that outlives the first answer asks for a read', () {
    for (final (name, frame, jobs) in [
      ('failed', _frame('1', _failed), [_job('1', _running)]),
      (
        'completed, and ends its game',
        _frame('1', _completed),
        [
          _job('1', _running),
          _job('2', _running),
        ],
      ),
      (
        'for a job the answer lacks',
        _frame('9', _running),
        [
          _job('1', _running),
        ],
      ),
    ]) {
      test(name, () {
        live
          ..join(1)
          ..hear(frame, 2)
          ..answer(_batch(jobs), sentAt: 1);
        expect(live.cue, ImportReadCue.spaced);

        // At its own sequence: only an answer sent since satisfies it.
        live.answer(_batch([_job('1', _running)]), sentAt: 2);
        expect(live.cue, ImportReadCue.none);
      });
    }
  });

  test('a frame that outlives the first answer and says nothing of an end '
      'asks for none', () {
    live
      ..join(1)
      ..hear(_frame('1', _running), 2)
      ..answer(_batch([_job('1', _pending)]), sentAt: 1);

    expect(live.cue, ImportReadCue.none);
  });

  test("an answer that ends a completed job's siblings asks for a read", () {
    live
      ..answer(
        _batch([
          _job('1', _running, expansions: ['11']),
          _expansion('11', '1', _running),
          _job('2', _running),
        ]),
        sentAt: 0,
      )
      ..hear(_frame('1', _completed), 2);
    expect(live.cue, ImportReadCue.none);

    live.answer(
      _batch([
        _job('1', _running, expansions: ['11']),
        _expansion('11', '1', _cancelled),
        _job('2', _running),
      ]),
      sentAt: 1,
    );

    expect(live.cue, ImportReadCue.spaced);
  });

  test('an answer sent after a frame replaces it, and leaves nothing '
      'unconfirmed', () {
    live
      ..answer(_batch([_job('1', _pending), _job('2', _pending)]), sentAt: 0)
      ..hear(_frame('1', _failed), 1);
    expect(live.report!.unconfirmed, {'j_1'});

    // Whatever the answer says stands, even where it says less.
    live.answer(_batch([_job('1', _running), _job('2', _pending)]), sentAt: 1);

    expect(statusOf('1'), _running);
    expect(live.report!.unconfirmed, isEmpty);
    expect(live.cue, ImportReadCue.none);
  });

  test('an answer sent before a frame keeps the frame on top', () {
    live
      ..answer(_batch([_job('1', _pending), _job('2', _pending)]), sentAt: 0)
      ..hear(_frame('1', _completed), 2)
      ..answer(_batch([_job('1', _running), _job('2', _running)]), sentAt: 1);

    expect(statusOf('1'), _completed);
    expect(statusOf('2'), _running);
    expect(live.report!.unconfirmed, {'j_1'});
  });

  test('an older answer that lands late is ignored', () {
    live
      ..answer(_batch([_job('1', _completed), _job('2', _running)]), sentAt: 2)
      ..answer(_batch([_job('1', _running), _job('2', _running)]), sentAt: 1);

    expect(statusOf('1'), _completed);
  });

  test('a frame for a job the answer lacks asks for a read', () {
    live.answer(_batch([_job('1', _running)]), sentAt: 0);

    expect(live.hear(_frame('9', _running), 1), isTrue);

    expect(live.cue, ImportReadCue.spaced);
    expect(live.report!.unconfirmed, isEmpty);
  });

  test('a failed frame asks for a read, and is unconfirmed', () {
    live
      ..answer(_batch([_job('1', _running), _job('2', _running)]), sentAt: 0)
      ..hear(_frame('1', _failed), 1);

    expect(live.cue, ImportReadCue.spaced);
    expect(live.report!.unconfirmed, {'j_1'});
  });

  test('a completed frame that ends its game asks for a read; one with a '
      'sibling still running does not', () {
    live
      ..answer(
        _batch([
          _job('1', _running, expansions: ['11']),
          _expansion('11', '1', _running),
          _job('2', _running),
        ]),
        sentAt: 0,
      )
      ..hear(_frame('1', _completed), 1);
    expect(live.cue, ImportReadCue.none);

    live.hear(_frame('11', _completed), 2);
    expect(live.cue, ImportReadCue.spaced);
  });

  test('an expansion two games share asks for a read by ending either', () {
    live
      ..answer(
        _batch([
          _job('1', _running, expansions: ['50']),
          _job('2', _completed, expansions: ['50']),
          _expansion('50', '1', _running),
        ]),
        sentAt: 0,
      )
      ..hear(_frame('50', _completed), 1);

    expect(live.cue, ImportReadCue.spaced);
  });

  test('batch-completed asks for a read at once, and an answer sent before it '
      'does not satisfy that', () {
    expect(live.hear(_batchCompleted, 2), isTrue);
    expect(live.cue, ImportReadCue.atOnce);
    expect(live.atOnceAt, 2);

    live.answer(_batch([_job('1', _running)]), sentAt: 1);
    expect(live.cue, ImportReadCue.atOnce);

    live.answer(_batch([_job('1', _running)]), sentAt: 2);
    expect(live.cue, ImportReadCue.none);
  });

  test('a failed read at once becomes a spaced one', () {
    live
      ..answer(_batch([_job('1', _running)]), sentAt: 0)
      ..hear(_batchCompleted, 1)
      ..readFailed(sentAt: 1);

    expect(live.cue, ImportReadCue.spaced);

    live.answer(_batch([_job('1', _running)]), sentAt: 1);
    expect(live.cue, ImportReadCue.none);
  });

  test('a failed read sent before batch-completed leaves the read at once '
      'standing', () {
    live
      ..answer(_batch([_job('1', _running)]), sentAt: 0)
      ..hear(_batchCompleted, 2)
      ..readFailed(sentAt: 1);

    expect(live.cue, ImportReadCue.atOnce);
  });

  group("a job's frame after batch-completed doesn't ask for a second read at "
      'once', () {
    setUp(
      () => live
        ..answer(_batch([_job('1', _running), _job('2', _running)]), sentAt: 0)
        ..hear(_batchCompleted, 2)
        ..hear(_frame('1', _failed), 3),
    );

    test('where the read fails', () {
      live.readFailed(sentAt: 2);

      expect(live.cue, ImportReadCue.spaced);
    });

    test('where the answer has a job still running', () {
      live.answer(
        _batch([_job('1', _running), _job('2', _running)]),
        sentAt: 2,
      );

      expect(live.cue, ImportReadCue.spaced);
    });
  });

  test('an answer with every job ended is final, whatever was heard since it '
      'was sent', () {
    live
      ..answer(_batch([_job('1', _running)]), sentAt: 0)
      ..hear(_batchCompleted, 2)
      ..hear(_frame('1', _failed), 3)
      ..answer(_batch([_job('1', _completed)]), sentAt: 1);

    expect(live.cue, ImportReadCue.none);
    expect(live.report!.unconfirmed, isEmpty);
    expect(statusOf('1'), _completed);
  });

  test('a second batch-completed after an ended answer does nothing', () {
    live
      ..hear(_batchCompleted, 1)
      ..answer(_batch([_job('1', _completed)]), sentAt: 1);

    expect(live.hear(_batchCompleted, 2), isFalse);
    expect(live.hear(_frame('1', _failed), 3), isFalse);
    expect(live.cue, ImportReadCue.none);
  });

  test('looking again asks for a read, which an answer sent since '
      'satisfies', () {
    live
      ..answer(_batch([_job('1', _running)]), sentAt: 0)
      ..lookAgain(1);
    expect(live.cue, ImportReadCue.spaced);
    expect(live.joined, isFalse);

    live.answer(_batch([_job('1', _running)]), sentAt: 1);
    expect(live.cue, ImportReadCue.none);
  });

  test('looking again after an ended answer asks for nothing', () {
    live
      ..answer(_batch([_job('1', _completed)]), sentAt: 0)
      ..lookAgain(1);

    expect(live.cue, ImportReadCue.none);
  });

  test('an answer with no jobs is not an end', () {
    live.answer(_batch(const []), sentAt: 0);

    expect(live.hear(_batchCompleted, 1), isTrue);
    expect(live.cue, ImportReadCue.atOnce);
  });

  test('the batch is one instance until something changes', () {
    final answer = _batch([_job('1', _pending), _job('2', _pending)]);
    live.answer(answer, sentAt: 0);
    expect(live.report!.batch, same(answer));

    live.hear(_frame('1', _running), 1);
    final heard = live.report!.batch;
    expect(heard, isNot(same(answer)));
    expect(live.report!.batch, same(heard));

    live.hear(_frame('9', _running), 2);
    expect(live.report!.batch, same(heard), reason: 'no job of its changed');
  });
}
