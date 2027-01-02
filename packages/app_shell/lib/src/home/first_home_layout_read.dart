import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hydration/hydration.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

/// The wait for the server's first answer about the user's home page, on a
/// device that has never read it (#1371).
///
/// No layout may only mean there that it isn't known yet. So while this is
/// under way, what the store says of none is not acted on ([isAwaitedBy]).
///
/// It is over when the session's read fails, or has taken too long. That the
/// read landed doesn't end it: the store's own word of what it brought
/// follows, and acting before that would show the app's order for a moment.
class FirstHomeLayoutRead {
  /// `onGivenUp` is called once a wait is over with no answer, and not for one
  /// [end] stopped.
  FirstHomeLayoutRead({required this._onGivenUp});

  static final BgeLogger _log = BgeLogger('bge.shell.home');

  /// How long a page waits, unless it is told otherwise.
  static const Duration defaultWait = Duration(seconds: 2);

  final VoidCallback _onGivenUp;

  bool _waiting = false;
  StreamSubscription<Hydration>? _reading;
  Timer? _timer;

  /// Waits for the read [hydration] tells of, for [wait] at most, in the place
  /// of any wait before it. With no [hydration], nothing reads the server and
  /// there is nothing to wait for.
  void start(
    Stream<Hydration> Function()? hydration, {
    Duration wait = defaultWait,
  }) {
    end();
    if (hydration == null) return;
    _waiting = true;
    _timer = Timer(wait, _giveUp);
    _reading = hydration().listen(
      (reading) {
        if (reading.state == HydrationState.failed) _giveUp();
      },
      onError: (Object error, StackTrace stackTrace) {
        _log.warn(
          "Couldn't follow the home layout's first read; not waiting for it",
          error: error,
          stackTrace: stackTrace,
        );
        _giveUp();
      },
    );
  }

  /// Whether the server may still have more to say than [layouts].
  bool isAwaitedBy(HomeLayouts layouts) =>
      _waiting && layouts.own == null && !layouts.everRead;

  /// Stops waiting.
  void end() {
    _waiting = false;
    _timer?.cancel();
    _timer = null;
    unawaited(_reading?.cancel());
    _reading = null;
  }

  void _giveUp() {
    if (!_waiting) return;
    end();
    _onGivenUp();
  }
}
