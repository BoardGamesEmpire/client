import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:models/domain.dart';

const _bgg = 'dg_bgg';
const _other = 'dg_other';

ImportJob _requested(
  String externalId, {
  String gatewayId = _bgg,
  String? jobId,
  List<String> expansions = const [],
}) => ImportJob(
  jobId: jobId ?? 'j_$externalId',
  status: ImportJobStatus.running,
  origin: ImportJobOrigin.requested,
  gatewayId: gatewayId,
  externalId: externalId,
  requestedExpansions: expansions,
);

ImportJob _expansion(
  String externalId, {
  required String parent,
  String gatewayId = _bgg,
  String? jobId,
}) => ImportJob(
  jobId: jobId ?? 'j_$externalId',
  status: ImportJobStatus.pending,
  origin: ImportJobOrigin.chosenExpansion,
  gatewayId: gatewayId,
  externalId: externalId,
  parentJobId: parent,
);

ImportJob _added(String externalId, {required String parent}) => ImportJob(
  jobId: 'j_$externalId',
  status: ImportJobStatus.pending,
  origin: ImportJobOrigin.addedBaseGame,
  gatewayId: _bgg,
  externalId: externalId,
  parentJobId: parent,
);

ImportBatch _batch(List<ImportJob> jobs) => ImportBatch(
  batchId: 'batch',
  correlationId: 'corr',
  status: ImportBatchStatus.partiallyCompleted,
  jobs: jobs,
);

ImportGameKey _key(String externalId, [String gatewayId = _bgg]) =>
    (gatewayId: gatewayId, externalId: externalId);

/// The job ids of the view of [externalId] at [gatewayId].
List<String> _idsIn(
  Map<ImportGameKey, ImportBatch> views,
  String externalId, [
  String gatewayId = _bgg,
]) => [
  for (final job in views[_key(externalId, gatewayId)]!.jobs) job.jobId,
];

void main() {
  test('one view for each requested job, with the batch of its own', () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['11', '12']),
        _requested('2'),
        _expansion('12', parent: 'j_1'),
        _expansion('11', parent: 'j_1'),
      ]),
    );

    expect(views.keys, [_key('1'), _key('2')]);
    final first = views[_key('1')]!;
    expect(first.batchId, 'batch');
    expect(first.correlationId, 'corr');
    expect(first.status, ImportBatchStatus.partiallyCompleted);
    // The game first, then its expansions in the order it chose them.
    expect(_idsIn(views, '1'), ['j_1', 'j_11', 'j_12']);
    expect(_idsIn(views, '2'), ['j_2']);
    expect(first.requestedJob?.jobId, 'j_1');
  });

  test(
    'a child the game does not name is in its view, after those it does',
    () {
      final views = importBatchViews(
        _batch([
          _requested('1', expansions: ['11']),
          _expansion('99', parent: 'j_1'),
          _expansion('11', parent: 'j_1'),
        ]),
      );

      expect(_idsIn(views, '1'), ['j_1', 'j_11', 'j_99']);
    },
  );

  test('an expansion two games chose is in both views', () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['50']),
        _requested('2', expansions: ['50']),
        // The server lists it under the game that added it first.
        _expansion('50', parent: 'j_1'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1', 'j_50']);
    expect(_idsIn(views, '2'), ['j_2', 'j_50']);
    expect(views[_key('1')]!.jobs.last.parentJobId, 'j_1');
    expect(views[_key('2')]!.jobs.last.parentJobId, 'j_2');
  });

  test('an expansion also asked for by name is an expansion in the other '
      "game's view, and requested in its own", () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['50']),
        _requested('50'),
      ]),
    );

    final own = views[_key('50')]!.jobs.single;
    expect(own.origin, ImportJobOrigin.requested);
    expect(own.parentJobId, isNull);

    expect(_idsIn(views, '1'), ['j_1', 'j_50']);
    final seen = views[_key('1')]!.jobs.last;
    expect(seen.origin, ImportJobOrigin.chosenExpansion);
    expect(seen.parentJobId, 'j_1');
    expect(views[_key('1')]!.requestedJob?.jobId, 'j_1');
  });

  test("a base game added for one game is an expansion in the other's view "
      'where that one chose it', () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['50']),
        _requested('2', expansions: ['90']),
        _expansion('50', parent: 'j_1'),
        // Added first, so the server adds no second job for the one chosen.
        _added('90', parent: 'j_50'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1', 'j_50', 'j_90']);
    final added = views[_key('1')]!.jobs.last;
    expect(added.origin, ImportJobOrigin.addedBaseGame);
    expect(added.parentJobId, 'j_50');

    expect(_idsIn(views, '2'), ['j_2', 'j_90']);
    final chosen = views[_key('2')]!.jobs.last;
    expect(chosen.origin, ImportJobOrigin.chosenExpansion);
    expect(chosen.parentJobId, 'j_2');
  });

  test('the same External ID at two DataGateways stays apart', () {
    final views = importBatchViews(
      _batch([
        _requested('1', jobId: 'bgg_1', expansions: ['5']),
        _requested('1', gatewayId: _other, jobId: 'other_1', expansions: ['5']),
        _expansion('5', parent: 'bgg_1', jobId: 'bgg_5'),
        _expansion(
          '5',
          parent: 'other_1',
          gatewayId: _other,
          jobId: 'other_5',
        ),
      ]),
    );

    expect(_idsIn(views, '1'), ['bgg_1', 'bgg_5']);
    expect(_idsIn(views, '1', _other), ['other_1', 'other_5']);
  });

  test('a base game added for a shared expansion is in both views', () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['50']),
        _requested('2', expansions: ['50']),
        _expansion('50', parent: 'j_1'),
        _added('90', parent: 'j_50'),
        // Added for that added game, in turn.
        _added('91', parent: 'j_90'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1', 'j_50', 'j_90', 'j_91']);
    expect(_idsIn(views, '2'), ['j_2', 'j_50', 'j_90', 'j_91']);
  });

  test("an expansion of a requested expansion is not in the first game's "
      'view', () {
    final views = importBatchViews(
      _batch([
        _requested('1', expansions: ['50']),
        _requested('50', expansions: ['60']),
        _expansion('60', parent: 'j_50'),
        _added('90', parent: 'j_60'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1', 'j_50']);
    expect(_idsIn(views, '50'), ['j_50', 'j_60', 'j_90']);
  });

  test('a job no game accounts for is in no view', () {
    final views = importBatchViews(
      _batch([
        _requested('1'),
        _expansion('50', parent: 'j_gone'),
        _added('90', parent: 'j_gone'),
        // A chain of parents that loops, reaching no game.
        _added('91', parent: 'j_92'),
        _added('92', parent: 'j_91'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1']);
    expect(views, hasLength(1));
  });

  test('a chain of parents that loops through a view ends there', () {
    final views = importBatchViews(
      _batch([
        _requested('1'),
        _added('90', parent: 'j_1'),
        _added('91', parent: 'j_90'),
        _added('90', parent: 'j_91'),
      ]),
    );

    expect(_idsIn(views, '1'), ['j_1', 'j_90', 'j_91']);
  });
}
