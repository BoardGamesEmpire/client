import 'package:events/events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';

class _MockSyncQueueRepository extends Mock implements SyncQueueRepository {}

/// Pins which queue entries the create form opens filled from (#590).
void main() {
  const draft = EventDraft(
    title: 'Game night',
    inviteUserIds: ['u_1'],
    inviteeNames: {'u_1': 'Ana B'},
  );
  const create = CreateEventOperation(localId: 'ev_local_1', draft: draft);
  const refusal = SyncRefusal(status: 404, inviteeId: 'u_1');

  late _MockSyncQueueRepository queue;

  /// An entry the server refused, unless a case says otherwise, so that each
  /// is turned away for its own reason.
  SyncQueueEntry entry(
    String payload, {
    SyncStatus status = SyncStatus.failed,
    int retryCount = SyncQueueEntry.maxRetries,
    SyncRefusal? refusal = refusal,
  }) => SyncQueueEntry(
    id: 'q1',
    payload: payload,
    createdAt: DateTime.utc(2026, 11),
    status: status,
    retryCount: retryCount,
    refusal: refusal,
  );

  void holds(SyncQueueEntry? held) =>
      when(() => queue.getEntry('q1')).thenAnswer((_) async => held);

  setUp(() => queue = _MockSyncQueueRepository());

  test('a parked event create is read with its draft and reason', () async {
    holds(entry(create.serialized));

    final read = await readParkedEventCreate(queue, 'q1');

    expect(read!.syncQueueId, 'q1');
    expect(read.localId, 'ev_local_1');
    expect(read.draft, draft);
    expect(read.refusal, refusal);
  });

  // A create is counted once its first send leaves it queued, and not when
  // that send is refused (#976).
  for (final (name, operation, firstSend, counted) in [
    ('refused on its first send was not counted', create, true, false),
    ('refused on a later send was counted', create, false, true),
    (
      'refused on its first send, but in place of one counted, was counted',
      const CreateEventOperation(
        localId: 'ev_local_1',
        draft: draft,
        counted: true,
      ),
      true,
      true,
    ),
  ]) {
    test('a create $name', () async {
      holds(
        entry(
          operation.serialized,
          refusal: SyncRefusal(status: 403, firstSend: firstSend),
        ),
      );

      expect((await readParkedEventCreate(queue, 'q1'))!.counted, counted);
    });
  }

  for (final (name, held) in <(String, SyncQueueEntry?)>[
    ('an id the queue does not hold', null),
    // Its retries ran out: the server may have it already, and a create
    // under another local id would be a second event.
    (
      'an event create with no refusal on record',
      entry(create.serialized, refusal: null),
    ),
    (
      'an entry still pending',
      entry(create.serialized, status: SyncStatus.pending, retryCount: 0),
    ),
    (
      'an entry a retry may still send',
      entry(create.serialized, retryCount: 1),
    ),
    (
      'an entry already sent',
      entry(create.serialized, status: SyncStatus.completed),
    ),
    (
      'a household create',
      entry(
        const CreateHouseholdOperation(
          localId: 'h_local_1',
          name: 'Home',
        ).serialized,
      ),
    ),
    ('a payload that is not JSON', entry('not json')),
    ('an op this build has no type for', entry('{"type":"later_op"}')),
    (
      'an event create with a field this build cannot read',
      entry('{"type":"create_event","local_id":"ev_local_1"}'),
    ),
  ]) {
    test('$name is not read', () async {
      holds(held);

      expect(await readParkedEventCreate(queue, 'q1'), isNull);
    });
  }

  test('a queue that cannot be read throws', () async {
    when(() => queue.getEntry('q1')).thenThrow(StateError('database locked'));

    await expectLater(
      readParkedEventCreate(queue, 'q1'),
      throwsStateError,
    );
  });
}
