import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/src/sync_refusal_of.dart';

const _eventCreate = CreateEventOperation(
  localId: 'ev-local',
  draft: EventDraft(
    title: 'Game night',
    inviteUserIds: ['user-first', 'user-second'],
  ),
);

const _limit = QuotaRefusal(
  resource: QuotaRefusal.eventInvites,
  scope: QuotaRefusal.scopeUser,
  limit: 3,
);

void main() {
  group('syncRefusalOf (#1498)', () {
    test('keeps the limit that refused an event create', () {
      expect(
        syncRefusalOf(
          const EventCreateRefusedException(
            'Event create returned 402',
            statusCode: 402,
            apiMessage: 'You may invite user-first no more',
            quota: _limit,
          ),
          _eventCreate,
        ),
        const SyncRefusal(status: 402, code: 'QUOTA_EXCEEDED', quota: _limit),
      );
    });

    test('keeps a limit that named nothing as a limit', () {
      expect(
        syncRefusalOf(
          const EventCreateRefusedException(
            'Event create returned 402',
            statusCode: 402,
            quota: QuotaRefusal(),
          ),
          _eventCreate,
        ),
        const SyncRefusal(
          status: 402,
          code: 'QUOTA_EXCEEDED',
          quota: QuotaRefusal(),
        ),
      );
    });

    test("does not take a proxy's 402 for a limit", () {
      expect(
        syncRefusalOf(
          const HouseholdRemotePermanentException('refused', statusCode: 402),
          null,
        ),
        const SyncRefusal(status: 402),
      );
    });

    test('keeps the invitee a 404 names, by id', () {
      expect(
        syncRefusalOf(
          const EventCreateRefusedException(
            'Event create returned 404',
            statusCode: 404,
            apiMessage: 'No user with id user-second',
          ),
          _eventCreate,
        ),
        const SyncRefusal(status: 404, inviteeId: 'user-second'),
      );
    });

    test('names no invitee for a 403', () {
      expect(
        syncRefusalOf(
          const EventCreateRefusedException(
            'Event create returned 403',
            statusCode: 403,
            apiMessage: 'user-first refuses your invites',
          ),
          _eventCreate,
        ),
        const SyncRefusal(status: 403),
      );
    });

    test('names no invitee when the operation is not known', () {
      expect(
        syncRefusalOf(
          const EventCreateRefusedException(
            'Event create returned 404',
            statusCode: 404,
            apiMessage: 'No user with id user-second',
          ),
          null,
        ),
        const SyncRefusal(status: 404),
      );
    });

    test("keeps a household's code by its wire name", () {
      expect(
        syncRefusalOf(
          const HouseholdRemotePermanentException(
            'refused',
            statusCode: 400,
            code: HouseholdErrorCode.gamePoolReachWiderThanHousehold,
          ),
          null,
        ),
        const SyncRefusal(
          status: 400,
          code: 'GAME_POOL_REACH_WIDER_THAN_HOUSEHOLD',
        ),
      );
    });

    test("keeps a collection's code by its wire name, or its limit", () {
      expect(
        syncRefusalOf(
          const GameCollectionRemotePermanentException(
            'refused',
            statusCode: 409,
            code: CollectionErrorCode.copyLimitReached,
          ),
          null,
        ),
        const SyncRefusal(
          status: 409,
          code: 'COLLECTION_COPY_LIMIT_REACHED',
        ),
      );
      expect(
        syncRefusalOf(
          const GameCollectionRemotePermanentException(
            'refused',
            statusCode: 402,
            quota: QuotaRefusal(resource: 'collection_entry_count'),
          ),
          null,
        ),
        const SyncRefusal(
          status: 402,
          code: 'QUOTA_EXCEEDED',
          quota: QuotaRefusal(resource: 'collection_entry_count'),
        ),
      );
    });

    test('has nothing to say of an error no server answered', () {
      expect(syncRefusalOf(ArgumentError('reason too long'), null), isNull);
    });
  });
}
