import 'package:flutter/foundation.dart' show immutable;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// The live topic of the import batch [batchId] (#1131).
String importBatchTopic(String batchId) => 'import:$batchId';

/// What a frame of an import batch's live topic says (#1131).
///
/// A frame carries ids and a status only, and comes in no fixed order: a
/// job's start can arrive after its completion, and the batch's end before
/// the last job's frame.
@immutable
sealed class ImportLiveFrame {
  const ImportLiveFrame();
}

/// A job started, completed or failed.
///
/// The server sends none for a job it cancelled or added to the batch, and
/// doesn't say why one failed.
final class ImportJobFrame extends ImportLiveFrame {
  const ImportJobFrame({
    required this.jobId,
    required this.status,
    this.gameId,
  });

  final String jobId;

  /// Running, completed or failed, by the event's name.
  final ImportJobStatus status;

  /// The game's id on the server, where the frame has one.
  final String? gameId;
}

/// The batch has ended.
final class ImportBatchCompletedFrame extends ImportLiveFrame {
  const ImportBatchCompletedFrame();
}

/// What [frame] says of its batch, or null for any other event, and for a
/// job's frame that names no job.
ImportLiveFrame? importLiveFrame(LiveTopicFrame frame) {
  final ImportJobStatus status;
  switch (frame.event) {
    case 'import:batch-completed':
      return const ImportBatchCompletedFrame();
    case 'import:job-started':
      status = ImportJobStatus.running;
    case 'import:job-completed':
      status = ImportJobStatus.completed;
    case 'import:job-failed':
      status = ImportJobStatus.failed;
    default:
      return null;
  }
  final data = frame.data;
  if (data is! Map) return null;
  final jobId = _id(data['jobId']);
  return jobId == null
      ? null
      : ImportJobFrame(
          jobId: jobId,
          status: status,
          gameId: _id(data['gameId']),
        );
}

String? _id(Object? raw) => raw is String && raw.isNotEmpty ? raw : null;
