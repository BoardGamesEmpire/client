import 'dart:collection';

import 'package:models/domain.dart';

/// Which game of an import: its DataGateway and its id there.
typedef ImportGameKey = ({String gatewayId, String externalId});

/// [batch] as each game it was asked for sees it, by the game (#1047).
///
/// One batch holds the jobs of every game asked for, and a game has one job
/// in it, so an expansion two games chose is listed once, under one of them.
/// A view keeps the batch's id, correlation id and status, and its jobs are,
/// in order:
///
/// 1. the game's own;
/// 2. those of the expansions chosen with it (`requestedExpansions`), in that
///    order, found by the game's DataGateway and their ids wherever they are
///    listed, and then any other expansion listed under the game. The server
///    says of a job only why it was added first, so one that was also asked
///    for by name, chosen with another game, or added as a base game another
///    needed is this game's expansion here, and stays as listed in the view
///    of the game it was added for;
/// 3. every base game the server added for one of those, or for another such
///    base game.
///
/// No job appears twice in a view, and a job no game accounts for is in none.
Map<ImportGameKey, ImportBatch> importBatchViews(ImportBatch batch) {
  // Indexed once: the views of 1,000 games must not scan the batch 1,000
  // times.
  final byGame = <ImportGameKey, ImportJob>{};
  final chosenUnder = <String, List<ImportJob>>{};
  final addedUnder = <String, List<ImportJob>>{};
  for (final job in batch.jobs) {
    byGame.putIfAbsent(
      (gatewayId: job.gatewayId, externalId: job.externalId),
      () => job,
    );
    final parent = job.parentJobId;
    if (parent == null) continue;
    switch (job.origin) {
      case ImportJobOrigin.chosenExpansion:
        (chosenUnder[parent] ??= []).add(job);
      case ImportJobOrigin.addedBaseGame:
        (addedUnder[parent] ??= []).add(job);
      case ImportJobOrigin.requested || ImportJobOrigin.unknown:
        break;
    }
  }

  return {
    for (final job in batch.jobs)
      if (job.origin == ImportJobOrigin.requested)
        (gatewayId: job.gatewayId, externalId: job.externalId): batch.copyWith(
          jobs: _viewOf(job, byGame, chosenUnder, addedUnder),
        ),
  };
}

/// The jobs of the view of the requested job [requested]: see
/// [importBatchViews].
List<ImportJob> _viewOf(
  ImportJob requested,
  Map<ImportGameKey, ImportJob> byGame,
  Map<String, List<ImportJob>> chosenUnder,
  Map<String, List<ImportJob>> addedUnder,
) {
  // By job id, in the order added, so none is in twice.
  final view = <String, ImportJob>{requested.jobId: requested};
  for (final externalId in requested.requestedExpansions) {
    final job =
        byGame[(gatewayId: requested.gatewayId, externalId: externalId)];
    if (job == null) continue;
    view.putIfAbsent(
      job.jobId,
      () => job.copyWith(
        origin: ImportJobOrigin.chosenExpansion,
        parentJobId: requested.jobId,
      ),
    );
  }
  for (final job in chosenUnder[requested.jobId] ?? const <ImportJob>[]) {
    view.putIfAbsent(job.jobId, () => job);
  }

  // Down from each job in the view to the base games added for it. A job
  // already in is not walked again, which ends a chain that loops.
  final unwalked = Queue.of(view.keys);
  while (unwalked.isNotEmpty) {
    for (final job
        in addedUnder[unwalked.removeFirst()] ?? const <ImportJob>[]) {
      if (view.containsKey(job.jobId)) continue;
      view[job.jobId] = job;
      unwalked.add(job.jobId);
    }
  }
  return [...view.values];
}
