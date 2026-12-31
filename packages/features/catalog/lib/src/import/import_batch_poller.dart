import 'dart:async';
import 'dart:math' as math;

import 'package:game_catalog/src/import/import_live_batch.dart';
import 'package:game_catalog/src/import/import_live_frame.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Follows import batches for everyone who waits on them, live where it can
/// be and by polling where it can't (#595, #1047, #1131).
///
/// It exists for the request limit. Each import follower asks every 4
/// seconds, and the server allows 20 requests a route a minute, so N
/// followers reading for themselves would be 15N requests a minute against
/// those 20: two followers already pass it. Read through one poller, they
/// cost one request every [maxAge] at most, 15 a minute however many there
/// are. The same goes for a live topic: a batch of 1,000 games is followed
/// once, not 1,000 times.
///
/// Say which batches are followed with [follow] and [unfollow], and hand
/// [read] and [pause] to each follower, which reads, pauses, and reads again.
///
/// ## Live
///
/// Given [LiveTopics], each batch's own live topic is followed too. While it
/// is joined, a [read] answers from what is held: the batch's last answer
/// with the frames since on top. A frame says how a job stands and no more,
/// so what only a read can settle still asks for one (see [ImportLiveBatch]):
/// a join, a job that failed or that the answer lacks, and a game's or the
/// batch's end. Those reads keep [maxAge] apart, as polls do.
///
/// Only the read on `import:batch-completed` goes out without that wait, with
/// the next wake (see "Waking"): it is the one a person waits for. A request
/// sent before the batch ended doesn't count for it. Batches share the list
/// route, and many can end within a minute, each game tried again alone being
/// a batch of its own. So one such read skips the wait every [atOnceGap] at
/// most, whichever batch it is for, and any other keeps [maxAge] apart. That
/// comes to 19 requests a minute at most.
///
/// The server drops a frame it fails to publish, so a joined batch is also
/// read once its last answer is [safetyAge] old, and by a follower's last read
/// before it gives up (see [read]).
///
/// Nothing is heard while the app is suspended, and a socket that died then
/// counts as joined until that is noticed. So whoever hosts the followers
/// calls [lookAgain] as the app comes back.
///
/// A batch is polled, exactly as with no live topics, until its topic joins,
/// while that is interrupted, and once it is lost. A lost one is no error:
/// the server refuses the live topic of a batch it still serves over REST to
/// a user who may read only some of its jobs.
///
/// ## Waking
///
/// A [pause] ends early when its batch has news, or a read of it is due. The
/// first news wakes at once and the rest at most every [redrawGap], however
/// many frames come, the last one included: every follower of a batch
/// redraws at each wake, and a screen reader may read out what changed.
///
/// ## Requests
///
/// The followed batches decide the route:
///
/// - **One batch,** as after one request for many games, is read on its own
///   route, `GET /games/import/:batchId`.
/// - **Several,** as after some of those games are tried again, or none, are
///   read by the list route, `GET /games/import`, which answers them all at
///   once.
///
/// A change of route sends a new request. Otherwise a read that isn't
/// answered from what is held:
///
/// - **joins a request already in flight,** and ends as it does;
/// - **otherwise reuses the last request's end,** an answer or a failure
///   alike, while that end, timed from when it came, is younger than
///   [maxAge], by a stopwatch: the device's clock can be set back, and an
///   answer would then stay young until the clock caught up;
/// - **otherwise sends a new request.**
///
/// The list is newest first, and asked for by its first
/// [GamesRemoteDataSource.importsPageSize] batches. A followed batch it
/// doesn't hold reads as what is held live of it, or as null: newer imports
/// may have pushed it off the page, those of this device that have ended
/// among them, so it is no news, not a missing batch. The next list request
/// then asks for twice as many, up to [GamesRemoteDataSource.maxPageSize],
/// the most the server sends, and the later ones for no fewer.
///
/// A failed request's error goes to every read that joined it or reused it,
/// as the remote threw it. Failures are held to [maxAge] as answers are, or
/// the bound would go as the server failed: each follower polls at its own
/// moment, so ten of them in an outage, or refused by the request limit
/// itself, would send ten requests every 4 seconds.
///
/// It is also logged here, once for the request, however many reads take it:
/// a warning from each of hundreds of followers would leave no room in the
/// breadcrumbs for anything else. A 403 and a request that got no answer are
/// expected, and aren't logged.
///
/// ## Closing
///
/// [close] ends every pause, stops following every live topic, and refuses
/// later reads with a [StateError]. A request already in flight is left to
/// finish, since the remote can't cancel one: the reads that joined it get its
/// answer or its error as they would have, and each follower, closed first,
/// checks for that itself. So nothing a close interrupts is left as an error
/// that nobody awaits.
class ImportBatchPoller {
  ImportBatchPoller({
    required this._remote,
    this._liveTopics,
    this.maxAge = defaultMaxAge,
    Duration Function()? elapsed,
    BgeLogger? logger,
  }) : _elapsed = elapsed ?? _stopwatch(),
       _logger = logger ?? BgeLogger('bge.catalog.import');

  /// The time since the poller was made, which only ever moves forward.
  static Duration Function() _stopwatch() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  /// How long an answer is reused: the followers' poll interval, so a
  /// follower that reads every 4 seconds never gets the same answer twice.
  static const Duration defaultMaxAge = Duration(seconds: 4);

  /// How old a joined batch's last answer may get before it is read again
  /// with nothing heard, in case a frame was lost.
  static const Duration safetyAge = Duration(seconds: 30);

  /// The least time between two reads that skip [maxAge] since a batch ended.
  /// In a minute there is room for 15 reads [maxAge] apart, and this adds 4 to
  /// them: one fewer than the server allows.
  static const Duration atOnceGap = Duration(seconds: 15);

  /// The least time between two wakes, and between an answer and the next.
  static const Duration redrawGap = Duration(seconds: 2);

  /// How long an answer is reused before a read asks again, and the least
  /// time between two requests but for those `import:batch-completed` asks
  /// for, which [atOnceGap] keeps few.
  final Duration maxAge;

  final GamesRemoteDataSource _remote;
  final LiveTopics? _liveTopics;

  /// A time that only moves forward, from any start, to age answers by.
  final Duration Function() _elapsed;

  final BgeLogger _logger;

  /// The batches followed, which decide the route.
  final Map<String, _Followed> _followed = {};

  /// The pauses still out, by batch. A follower may pause a moment before its
  /// batch is followed, so they are kept apart from [_followed].
  final Map<String, Set<_Pause>> _pauses = {};

  /// Numbers every join, frame and request, in the order they come: see
  /// [ImportLiveBatch].
  int _sequence = 0;

  /// Whether the last word on any live topic's standing was that it is
  /// interrupted.
  bool _interrupted = false;

  /// The latest request, in flight or ended.
  _Request? _request;

  /// When a request last skipped [maxAge].
  Duration? _skippedAt;
  bool _closed = false;

  /// How many batches the next list request asks for.
  int _listed = GamesRemoteDataSource.importsPageSize;

  /// When the followers last had something to draw: a wake, or an answer.
  Duration? _drawnAt;

  /// The next wake.
  Timer? _waking;

  /// Whether batches are followed live where they can be.
  bool get followsLive => _liveTopics != null;

  /// Follows [batchId], live too where there are [LiveTopics]. Does nothing
  /// while it is followed already, or once closed.
  ///
  /// The live topics are tried again at once where the last thing heard of
  /// them was an interruption: a new batch is a person's press, on the
  /// import's start, Try again or Check again.
  void follow(String batchId) {
    if (_closed || _followed.containsKey(batchId)) return;
    final topics = _liveTopics;
    final followed = _followed[batchId] = _Followed(
      topics == null ? null : ImportLiveBatch(),
    );
    if (topics == null) return;

    final LiveTopicSubscription topic;
    try {
      topic = topics.follow(importBatchTopic(batchId));
      // What `follow` throws once the session has ended: the batch is polled.
      // ignore: avoid_catching_errors
    } on StateError {
      return;
    }
    if (_interrupted) topics.retry().ignore();
    followed.listening = topic.events.listen(
      (event) => _hear(followed, event),
      onDone: () => _left(followed),
    );
  }

  /// Stops following [batchId], ends its pauses, and forgets what is held of
  /// it.
  void unfollow(String batchId) {
    _followed.remove(batchId)?.end();
    _endPauses(batchId);
    _schedule();
  }

  /// Has every followed batch read again, [maxAge] after the last request at
  /// the soonest, as if its live topic had just joined: for the app coming
  /// back to the foreground. A batch that is polled is read by then anyway.
  void lookAgain() {
    if (_closed) return;
    for (final followed in _followed.values) {
      followed.live?.lookAgain(++_sequence);
    }
    _schedule();
  }

  /// The batch [batchId] as it stands, with the jobs no read has confirmed,
  /// or null when nothing has been said of it: see the class doc. With no
  /// live topics every job is as the latest answer has it.
  ///
  /// A follower's [last] read, before it gives the batch up, is never answered
  /// from what is held, only by a request less than [maxAge] old, as a poll
  /// would be. Where something heard since that request asks for another, it
  /// waits until one may go out, up to [maxAge]. It answers null where the
  /// poller closes meanwhile.
  ///
  /// Throws the remote's [GamesRemoteException] when the request this read
  /// joined or reused failed, and a [StateError] once the poller has closed.
  Future<ImportBatchReport?> read(String batchId, {bool last = false}) async {
    if (_closed) {
      throw StateError('ImportBatchPoller read after close');
    }
    if (last) {
      await _untilAnswerable(batchId);
      if (_closed) return null;
    }
    final held = _followed[batchId];
    if (held?.live case final live? when !last && !_isDue(held!, live)) {
      return live.report;
    }

    final request = _requestFor(batchId, held?.live);
    final batches = await request.answer;
    // As it is followed now: checking again follows it afresh.
    final followed = _followed[batchId];
    final batch = batches
        .where((batch) => batch.batchId == batchId)
        .firstOrNull;
    if (followed?.live case final live?) {
      if (batch != null) followed!.take(request, batch);
      return live.report;
    }
    return batch == null ? null : (batch: batch, unconfirmed: const <String>{});
  }

  /// What is held live of [batchId], with nothing sent: its last answer with
  /// the frames since on top. Null before an answer, with no live topics, and
  /// where it isn't followed. For a follower whose [read] failed, since a
  /// frame may have said more than the follower has read.
  ImportBatchReport? held(String batchId) => _followed[batchId]?.live?.report;

  /// Waits until [batchId] has news or should be read again, or [atMost] has
  /// passed, and answers how long it waited.
  Future<Duration> pause(String batchId, Duration atMost) {
    if (_closed) return Future.value(Duration.zero);
    final pause = _Pause(_elapsed());
    pause.timer = Timer(atMost, () {
      _pauses[batchId]?.remove(pause);
      pause.end(atMost);
    });
    (_pauses[batchId] ??= {}).add(pause);
    _schedule();
    return pause.ended;
  }

  /// Ends every pause, stops following every batch, and stops answering:
  /// every later [read] throws a [StateError].
  void close() {
    if (_closed) return;
    _closed = true;
    _waking?.cancel();
    for (final followed in _followed.values) {
      followed.end();
    }
    _followed.clear();
    [..._pauses.keys].forEach(_endPauses);
  }

  // ── The live topics ──────────────────────────────────────────────────

  void _hear(_Followed followed, LiveTopicEvent event) {
    final live = followed.live!;
    switch (event) {
      case LiveTopicJoined():
        _interrupted = false;
        live.join(++_sequence);
      case LiveTopicFrame():
        final frame = importLiveFrame(event);
        if (frame == null || !live.hear(frame, ++_sequence)) return;
        followed.changed = true;
      case LiveTopicInterrupted():
        _interrupted = true;
        live.joined = false;
      case LiveTopicLost():
        // The server answered, so there is nothing to try again.
        _interrupted = false;
        live.joined = false;
      case LiveTopicStateChanged():
        return;
    }
    _schedule();
  }

  /// The live topic is done: lost, or its session over.
  void _left(_Followed followed) {
    followed.live!.joined = false;
    _schedule();
  }

  // ── Requests ─────────────────────────────────────────────────────────

  /// Whether a read of [followed] must go past what [live] holds.
  bool _isDue(_Followed followed, ImportLiveBatch live) {
    if (!live.joined || live.report == null) return true;
    final cued = switch (_cueOf(live)) {
      ImportReadCue.atOnce => true,
      ImportReadCue.spaced => switch (_request) {
        final latest? => !_isYoung(latest),
        null => true,
      },
      ImportReadCue.none => false,
    };
    return cued || _elapsed() - followed.answeredAt! >= safetyAge;
  }

  /// What [live] asks for, as it may be had now: a read at once is a spaced
  /// one while another has skipped [maxAge] less than [atOnceGap] ago.
  ImportReadCue _cueOf(ImportLiveBatch live) => switch (_skippedAt) {
    final skippedAt?
        when live.cue == ImportReadCue.atOnce &&
            _elapsed() - skippedAt < atOnceGap =>
      ImportReadCue.spaced,
    _ => live.cue,
  };

  /// Waits, up to [maxAge], while [batchId] asks for a read that would only be
  /// given the last request's end.
  Future<void> _untilAnswerable(String batchId) async {
    final until = _elapsed() + maxAge;
    while (!_closed) {
      final live = _followed[batchId]?.live;
      final endedAt = _request?.endedAt;
      if (live == null ||
          !live.joined ||
          _cueOf(live) != ImportReadCue.spaced ||
          endedAt == null) {
        return;
      }
      final youngUntil = endedAt + maxAge;
      final left = (youngUntil < until ? youngUntil : until) - _elapsed();
      if (left <= Duration.zero) return;
      // News ends it early, and changes nothing here.
      await pause(batchId, _wholeMilliseconds(left));
    }
  }

  /// [wait], rounded up: a timer counts whole milliseconds, and one that came
  /// early would find its read not due yet.
  static Duration _wholeMilliseconds(Duration wait) =>
      Duration(milliseconds: (wait.inMicroseconds / 1000).ceil());

  /// Whether [request] ended less than [maxAge] ago.
  bool _isYoung(_Request request) => switch (request.endedAt) {
    final endedAt? => _elapsed() - endedAt < maxAge,
    null => false,
  };

  /// The latest request, where it can answer a read of [batchId], held as
  /// [live], or a new one.
  _Request _requestFor(String batchId, ImportLiveBatch? live) {
    final onlyOne = _followed.length == 1 && _followed.containsKey(batchId);
    final own = onlyOne ? batchId : null;
    if (_request case final latest?
        when latest.own == own &&
            (latest.endedAt == null || _isYoung(latest))) {
      // Sent before the batch ended, it may not say so.
      final skips =
          live != null &&
          _cueOf(live) == ImportReadCue.atOnce &&
          latest.sentAt < live.atOnceAt;
      if (!skips) return latest;
      _skippedAt = _elapsed();
    }

    final request = _request = _Request(own: own, sentAt: ++_sequence);
    // The reads that join it take its error; this copy of it is dropped.
    request.answer = _send(request)..ignore();
    return request;
  }

  Future<List<ImportBatch>> _send(_Request request) async {
    // Those followed as it was sent: a batch started since isn't in it.
    final sought = {..._followed.keys};
    final List<ImportBatch> batches;
    try {
      batches = switch (request.own) {
        final own? => [await _remote.fetchImport(own)],
        null => await _remote.fetchImports(limit: _listed),
      };
    } on Object catch (error, stackTrace) {
      // A failure is held to [maxAge] too.
      request.endedAt = _elapsed();
      for (final followed in _followed.values) {
        followed.live?.readFailed(sentAt: request.sentAt);
      }
      _logFailure(error, stackTrace);
      _schedule();
      rethrow;
    }

    // Before any of the reads that joined it goes on.
    request.endedAt = _drawnAt = _elapsed();
    for (final batch in batches) {
      _followed[batch.batchId]?.take(request, batch);
    }
    if (request.own == null) _widenFor(sought, batches);
    _schedule();
    return batches;
  }

  /// Has the next list request ask for more, where [batches] lacks one of
  /// those [sought].
  void _widenFor(Set<String> sought, List<ImportBatch> batches) {
    final held = {for (final batch in batches) batch.batchId};
    if (held.containsAll(sought)) return;
    _listed = math.min(_listed * 2, GamesRemoteDataSource.maxPageSize);
  }

  void _logFailure(Object error, StackTrace stackTrace) {
    if (error is GamesRemoteTransientException ||
        error is GamesForbiddenException) {
      return;
    }
    _logger.warn(
      'Polling the import failed',
      error: error,
      stackTrace: stackTrace,
    );
  }

  // ── Waking ───────────────────────────────────────────────────────────

  /// Sets the timer for the next wake, in place of any before it.
  ///
  /// It is a timer even for a wake due now: the followers of a batch all
  /// pause in the same turn, and one wake is to end every one of them.
  void _schedule() {
    _waking?.cancel();
    _waking = null;
    if (_closed) return;

    final now = _elapsed();
    Duration? next;
    var due = <String>[];
    for (final MapEntry(key: batchId, value: followed) in _followed.entries) {
      final at = _wakeOf(batchId, followed, now);
      if (at == null || (next != null && at > next)) continue;
      if (next == null || at < next) due = [];
      next = at;
      due.add(batchId);
    }
    if (next == null) return;
    // It wakes what it was set for, whatever the clock says by then.
    _waking = Timer(_wholeMilliseconds(next - now), () => _wake(due));
  }

  /// When to wake the pauses of [batchId], or null while nothing asks for it.
  Duration? _wakeOf(String batchId, _Followed followed, Duration now) {
    final live = followed.live;
    if (live == null || (_pauses[batchId]?.isEmpty ?? true)) return null;
    final floor = switch (_drawnAt) {
      final drawnAt? => _later(now, drawnAt + redrawGap),
      null => now,
    };
    if (followed.changed) return floor;
    if (!live.joined || _cueOf(live) != ImportReadCue.spaced) return null;
    final latest = _request;
    if (latest == null) return floor;
    // Its end sets the timer again.
    final endedAt = latest.endedAt;
    return endedAt == null ? null : _later(floor, endedAt + maxAge);
  }

  static Duration _later(Duration a, Duration b) => a > b ? a : b;

  void _wake(List<String> batchIds) {
    _drawnAt = _elapsed();
    for (final batchId in batchIds) {
      _followed[batchId]?.changed = false;
      _endPauses(batchId);
    }
    _schedule();
  }

  void _endPauses(String batchId) {
    final now = _elapsed();
    for (final pause in _pauses.remove(batchId) ?? const <_Pause>{}) {
      pause.end(now - pause.since);
    }
  }
}

/// One batch followed.
class _Followed {
  _Followed(this.live);

  /// What is known of it live; null with no live topics.
  final ImportLiveBatch? live;

  StreamSubscription<LiveTopicEvent>? listening;

  /// When the request whose answer it last took ended, and that request's
  /// number.
  Duration? answeredAt;
  int _takenAt = 0;

  /// Whether a frame has said something since its pauses last woke.
  bool changed = false;

  /// Takes [batch] from the answer to [request], unless it has that answer or
  /// a later one.
  void take(_Request request, ImportBatch batch) {
    if (request.sentAt <= _takenAt) return;
    _takenAt = request.sentAt;
    answeredAt = request.endedAt;
    live?.answer(batch, sentAt: request.sentAt);
  }

  /// Cancelling the listen ends the follow of the live topic.
  void end() => listening?.cancel().ignore();
}

/// One request for the batches followed.
class _Request {
  _Request({required this.own, required this.sentAt});

  /// The batch whose own route it asked; null for the list route.
  final String? own;

  /// Its number among everything heard and sent.
  final int sentAt;

  late final Future<List<ImportBatch>> answer;

  /// When it ended, with an answer or a failure. Null while it is in flight.
  Duration? endedAt;
}

/// One follower's pause.
class _Pause {
  _Pause(this.since);

  final Duration since;
  late final Timer timer;
  final Completer<Duration> _completer = Completer();

  Future<Duration> get ended => _completer.future;

  void end(Duration waited) {
    timer.cancel();
    _completer.complete(waited);
  }
}
