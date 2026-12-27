import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/src/sync/send_queued_ops.dart';
import 'package:interfaces/sync.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

class _MockSyncOperationSender extends Mock implements SyncOperationSender {}

const _op = AddToCollectionOperation(
  localId: 'gc_1',
  platformGameId: 'pg_1',
  medium: 'Physical',
);

const _first = QuotaRefusal(resource: 'first_limit');
const _second = QuotaRefusal(resource: 'second_limit');

SyncParked _parked([QuotaRefusal? quota]) => SyncParked(
  GameCollectionRemotePermanentException(
    'refused',
    statusCode: quota == null ? 400 : 402,
    quota: quota,
  ),
);

void main() {
  setUpAll(() => registerFallbackValue(_op));

  group('sendEachNow', () {
    Future<({CollectionSync sync, QuotaRefusal? quota})> send(
      List<SyncDelivery> deliveries,
    ) {
      final sender = _MockSyncOperationSender();
      final left = [...deliveries];
      when(() => sender.deliver(any(), any()))
          .thenAnswer((_) async => left.removeAt(0));
      return sender.sendEachNow(
        [
          for (final (index, _) in deliveries.indexed)
            (syncQueueId: 'sq_$index', operation: _op),
        ],
        onClaimFailed: (error, stackTrace) => fail('$error'),
      );
    }

    test('a change a limit refused says which (#1498)', () async {
      expect(
        await send([const SyncDelivered(), _parked(_first)]),
        (sync: CollectionSync.refused, quota: _first),
      );
    });

    test('the limit is the first refusal that has one', () async {
      expect(
        await send([_parked(), _parked(_first), _parked(_second)]),
        (sync: CollectionSync.refused, quota: _first),
      );
    });

    test('a refusal by no limit has none', () async {
      expect(
        await send([const SyncDelivered(), _parked()]),
        (sync: CollectionSync.refused, quota: null),
      );
    });

    test('a change that landed has none', () async {
      expect(
        await send([const SyncDelivered()]),
        (sync: CollectionSync.synced, quota: null),
      );
    });
  });
}
