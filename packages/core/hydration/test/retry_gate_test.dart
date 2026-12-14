import 'dart:async';

import 'package:hydration/hydration.dart';
import 'package:logging/logging.dart';
import 'package:observability/observability.dart';
import 'package:test/test.dart';

const _loggerName = 'bge.hydration.retry_gate.test';
const _escaped = 'Thing refresh escaped its own error handling';

void main() {
  late RetryGate gate;

  setUp(
    () => gate = RetryGate(logger: BgeLogger(_loggerName), escaped: _escaped),
  );

  /// This suite's log records, captured off [Logger.root] as
  /// `hydrate_pass_test.dart` does, with the root level restored afterwards.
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

  test("running is set before the retry's first await, and cleared as it "
      'ends', () async {
    final held = Completer<void>();
    var runningInside = false;

    final ended = gate.run(() async {
      runningInside = gate.running;
      await held.future;
    });

    expect(runningInside, isTrue);
    expect(gate.running, isTrue);

    held.complete();
    await ended;
    expect(gate.running, isFalse);
  });

  test('inFlight is the running retry, and null after', () async {
    final held = Completer<void>();
    expect(gate.inFlight, isNull);

    final ended = gate.run(() => held.future);
    final waiting = gate.inFlight;
    expect(waiting, isNotNull);

    var waitedDone = false;
    unawaited(waiting!.then((_) => waitedDone = true));
    await pumpEventQueue();
    expect(waitedDone, isFalse);

    held.complete();
    await ended;
    await pumpEventQueue();
    expect(waitedDone, isTrue);
    expect(gate.inFlight, isNull);
  });

  test('a second run while one is running throws, and leaves the first '
      'in charge', () async {
    final held = Completer<void>();
    var secondRan = false;

    final ended = gate.run(() => held.future);
    final waiting = gate.inFlight;

    expect(
      () => gate.run(() async => secondRan = true),
      throwsA(isA<StateError>()),
    );
    expect(secondRan, isFalse);
    expect(gate.running, isTrue);
    expect(gate.inFlight, same(waiting));

    held.complete();
    await ended;
    expect(gate.running, isFalse);
  });

  test('a retry that throws is logged once at warning as escaped, and run '
      'completes normally', () async {
    final records = captureLogs();

    await gate.run(() async => throw StateError('boom'));

    expect(records, hasLength(1));
    expect(records.single.level, Level.WARNING);
    expect(records.single.message, _escaped);
    expect(records.single.error, isA<StateError>());
    expect(gate.running, isFalse);
  });

  test('a waiter on a retry that throws sees no error', () async {
    final held = Completer<void>();
    final ended = gate.run(() async {
      await held.future;
      throw StateError('boom');
    });
    final waiting = gate.inFlight!;

    held.complete();
    await ended;
    await expectLater(waiting, completes);
  });

  test('a retry that throws before it returns still reads as running until '
      'run has returned', () async {
    final records = captureLogs();

    final ended = gate.run(() => throw StateError('boom'));

    expect(gate.running, isTrue);
    await ended;
    expect(gate.running, isFalse);
    expect(records, hasLength(1));
  });
}
