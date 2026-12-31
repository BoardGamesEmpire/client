import 'package:server_logs/src/record/server_log_details.dart';
import 'package:server_logs/src/wire/server_log_frame.dart';

String _digits(int value, int width) => '$value'.padLeft(width, '0');

/// [time] of day to the millisecond, such as `14:32:07.418`. Always 24-hour,
/// as a server's logs are.
String serverLogClock(DateTime time) =>
    '${_digits(time.hour, 2)}:${_digits(time.minute, 2)}:'
    '${_digits(time.second, 2)}.${_digits(time.millisecond, 3)}';

/// The whole of [time], such as `2026-12-31 14:32:07.418 -08:00`. The offset
/// is in it because a copied record is read by someone somewhere else.
String serverLogTime(DateTime time) {
  final offset = time.timeZoneOffset;
  final minutes = offset.inMinutes.abs();

  return '${_digits(time.year, 4)}-${_digits(time.month, 2)}-'
      '${_digits(time.day, 2)} ${serverLogClock(time)} '
      '${offset.isNegative ? '-' : '+'}'
      '${_digits(minutes ~/ 60, 2)}:${_digits(minutes % 60, 2)}';
}

/// All of [record] as plain text, for pasting into an issue. English whatever
/// the app's language, as the server's own lines are (#1527).
String serverLogRecordText(ServerLogRecord record) {
  final ServerLogDetails(:context, :error, :request, :traceId, :rest) =
      record.details;

  return [
    [
      serverLogTime(record.time),
      record.level.name.toUpperCase(),
      record.processRole,
      if (record.instance.isNotEmpty) '(${record.instance})',
      ?context,
    ].join(' '),
    record.message ?? '(no message)',
    if (error?.text case final text?) 'Error: $text',
    if (request != null) 'Request: $request',
    if (traceId != null) 'Trace: $traceId',
    if (error?.stack case final stack?) 'Stack:\n$stack',
    if (rest.isNotEmpty) serverLogJson(rest),
    if (record.truncated) '[cut short by the server]',
  ].join('\n');
}

/// The records of [newestFirst] as text, oldest first, as a log file has
/// them.
String serverLogEntriesText(Iterable<ServerLogRecord> newestFirst) =>
    newestFirst.toList().reversed.map(serverLogRecordText).join('\n\n');
