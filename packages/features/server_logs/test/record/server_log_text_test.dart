import 'package:flutter_test/flutter_test.dart';
import 'package:server_logs/server_logs.dart';

import '../support/log_records.dart';

/// The offset the machine running the test has at [time], as the text has it.
/// CI's is UTC.
String _offset(DateTime time) {
  final offset = time.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  return '${offset.isNegative ? '-' : '+'}'
      '${'${minutes ~/ 60}'.padLeft(2, '0')}:'
      '${'${minutes % 60}'.padLeft(2, '0')}';
}

void main() {
  test('the clock is 24-hour, to the millisecond', () {
    expect(serverLogClock(sampleTime), '14:32:07.418');
    expect(serverLogClock(DateTime(2026, 1, 2, 3, 4, 5, 6)), '03:04:05.006');
  });

  test('the full time names the day and the offset', () {
    expect(
      serverLogTime(sampleTime),
      '2026-12-31 14:32:07.418 ${_offset(sampleTime)}',
    );
    expect(serverLogTime(DateTime.utc(2026, 1, 2)), endsWith(' +00:00'));
  });

  test('a record as text holds everything in it', () {
    expect(serverLogRecordText(sampleRecord(truncated: true)), '''
2026-12-31 14:32:07.418 ${_offset(sampleTime)} ERROR api (3f2a) ImportService
Could not reach the DataGateway
Error: ConnectTimeoutError: timed out after 5000 ms
Request: POST /api/games/import · 503 · 5012 ms
Trace: 4bf92f3577b34da6
Stack:
ConnectTimeoutError: timed out
    at connect (net.js:1:2)
{
  "req": {
    "id": "r1"
  },
  "gatewayId": "cm3"
}
[cut short by the server]''');
  });

  test('a part that is not there leaves no line', () {
    expect(
      serverLogRecordText(
        sampleRecord(
          level: ServerLogLevel.info,
          processRole: 'worker',
          instance: '',
          message: null,
          fields: const {
            'err': {'stack': 'at connect'},
          },
        ),
      ),
      '''
2026-12-31 14:32:07.418 ${_offset(sampleTime)} INFO worker
(no message)
Stack:
at connect''',
    );
  });

  test('a number JSON cannot write is written as text', () {
    expect(
      serverLogRecordText(sampleRecord(fields: const {'n': double.infinity})),
      contains('"n": "Infinity"'),
    );
  });

  test('records are copied oldest first', () {
    final older = sampleRecord(message: 'older', fields: const {});
    final newer = sampleRecord(
      message: 'newer',
      fields: const {},
      time: sampleTime.add(const Duration(seconds: 1)),
    );

    expect(
      serverLogEntriesText([
        ServerLogRecordEntry(1, newer),
        ServerLogRecordEntry(0, older),
      ]),
      '${serverLogRecordText(older)}\n\n${serverLogRecordText(newer)}',
    );
  });

  test('a copied list says where records are missing', () {
    final record = sampleRecord(fields: const {});

    expect(
      serverLogEntriesText([
        const ServerLogSkippedEntry(4, count: 1),
        const ServerLogSkippedEntry(3, count: 40),
        const ServerLogGapEntry(2),
        const ServerLogGapEntry(5, level: ServerLogLevel.warn),
        const ServerLogDroppedEntry(
          1,
          level: ServerLogLevel.info,
          processRole: 'worker',
          count: 2,
        ),
        ServerLogRecordEntry(0, record),
      ]),
      '''
${serverLogRecordText(record)}

[2 records left out by the server (worker, info)]

[warn was off until here, and some of its records may be missing]

[the connection was lost here, and some records may be missing]

[40 waiting records were let go to make room]

[1 waiting record was let go to make room]''',
    );
  });
}
