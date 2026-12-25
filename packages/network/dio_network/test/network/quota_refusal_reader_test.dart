import 'dart:convert';

import 'package:dio_network/src/network/quota_refusal_reader.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

String _envelope(int status, [Map<String, Object?> fields = const {}]) =>
    jsonEncode({
      'statusCode': status,
      'error': 'Payment Required',
      'message': 'translated',
      'code': QuotaRefusal.code,
      ...fields,
    });

RemoteRefusal _refusal(int status, Object? body, {bool fromApi = true}) =>
    RemoteRefusal(
      status: status,
      fromApi: fromApi,
      body: body,
      message: 'refused',
      cause: null,
    );

const _fields = <String, Object?>{
  'resource': 'event_invite_daily_count',
  'scope': 'User',
  'limit': '50',
};

QuotaRefusal _quota(int? limit) => QuotaRefusal(
  resource: QuotaRefusal.eventInvites,
  scope: QuotaRefusal.scopeUser,
  limit: limit,
);

QuotaRefusal? _read(Map<String, Object?> fields) =>
    readQuotaRefusal(_refusal(402, _envelope(402, fields)));

void main() {
  group('readQuotaRefusal', () {
    test('reads the resource, the scope and a limit sent as a string', () {
      expect(_read(_fields), _quota(50));
    });

    test('reads a limit sent as a number', () {
      expect(_read({..._fields, 'limit': 50}), _quota(50));
    });

    test('a limit that is not a count is none, and the rest is kept', () {
      for (final limit in ['lots', '-5', -1, '0x1F', 1.5, true]) {
        expect(
          _read({..._fields, 'limit': limit}),
          _quota(null),
          reason: '$limit',
        );
      }
    });

    test('a limit of zero is a limit', () {
      expect(_read({..._fields, 'limit': '0'}), _quota(0));
    });

    test('a 402 naming nothing is still a limit', () {
      expect(_read(const {}), const QuotaRefusal());
    });

    test('fields of another type are none', () {
      expect(
        _read({'resource': 7, 'scope': null, 'limit': null}),
        const QuotaRefusal(),
      );
    });

    test("a 402 that is not the API's is not a limit", () {
      expect(
        readQuotaRefusal(_refusal(402, null, fromApi: false)),
        isNull,
      );
    });

    test('no other status is a limit', () {
      expect(readQuotaRefusal(_refusal(403, _envelope(403, _fields))), isNull);
    });
  });
}
