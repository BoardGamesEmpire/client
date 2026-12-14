import 'package:logging/logging.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';
import 'package:test/test.dart';

const _loggerName = 'bge.session_check.test';

void main() {
  final logger = BgeLogger(_loggerName);

  /// This suite's log records, captured off [Logger.root] (delivery is
  /// synchronous), with the root level restored afterwards.
  List<LogRecord> captureLogs() {
    final records = <LogRecord>[];
    final previous = Logger.root.level;
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord.listen((r) {
      if (r.loggerName == _loggerName) records.add(r);
    });
    addTearDown(() async {
      await sub.cancel();
      Logger.root.level = previous;
    });
    return records;
  }

  test('no confirmSession is a yes, and logs nothing', () async {
    final records = captureLogs();

    final confirmed = await sessionConfirmed(
      null,
      logger: logger,
      stopped: 'X',
    );

    expect(confirmed, isTrue);
    expect(records, isEmpty);
  });

  test('a yes is a yes, and logs nothing', () async {
    final records = captureLogs();

    final confirmed = await sessionConfirmed(
      () async => true,
      logger: logger,
      stopped: 'X',
    );

    expect(confirmed, isTrue);
    expect(records, isEmpty);
  });

  test('a no is logged at info, saying what it stopped', () async {
    final records = captureLogs();

    final confirmed = await sessionConfirmed(
      () async => false,
      logger: logger,
      stopped: 'Lineup add not sent',
      context: {'page': 2},
    );

    expect(confirmed, isFalse);
    expect(records, hasLength(1));
    final record = records.single;
    expect(record.level, Level.INFO);
    expect(
      record.message,
      "Lineup add not sent: the session could not be confirmed as this user's",
    );
    expect((record.object! as ContextLogMessage).context, {'page': 2});
  });

  test('a throw is a no, logged at warning with its error', () async {
    final records = captureLogs();

    final confirmed = await sessionConfirmed(
      () async => throw StateError('boom'),
      logger: logger,
      stopped: 'Lineup add not sent',
    );

    expect(confirmed, isFalse);
    expect(records, hasLength(1));
    final record = records.single;
    expect(record.level, Level.WARNING);
    expect(
      record.message,
      'Lineup add not sent: the session could not be checked',
    );
    expect(record.error, isA<StateError>());
    expect(record.stackTrace, isNotNull);
  });
}
