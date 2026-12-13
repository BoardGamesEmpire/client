import 'dart:math';

import 'package:dio_network/src/realtime/live_backoff.dart';
import 'package:flutter_test/flutter_test.dart';

/// The live layer's retry delays (#1127): each one drawn from above zero up
/// to a cap that doubles from 1 s to 30 s, and exactly 30 s while held.
void main() {
  /// The cap of each delay in a run of ten, in seconds.
  const caps = [1, 2, 4, 8, 16, 30, 30, 30, 30, 30];

  test('each delay falls within a cap that doubles from 1 s up to 30 s', () {
    final backoff = LiveBackoff(random: Random(1));

    for (final (n, cap) in caps.indexed) {
      final delay = backoff.next();

      expect(delay, greaterThan(Duration.zero), reason: 'delay $n');
      expect(
        delay,
        lessThanOrEqualTo(Duration(seconds: cap)),
        reason: 'delay $n',
      );
      expect(
        delay.inMicroseconds % Duration.microsecondsPerMillisecond,
        0,
        reason: 'delay $n is whole milliseconds',
      );
    }
  });

  test('the top of the range is the cap itself', () {
    for (final top in [0.999999999, 1.0]) {
      final backoff = LiveBackoff(random: _Fixed(top));

      expect(
        [for (final _ in caps) backoff.next()],
        [for (final cap in caps) Duration(seconds: cap)],
        reason: 'with $top',
      );
    }
  });

  test('a delay is never zero', () {
    final backoff = LiveBackoff(random: const _Fixed(0));

    for (final _ in caps) {
      expect(backoff.next(), greaterThan(Duration.zero));
    }
  });

  test('each delay is drawn over the whole of its range', () {
    const steps = [1, 2, 4, 8, 16, 30];
    final bottom = LiveBackoff(random: const _Fixed(0));
    final middle = LiveBackoff(random: const _Fixed(0.5));

    for (final cap in steps) {
      expect(
        bottom.next(),
        const Duration(milliseconds: 1),
        reason: 'the bottom of the $cap s range',
      );
      expect(
        middle.next().inMilliseconds,
        closeTo(cap * 1000 / 2, 1),
        reason: 'the middle of the $cap s range',
      );
    }
  });

  test('reset() returns the cap to 1 s', () {
    final backoff = LiveBackoff(random: const _Fixed(1));
    for (var n = 0; n < 4; n++) {
      backoff.next();
    }

    backoff.reset();

    expect(backoff.next(), const Duration(seconds: 1));
    expect(backoff.next(), const Duration(seconds: 2));
  });

  group('holdAtCap()', () {
    test('makes every delay exactly 30 s, from the first', () {
      for (final random in [
        Random(1),
        const _Fixed(0),
        const _Fixed(0.5),
        const _Fixed(0.999999999),
        const _Fixed(1),
      ]) {
        final backoff = LiveBackoff(random: random)..holdAtCap();

        expect(
          [for (final _ in caps) backoff.next()],
          everyElement(const Duration(seconds: 30)),
          reason: 'with $random',
        );
      }
    });

    test('holds a backoff that had already grown', () {
      final backoff = LiveBackoff(random: const _Fixed(1));
      expect(backoff.next(), const Duration(seconds: 1));

      backoff.holdAtCap();

      expect(backoff.next(), const Duration(seconds: 30));
    });

    test('is held until reset() ends the hold', () {
      final backoff = LiveBackoff(random: const _Fixed(1));
      expect(backoff.held, isFalse);

      backoff.holdAtCap();
      expect(backoff.held, isTrue);
      backoff.next();
      expect(backoff.held, isTrue, reason: 'a delay drawn does not end it');

      backoff.reset();

      expect(backoff.held, isFalse);
      expect(backoff.next(), const Duration(seconds: 1));
    });
  });
}

/// A [Random] whose every [nextDouble] is [value]. 1.0 is one past the top of
/// a real one's range.
final class _Fixed implements Random {
  const _Fixed(this.value);

  final double value;

  @override
  double nextDouble() => value;

  @override
  String toString() => '_Fixed($value)';

  @override
  bool nextBool() => throw UnimplementedError();

  @override
  int nextInt(int max) => throw UnimplementedError();
}
