import 'package:server_logs/src/feed/server_log_entry.dart';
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

/// The list [newestFirst] as text, oldest first, as a log file has it. A note
/// that some records are missing stays in its place, so that whoever reads the
/// copy knows it too.
String serverLogEntriesText(Iterable<ServerLogEntry> newestFirst) =>
    newestFirst.toList().reversed.map(_entryText).join('\n\n');

String _entryText(ServerLogEntry entry) => switch (entry) {
  ServerLogRecordEntry(:final record) => serverLogRecordText(record),
  ServerLogDroppedEntry(:final level, :final processRole, :final count) =>
    '[${_records(count)} left out by the server ($processRole, ${level.name})]',
  ServerLogGapEntry(:final level?) =>
    '[${level.name} was off until here, and some of its records may be '
        'missing]',
  ServerLogGapEntry() =>
    '[the connection was lost here, and some records may be missing]',
  ServerLogSkippedEntry(count: 1) =>
    '[1 waiting record was let go to make room]',
  ServerLogSkippedEntry(:final count) =>
    '[$count waiting records were let go to make room]',
};

String _records(int count) => count == 1 ? '1 record' : '$count records';
