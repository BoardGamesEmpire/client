import 'package:equatable/equatable.dart';
import 'package:server_logs/src/feed/server_log_entry.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// Whether the page is watching the logs.
enum ServerLogsStanding {
  watching,

  /// The server doesn't let this caller follow its logs. Nothing is held.
  denied,

  /// The server stopped a level for another reason. What came before is kept,
  /// and nothing new comes until the reader tries again.
  failed,
}

/// How the levels followed stand with the server.
enum ServerLogsConnection {
  /// None has joined yet.
  connecting,

  live,

  /// At least one is down, and tries again by itself.
  interrupted,
}

/// How many records came since the last time this was read out.
final class ServerLogsSummary extends Equatable {
  const ServerLogsSummary({required this.count, required this.waiting});

  final int count;

  /// Whether they wait to be shown, as the list was held when they came.
  final bool waiting;

  @override
  List<Object?> get props => [count, waiting];
}

/// What the server logs page shows (#1527).
final class ServerLogsState extends Equatable {
  const ServerLogsState({
    required this.levels,
    required this.roles,
    this.standing = ServerLogsStanding.watching,
    this.connection = ServerLogsConnection.connecting,
    this.retrying = false,
    this.hiddenRoles = const {},
    this.paused = false,
    this.announces = true,
    this.entries = const [],
    this.holdsAny = false,
    this.waiting = 0,
    this.notesWait = false,
    this.letGo = 0,
    this.summary,
  });

  final ServerLogsStanding standing;
  final ServerLogsConnection connection;

  /// Whether a try the reader asked for is under way: of the connection, or of
  /// following again after a failure, until the server answers it.
  final bool retrying;

  /// The levels chosen.
  final Set<ServerLogLevel> levels;

  /// The process roles there are to choose from, by the server's names.
  final List<String> roles;

  /// The ones whose records are hidden.
  final Set<String> hiddenRoles;

  /// Whether the reader holds the list by hand.
  final bool paused;

  /// Whether new records are read out.
  final bool announces;

  /// The list as the filters leave it, newest first.
  final List<ServerLogEntry> entries;

  /// Whether the list holds anything, whatever the filters.
  final bool holdsAny;

  /// How many records wait that the filters let through.
  final int waiting;

  /// Whether a note that records are missing waits that they let through.
  final bool notesWait;

  /// How many waiting records were let go to make room, whatever the filters.
  /// Zero once the rest are in the list, which then says it itself.
  final int letGo;

  /// What to read out now. Null between two, so that the same words are heard
  /// again.
  final ServerLogsSummary? summary;

  @override
  List<Object?> get props => [
    standing,
    connection,
    retrying,
    levels,
    roles,
    hiddenRoles,
    paused,
    announces,
    entries,
    holdsAny,
    waiting,
    notesWait,
    letGo,
    summary,
  ];

  /// Leaves the records out: they hold what people did.
  @override
  String toString() =>
      'ServerLogsState(${standing.name}, ${connection.name}, '
      '${entries.length} entries, $waiting waiting)';
}
