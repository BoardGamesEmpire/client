import 'package:equatable/equatable.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// Events of `ServerLogsBloc`, which has some of its own besides these.
abstract class ServerLogsEvent extends Equatable {
  const ServerLogsEvent();

  @override
  List<Object?> get props => [];
}

/// The page opened: follow the levels it starts with.
final class ServerLogsOpened extends ServerLogsEvent {
  const ServerLogsOpened();
}

/// The reader turned [level] on or off.
final class ServerLogsLevelToggled extends ServerLogsEvent {
  const ServerLogsLevelToggled(this.level);

  final ServerLogLevel level;

  @override
  List<Object?> get props => [level];
}

/// The reader hid the records of the process role [role], or showed them
/// again.
final class ServerLogsRoleToggled extends ServerLogsEvent {
  const ServerLogsRoleToggled(this.role);

  final String role;

  @override
  List<Object?> get props => [role];
}

/// The reader typed [query] in the search field.
final class ServerLogsQueryChanged extends ServerLogsEvent {
  const ServerLogsQueryChanged(this.query);

  final String query;

  @override
  List<Object?> get props => [query];
}

/// The reader paused the list, or let it go on.
final class ServerLogsPauseToggled extends ServerLogsEvent {
  const ServerLogsPauseToggled();
}

/// The reader began or stopped reading somewhere in the list, so that it must
/// or needn't stand still.
final class ServerLogsReadingChanged extends ServerLogsEvent {
  const ServerLogsReadingChanged({required this.reading});

  final bool reading;

  @override
  List<Object?> get props => [reading];
}

/// The reader asked for the records that wait.
final class ServerLogsWaitingShown extends ServerLogsEvent {
  const ServerLogsWaitingShown();
}

/// The reader turned the reading out of new records on or off.
final class ServerLogsAnnounceToggled extends ServerLogsEvent {
  const ServerLogsAnnounceToggled();
}

/// The reader asked to try again.
final class ServerLogsRetried extends ServerLogsEvent {
  const ServerLogsRetried();
}
