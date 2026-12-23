import 'dart:async';

import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// The sequencing a bloc that reads an event's rows online shares (#519,
/// #1061): one read out at a time, and the latest request while it is out
/// re-run once after, by [run]. It also holds the flags a retry's narration
/// and a close need ([retrying], [stillRefreshing], [closing]), the cancel
/// signals of the sends that are out ([cancellable], completed by
/// [startClosing]), and the session check ([confirmed]).
///
/// A request is an `R`: the event's id for a bloc that reads by event, or
/// what else the read needs, as the games pool's attendees.
///
/// The bloc decides where to check. It asks [confirmed] before each read or
/// send and again before it uses an answer (#432), a write's as well as a
/// read's, and it keeps what each read emits.
///
/// ## The cancel signal (#851)
///
/// A bloc whose read can be cancelled, as the games pool's pages are,
/// sends it through [cancellable]. The signal is made per read and dropped
/// as the read ends, so a read that has ended leaves nothing listening for
/// the bloc's close, and [startClosing] completes only those still out.
///
/// A null `confirmSession`, as on native, is always yes. A no, or a throw, is
/// a no here, logged saying what stopped.
final class SessionCheckedReads<R extends Object> {
  SessionCheckedReads({
    required this._confirmSession,
    required this._logger,
  });

  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  bool _closing = false;

  /// Set once the bloc's `close` starts, by [startClosing]. An answer can
  /// land after it, and the bloc emits nothing then.
  bool get closing => _closing;

  /// Whether a retry joined the reads running now, which the bloc's state
  /// says until they end. Set by the bloc as the retry arrives; cleared as
  /// the reads end.
  bool retrying = false;

  bool _reading = false;
  R? _readAgain;

  /// The cancel signals of the sends that are out. More than one can be: a
  /// write's send can overlap a read's.
  final Set<Completer<void>> _cancels = {};

  /// Whether a read is out, or asking the session before it goes.
  bool get reading => _reading;

  /// Whether another read is to run after the one that is out. A bloc whose
  /// state says a read is running says so until this is false too, so that
  /// whoever asked for the later one can wait for it.
  bool get queued => _readAgain != null;

  /// Whether a retry is still under way as a read ends: one joined the
  /// reads, and another is to run after this one.
  bool get stillRefreshing => retrying && _readAgain != null;

  /// Reads [request] with [readOnce], then again for the latest request that
  /// came in meanwhile, once each run. While a read is out, this marks one
  /// more and returns. [readOnce] never throws.
  Future<void> run(R request, Future<void> Function(R request) readOnce) async {
    if (_reading) {
      _readAgain = request;
      return;
    }
    _reading = true;
    try {
      R? next = request;
      while (next != null && !_closing) {
        _readAgain = null;
        await readOnce(next);
        next = _readAgain;
      }
    } finally {
      _readAgain = null;
      _reading = false;
      retrying = false;
    }
  }

  /// Runs [send], which is the read's request, with a cancel signal that
  /// [startClosing] completes. The signal is dropped as [send] ends, by
  /// returning or by throwing.
  Future<T> cancellable<T>(
    Future<T> Function(Future<void> cancelled) send,
  ) async {
    final signal = Completer<void>();
    _cancels.add(signal);
    try {
      return await send(signal.future);
    } finally {
      _cancels.remove(signal);
    }
  }

  /// Marks the bloc as closing, and completes the cancel signal of every
  /// send that is out. Every user's `close` calls this first.
  void startClosing() {
    _closing = true;
    for (final signal in _cancels) {
      if (!signal.isCompleted) signal.complete();
    }
  }

  /// Drops the request marked to run after the read that is out, when [test]
  /// says it should go.
  void dropQueuedWhere(bool Function(R queued) test) {
    final queued = _readAgain;
    if (queued != null && test(queued)) _readAgain = null;
  }

  /// Whether the session is still this viewer's: `confirmSession` said yes,
  /// or there is none to ask. A no is logged, as is a throw, each saying
  /// what [stopped].
  Future<bool> confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);
}
