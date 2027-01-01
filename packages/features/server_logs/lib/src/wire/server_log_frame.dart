import 'dart:convert';

import 'package:network_interface/network_interface.dart';
import 'package:server_logs/src/record/server_log_details.dart';
import 'package:server_logs/src/record/server_log_text.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// The server's name for a frame of log records.
const String _recordsEvent = 'server-logs:records';

/// The furthest a `DateTime` reaches either side of 1970, in milliseconds.
const int _furthestTime = 8640000000000000;

/// One line a server's process logged (#1527).
///
/// Compared by identity: two lines can be the same in every part, and each is
/// its own.
final class ServerLogRecord {
  ServerLogRecord({
    required this.level,
    required this.processRole,
    required this.instance,
    required this.time,
    required this.message,
    required this.fields,
    required this.truncated,
  });

  final ServerLogLevel level;

  /// The part of the server that logged it, by the server's name for it, such
  /// as `api`. One this app doesn't know is kept as it came.
  final String processRole;

  /// Tells apart the processes of one role. New each time one starts. Empty
  /// when the server didn't say.
  final String instance;

  /// When it was logged, in local time.
  final DateTime time;

  /// Null when the line had no message, or an empty one.
  final String? message;

  /// Everything else in the line, as the server sent it.
  final Map<String, Object?> fields;

  /// Whether the server cut some of the line for its size, or couldn't read
  /// it.
  final bool truncated;

  /// [fields], laid out for reading.
  late final ServerLogDetails details = ServerLogDetails.of(fields);

  late final String _shown = [
    serverLogTime(time),
    if (instance.isNotEmpty) instance,
    ?message,
    ?details.context,
    ?details.error?.text,
    ?details.error?.stack,
    ?details.request,
    ?details.traceId,
    if (details.rest.isNotEmpty) serverLogJson(details.rest),
  ].join('\n').toLowerCase();

  /// Whether the text the page shows of it holds [needle], which is already
  /// in lower case. The page's own labels don't count, so a search for
  /// "request" finds what was said about one and not every record with one.
  /// Nor does the process role, which the page filters by on its own.
  bool matches(String needle) => needle.isEmpty || _shown.contains(needle);

  /// Names no message and no field: a server's logs hold what people did.
  @override
  String toString() => 'ServerLogRecord(${level.name}, $processRole)';
}

/// What one process logged at one level since its last frame.
final class ServerLogFrame {
  const ServerLogFrame({
    required this.level,
    required this.processRole,
    required this.instance,
    required this.dropped,
    required this.records,
  });

  final ServerLogLevel level;
  final String processRole;
  final String instance;

  /// How many records the server left out. There can be some with [records]
  /// empty.
  final int dropped;

  /// In the order they were logged.
  final List<ServerLogRecord> records;

  @override
  String toString() =>
      'ServerLogFrame(${level.name}, $processRole, ${records.length} records, '
      '$dropped dropped)';
}

/// Reads [frame] as log records at [level], the level whose live topic it
/// came on. Null when it is another event, or doesn't say which process role
/// it is from.
///
/// The rest is read as far as it goes, so one odd record costs the page that
/// record and not the frame. A record whose time can't be read is given
/// [receivedAt].
ServerLogFrame? readServerLogFrame(
  LiveTopicFrame frame, {
  required ServerLogLevel level,
  required DateTime receivedAt,
}) {
  final data = frame.data;
  if (frame.event != _recordsEvent || data is! Map) return null;
  final role = data['processRole'];
  if (role is! String) return null;

  final processRole = _wellFormed(role);
  final instance = switch (data['instance']) {
    final String instance => _wellFormed(instance),
    _ => '',
  };
  final dropped = switch (data['dropped']) {
    final int dropped when dropped > 0 => dropped,
    _ => 0,
  };
  final records = data['records'];

  return ServerLogFrame(
    level: level,
    processRole: processRole,
    instance: instance,
    dropped: dropped,
    records: List.unmodifiable([
      if (records is List)
        for (final record in records)
          if (record is Map)
            ServerLogRecord(
              level: level,
              processRole: processRole,
              instance: instance,
              time: _readTime(record['time']) ?? receivedAt,
              message: switch (record['message']) {
                final String message when message.isNotEmpty => _wellFormed(
                  message,
                ),
                _ => null,
              },
              fields: _readFields(record['fields']),
              truncated: record['truncated'] == true,
            ),
    ]),
  );
}

/// Null for anything `DateTime` can't hold: JSON's `1e400` reads as infinity,
/// which has no `toInt`. Both ends are checked, as the `abs` of the lowest
/// `int` is that same negative number.
DateTime? _readTime(Object? time) =>
    time is num &&
        time.isFinite &&
        time >= -_furthestTime &&
        time <= _furthestTime
    ? DateTime.fromMillisecondsSinceEpoch(time.toInt())
    : null;

Map<String, Object?> _readFields(Object? fields) =>
    fields is Map ? _readMap(fields) : const {};

Map<String, Object?> _readMap(Map<Object?, Object?> map) => {
  for (final MapEntry(:key, :value) in map.entries)
    _wellFormed('$key'): _readValue(value),
};

Object? _readValue(Object? value) => switch (value) {
  final String text => _wellFormed(text),
  final Map<Object?, Object?> map => _readMap(map),
  final List<Object?> list => [for (final each in list) _readValue(each)],
  _ => value,
};

/// [text] with U+FFFD for any half of a surrogate pair that lost the other.
/// The server cuts long text by length, which can split an emoji, and Flutter
/// draws none of a text that holds half of one, and reports an error.
String _wellFormed(String text) => text.contains(_surrogate)
    ? utf8.decode(utf8.encode(text), allowMalformed: true)
    : text;

final RegExp _surrogate = RegExp(r'[\uD800-\uDFFF]');
