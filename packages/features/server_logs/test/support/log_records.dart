import 'package:server_logs/server_logs.dart';

/// When [sampleRecord] was logged, in local time.
final DateTime sampleTime = DateTime(2026, 12, 31, 14, 32, 7, 418);

/// The fields of a request that failed, as the server sends them.
const Map<String, Object?> sampleFields = {
  'context': 'ImportService',
  'req': {'id': 'r1', 'method': 'POST', 'url': '/api/games/import'},
  'res': {'statusCode': 503},
  'responseTime': 5012.4,
  'err': {
    'type': 'ConnectTimeoutError',
    'message': 'timed out after 5000 ms',
    'stack': 'ConnectTimeoutError: timed out\n    at connect (net.js:1:2)',
  },
  'trace_id': '4bf92f3577b34da6',
  'gatewayId': 'cm3',
};

/// A record, by default a failed request with every part a record can have.
ServerLogRecord sampleRecord({
  ServerLogLevel level = ServerLogLevel.error,
  String processRole = 'api',
  String instance = '3f2a',
  DateTime? time,
  String? message = 'Could not reach the DataGateway',
  Map<String, Object?> fields = sampleFields,
  bool truncated = false,
}) => ServerLogRecord(
  level: level,
  processRole: processRole,
  instance: instance,
  time: time ?? sampleTime,
  message: message,
  fields: fields,
  truncated: truncated,
);
