import 'package:interfaces/repositories.dart';

/// The queue entry id of each outstanding create, by the local id
/// [localIdOf] reads from its payload (#599).
///
/// Outstanding is [SyncQueueRepository.getOutstandingEntries]'s: a create
/// waiting on a retry and a stuck one count, a completed one doesn't.
///
/// [localIdOf] is the op type's own `localIdOf`, which reads the id and no
/// more, and answers null for every other op. So a create a newer build
/// queued, with a field this one can't read, counts too. This build can't send
/// it, so only the server's copy can end it here.
///
/// Read inside the transaction that settles one, so an entry another tab
/// completes or discards can't change between this read and the settle.
Future<Map<String, String>> outstandingCreates(
  SyncQueueRepository queue, {
  required String? Function(String payload) localIdOf,
}) async => {
  for (final entry in await queue.getOutstandingEntries())
    ?localIdOf(entry.payload): entry.id,
};
