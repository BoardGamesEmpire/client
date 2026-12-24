import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:models/domain.dart';

import 'fake_games_remote.dart';

const groupGateway = 'dg_bgg';

/// The game [id] at [gateway], titled `Game <id>` unless [title] says
/// otherwise.
GroupedGame groupedGame(
  String id, {
  String gateway = groupGateway,
  String? title,
  List<String> expansions = const [],
  Map<String, String> titles = const {},
}) => (
  game: ImportGame(
    gatewayId: gateway,
    externalId: id,
    expansionExternalIds: expansions,
  ),
  title: title ?? 'Game $id',
  titlesByExternalId: titles,
);

ImportGameKey groupKey(String id, {String gateway = groupGateway}) =>
    (gatewayId: gateway, externalId: id);

/// The job of the game [id].
ImportJob groupJob(
  String id,
  ImportJobStatus status, {
  String gateway = groupGateway,
  ImportErrorCode? errorCode,
  List<String> expansions = const [],
}) => ImportJob(
  jobId: 'j_${gateway}_$id',
  status: status,
  origin: ImportJobOrigin.requested,
  gatewayId: gateway,
  externalId: id,
  gameId: status == ImportJobStatus.completed ? 'g_$id' : null,
  errorCode: errorCode,
  requestedExpansions: expansions,
);

/// The expansion [id] chosen with the game [of].
ImportJob groupExpansionJob(
  String id,
  String of,
  ImportJobStatus status, {
  String gateway = groupGateway,
}) => ImportJob(
  jobId: 'j_${gateway}_$id',
  status: status,
  origin: ImportJobOrigin.chosenExpansion,
  parentJobId: 'j_${gateway}_$of',
  gatewayId: gateway,
  externalId: id,
);

/// A server for a `GameImportGroup` under test, and the group over it, whose
/// polls wait for the test.
class ImportGroupHarness {
  ImportGroupHarness() {
    ImportBatch batch(String batchId) => ImportBatch(
      batchId: batchId,
      correlationId: 'corr',
      status: ImportBatchStatus.running,
      jobs: jobs[batchId] ?? const [],
    );
    remote
      ..onFetchImport = ((batchId) async => batch(batchId))
      ..onFetchImports = ((_) async => [...jobs.keys.map(batch)]);
    queues();
  }

  final FakeGamesRemote remote = FakeGamesRemote();

  /// The jobs each batch answers, by its id: `batch_<n>`, counting starts
  /// from 1.
  final Map<String, List<ImportJob>> jobs = {};

  /// The correlation id of each start, in order.
  final List<String> ids = [];

  /// The polls' waits still out.
  final List<Completer<void>> _waits = [];

  late final GameImportGroup group;

  /// Every start is queued.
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
            jobId: 'j_${game.gatewayId}_${game.externalId}',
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

  /// Makes [group] over [games], with ids `corr-1` on, and closes it as the
  /// test ends.
  GameImportGroup groupOf(List<GroupedGame> games) {
    var minted = 0;
    group = GameImportGroup(
      remote: remote,
      games: games,
      newCorrelationId: () => 'corr-${++minted}',
      newPoller: () => ImportBatchPoller(remote: remote, maxAge: Duration.zero),
      wait: (_) {
        final wait = Completer<void>();
        _waits.add(wait);
        return wait.future;
      },
    );
    // Not awaited: a tear-down runs outside the test's fake time, which the
    // close needs to finish.
    addTearDown(() => unawaited(group.close()));
    return group;
  }

  /// Ends the polls' waits, and draws what the reads found.
  Future<void> poll(WidgetTester tester) async {
    final waits = [..._waits];
    _waits.clear();
    for (final wait in waits) {
      wait.complete();
    }
    await settle(tester);
  }

  /// Draws what has happened, and lets each section reach its height.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(Duration.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }
}
