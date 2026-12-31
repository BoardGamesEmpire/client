import 'dart:math' as math;

import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:game_catalog/src/import/import_live_frame.dart';
import 'package:models/domain.dart';

/// Whether an import batch should be read again, and how soon.
enum ImportReadCue {
  none,

  /// As soon as the reads' usual gap allows.
  spaced,

  /// Now, whatever the gap.
  atOnce,
}

/// A batch as it stands, and the ids of the jobs whose status only a live
/// frame has given, which no read has confirmed.
typedef ImportBatchReport = ({ImportBatch batch, Set<String> unconfirmed});

/// One import batch as its live topic and its reads tell it (#1131): the last
/// answer, with the frames heard since on top, and whether to read again.
///
/// It has no clock and sends nothing. Whoever follows the batch numbers what
/// it hears and what it sends in one rising sequence, and says each number
/// here, so an answer is known to be from before a frame or after it.
///
/// ## Frames
///
/// A frame only moves its job forward: pending, then running, then ended.
/// The server doesn't order them, so one that would move its job back, or
/// leave it where it is, says nothing. One for a job no answer has listed yet
/// is kept until one does. The server writes a status before it sends the
/// frame, so an answer to a request sent after a frame already has it, and
/// replaces it.
///
/// ## Reading again
///
/// A frame can't end an import. The server adds jobs to a batch and cancels
/// them without a frame, and a failure's doesn't say why. So a frame that
/// tells of an end asks for a read ([cue]): a failed job, a completed one
/// that leaves its game's import with every job ended, and the batch's own
/// end. So does a frame for a job the last answer lacks, a join, since
/// anything may have happened before it, and [lookAgain].
///
/// Once an answer has every job ended there is no more to hear, and nothing
/// asks for a read again.
class ImportLiveBatch {
  /// Whether the live topic is joined, so that frames arrive.
  bool joined = false;

  /// The last answer taken, and the number of the request it came from.
  ImportBatch? _answer;
  int _sentAt = -1;

  /// The jobs of [_answer], by their ids.
  Map<String, ImportJob> _jobs = const {};

  /// The jobs of each game's import that a job is in, by the job's id. Split
  /// only once a completed job asks.
  Map<String, List<List<String>>>? _imports;

  /// Whether [_answer] has every job ended.
  bool _final = false;

  /// The frames that move their job on from [_answer], or whose job it
  /// lacks, by the job's id.
  final Map<String, ({ImportJobFrame frame, int seq})> _frames = {};

  /// The number of the latest cause of each cue; null where it doesn't
  /// stand. Apart, since `import:batch-completed` can come before the last
  /// job's frame: that late frame must not make the read at once look
  /// unsatisfied, and send it twice.
  int? _spacedCue;
  int? _atOnceCue;

  ImportBatchReport? _report;

  /// The number of the latest `import:batch-completed`; 0 before one.
  int get atOnceAt => _atOnceAt;
  int _atOnceAt = 0;

  /// Whether to read the batch again.
  ImportReadCue get cue => _atOnceCue != null
      ? ImportReadCue.atOnce
      : _spacedCue != null
      ? ImportReadCue.spaced
      : ImportReadCue.none;

  /// The batch as it stands, or null before an answer. Its `batch` is one
  /// instance until a job of it changes.
  ImportBatchReport? get report => _report ??= _reported();

  /// The live topic joined, as number [seq].
  void join(int seq) {
    joined = true;
    _cueSpaced(seq);
  }

  /// Asks for a read, as number [seq]: frames may have been missed with the
  /// live topic still said to be joined.
  void lookAgain(int seq) {
    if (!_final) _cueSpaced(seq);
  }

  /// Takes [frame], heard as number [seq], and answers whether it changed
  /// anything or asked for a read.
  bool hear(ImportLiveFrame frame, int seq) {
    if (_final) return false;
    switch (frame) {
      case ImportBatchCompletedFrame():
        _atOnceAt = _atOnceCue = seq;
        return true;
      case ImportJobFrame(:final jobId):
        final rank = _rank(frame.status);
        if (_frames[jobId] case final kept?
            when _rank(kept.frame.status) >= rank) {
          return false;
        }
        if (_jobs[jobId] case final job? when _rank(job.status) >= rank) {
          return false;
        }
        _frames[jobId] = (frame: frame, seq: seq);
        if (_answer == null) return true;
        if (_jobs.containsKey(jobId)) _report = null;
        if (_asksForRead(frame)) _cueSpaced(seq);
        return true;
    }
  }

  /// Takes [batch], the answer to the request sent as number [sentAt]. One
  /// sent before the answer already held is ignored.
  void answer(ImportBatch batch, {required int sentAt}) {
    if (sentAt < _sentAt) return;
    _sentAt = sentAt;
    _answer = batch;
    _jobs = {for (final job in batch.jobs) job.jobId: job};
    _imports = null;
    _report = null;
    _final = _jobs.isNotEmpty && _jobs.keys.every(_answeredEnded);
    if (_final) {
      _frames.clear();
      _spacedCue = _atOnceCue = null;
      return;
    }

    _frames.removeWhere(
      (jobId, heard) =>
          heard.seq <= sentAt ||
          switch (_jobs[jobId]) {
            final job? => _rank(job.status) >= _rank(heard.frame.status),
            null => false,
          },
    );
    if ((_spacedCue ?? 0) <= sentAt) _spacedCue = null;
    if (_atOnceAt <= sentAt) _atOnceCue = null;
    // Before an answer, or before its siblings had ended, a frame could not
    // ask for the read it now does.
    for (final (:frame, :seq) in _frames.values) {
      if (_asksForRead(frame)) _cueSpaced(seq);
    }
  }

  /// The request sent as number [sentAt] failed: a read at once it was for is
  /// tried again after the usual gap. One asked for since it was sent stands.
  void readFailed({required int sentAt}) {
    final asked = _atOnceCue;
    if (asked == null || asked > sentAt) return;
    _atOnceCue = null;
    _cueSpaced(asked);
  }

  void _cueSpaced(int seq) => _spacedCue = math.max(_spacedCue ?? 0, seq);

  /// Whether [frame], kept in [_frames], tells of something only a read can
  /// settle.
  bool _asksForRead(ImportJobFrame frame) {
    final jobId = frame.jobId;
    if (!_jobs.containsKey(jobId)) return true;
    return switch (frame.status) {
      ImportJobStatus.failed => true,
      ImportJobStatus.completed =>
        (_imports ??= _split())[jobId]?.any((jobs) => jobs.every(_ended)) ??
            false,
      _ => false,
    };
  }

  Map<String, List<List<String>>> _split() {
    final imports = <String, List<List<String>>>{};
    for (final view in importBatchViews(_answer!).values) {
      final jobs = [for (final job in view.jobs) job.jobId];
      for (final jobId in jobs) {
        (imports[jobId] ??= []).add(jobs);
      }
    }
    return imports;
  }

  bool _answeredEnded(String jobId) => _rank(_jobs[jobId]!.status) == _endRank;

  /// Whether the job [jobId] has ended, by the answer or by a frame.
  bool _ended(String jobId) =>
      _answeredEnded(jobId) ||
      switch (_frames[jobId]) {
        (:final frame, seq: _) => _rank(frame.status) == _endRank,
        null => false,
      };

  ImportBatchReport? _reported() {
    final answer = _answer;
    if (answer == null) return null;
    final unconfirmed = {
      for (final jobId in _frames.keys)
        if (_jobs.containsKey(jobId)) jobId,
    };
    if (unconfirmed.isEmpty) return (batch: answer, unconfirmed: const {});
    return (
      batch: answer.copyWith(
        jobs: [
          for (final job in answer.jobs)
            switch (_frames[job.jobId]) {
              (:final frame, seq: _) => job.copyWith(
                status: frame.status,
                gameId: frame.gameId ?? job.gameId,
              ),
              null => job,
            },
        ],
      ),
      unconfirmed: unconfirmed,
    );
  }

  static const _endRank = 2;

  /// How far on a job in [status] is.
  static int _rank(ImportJobStatus status) => switch (status) {
    ImportJobStatus.pending => 0,
    ImportJobStatus.running || ImportJobStatus.unknown => 1,
    ImportJobStatus.completed ||
    ImportJobStatus.failed ||
    ImportJobStatus.cancelled => _endRank,
  };
}
