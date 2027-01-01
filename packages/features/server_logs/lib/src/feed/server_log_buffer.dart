import 'package:server_logs/src/feed/server_log_entry.dart';
import 'package:server_logs/src/wire/server_log_frame.dart';
import 'package:server_logs/src/wire/server_log_level.dart';

/// The records the page holds, newest first (#1527): the ones shown, and the
/// ones that wait while the list is held still for someone reading it.
///
/// Both are bounded, so a server logging at Trace can't fill the device's
/// memory. It has no clock and follows nothing: the bloc feeds it.
final class ServerLogBuffer {
  ServerLogBuffer({this.maxRecords = 1000});

  /// The most records shown, and the most waiting.
  final int maxRecords;

  /// The most lines of any kind, in each. Notes of missing records aren't
  /// records, and a server that leaves everything out sends them without end.
  int get _maxEntries => 2 * maxRecords;

  int _nextId = 0;
  List<ServerLogEntry> _shown = const [];
  List<ServerLogEntry> _waiting = const [];
  int _skipped = 0;

  /// A waiting gap that was let go since the last [release]. It counts as no
  /// record, so [_skipped] alone could say that nothing is missing.
  ServerLogGapEntry? _gapLetGo;

  /// What the list shows. A new list on each change, and never changed after.
  List<ServerLogEntry> get shown => _shown;

  /// What waits to be shown.
  List<ServerLogEntry> get waiting => _waiting;

  /// How many waiting records were let go since the last [release], the ones
  /// a waiting [ServerLogDroppedEntry] counted included.
  int get skipped => _skipped;

  /// Adds a [group] of frames that came close together, and returns the
  /// entries of its records, newest first.
  ///
  /// The server sends a frame for each level, so a group is put in the order
  /// its records were logged. It goes above what is there whatever its times
  /// say: a process whose clock is behind would otherwise add its records out
  /// of sight.
  List<ServerLogRecordEntry> add(
    List<ServerLogFrame> group, {
    required bool held,
  }) {
    final lines = _inOrder(group);
    if (lines.isNotEmpty) _put(lines, held: held);
    return [...lines.whereType<ServerLogRecordEntry>()];
  }

  /// Marks here as where the connection was lost, or where [level] is on
  /// again after the reader had turned it off.
  void addGap({required bool held, ServerLogLevel? level}) {
    final newest = _waiting.firstOrNull ?? _shown.firstOrNull;
    if (newest is ServerLogGapEntry && newest.level == level) return;
    _put([ServerLogGapEntry(_nextId++, level: level)], held: held);
  }

  /// Shows what waits, with a line between it and what was shown when some of
  /// it was let go: how many records, or the gap when it was no record.
  void release() {
    if (_waiting.isEmpty) return;
    final waiting = [
      ..._waiting,
      if (_skipped > 0)
        ServerLogSkippedEntry(_nextId++, count: _skipped)
      else
        ?_gapLetGo,
    ];
    _waiting = const [];
    _skipped = 0;
    _gapLetGo = null;
    _put(waiting, held: false);
  }

  void clear() {
    _shown = const [];
    _waiting = const [];
    _skipped = 0;
    _gapLetGo = null;
  }

  void _put(List<ServerLogEntry> newer, {required bool held}) {
    final all = _joined(newer, held ? _waiting : _shown);
    // One line fewer waits than shows, so that a [release] has room for the
    // line that says what was let go.
    final kept = _keptOf(all, held ? _maxEntries - 1 : _maxEntries);
    final list = List<ServerLogEntry>.unmodifiable(all.take(kept));
    if (!held) {
      _shown = list;
      return;
    }

    _waiting = list;
    for (final entry in all.skip(kept)) {
      _skipped += switch (entry) {
        ServerLogRecordEntry() => 1,
        ServerLogDroppedEntry(:final count) => count,
        ServerLogGapEntry() || ServerLogSkippedEntry() => 0,
      };
      // There is room for one, and a lost connection is about every level.
      if (entry is ServerLogGapEntry &&
          (_gapLetGo == null || entry.level == null)) {
        _gapLetGo = entry;
      }
    }
  }

  /// How many of [entries], from the newest, are within [maxRecords] and
  /// [most] lines. A note just after the last record kept stays, as it is about
  /// that record's time.
  int _keptOf(List<ServerLogEntry> entries, int most) {
    var records = 0;
    for (var i = 0; i < entries.length; i++) {
      if (i == most) return i;
      if (entries[i] is ServerLogRecordEntry && ++records > maxRecords) {
        return i;
      }
    }
    return entries.length;
  }

  /// The lines of [group], newest first.
  List<ServerLogEntry> _inOrder(List<ServerLogFrame> group) {
    // Sorted with its place as the tie, as `List.sort` isn't stable.
    final records = [
      for (final frame in group)
        for (final record in frame.records) (frame: frame, record: record),
    ];
    final order = List.generate(records.length, (i) => i)
      ..sort((a, b) {
        final byTime = records[a].record.time.compareTo(records[b].record.time);
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    final newestOf = {for (final i in order) records[i].frame: i};

    final oldestFirst = <ServerLogEntry>[];
    void addDropped(ServerLogFrame frame) {
      if (frame.dropped == 0) return;
      oldestFirst.add(
        ServerLogDroppedEntry(
          _nextId++,
          level: frame.level,
          processRole: frame.processRole,
          count: frame.dropped,
        ),
      );
    }

    for (final i in order) {
      final (:frame, :record) = records[i];
      oldestFirst.add(ServerLogRecordEntry(_nextId++, record));
      if (newestOf[frame] == i) addDropped(frame);
    }
    group.where((frame) => frame.records.isEmpty).forEach(addDropped);

    return _joined(oldestFirst.reversed, const []);
  }

  /// [newer] above [older], with notes of records left out that say the same
  /// of one level and process role made one.
  List<ServerLogEntry> _joined(
    Iterable<ServerLogEntry> newer,
    List<ServerLogEntry> older,
  ) {
    final joined = <ServerLogEntry>[];
    for (final entry in newer.followedBy(older)) {
      final above = joined.lastOrNull;
      if (above is ServerLogDroppedEntry &&
          entry is ServerLogDroppedEntry &&
          above.level == entry.level &&
          above.processRole == entry.processRole) {
        // The older one's id, so that its row stays where it is.
        joined.last = ServerLogDroppedEntry(
          entry.id,
          level: entry.level,
          processRole: entry.processRole,
          count: entry.count + above.count,
        );
      } else {
        joined.add(entry);
      }
    }
    return joined;
  }
}
