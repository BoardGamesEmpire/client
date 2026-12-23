/// What an import of DataGateways' games asks for and reports (#43, #1442):
/// the games `POST /games/import` is sent, the receipt it answers with, and
/// the batch `GET /games/import/:batchId` reports while the import runs. One
/// batch can hold several requested games' jobs.
///
/// Read-only, and stored nowhere. The import is followed only while its
/// dialog is open, and the game it ends with is cached when its detail is
/// read.
///
/// A completed job's [ImportJob.platformGames] are read because they are the
/// wire contract, but nothing uses them yet. Adding the game to a collection
/// (#45) starts from its detail, which reads its platform games from
/// `GET /games/:id` (backend#791).
library;

import 'package:freezed_annotation/freezed_annotation.dart';

part 'game_import.freezed.dart';

/// Where one job of an import stands: the backend's `JobStatus`.
///
/// Pending and running are in flight. The rest are terminal.
enum ImportJobStatus {
  pending,
  running,
  completed,
  failed,
  cancelled,

  /// A name this client does not know. Never sent.
  unknown;

  /// Resolves the backend's enum name, degrading to [unknown] for a name this
  /// client does not know rather than failing the whole batch.
  static ImportJobStatus fromWire(String name) => switch (name) {
    'Pending' => ImportJobStatus.pending,
    'Running' => ImportJobStatus.running,
    'Completed' => ImportJobStatus.completed,
    'Failed' => ImportJobStatus.failed,
    'Cancelled' => ImportJobStatus.cancelled,
    _ => ImportJobStatus.unknown,
  };
}

/// The server's rollup of every job in an import batch: the backend's
/// `ImportBatchStatus`.
///
/// The requested game's job decides how an import ended (#43, #896), so this
/// is read but nothing decides by it.
enum ImportBatchStatus {
  pending,
  running,
  completed,
  partiallyCompleted,
  failed,
  cancelled,

  /// A name this client does not know. Never sent.
  unknown;

  /// Resolves the backend's enum name, degrading to [unknown] for a name this
  /// client does not know rather than failing the whole batch.
  static ImportBatchStatus fromWire(String name) => switch (name) {
    'Pending' => ImportBatchStatus.pending,
    'Running' => ImportBatchStatus.running,
    'Completed' => ImportBatchStatus.completed,
    'PartiallyCompleted' => ImportBatchStatus.partiallyCompleted,
    'Failed' => ImportBatchStatus.failed,
    'Cancelled' => ImportBatchStatus.cancelled,
    _ => ImportBatchStatus.unknown,
  };
}

/// Why an import job failed: the backend's `ImportErrorCode`.
enum ImportErrorCode {
  /// The DataGateway has no game with this id.
  notFound,

  /// Fetching the game from the DataGateway failed.
  gatewayError,

  /// The DataGateway stayed throttled past the server's longest wait (#1343).
  gatewayThrottled,

  /// The server failed to store the game.
  internalError,

  /// Skipped, because the import that brought the job into the batch failed.
  baseImportFailed,

  /// A code this client does not know. Never sent.
  unknown;

  /// Resolves the backend's code, degrading to [unknown] for one this client
  /// does not know rather than failing the whole batch.
  static ImportErrorCode fromWire(String code) => switch (code) {
    'NOT_FOUND' => ImportErrorCode.notFound,
    'GATEWAY_ERROR' => ImportErrorCode.gatewayError,
    'GATEWAY_THROTTLED' => ImportErrorCode.gatewayThrottled,
    'INTERNAL_ERROR' => ImportErrorCode.internalError,
    'BASE_IMPORT_FAILED' => ImportErrorCode.baseImportFailed,
    _ => ImportErrorCode.unknown,
  };
}

/// Why a job is in its import batch: the backend's `ImportJobOrigin`
/// (backend#971).
enum ImportJobOrigin {
  /// The game the import asked for.
  requested,

  /// An expansion chosen with the requested game.
  chosenExpansion,

  /// A base game the server added, because a game in the batch needed it.
  addedBaseGame,

  /// A name this client does not know, or no origin at all: the server
  /// leaves it out for a job written before backend#971.
  unknown;

  /// Resolves the backend's enum name, degrading to [unknown] for a name this
  /// client does not know rather than failing the whole batch.
  static ImportJobOrigin fromWire(String name) => switch (name) {
    'Requested' => ImportJobOrigin.requested,
    'ChosenExpansion' => ImportJobOrigin.chosenExpansion,
    'AddedBaseGame' => ImportJobOrigin.addedBaseGame,
    _ => ImportJobOrigin.unknown,
  };
}

/// One game an import asks for: the server's `ImportGameDto`.
@freezed
abstract class ImportGame with _$ImportGame {
  const factory ImportGame({
    /// The DataGateway to import the game from.
    required String gatewayId,

    /// The game's id at [gatewayId].
    required String externalId,

    /// The expansions imported with the game, by their ids at [gatewayId].
    @Default(<String>[]) List<String> expansionExternalIds,
  }) = _ImportGame;
}

/// The job that imports one game a start asked for: `ImportGameJobDto`.
@freezed
abstract class ImportGameJob with _$ImportGameJob {
  const factory ImportGameJob({
    required String gatewayId,
    required String externalId,

    /// The game's jobId in the batch.
    required String jobId,
  }) = _ImportGameJob;
}

/// What `POST /games/import` answers once the import is queued: the batch to
/// poll, and the requested games' jobs.
@freezed
abstract class GameImportReceipt with _$GameImportReceipt {
  const factory GameImportReceipt({
    required String batchId,

    /// The id the import was started with, as the server echoes it.
    required String correlationId,

    /// One for each game asked for, in the order asked. A game listed twice
    /// is merged, so this can be shorter than the request.
    required List<ImportGameJob> jobs,
  }) = _GameImportReceipt;
}

/// One platform game an import created or found for its game.
@freezed
abstract class ImportPlatformGame with _$ImportPlatformGame {
  const factory ImportPlatformGame({
    required String platformId,
    required String platformGameId,
  }) = _ImportPlatformGame;
}

/// One job of an import batch: a requested game's, an expansion chosen with
/// one, or a base game the server added (backend#971).
@freezed
abstract class ImportJob with _$ImportJob {
  const factory ImportJob({
    required String jobId,
    required ImportJobStatus status,

    /// Why the job is in the batch. The [ImportJobOrigin.requested] job
    /// decides the import's outcome: its game opens, or its failure is
    /// reported. The batch's other jobs decide when it ends: not until none
    /// of them is pending or running.
    required ImportJobOrigin origin,

    /// The DataGateway the game is imported from. With [externalId] it names
    /// one game of the batch.
    required String gatewayId,

    /// The game's id at its DataGateway.
    required String externalId,

    /// The job this one hangs off: the requested job's id on a chosen
    /// expansion or an added base game, absent on the requested job itself.
    String? parentJobId,

    /// The game's id on this server, once the job has completed.
    String? gameId,

    /// The game's title, once the job has completed.
    String? gameTitle,

    /// The platform games the import created or found, once the job has
    /// completed. Read but unused: see the library doc.
    @Default(<ImportPlatformGame>[]) List<ImportPlatformGame> platformGames,

    /// Why the job failed, once it has.
    ImportErrorCode? errorCode,

    /// The expansions chosen with a requested game, by External ID. Empty on
    /// every other job.
    @Default(<String>[]) List<String> requestedExpansions,
  }) = _ImportJob;
}

/// One import batch as `GET /games/import/:batchId` reports it: the requested
/// games' jobs first, not in the order asked, then any others'.
@freezed
abstract class ImportBatch with _$ImportBatch {
  const factory ImportBatch({
    required String batchId,
    required String correlationId,
    required ImportBatchStatus status,
    required List<ImportJob> jobs,
  }) = _ImportBatch;
  const ImportBatch._();

  /// The first job the import asked for, wherever it is listed; null when no
  /// job reads as requested. A batch can hold several requested jobs, and
  /// this returns the first of them.
  ImportJob? get requestedJob =>
      jobs.where((job) => job.origin == ImportJobOrigin.requested).firstOrNull;
}
