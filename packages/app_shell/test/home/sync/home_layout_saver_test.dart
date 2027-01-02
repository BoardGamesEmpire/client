import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';

/// A sender whose deliveries do what [onDeliver] does.
class _FakeSender extends Fake implements SyncOperationSender {
  _FakeSender(this.onDeliver);

  final SyncDelivery Function() onDeliver;
  final sent = <(String, SyncOperation)>[];

  @override
  Future<SyncDelivery> deliver(String entryId, SyncOperation operation) async {
    sent.add((entryId, operation));
    return onDeliver();
  }
}

/// Sending a home layout change right after it is queued (#1371). Whatever
/// goes wrong, the change is in the queue already, so nothing escapes.
void main() {
  final queued = (
    entryId: 'q1',
    operation: SaveHomeLayoutOperation(
      HomeLayout(const [HomeLayoutEntry('core.stats')]),
    ),
  );

  test('sends the change through the sender there is by then', () async {
    SyncOperationSender? current;
    final saver = HomeLayoutSaver(() => current);
    final sender = _FakeSender(SyncDelivered.new);
    current = sender;

    await saver.send(queued);

    expect(sender.sent, [(queued.entryId, queued.operation)]);
  });

  test('leaves it queued with no sender', () async {
    await expectLater(HomeLayoutSaver(() => null).send(queued), completes);
  });

  test('throws nothing when the send cannot start, or the session has '
      'ended', () async {
    final sender = _FakeSender(() => throw StateError('the queue is closed'));
    await expectLater(HomeLayoutSaver(() => sender).send(queued), completes);
    expect(sender.sent, hasLength(1));

    await expectLater(
      HomeLayoutSaver(() => throw StateError('no scope')).send(queued),
      completes,
    );
  });
}
