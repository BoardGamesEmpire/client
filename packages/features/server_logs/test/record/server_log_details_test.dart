import 'package:flutter_test/flutter_test.dart';
import 'package:server_logs/server_logs.dart';

import '../support/log_records.dart';

void main() {
  group('ServerLogDetails', () {
    test('lays a failed request out, and leaves the rest under its name', () {
      final details = ServerLogDetails.of(sampleFields);

      expect(details.context, 'ImportService');
      expect(
        details.error?.text,
        'ConnectTimeoutError: timed out after 5000 ms',
      );
      expect(details.error?.stack, contains('at connect'));
      expect(details.asked, 'POST /api/games/import');
      expect(details.answered, '503 · 5012 ms');
      expect(details.request, 'POST /api/games/import · 503 · 5012 ms');
      expect(details.traceId, '4bf92f3577b34da6');
      expect(details.rest, {
        'req': {'id': 'r1'},
        'gatewayId': 'cm3',
      });
    });

    test('changes nothing in the fields it is given', () {
      ServerLogDetails.of(sampleFields);

      expect(sampleFields['req'], {
        'id': 'r1',
        'method': 'POST',
        'url': '/api/games/import',
      });
    });

    test('an error says its code after its message', () {
      expect(
        ServerLogDetails.of(const {
          'err': {
            'type': 'Error',
            'message': 'refused',
            'code': 'ECONNREFUSED',
          },
        }).error?.text,
        'Error: refused (ECONNREFUSED)',
      );
      expect(
        ServerLogDetails.of(const {
          'err': {'message': 'refused', 'code': 7},
        }).error?.text,
        'refused (7)',
      );
      expect(
        ServerLogDetails.of(const {
          'err': {'code': 7},
        }).error?.text,
        '7',
      );
    });

    test('an error with only a stack has no text', () {
      final error = ServerLogDetails.of(const {
        'err': {'stack': 'at connect'},
      }).error;

      expect(error?.text, isNull);
      expect(error?.stack, 'at connect');
    });

    test('an error that is not an object stays with the rest', () {
      final details = ServerLogDetails.of(const {'err': 'boom'});

      expect(details.error, isNull);
      expect(details.rest, {'err': 'boom'});
    });

    test('an empty object the server sent stays with the rest', () {
      expect(
        ServerLogDetails.of(const {'err': <String, Object?>{}}).rest,
        {'err': <String, Object?>{}},
      );
    });

    test('a request without its path is no request', () {
      const fields = {
        'req': {'method': 'GET'},
        'res': {'statusCode': 200},
        'responseTime': 3,
      };
      final details = ServerLogDetails.of(fields);

      expect(details.request, isNull);
      expect(details.rest, fields);
    });

    test('a request not answered yet says its method and path', () {
      final details = ServerLogDetails.of(const {
        'req': {'method': 'GET', 'url': '/api/games'},
      });

      expect(details.request, 'GET /api/games');
      expect(details.answered, isNull);
      expect(details.rest, isEmpty);
    });

    test('a field of another type stays with the rest', () {
      const fields = {
        'context': 3,
        'trace_id': ['a'],
        'span_id': 'b7',
      };
      final details = ServerLogDetails.of(fields);

      expect(details.context, isNull);
      expect(details.traceId, isNull);
      expect(details.rest, fields);
    });

    test('an empty text has nothing to show, and stays with the rest', () {
      const fields = {'context': '', 'trace_id': ''};
      final details = ServerLogDetails.of(fields);
      expect(details.context, isNull);
      expect(details.traceId, isNull);
      expect(details.rest, fields);

      final failed = ServerLogDetails.of(const {
        'err': {'type': 'Error', 'message': '', 'stack': '', 'code': ''},
      });
      expect(failed.error?.text, 'Error');
      expect(failed.error?.stack, isNull);
      expect(failed.rest, {
        'err': {'message': '', 'stack': '', 'code': ''},
      });

      const request = {
        'req': {'method': 'GET', 'url': ''},
      };
      expect(ServerLogDetails.of(request).request, isNull);
      expect(ServerLogDetails.of(request).rest, request);
    });

    test('no fields give nothing', () {
      final details = ServerLogDetails.of(const {});

      expect(details.context, isNull);
      expect(details.error, isNull);
      expect(details.request, isNull);
      expect(details.traceId, isNull);
      expect(details.rest, isEmpty);
    });
  });

  group('ServerLogRecord.matches', () {
    test('finds what the page shows of a record, in any case', () {
      final record = sampleRecord();

      for (final needle in [
        'reach the datagateway',
        'importservice',
        'connecttimeouterror',
        'net.js',
        'post /api/games/import · 503',
        '4bf92f',
        '"gatewayid": "cm3"',
        '3f2a',
        '14:32:07.418',
        serverLogTime(sampleTime),
      ]) {
        expect(record.matches(needle), isTrue, reason: needle);
      }
    });

    test('does not find what is not there, nor a label', () {
      final record = sampleRecord();

      // The process role has chips of its own, and "worker" typed here is a
      // search for what was said of one.
      for (final needle in ['cm4', 'null', 'stack:', 'request:', 'api (']) {
        expect(record.matches(needle), isFalse, reason: needle);
      }
      expect(sampleRecord(message: null).matches('null'), isFalse);
    });

    test('everything matches an empty search', () {
      expect(sampleRecord(message: null, fields: const {}).matches(''), isTrue);
    });
  });
}
