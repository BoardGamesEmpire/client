import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// A queued event create the server refused, as the create form is opened on
/// it (#590).
///
/// Never one whose retries merely ran out. The server may have that event
/// already, after an answer that couldn't be read, or one lost and then
/// nothing but 5xx. Changing it sends a create under a new local id, which
/// would be a second event, where a retry keeps the id and is safe.
final class ParkedEventCreate {
  const ParkedEventCreate({
    required this.syncQueueId,
    required this.localId,
    required this.draft,
    required this.refusal,
    this.counted = false,
  });

  /// Its entry in the sync queue, which the next submit replaces.
  final String syncQueueId;

  /// The id of the local-only event it wrote.
  final String localId;

  /// What the form is filled from.
  final EventDraft draft;

  /// Why the server refused it.
  final SyncRefusal refusal;

  /// Whether it was counted in analytics (#976), so what replaces it must not
  /// be: it was left queued by its first send, which counts it, and refused
  /// on a later one, or it replaced a create that was counted.
  ///
  /// One refused on its first send, tried again from the stuck changes and
  /// refused again reads as counted, though it never was: a try from there
  /// takes the first refusal off the entry.
  final bool counted;
}

/// Null unless [entryId] is stuck, holds an event create this build reads and
/// carries why the server refused it.
///
/// An entry still on its way is not read: a submit could not replace it. Nor
/// is one with no refusal on record, which the server may have created (see
/// [ParkedEventCreate]). A queue that cannot be read throws.
Future<ParkedEventCreate?> readParkedEventCreate(
  SyncQueueRepository queue,
  String entryId,
) async {
  final entry = await queue.getEntry(entryId);
  if (entry == null || !entry.isStuck) return null;
  final refusal = entry.refusal;
  if (refusal == null) return null;

  final SyncOperation operation;
  try {
    operation = entry.operation;
  } on Object {
    // Another build's op, or a damaged one.
    return null;
  }
  if (operation is! CreateEventOperation) return null;

  return ParkedEventCreate(
    syncQueueId: entry.id,
    localId: operation.localId,
    draft: operation.draft,
    refusal: refusal,
    counted: operation.counted || !refusal.firstSend,
  );
}
