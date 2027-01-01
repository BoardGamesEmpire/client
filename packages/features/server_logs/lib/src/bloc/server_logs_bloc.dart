import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:network_interface/network_interface.dart';
import 'package:server_logs/src/bloc/server_logs_event.dart';
import 'package:server_logs/src/bloc/server_logs_state.dart';
import 'package:server_logs/src/feed/server_log_buffer.dart';
import 'package:server_logs/src/feed/server_log_entry.dart';
import 'package:server_logs/src/wire/server_log_frame.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// The levels every visit starts at.
const Set<ServerLogLevel> serverLogsFirstLevels = {
  ServerLogLevel.info,
  ServerLogLevel.warn,
  ServerLogLevel.error,
  ServerLogLevel.fatal,
};

/// The process roles a server has, by its names for them.
const List<String> serverLogsKnownRoles = [
  'api',
  'worker',
  'gateway-worker',
  'coordinator',
];

/// The server's answer to a caller who may not follow its logs, or no longer
/// may. It says no more, so as not to tell them what there is.
const String _notFound = 'LIVE_TOPIC_NOT_FOUND';

/// Watches the server's logs (#1527): follows a live topic for each level
/// chosen, and holds what comes in a [ServerLogBuffer].
///
/// ## When records show
///
/// The server sends a frame for each level and process, four times a second.
/// They are held for [flushEvery] and then shown together, in the order they
/// were logged.
///
/// While the reader has paused the list, or is reading in it
/// ([ServerLogsReadingChanged]), what comes waits instead. The page alone
/// knows when someone is reading: this only knows that they are.
///
/// ## The connection
///
/// The live topics try again by themselves, so an interruption only shows.
/// Records logged in one are gone, as the server keeps none, so once every
/// level is back the list gets one line that says some may be missing. A level
/// the reader turned off and on again has a line of its own, as its records
/// from before show again beside the new ones.
///
/// A loss is final. Any one stops every level: the four stand or fall
/// together, and a list with one level quietly gone would read as a server
/// with nothing to say at it. What came before it is kept, but a denial drops
/// every record held, and asks [CallerAccessRepository] again, since the
/// caller's access has changed.
///
/// A live topic that ends with no loss is the session ending, and the page is
/// on its way out, so nothing changes.
///
/// ## What is read out
///
/// How many records came, at most every [summaryEvery], for a reader who
/// can't see them come. The count is there for [summaryFor] and then gone, so
/// that the same number is said again the next time.
class ServerLogsBloc extends Bloc<ServerLogsEvent, ServerLogsState> {
  ServerLogsBloc({
    required this._topics,
    this._access,
    this._now = DateTime.now,
    int maxRecords = 1000,
  }) : _buffer = ServerLogBuffer(maxRecords: maxRecords),
       super(
         const ServerLogsState(
           levels: serverLogsFirstLevels,
           roles: serverLogsKnownRoles,
         ),
       ) {
    on<ServerLogsOpened>((_, emit) {
      _followChosen();
      _show(emit);
    });
    on<ServerLogsLevelToggled>(_onLevelToggled);
    on<ServerLogsRoleToggled>((event, emit) {
      _hiddenRoles = _toggled(_hiddenRoles, event.role);
      _show(emit);
    });
    on<ServerLogsQueryChanged>((event, emit) {
      _needle = event.query.trim().toLowerCase();
      _show(emit);
    });
    on<ServerLogsPauseToggled>((_, emit) {
      _paused = !_paused;
      _releaseUnlessHeld();
      _show(emit);
    });
    on<ServerLogsReadingChanged>((event, emit) {
      _reading = event.reading;
      _releaseUnlessHeld();
      _show(emit);
    });
    on<ServerLogsWaitingShown>((_, emit) {
      _buffer.release();
      _show(emit);
    });
    on<ServerLogsAnnounceToggled>((_, emit) {
      _announces = !_announces;
      _hush();
      _show(emit);
    });
    on<ServerLogsRetried>(_onRetried);
    on<_Heard>(_onHeard);
    on<_FlushDue>((_, emit) {
      if (_pending.isEmpty) return;
      _flush();
      _show(emit);
    });
    on<_SummaryDue>((_, emit) {
      if (_unread == 0) return;
      _speak();
      _show(emit);
    });
    on<_SummaryOver>((_, emit) {
      _summary = null;
      _show(emit);
    });
  }

  /// How long frames are held, to be shown together.
  static const Duration flushEvery = Duration(milliseconds: 250);

  /// The least time between two counts read out.
  static const Duration summaryEvery = Duration(seconds: 10);

  /// How long a count stays to be read out.
  static const Duration summaryFor = Duration(seconds: 5);

  final LiveTopics _topics;
  final CallerAccessRepository? _access;
  final DateTime Function() _now;
  final ServerLogBuffer _buffer;

  // What the state is made from. Not read back from the state, which lags an
  // event handled in the same turn.
  ServerLogsStanding _standing = ServerLogsStanding.watching;
  Set<ServerLogLevel> _levels = serverLogsFirstLevels;
  List<String> _roles = serverLogsKnownRoles;
  Set<String> _hiddenRoles = const {};
  String _needle = '';
  bool _paused = false;
  bool _reading = false;
  bool _announces = true;
  bool _retrying = false;

  /// Whether that try is of a page that had failed, which follows afresh.
  bool _startingAgain = false;

  final Map<ServerLogLevel, _Follow> _follows = {};

  /// Whether records may have been missed since the last line that says so.
  bool _missed = false;

  /// The levels that had started when the page failed, until they are back.
  final Set<ServerLogLevel> _returning = {};

  /// The levels that had started when the reader turned them off, until they
  /// are back.
  final Set<ServerLogLevel> _turnedOff = {};

  bool _closing = false;

  /// Frames not shown yet, in the order they came, and how many records they
  /// hold.
  List<ServerLogFrame> _pending = [];
  int _pendingRecords = 0;
  Timer? _flushTimer;

  int _unread = 0;
  ServerLogsSummary? _summary;
  Timer? _summaryQuiet;
  Timer? _summaryOver;

  bool get _held => _paused || _reading;

  // -- Following ------------------------------------------------------------

  void _followChosen() {
    for (final level in ServerLogLevel.values) {
      if (_levels.contains(level)) _follow(level);
    }
  }

  void _follow(ServerLogLevel level) {
    // An event still queued as the bloc closes is handled after its follows
    // have ended, and nothing would end one it started.
    if (_closing || _follows.containsKey(level)) return;

    final LiveTopicSubscription subscription;
    try {
      subscription = _topics.follow(serverLogTopic(level));
      // What `follow` throws once the session has ended, and this page is on
      // its way out.
      // ignore: avoid_catching_errors
    } on StateError {
      return;
    }

    final follow = _Follow();
    _follows[level] = follow;
    follow.listen = subscription.events.listen(
      (event) => _add(_Heard(level, follow, event)),
    );
  }

  void _unfollow(ServerLogLevel level) {
    _follows.remove(level)?.end();
  }

  /// Ends every follow, and what came of them that hasn't been shown.
  void _stop() {
    _follows.keys.toList().forEach(_unfollow);
    _dropPending();
    _hush();
    _retrying = _startingAgain = false;
  }

  void _onHeard(_Heard heard, Emitter<ServerLogsState> emit) {
    final _Heard(:level, :follow, :event) = heard;
    // From a follow that has ended since: the server ends one level after
    // another, and only the first of them is news.
    if (!identical(_follows[level], follow)) return;

    switch (event) {
      case LiveTopicJoined():
        // Removed whatever the follow says: one left behind would hold back
        // every later line.
        final returned = _returning.remove(level);
        if (follow.missed || returned) _missed = true;
        follow
          ..joined = true
          ..started = true
          ..interrupted = false
          ..missed = false;
        _answered();
        if (_turnedOff.remove(level)) {
          _flush();
          _buffer.addGap(held: _held, level: level);
        }
        _markMissed();
      case LiveTopicInterrupted():
        follow
          ..interrupted = true
          ..missed = follow.started;
        _answered();
      case LiveTopicLost(:final code):
        _returning.addAll([
          for (final MapEntry(key: level, value: follow) in _follows.entries)
            if (follow.started) level,
        ]);
        if (code != _notFound) _flush();
        _stop();
        if (code == _notFound) {
          _buffer.clear();
          _standing = ServerLogsStanding.denied;
          unawaited(_access?.refresh());
        } else {
          _standing = ServerLogsStanding.failed;
        }
      case LiveTopicFrame():
        follow.started = true;
        if (!_receive(event, level)) return;
      case LiveTopicStateChanged():
        return;
    }
    _show(emit);
  }

  /// Ends a try the reader asked for of a page that had failed: the server has
  /// answered it, one way or the other. A try at an interruption ends with
  /// [LiveTopics.retry] instead.
  void _answered() {
    if (!_startingAgain) return;
    _startingAgain = false;
    _retrying = false;
  }

  /// Once every level is back, marks where records may be missing. What came
  /// before goes under the line.
  void _markMissed() {
    if (!_missed ||
        !_follows.values.any((follow) => follow.joined) ||
        _follows.values.any((follow) => follow.interrupted) ||
        _follows.keys.any(_returning.contains)) {
      return;
    }
    _missed = false;
    _flush();
    _buffer.addGap(held: _held);
  }

  void _onLevelToggled(
    ServerLogsLevelToggled event,
    Emitter<ServerLogsState> emit,
  ) {
    _levels = _toggled(_levels, event.level);
    if (!_levels.contains(event.level)) {
      // Removed whatever the follow says, so that one absence isn't said twice.
      final returning = _returning.remove(event.level);
      if (returning || (_follows[event.level]?.started ?? false)) {
        _turnedOff.add(event.level);
      }
    }
    if (_standing == ServerLogsStanding.watching) {
      if (_levels.contains(event.level)) {
        _follow(event.level);
      } else {
        _unfollow(event.level);
        _markMissed();
      }
    }
    _show(emit);
  }

  Future<void> _onRetried(
    ServerLogsRetried event,
    Emitter<ServerLogsState> emit,
  ) async {
    switch (_standing) {
      case ServerLogsStanding.denied:
        return;
      case ServerLogsStanding.failed:
        _standing = ServerLogsStanding.watching;
        _followChosen();
        _startingAgain = _retrying = _follows.isNotEmpty;
        _show(emit);
      case ServerLogsStanding.watching:
        if (_retrying) return;
        _retrying = true;
        _show(emit);
        await _topics.retry();
        if (_closing) return;
        _retrying = false;
        _show(emit);
    }
  }

  // -- The list -------------------------------------------------------------

  /// Holds [heard] to be shown with what comes soon after it. True when so
  /// much waits that it was put in the list at once: a hidden tab's timers can
  /// wait a minute, and a server at Trace would fill the memory in one.
  bool _receive(LiveTopicFrame heard, ServerLogLevel level) {
    final frame = readServerLogFrame(heard, level: level, receivedAt: _now());
    if (frame == null) return false;

    _pending.add(frame);
    _pendingRecords += frame.records.length;
    if (_pendingRecords >= _buffer.maxRecords) {
      _flush();
      return true;
    }
    _flushTimer ??= Timer(flushEvery, () => _add(const _FlushDue()));
    return false;
  }

  void _dropPending() {
    _pending = [];
    _pendingRecords = 0;
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  void _flush() {
    final group = _pending;
    _dropPending();
    if (group.isEmpty) return;

    final added = _buffer.add(group, held: _held);
    final heard = {for (final frame in group) frame.processRole};
    if (!_roles.toSet().containsAll(heard)) {
      _roles = [
        ...{..._roles, ...heard},
      ];
    }
    if (!_announces) return;
    _unread += added.where(_passes).length;
    if (_unread > 0 && _summaryQuiet == null) _speak();
  }

  void _releaseUnlessHeld() {
    if (!_held) _buffer.release();
  }

  /// How many records wait, of those the filters let through.
  int get _waiting =>
      _buffer.waiting.whereType<ServerLogRecordEntry>().where(_passes).length;

  /// Whether a note waits that the filters let through.
  bool get _notesWait => _buffer.waiting.any(
    (entry) => entry is! ServerLogRecordEntry && _passes(entry),
  );

  /// Whether the filters let [entry] through. A search is for what was
  /// logged, so it hides no note that some of it is missing.
  bool _passes(ServerLogEntry entry) => switch (entry) {
    ServerLogRecordEntry(:final record) =>
      _levels.contains(record.level) &&
          !_hiddenRoles.contains(record.processRole) &&
          record.matches(_needle),
    ServerLogDroppedEntry(:final level, :final processRole) =>
      _levels.contains(level) && !_hiddenRoles.contains(processRole),
    ServerLogGapEntry(:final level?) => _levels.contains(level),
    ServerLogGapEntry() || ServerLogSkippedEntry() => true,
  };

  // -- What is read out -----------------------------------------------------

  void _speak() {
    // The list can be held after some of these went into it. Then they are
    // said as new, and the button says how many wait.
    _summary = ServerLogsSummary(
      count: _unread,
      waiting: _held && _unread <= _waiting,
    );
    _unread = 0;
    _summaryQuiet?.cancel();
    _summaryQuiet = Timer(summaryEvery, () {
      _summaryQuiet = null;
      _add(const _SummaryDue());
    });
    _summaryOver?.cancel();
    _summaryOver = Timer(summaryFor, () => _add(const _SummaryOver()));
  }

  void _hush() {
    _unread = 0;
    _summary = null;
    _summaryQuiet?.cancel();
    _summaryQuiet = null;
    _summaryOver?.cancel();
    _summaryOver = null;
  }

  // -- The state ------------------------------------------------------------

  void _show(Emitter<ServerLogsState> emit) {
    final waiting = _waiting;
    // Said of records that have gone into the list since.
    if (waiting == 0 && (_summary?.waiting ?? false)) _summary = null;

    emit(
      ServerLogsState(
        standing: _standing,
        connection: switch (_follows.values) {
          final follows when follows.any((follow) => follow.interrupted) =>
            ServerLogsConnection.interrupted,
          final follows when follows.any((follow) => follow.joined) =>
            ServerLogsConnection.live,
          _ => ServerLogsConnection.connecting,
        },
        retrying: _retrying,
        levels: _levels,
        roles: _roles,
        hiddenRoles: _hiddenRoles,
        paused: _paused,
        announces: _announces,
        entries: List.unmodifiable(_buffer.shown.where(_passes)),
        holdsAny: _buffer.shown.isNotEmpty,
        waiting: waiting,
        notesWait: _notesWait,
        letGo: _buffer.skipped,
        summary: _summary,
      ),
    );
  }

  void _add(ServerLogsEvent event) {
    if (!_closing) add(event);
  }

  @override
  Future<void> close() {
    // Before the bloc reads as closed, so that nothing heard from here on is
    // added to it.
    _closing = true;
    _stop();
    return super.close();
  }
}

Set<T> _toggled<T>(Set<T> set, T value) => set.contains(value)
    ? {
        for (final one in set)
          if (one != value) one,
      }
    : {...set, value};

/// One level's follow, and how it stands with the server.
class _Follow {
  late final StreamSubscription<LiveTopicEvent> listen;
  bool joined = false;
  bool interrupted = false;

  /// Whether anything has been heard of it. The server can send records before
  /// it says that the level has joined, and what comes after those can be
  /// missed too.
  bool started = false;

  /// Whether it had [started] when it was interrupted, until it joins again.
  bool missed = false;

  /// Cancelling the listen ends the follow.
  void end() => listen.cancel().ignore();
}

/// The live topic of [level] said [event].
final class _Heard extends ServerLogsEvent {
  const _Heard(this.level, this.follow, this.event);

  final ServerLogLevel level;
  final _Follow follow;
  final LiveTopicEvent event;

  @override
  List<Object?> get props => [level, follow, event];
}

final class _FlushDue extends ServerLogsEvent {
  const _FlushDue();
}

final class _SummaryDue extends ServerLogsEvent {
  const _SummaryDue();
}

final class _SummaryOver extends ServerLogsEvent {
  const _SummaryOver();
}
