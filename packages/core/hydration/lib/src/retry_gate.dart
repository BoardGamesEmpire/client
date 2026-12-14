import 'dart:async';

import 'package:observability/observability.dart';

/// One retry at a time for a cached list (#574).
///
/// Marks the retry running synchronously, so the state the bloc derives next
/// already says a refresh is happening. A retry that escapes its own error
/// handling is logged and swallowed: the pass reports failure through the
/// status, and the cost of being wrong is a stuck "refreshing" the user
/// cannot clear.
///
/// The gate does not join a second request. A bloc that wants one waits on
/// [inFlight] itself, because whether a request made now may wait or must be
/// dropped is the bloc's rule, not the gate's.
final class RetryGate {
  RetryGate({required this._logger, required this._escaped});

  final BgeLogger _logger;
  final String _escaped;

  Future<void>? _inFlight;

  /// Whether a retry this screen asked for is still running.
  ///
  /// Not derived from the hydration state: `running` says a pass is in
  /// flight, not who started it.
  bool get running => _inFlight != null;

  /// The retry running now, to wait on, or null when none is. Never
  /// completes with an error, so a request that joins it only waits.
  Future<void>? get inFlight => _inFlight;

  /// Starts [retry], marking [running] before its first await, and
  /// completes when it ends. A throw is logged at warn as the message given
  /// for escapes, and swallowed.
  ///
  /// Throws [StateError] while [running], in release builds too: a second
  /// retry would take over [inFlight], and the first one's end would then
  /// clear [running] while the second is still going.
  Future<void> run(Future<void> Function() retry) {
    if (running) throw StateError('a retry is already running');
    final ended = Completer<void>();
    _inFlight = ended.future;
    return _run(retry, ended);
  }

  Future<void> _run(
    Future<void> Function() retry,
    Completer<void> ended,
  ) async {
    try {
      await Future.sync(retry);
    } on Object catch (error, stackTrace) {
      _logger.warn(_escaped, error: error, stackTrace: stackTrace);
    } finally {
      _inFlight = null;
      ended.complete();
    }
  }
}
