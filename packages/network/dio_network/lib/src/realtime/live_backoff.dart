import 'dart:math';

/// How long the live layer waits before it tries again (#1127): exponential
/// backoff with full jitter.
///
/// Each [next] is drawn evenly from above zero up to a cap, in whole
/// milliseconds. The cap starts at [first] and doubles with every delay
/// drawn, up to [longest]: 1 s, 2 s, 4 s, 8 s, 16 s, then 30 s. [reset]
/// starts it over, as whatever was being retried has worked.
///
/// [holdAtCap] sets the jitter aside: while held, every delay is exactly
/// [longest], for a refusal that more tries soon won't change.
///
/// The jitter spreads out clients the same outage sent away together, and a
/// user's tabs, which share one throttle on the server.
final class LiveBackoff {
  LiveBackoff({Random? random}) : _random = random ?? Random();

  /// The first delay's cap.
  static const Duration first = Duration(seconds: 1);

  /// The cap no delay goes past.
  static const Duration longest = Duration(seconds: 30);

  final Random _random;

  /// How many delays were drawn since the last [reset], counted only while
  /// the cap still grows.
  int _drawn = 0;

  bool _held = false;

  /// Whether [holdAtCap] is in force.
  bool get held => _held;

  /// The next delay: above zero, and at most the cap as it stands. While
  /// held, [longest] itself, with nothing drawn.
  ///
  /// [Random.nextDouble] is at least 0 and below 1, so its product with the
  /// cap is floored to a whole millisecond and one is added: every
  /// millisecond from 1 to the cap is as likely as any other, the cap can be
  /// drawn, and zero can't. A draw of 1.0, which only a test's stub gives,
  /// is the cap.
  Duration next() {
    if (_held) return longest;
    final grown = first.inMilliseconds << _drawn;
    final cap = min(grown, longest.inMilliseconds);
    if (grown < longest.inMilliseconds) _drawn += 1;
    final drawn = (_random.nextDouble() * cap).floor() + 1;
    return Duration(milliseconds: min(drawn, cap));
  }

  /// Starts over from [first], and ends a hold.
  void reset() {
    _drawn = 0;
    _held = false;
  }

  /// Makes every delay exactly [longest] from now on, with no jitter, until
  /// [reset]: for a refusal that more tries soon won't change. A held delay
  /// is never drawn short, so a refused client asks no more often than
  /// every [longest].
  void holdAtCap() => _held = true;
}
