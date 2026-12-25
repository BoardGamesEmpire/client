import 'dart:math' as math;

import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Where an invite list stood as an action began, for
/// [InvitePages.settle].
typedef InviteActionMark = ({int mores, int clears});

/// One paged list of invites read from the server, and the reads that fill
/// it: the household's invite list, the invite inbox and the sent invites
/// (#455) share it.
///
/// [T] is the invite type a list holds; `idOf` reads a row's id, which is
/// how a row is found again to settle, and how a More drops rows already
/// shown.
///
/// The DataGateway list's rules (#41). The rows live here rather than only
/// in a bloc's emitted state, so an action that ends after a reload still
/// has a row to settle. Of two overlapping reads, the one asked for last
/// wins, whichever answers first.
///
/// A read covers every row shown, not just the first page, so that reading
/// the list again keeps the rows More added (#835). Past `maxPageSize` rows,
/// it takes several requests.
///
/// More asks for the page holding the first row not shown yet. That is the
/// next page until an action drops a row: the server's rows then move up,
/// and asking for the next page would skip one. Rows already shown, or
/// shown when More was asked for, are dropped from the answer. A More asked
/// for while the list is being read again waits for that read, showing as
/// loading meanwhile, rather than being lost.
///
/// An action that drops a row while a More is out can move the server's
/// rows under it: the More's page may be read after the action's write and
/// skip a row, whichever answers first. Rows past that page say nothing
/// about the gap, so the bloc reads the list again instead (see
/// [moreMark]).
///
/// An action that spans a [clear] ends over rows read after it began. The
/// server may have answered that read before the action's write, and left
/// out a row the action has since brought under the filter, so [settle]
/// asks for the list again.
class InvitePages<T extends Object> {
  InvitePages({
    required this._fetch,
    required this._idOf,
    required this._pageSize,
    required this._logger,
    this._maxPageSize = PartyInviteRemoteDataSource.maxPageSize,
  }) : assert(
         _pageSize > 0 && _maxPageSize >= _pageSize,
         'a page has rows, and fits the largest one',
       );

  final Future<PaginatedResult<T>> Function(int page, int limit) _fetch;
  final String Function(T invite) _idOf;
  final int _pageSize;

  /// The most rows the server answers one request with.
  final int _maxPageSize;
  final BgeLogger _logger;

  /// The rows on screen. Null until a read succeeds, and again after one
  /// fails or is refused, unless [load] was told to keep them.
  List<T>? rows;

  /// Whether the server has more rows past the ones shown.
  bool get hasMore => _hasMore;
  bool _hasMore = false;

  /// Whether a More is in flight, or waiting for a read to end.
  bool get loadingMore => _loadingMore || moreWaiting;
  bool _loadingMore = false;

  /// A More was asked for during a read, and is to be asked for again once
  /// [load] has answered.
  bool get moreWaiting => _moreWaiting;
  bool _moreWaiting = false;

  /// The last page read, counted in pages of [_pageSize].
  int _page = 0;

  /// The last More added nothing new, though the server said there was
  /// more. The next one moves past it instead of asking for it again.
  bool _stalled = false;

  /// Which read is the latest. An older one that answers late is dropped.
  int _readSequence = 0;

  /// The latest read that has answered.
  int _readAnswered = 0;

  /// Whether a read of the list is in flight.
  bool get reading => _readAnswered != _readSequence;

  /// How many Mores have asked the server.
  int _moresAsked = 0;

  /// A mark taken as an action starts, for [moreSince].
  ///
  /// A More already in flight counts as asked after the mark: the server
  /// may read its page after the action's write.
  int get moreMark => _loadingMore ? _moresAsked - 1 : _moresAsked;

  /// Whether a More has asked the server since [mark] was taken.
  bool moreSince(int mark) => _moresAsked != mark;

  /// How many times the rows were forgotten for another filter.
  int _clears = 0;

  /// A mark taken as an action starts, for [settle].
  InviteActionMark get actionMark => (mores: moreMark, clears: _clears);

  /// Forgets the rows, for a list that starts over under another filter.
  void clear() {
    rows = null;
    _moreWaiting = false;
    _clears++;
  }

  /// Settles an action on the row [id], begun at [mark], against the rows
  /// as they are now: a reload or another row's action may have landed.
  ///
  /// [after] is the invite as the server left it, which replaces the row,
  /// or drops it when [admits] says it no longer belongs. Null for an
  /// action that failed or was refused, which says nothing about the row,
  /// so whatever is there now stays.
  ///
  /// Answers whether the list is to be read again: a read is in flight, a
  /// dropped row may have been skipped by a More, or the rows were read
  /// under a filter set after the action began.
  bool settle(
    String id,
    T? after,
    InviteActionMark mark, {
    required bool Function(T invite) admits,
  }) {
    final shown = rows;
    final dropped = after != null && !admits(after);
    if (shown != null && after != null) {
      rows = [
        for (final invite in shown)
          if (_idOf(invite) != id) invite else if (!dropped) after,
      ];
    }
    final skipped = dropped && moreSince(mark.mores);
    final refiltered = after != null && _clears != mark.clears;
    return reading || skipped || refiltered;
  }

  /// Reads into [rows] as many rows as are shown, in whole pages, or one
  /// page where none are.
  ///
  /// Up to the largest page size that is one request. Past it, requests run
  /// one after another, so the last can read more rows than were shown, and
  /// [rows] changes only once it has answered. A row a later request answers
  /// again, as when the server's rows moved down between them, is dropped.
  ///
  /// Answers false when a later read was asked for meanwhile, whose answer
  /// stands instead. Throws what a request threw, leaving [rows] null, unless
  /// a later read was asked for.
  ///
  /// Where [keepsRowsOn] answers true for what was thrown, the rows stay as
  /// they were, for a read whose failure is no reason to take them away. A
  /// More waiting for it is then still [moreWaiting], and is to be asked for
  /// again as after a read that answered.
  Future<bool> load({bool Function(Object error)? keepsRowsOn}) async {
    final read = ++_readSequence;
    // A More in flight answers for rows this read replaces; it is dropped
    // when it lands.
    _loadingMore = false;
    final shown = rows?.length ?? 0;
    final extent = math.max(1, (shown / _pageSize).ceil()) * _pageSize;
    // A multiple of the page size either way, so each request starts where
    // the last ended, and More's page after them does too.
    final limit = math.min(extent, _maxPageSize ~/ _pageSize * _pageSize);
    try {
      final found = <T>[];
      final ids = <String>{};
      var requests = 0;
      var hasMore = true;
      while (hasMore && requests * limit < extent) {
        final result = await _fetch(++requests, limit);
        if (read != _readSequence) return false;
        found.addAll(result.items.where((invite) => ids.add(_idOf(invite))));
        hasMore = result.meta.hasMore;
      }
      rows = found;
      _page = requests * limit ~/ _pageSize;
      _hasMore = hasMore;
      _stalled = false;
      if (!_hasMore) _moreWaiting = false;
      return true;
    } on Object catch (error) {
      if (read != _readSequence) return false;
      if (keepsRowsOn == null || !keepsRowsOn(error)) clear();
      rethrow;
    } finally {
      if (read == _readSequence) _readAnswered = read;
    }
  }

  /// Reads the next page into [rows], calling [changed] whenever there is
  /// something new to show: as it starts and as it ends. A failure leaves
  /// the rows shown, which are still right, for More to be tried again.
  ///
  /// Answers what the read failed with, after [changed] has shown the rows
  /// it left: null where it didn't fail, or wasn't sent, or a later read
  /// replaced it. A list can tell a refusal from it, which trying again
  /// won't mend.
  Future<Object?> more(void Function() changed) async {
    final shown = rows;
    if (shown == null || !_hasMore || _loadingMore) return null;
    if (reading) {
      if (!_moreWaiting) {
        _moreWaiting = true;
        changed();
      }
      return null;
    }

    _moreWaiting = false;
    final read = _readSequence;
    final page = _stalled ? _page + 1 : shown.length ~/ _pageSize + 1;
    _loadingMore = true;
    _moresAsked++;
    changed();
    Object? failure;
    try {
      final result = await _fetch(page, _pageSize);
      if (read != _readSequence) return null;
      final current = rows ?? <T>[];
      // A row shown when More was asked for and gone now was settled
      // meanwhile; this answer was read before that, so it must not bring
      // the row back.
      final known = {
        for (final invite in [...shown, ...current]) _idOf(invite),
      };
      final fresh = [
        for (final invite in result.items)
          if (!known.contains(_idOf(invite))) invite,
      ];
      rows = [...current, ...fresh];
      _page = page;
      _hasMore = result.meta.hasMore;
      _stalled = fresh.isEmpty && _hasMore;
    } on Object catch (error, stackTrace) {
      if (read != _readSequence) return null;
      _logger.warn(
        'Invite page $page failed',
        error: error,
        stackTrace: stackTrace,
      );
      failure = error;
    }
    _loadingMore = false;
    changed();
    return failure;
  }
}
