import 'dart:async';

import 'package:events/src/bloc/session_checked_reads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';

void main() {
  SessionCheckedReads<String> build() => SessionCheckedReads<String>(
    confirmSession: null,
    logger: BgeLogger('bge.events.test.session_checked_reads'),
  );

  group('run', () {
    test('a request made while a read is out runs once after it, the latest '
        'one', () async {
      final reads = build();
      final seen = <String>[];
      final first = Completer<void>();

      Future<void> readOnce(String request) {
        seen.add(request);
        return request == 'a' ? first.future : Future.value();
      }

      final running = reads.run('a', readOnce);
      await pumpEventQueue();
      // Each returns at once: the read that is out will run the latest.
      await reads.run('b', readOnce);
      await reads.run('c', readOnce);
      expect(seen, ['a']);

      first.complete();
      await running;

      expect(seen, ['a', 'c']);
    });

    test('reading is true only while run is reading', () async {
      final reads = build();
      final held = Completer<void>();
      expect(reads.reading, isFalse);

      final running = reads.run('a', (_) => held.future);
      expect(reads.reading, isTrue);

      held.complete();
      await running;
      expect(reads.reading, isFalse);
    });
  });

  group('cancellable', () {
    test('hands the read a signal, and drops it as the read ends', () async {
      final reads = build();
      late Future<void> firstSignal;
      var firstCompleted = false;

      await reads.cancellable<void>((cancelled) async {
        firstSignal = cancelled;
        unawaited(cancelled.then((_) => firstCompleted = true));
        await pumpEventQueue();
        expect(firstCompleted, isFalse);
      });

      // Nothing is out, so there is nothing to complete, and no error.
      reads.startClosing();
      await pumpEventQueue();
      expect(firstCompleted, isFalse);
      expect(reads.closing, isTrue);

      late Future<void> secondSignal;
      await reads.cancellable<void>((cancelled) async {
        secondSignal = cancelled;
      });
      expect(identical(firstSignal, secondSignal), isFalse);
    });

    test('a second read gets a fresh signal after the first ended, even by '
        'throwing', () async {
      final reads = build();
      late Future<void> firstSignal;
      await expectLater(
        reads.cancellable<void>((cancelled) async {
          firstSignal = cancelled;
          throw StateError('boom');
        }),
        throwsStateError,
      );

      late Future<void> secondSignal;
      await reads.cancellable<void>((cancelled) async {
        secondSignal = cancelled;
      });

      expect(identical(firstSignal, secondSignal), isFalse);
    });

    test('returns what the read returns', () async {
      expect(await build().cancellable((_) async => 7), 7);
    });
  });

  group('startClosing', () {
    test('completes the signal of the read that is out', () async {
      final reads = build();
      var resolved = false;

      final read = reads.cancellable<void>((cancelled) async {
        await cancelled;
        resolved = true;
      });
      await pumpEventQueue();
      expect(resolved, isFalse);
      expect(reads.closing, isFalse);

      reads.startClosing();
      await read;

      expect(resolved, isTrue);
      expect(reads.closing, isTrue);
    });

    test('completes the signal of every send that is out, not only the '
        'newest', () async {
      final reads = build();
      final resolved = <String>[];

      final first = reads.cancellable<void>((cancelled) async {
        await cancelled;
        resolved.add('first');
      });
      final second = reads.cancellable<void>((cancelled) async {
        await cancelled;
        resolved.add('second');
      });
      await pumpEventQueue();
      expect(resolved, isEmpty);

      reads.startClosing();
      await Future.wait([first, second]);

      expect(resolved, unorderedEquals(['first', 'second']));
    });
  });

  group('dropQueuedWhere', () {
    test('drops only a matching queued request', () async {
      Future<List<String>> readsWith(bool Function(String queued) drop) async {
        final reads = build();
        final seen = <String>[];
        final first = Completer<void>();
        Future<void> readOnce(String request) {
          seen.add(request);
          return request == 'a' ? first.future : Future.value();
        }

        final running = reads.run('a', readOnce);
        await pumpEventQueue();
        await reads.run('b', readOnce);
        reads.dropQueuedWhere(drop);
        first.complete();
        await running;
        return seen;
      }

      expect(await readsWith((r) => r == 'x'), ['a', 'b']);
      expect(await readsWith((r) => r == 'b'), ['a']);
    });

    test(
      'stillRefreshing is false once the queued request is dropped',
      () async {
        final reads = build()..retrying = true;
        final first = Completer<void>();

        final running = reads.run('a', (_) => first.future);
        await reads.run('b', (_) => first.future);
        expect(reads.stillRefreshing, isTrue);

        reads.dropQueuedWhere((_) => true);
        expect(reads.stillRefreshing, isFalse);

        first.complete();
        await running;
      },
    );
  });
}
