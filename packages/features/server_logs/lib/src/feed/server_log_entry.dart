import 'package:server_logs/src/wire/server_log_frame.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// One line of the server logs list (#1527): a record, or a note that some
/// are missing.
///
/// Compared by identity.
sealed class ServerLogEntry {
  const ServerLogEntry(this.id);

  /// Its own among every entry the buffer has held, for keying its row.
  final int id;
}

/// A line the server logged.
final class ServerLogRecordEntry extends ServerLogEntry {
  const ServerLogRecordEntry(super.id, this.record);

  final ServerLogRecord record;
}

/// Records the server left out, as more were logged than it sends.
final class ServerLogDroppedEntry extends ServerLogEntry {
  const ServerLogDroppedEntry(
    super.id, {
    required this.level,
    required this.processRole,
    required this.count,
  });

  final ServerLogLevel level;
  final String processRole;
  final int count;
}

/// Where records weren't followed for a while, so that some may be missing.
final class ServerLogGapEntry extends ServerLogEntry {
  const ServerLogGapEntry(super.id, {this.level});

  /// The level the reader had turned off, or null where the connection was
  /// lost, which is about them all.
  final ServerLogLevel? level;
}

/// Records let go on this device while the list was held, as too many waited.
final class ServerLogSkippedEntry extends ServerLogEntry {
  const ServerLogSkippedEntry(super.id, {required this.count});

  final int count;
}
