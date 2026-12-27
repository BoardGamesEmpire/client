import 'dart:async';
import 'dart:math' as math;

import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Marks one event's chat read, as its page says what the reader has seen
/// (#1439).
///
/// The first mark goes at once. Later ones start at least [every] after the
/// one before, one request at a time, each for the highest sequence seen by
/// then, so a burst of messages makes one request.
///
/// A failure, of the request or of saving its answer, starts no timer and
/// retries nothing by itself: the next [seen] sends again, so a device that is
/// offline asks only as often as the page looks. A [seen] while the request
/// that failed was out counts as that next one, as the device can have come
/// back meanwhile.
///
/// The session is confirmed before each request, and again before its answer is
/// saved (#432). Nothing here throws.
final class ChatReadMarker {
  ChatReadMarker({
    required this._send,
    required this._save,
    this._confirmSession,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.chat_read');

  /// The least time between the starts of two requests. The server allows 60
  /// a minute.
  static const Duration every = Duration(seconds: 1);

  final Future<ChatStanding> Function(int sequence) _send;
  final Future<void> Function(ChatStanding standing) _save;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  /// The highest sequence seen.
  int _seen = 0;

  /// The highest sequence a mark was answered for, and the answer saved.
  int _marked = 0;

  /// The standing the last answered mark brought.
  ChatStanding? _standing;

  /// Whether [_seen] has been looked at since the last request started.
  bool _due = false;

  /// The request that is out, until it and its save are done.
  Future<void>? _out;

  /// Running for [every] from the start of a request.
  Timer? _wait;

  bool _closed = false;

  /// Whether any mark has been answered.
  bool get hasAnswered => _standing != null;

  /// The standing the last answered mark brought, or null before one. It is
  /// set before it is saved.
  ChatStanding? get answeredStanding => _standing;

  /// Notes that the reader has seen every message up to [sequence].
  void seen(int sequence) {
    if (_closed || sequence <= _marked) return;
    _seen = math.max(_seen, sequence);
    _due = true;
    _sendDue();
  }

  /// Sends what is still unsent, at once, after any request that is out. Where
  /// nothing is, and [newest], the newest message there is, is past what was
  /// marked, it marks that once more: the answer brings the count of what the
  /// reader left unseen. With nothing ever seen it sends nothing.
  Future<void> close({int? newest}) async {
    if (_closed) return;
    _closed = true;
    _wait?.cancel();
    await _out;
    if (_seen > _marked) {
      await _mark(_seen);
    } else if (hasAnswered && newest != null && newest > _marked) {
      await _mark(_marked);
    }
  }

  void _sendDue() {
    if (_closed || !_due || _out != null || (_wait?.isActive ?? false)) return;
    _due = false;
    _wait = Timer(every, _sendDue);
    _out = _mark(_seen).whenComplete(() {
      _out = null;
      // Where the request failed, a look made while it was out is still due.
      // Where it was answered, only what is past it is.
      if (_seen <= _marked) _due = false;
      _sendDue();
    });
  }

  Future<void> _mark(int sequence) async {
    try {
      if (!await _confirmed('Chat not marked as read')) return;
      final standing = await _send(sequence);
      if (!await _confirmed('Chat read position dropped')) return;
      // Before the save: what it writes must not pass for the standing the
      // chat was opened with.
      _standing = standing;
      await _save(standing);
      _marked = math.max(_marked, sequence);
    } on Object catch (error, stackTrace) {
      // Logged and no more: the next look tries again.
      chatFailureOf(
        error,
        stackTrace,
        logger: _logger,
        what: 'Chat not marked as read',
      );
    }
  }

  Future<bool> _confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);
}
