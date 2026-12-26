import 'package:game_collection/src/sync/collection_sync.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Sends a change to a collection entry that went out as several ops (#1134).
extension SendQueuedOps on SyncOperationSender {
  /// Sends [queued], every op one write queued for one entry, in that order and
  /// each at once ([SendQueuedOpNow.sendNow]), and returns what became of the
  /// change, with the limit that refused it, when one did: that of the first
  /// refused send that has one (#1498). Never throws.
  ///
  /// Stops at one that was tried and stays queued: it is ahead of the rest,
  /// which would each be held behind it, and the drain sends them after it. So
  /// does one whose claim threw, which is handed to [onClaimFailed]. A queue
  /// disposed with its session would throw for every one of the rest.
  ///
  /// [queued] must not be empty.
  Future<({CollectionSync sync, QuotaRefusal? quota})> sendEachNow(
    List<QueuedCollectionOp> queued, {
    required void Function(Object error, StackTrace stackTrace) onClaimFailed,
  }) async {
    final deliveries = <SyncDelivery>[];
    var claimFailed = false;
    for (final (:syncQueueId, :operation) in queued) {
      final delivery = await sendNow(
        syncQueueId,
        operation,
        onClaimFailed: (error, stackTrace) {
          claimFailed = true;
          onClaimFailed(error, stackTrace);
        },
      );
      deliveries.add(delivery);
      if (delivery is SyncFailed || claimFailed) break;
    }
    return (
      sync: CollectionSync.worstOf(deliveries),
      quota: deliveries
          .whereType<SyncParked>()
          .map((parked) => quotaRefusalOf(parked.error))
          .nonNulls
          .firstOrNull,
    );
  }
}
