import 'package:observability/observability.dart';

/// One line a [RecordingLogger] was asked to log.
typedef LoggedLine = ({String level, String message, Object? error});

/// A [BgeLogger] that keeps what it is asked to log, for a test to read.
class RecordingLogger implements BgeLogger {
  final List<LoggedLine> lines = [];

  @override
  String get name => 'recording';

  void _add(String level, String message, Object? error) =>
      lines.add((level: level, message: message, error: error));

  @override
  void verbose(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => _add('verbose', message, error);

  @override
  void debug(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => _add('debug', message, error);

  @override
  void info(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => _add('info', message, error);

  @override
  void warn(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => _add('warn', message, error);

  @override
  void error(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => _add('error', message, error);
}
