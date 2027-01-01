import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:server_logs/server_logs.dart';

void main() {
  final receivedAt = DateTime(2026, 12, 31, 14, 33);
  final loggedAt = DateTime(2026, 12, 31, 14, 32, 7, 418);

  Map<String, Object?> record({Object? message = 'Imported 12 games'}) => {
    'time': loggedAt.millisecondsSinceEpoch,
    'message': message,
    'fields': {'context': 'ImportService'},
    'truncated': false,
  };

  Map<String, Object?> data({
    Object? processRole = 'worker',
    Object? dropped = 0,
    Object? records,
  }) => {
    'level': 'info',
    'processRole': processRole,
    'instance': '3f2a',
    'dropped': dropped,
    'records': records ?? [record()],
  };

  // Through JSON, so the Maps are of the types a socket hands over.
  ServerLogFrame? read(
    Object? data, {
    String event = 'server-logs:records',
    ServerLogLevel level = ServerLogLevel.info,
  }) => readServerLogFrame(
    LiveTopicFrame(event: event, data: jsonDecode(jsonEncode(data))),
    level: level,
    receivedAt: receivedAt,
  );

  test('each level has its own live topic', () {
    expect(ServerLogLevel.values.map(serverLogTopic), [
      'server:logs:trace',
      'server:logs:debug',
      'server:logs:info',
      'server:logs:warn',
      'server:logs:error',
      'server:logs:fatal',
    ]);
  });

  test('reads a whole frame, at the level followed and in local time', () {
    final frame = read(data(dropped: 2), level: ServerLogLevel.warn)!;

    expect(frame.level, ServerLogLevel.warn);
    expect(frame.processRole, 'worker');
    expect(frame.instance, '3f2a');
    expect(frame.dropped, 2);
    final only = frame.records.single;
    expect(only.level, ServerLogLevel.warn);
    expect(only.processRole, 'worker');
    expect(only.instance, '3f2a');
    expect(only.message, 'Imported 12 games');
    expect(only.fields, {'context': 'ImportService'});
    expect(only.truncated, isFalse);
    expect(only.time, loggedAt);
    expect(only.time.isUtc, isFalse);
  });

  test('dropped with no records reads', () {
    final frame = read(data(dropped: 40, records: <Object?>[]))!;

    expect(frame.dropped, 40);
    expect(frame.records, isEmpty);
  });

  test('one bad record is skipped and the rest read', () {
    final frame = read(data(records: [1, null, record()]))!;

    expect(frame.records, hasLength(1));
  });

  test('a record without a message has none, and so does an empty one', () {
    final frame = read(
      data(
        records: [
          record(message: null),
          record(message: ''),
        ],
      ),
    )!;

    expect(frame.records.map((record) => record.message), [null, null]);
  });

  test('a cut record says so', () {
    final frame = read(
      data(
        records: [
          {
            'time': 0,
            'message': null,
            'fields': <String, Object?>{},
            'truncated': true,
          },
        ],
      ),
    )!;

    expect(frame.records.single.truncated, isTrue);
  });

  test('a time that is missing or out of range is the arrival time', () {
    final frame = read(
      data(
        records: [
          {'message': 'none'},
          {'message': 'far', 'time': 9e15},
          {'message': 'text', 'time': 'noon'},
        ],
      ),
    )!;

    expect(frame.records.map((record) => record.time), [
      receivedAt,
      receivedAt,
      receivedAt,
    ]);
  });

  test('a time too large for a number is the arrival time', () {
    // JSON's 1e400 decodes to infinity.
    final frame = readServerLogFrame(
      LiveTopicFrame(
        event: 'server-logs:records',
        data: jsonDecode(
          '{"processRole":"api","records":[{"message":"x","time":1e400}]}',
        ),
      ),
      level: ServerLogLevel.info,
      receivedAt: receivedAt,
    )!;

    expect(frame.records.single.time, receivedAt);
  });

  test('the lowest whole number there is, which has no positive, is the '
      'arrival time too, and costs no other record', () {
    final frame = readServerLogFrame(
      LiveTopicFrame(
        event: 'server-logs:records',
        data: jsonDecode(
          '{"processRole":"api","records":['
          '{"message":"odd","time":-9223372036854775808},'
          '{"message":"fine","time":0}]}',
        ),
      ),
      level: ServerLogLevel.info,
      receivedAt: receivedAt,
    )!;

    expect(frame.records.map((record) => record.time), [
      receivedAt,
      DateTime.fromMillisecondsSinceEpoch(0),
    ]);
  });

  test('what else is missing reads as nothing', () {
    final frame = readServerLogFrame(
      const LiveTopicFrame(
        event: 'server-logs:records',
        data: {
          'processRole': 'api',
          'records': [
            {'message': 'x'},
          ],
        },
      ),
      level: ServerLogLevel.info,
      receivedAt: receivedAt,
    )!;

    expect(frame.instance, '');
    expect(frame.dropped, 0);
    expect(frame.records.single.fields, isEmpty);
    expect(frame.records.single.truncated, isFalse);
    expect(read(data(dropped: -3))!.dropped, 0);
    expect(read(data(records: 'none'))!.records, isEmpty);
  });

  test('half an emoji is marked as missing wherever it is, and a whole one is '
      'kept', () {
    // As the server's cut leaves them.
    final frame = readServerLogFrame(
      const LiveTopicFrame(
        event: 'server-logs:records',
        data: {
          'processRole': 'worker \ud83c',
          'instance': '3f2a \ud83c',
          'dropped': 0,
          'records': [
            {
              'time': 1,
              'message': '\u{1f3b2} \ud83c',
              'fields': {
                'key \udfb2': {
                  'list': ['\u{1f3b2} \udfb2', 7, null],
                },
              },
              'truncated': true,
            },
          ],
        },
      ),
      level: ServerLogLevel.info,
      receivedAt: receivedAt,
    )!;

    expect(frame.processRole, 'worker \ufffd');
    expect(frame.instance, '3f2a \ufffd');
    final record = frame.records.single;
    expect(record.processRole, 'worker \ufffd');
    expect(record.instance, '3f2a \ufffd');
    expect(record.message, '\u{1f3b2} \ufffd');
    expect(record.fields, {
      'key \ufffd': {
        'list': ['\u{1f3b2} \ufffd', 7, null],
      },
    });
  });

  test('a process role this app does not know is kept as it is', () {
    expect(read(data(processRole: 'plugin-host'))!.processRole, 'plugin-host');
  });

  test('anything else is no frame', () {
    expect(read(data(), event: 'game:changed'), isNull);
    expect(read(null), isNull);
    expect(read('records'), isNull);
    expect(read(data(processRole: null)), isNull);
  });

  test('neither toString holds a message or a field', () {
    final frame = read(data())!;

    for (final text in ['$frame', '${frame.records.single}']) {
      expect(text, isNot(contains('Imported')));
      expect(text, isNot(contains('ImportService')));
    }
  });
}
