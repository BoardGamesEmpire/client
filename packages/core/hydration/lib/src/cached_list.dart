import 'package:hydration/src/hydration_status.dart';

/// What a cached list shows, derived from what its cache and its hydrate
/// have said (#574).
///
/// Each list bloc maps these onto its own states, so no screen changes.
sealed class CachedListShow<T> {
  const CachedListShow();
}

/// The read failed, or ended with nothing read. Held until fresh rows
/// arrive.
final class CachedListShowsError<T> extends CachedListShow<T> {
  const CachedListShowsError();
}

/// Nothing is known yet: the cache has not answered, or it answered empty
/// while the first pass is still filling it.
final class CachedListShowsLoading<T> extends CachedListShow<T> {
  const CachedListShowsLoading();
}

/// The rows are up, empty or not.
final class CachedListShowsRows<T> extends CachedListShow<T> {
  const CachedListShowsRows({
    required this.rows,
    required this.firstFill,
    required this.refreshFailed,
  });

  final List<T> rows;

  /// A pass is running and none has landed this session.
  final bool firstFill;

  /// [Hydration.lastPassFailed]: a pass starting leaves the rows exactly as
  /// stale as the failure left them, so only one that lands clears it.
  final bool refreshFailed;
}

/// The cache side of a cached list: the rows, the held read error, whether
/// the stream ended, and the last [Hydration] (#574).
///
/// The household list, the collection list and the events overview carried
/// this derivation as three copies. Each bloc keeps its own subscriptions,
/// annotations and states, and feeds this holder from them. [show] is the
/// pure derivation, so a fix to the held error or the first-fill rule is
/// made once.
///
/// ## What the sources mean together
///
/// | cache | hydrate | shows |
/// |---|---|---|
/// | nothing yet | any | loading |
/// | empty | running, no pass ever landed this session | loading, not empty |
/// | empty | anything else | rows, none |
/// | rows | any | rows, never hidden |
/// | error | any | error, until the cache speaks again |
/// | ended, nothing read | any, now or later | error |
/// | ended, rows read | any | those rows, frozen |
///
/// Loading there means unknown, not empty. A populated cache is never
/// hidden, and a hydrate result is an annotation, not data: letting it lift
/// the error would show a list nobody could read.
final class CachedListReads<T> {
  List<T>? _rows;
  bool _readFailed = false;
  bool _ended = false;

  /// What the hydrate last reported. The default is also what an absent
  /// hydrate means: idle, nothing confirmed, nothing failed.
  Hydration hydration = const Hydration();

  /// Null until the cache has answered at all, which is not the same as
  /// having answered with nothing.
  List<T>? get rows => _rows;

  /// Set by a failed read, cleared by the next rows. A stream that ended
  /// with nothing read sets it too, and nothing clears it then.
  bool get readFailed => _readFailed;

  /// Whether the cache stream has ended, after which nothing reads it
  /// again.
  bool get ended => _ended;

  /// Rows are the one thing that clears a failed read: they are proof the
  /// stream recovered.
  void rowsArrived(List<T> rows) {
    _readFailed = false;
    _rows = rows;
  }

  /// A failed read whose stream may still be open. The rows already read
  /// are kept, but [show] is the error until fresh rows arrive.
  void failed() => _readFailed = true;

  /// Marks the stream ended.
  ///
  /// With rows already read it changes nothing else and returns false: the
  /// rows stay up while the route is popped around them. With nothing read
  /// there is no answer to show and none coming, so it holds the error for
  /// good, as a failed read would, and returns true.
  bool streamEnded() {
    _ended = true;
    if (_rows != null) return false;
    _readFailed = true;
    return true;
  }

  /// A failed read whose stream is still open: a retry may subscribe
  /// again.
  bool get canResubscribe => _readFailed && !_ended;

  CachedListShow<T> get show {
    if (_readFailed) return const CachedListShowsError();

    final rows = _rows;
    if (rows == null) return const CachedListShowsLoading();

    // "Filling" means the emptiness has never been confirmed, not merely
    // that a pass is running: once a pass has landed the answer is known,
    // and re-checking it must not un-render the list on every entry. It is
    // this session's passes, as an earlier session's empty cache may be one
    // this pass is about to fill.
    final firstFill =
        hydration.state == HydrationState.running && !hydration.everRefreshed;
    if (rows.isEmpty && firstFill) return const CachedListShowsLoading();

    return CachedListShowsRows(
      rows: rows,
      firstFill: firstFill,
      refreshFailed: hydration.lastPassFailed,
    );
  }
}
