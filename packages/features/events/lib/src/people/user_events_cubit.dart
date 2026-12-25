import 'package:equatable/equatable.dart';
import 'package:events/src/overview/event_groups.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

enum UserEventsStatus { loading, failed, ready }

/// The page after the first.
enum UserEventsMore { idle, loading, failed }

final class UserEventsState extends Equatable {
  const UserEventsState({
    this.rows = const [],
    this.status = UserEventsStatus.loading,
    this.moreStatus = UserEventsMore.idle,
    this.complete = false,
  });

  /// The other user's upcoming events, in the server's order.
  final List<EventRow> rows;

  final UserEventsStatus status;
  final UserEventsMore moreStatus;

  /// Whether the last page has landed.
  final bool complete;

  UserEventsState copyWith({
    List<EventRow>? rows,
    UserEventsStatus? status,
    UserEventsMore? moreStatus,
    bool? complete,
  }) => UserEventsState(
    rows: rows ?? this.rows,
    status: status ?? this.status,
    moreStatus: moreStatus ?? this.moreStatus,
    complete: complete ?? this.complete,
  );

  @override
  List<Object?> get props => [rows, status, moreStatus, complete];
}

/// Reads another user's upcoming events, a page at a time, for the section of
/// their profile (#1330).
///
/// Nothing is written to the cache: the rows are the server's answer to this
/// viewer now.
///
/// The rows keep the server's order, soonest first. One that is no longer
/// upcoming as its page lands, by [groupEvents]' rule, is left out, so a page
/// may add none and yet not be the last.
///
/// A failed read says so, and is never an empty list. A failed page after the
/// first keeps the rows already shown. A row a later page repeats is shown
/// once.
class UserEventsCubit extends Cubit<UserEventsState> {
  UserEventsCubit({
    required this._remote,
    required this._userId,
    this._pageSize = 20,
    DateTime Function()? now,
    BgeLogger? logger,
  }) : _now = now ?? DateTime.now,
       _logger = logger ?? BgeLogger('bge.events.people'),
       super(const UserEventsState());

  final EventRemoteDataSource _remote;
  final String _userId;
  final int _pageSize;
  final DateTime Function() _now;
  final BgeLogger _logger;

  /// Counts the reads from page 1, so that an answer to an older one changes
  /// nothing.
  int _generation = 0;

  /// The page [loadMore] asks for.
  int _nextPage = 2;

  /// Reads page 1, replacing what is shown.
  Future<void> load() async {
    if (isClosed) return;
    final generation = ++_generation;
    emit(const UserEventsState());

    try {
      final page = await _remote.fetchUserEvents(_userId, limit: _pageSize);
      if (isClosed || generation != _generation) return;
      _nextPage = 2;
      emit(
        UserEventsState(
          rows: _upcoming(page.items, const []),
          status: UserEventsStatus.ready,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report("Reading another user's events failed", error, stackTrace);
      emit(const UserEventsState(status: UserEventsStatus.failed));
    }
  }

  /// Reads the next page and appends it. Does nothing while a page is being
  /// read, before the first has landed, or once the last has.
  Future<void> loadMore() async {
    if (isClosed ||
        state.status != UserEventsStatus.ready ||
        state.moreStatus == UserEventsMore.loading ||
        state.complete) {
      return;
    }
    final generation = _generation;
    emit(state.copyWith(moreStatus: UserEventsMore.loading));

    try {
      final page = await _remote.fetchUserEvents(
        _userId,
        page: _nextPage,
        limit: _pageSize,
      );
      if (isClosed || generation != _generation) return;
      _nextPage++;
      emit(
        state.copyWith(
          rows: [...state.rows, ..._upcoming(page.items, state.rows)],
          moreStatus: UserEventsMore.idle,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report(
        "Reading more of another user's events failed",
        error,
        stackTrace,
      );
      emit(state.copyWith(moreStatus: UserEventsMore.failed));
    }
  }

  /// The rows for the events of [page] that are upcoming and not in [shown],
  /// each once, in the page's order. [groupEvents] sorts by start and then
  /// id, which is not the server's order, so it only says which they are.
  List<EventRow> _upcoming(List<EventSnapshot> page, List<EventRow> shown) {
    final upcoming = {
      for (final row in groupEvents([
        for (final snapshot in page)
          EventListItem(
            event: snapshot.event,
            occurrences: snapshot.occurrences,
            attendance: snapshot.attendance,
          ),
      ], now: _now()).stillHappening)
        row.event.id: row,
    };
    final ids = {for (final row in shown) row.event.id};
    return [
      for (final snapshot in page)
        if (ids.add(snapshot.event.id)) ?upcoming[snapshot.event.id],
    ];
  }

  /// Says a read failed. The server's own failures are expected and only
  /// logged. Anything else, such as an id that is no path segment, is the
  /// caller's bug: it is reported too, and the read still fails in place
  /// rather than escaping the load that nobody awaits.
  void _report(String message, Object error, StackTrace stackTrace) {
    _logger.warn(message, error: error, stackTrace: stackTrace);
    if (error is! EventRemoteException) addError(error, stackTrace);
  }
}
