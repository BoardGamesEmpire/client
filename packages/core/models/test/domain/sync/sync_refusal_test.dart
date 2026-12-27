import 'dart:convert';

import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('SyncRefusal', () {
    const full = SyncRefusal(
      status: 402,
      code: 'QUOTA_EXCEEDED',
      quota: QuotaRefusal(
        resource: 'event_invite_daily_count',
        scope: 'User',
        limit: 3,
      ),
      inviteeId: 'user-2',
    );

    test('encodes under the keys the queue stores, leaving out nulls', () {
      expect(jsonDecode(full.encode()), {
        'status': 402,
        'code': 'QUOTA_EXCEEDED',
        'resource': 'event_invite_daily_count',
        'scope': 'User',
        'limit': 3,
        'invitee_id': 'user-2',
      });
      expect(jsonDecode(const SyncRefusal(status: 403).encode()), {
        'status': 403,
      });
    });

    test('reads back every field', () {
      expect(SyncRefusal.decode(full.encode()), full);
    });

    test('reads back a status alone', () {
      const refusal = SyncRefusal(status: 403);

      expect(SyncRefusal.decode(refusal.encode()), refusal);
    });

    test('reads back a limit that named nothing as a limit', () {
      const refusal = SyncRefusal(
        status: 402,
        code: 'QUOTA_EXCEEDED',
        quota: QuotaRefusal(),
      );

      expect(SyncRefusal.decode(refusal.encode()), refusal);
    });

    test('stores a limit that named nothing as one, though it came with no '
        'code', () {
      const refusal = SyncRefusal(status: 402, quota: QuotaRefusal());

      expect(
        SyncRefusal.decode(refusal.encode())?.quota,
        const QuotaRefusal(),
      );
    });

    test('reads a limit below 0 as absent', () {
      expect(
        SyncRefusal.decode('{"resource":"r","limit":-1}')?.quota,
        const QuotaRefusal(resource: 'r'),
      );
      expect(SyncRefusal.decode('{"limit":0}')?.quota?.limit, 0);
    });

    test('reads back that it was the first send', () {
      const refusal = SyncRefusal(status: 403, firstSend: true);

      expect(SyncRefusal.decode(refusal.encode()), refusal);
      expect(SyncRefusal.decode('{"status":403}')?.firstSend, isFalse);
      // It is no reason on its own.
      expect(SyncRefusal.decode('{"first_send":true}'), isNull);
    });

    for (final field in ['"resource":"r"', '"scope":"User"', '"limit":2']) {
      test('reads a limit from $field alone', () {
        expect(SyncRefusal.decode('{$field}')?.quota, isNotNull);
      });
    }

    test('does not take a status of 402 alone for a limit', () {
      final refusal = SyncRefusal.decode('{"status":402}');

      expect(refusal?.status, 402);
      expect(refusal?.quota, isNull);
    });

    for (final text in [
      null,
      '',
      'not json',
      '[]',
      '"text"',
      '{}',
      '{"future": 1}',
      '{"status":"x"}',
    ]) {
      test('reads nothing from $text', () {
        expect(SyncRefusal.decode(text), isNull);
      });
    }

    test('reads a field of the wrong type as absent', () {
      expect(
        SyncRefusal.decode('{"status":402,"limit":"x"}'),
        const SyncRefusal(status: 402),
      );
      expect(
        SyncRefusal.decode(
          '{"status":1.5,"code":7,"resource":[],"scope":{},"limit":true,'
          '"invitee_id":"user-2"}',
        ),
        const SyncRefusal(inviteeId: 'user-2'),
      );
    });

    test("toString leaves out the invitee's id", () {
      expect('$full', isNot(contains('user-2')));
      expect('$full', contains('402'));
    });
  });
}
