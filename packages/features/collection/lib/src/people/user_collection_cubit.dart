import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/src/people/user_collection_state.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Reads another user's collection, a page at a time, for the preview on
/// their profile and for their full list (#540), and of their favorites alone
/// (#1546).
///
/// Nothing is written to the cache: the rows are the server's answer to this
/// viewer now, and the server keeps this route out of its own cache so that
/// an unfriending, or an owner making an entry private, shows at once.
///
/// A failed read says so, and is never an empty collection. A failed page
/// after the first keeps the rows already shown. A row a later page repeats
/// is shown once. A new filter, or a read
/// again, starts over from page 1, and an older read that answers late is
/// dropped.
class UserCollectionCubit extends Cubit<UserCollectionState> {
  UserCollectionCubit({
    required this._remote,
    required this._userId,
    this._pageSize = 20,
    this._favorite,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.collection.people'),
       super(const UserCollectionState());

  final GameCollectionRemoteDataSource _remote;
  final String _userId;
  final int _pageSize;

  /// True for every page to ask for the entries marked as a favorite alone,
  /// false for those marked as not one, or null for them all. An entry never
  /// marked either way matches neither. No filter changes it.
  final bool? _favorite;

  final BgeLogger _logger;

  /// Counts the reads from page 1, so that an answer to an older one, whose
  /// filter or rows are gone, changes nothing.
  int _generation = 0;

  /// The page [loadMore] asks for.
  int _nextPage = 2;

  /// Reads page 1 with the current filter, replacing what is shown.
  Future<void> load() async {
    if (isClosed) return;
    final generation = ++_generation;
    final medium = state.medium;
    emit(UserCollectionState(medium: medium));

    try {
      final page = await _remote.fetchUserCollectionPage(
        _userId,
        limit: _pageSize,
        medium: medium,
        favorite: _favorite,
      );
      if (isClosed || generation != _generation) return;
      _nextPage = 2;
      emit(
        UserCollectionState(
          rows: page.items,
          total: page.meta.total,
          medium: medium,
          status: UserCollectionStatus.ready,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report("Reading another user's collection failed", error, stackTrace);
      emit(
        UserCollectionState(
          medium: medium,
          status: UserCollectionStatus.failed,
        ),
      );
    }
  }

  /// Reads the next page and appends it. Does nothing while a page is being
  /// read, before the first has landed, or once the last has.
  Future<void> loadMore() async {
    if (isClosed ||
        state.status != UserCollectionStatus.ready ||
        state.moreStatus == UserCollectionMore.loading ||
        state.complete) {
      return;
    }
    final generation = _generation;
    emit(state.copyWith(moreStatus: UserCollectionMore.loading));

    try {
      final page = await _remote.fetchUserCollectionPage(
        _userId,
        page: _nextPage,
        limit: _pageSize,
        medium: state.medium,
        favorite: _favorite,
      );
      if (isClosed || generation != _generation) return;
      _nextPage++;
      // The list is live, newest-updated first: an edit mid-browse moves a
      // row to the front and pushes the one before the page break onto this
      // page too. The row already shown stays; the repeat is dropped.
      final shown = {for (final row in state.rows) row.snapshot.entry.id};
      emit(
        state.copyWith(
          rows: [
            ...state.rows,
            for (final row in page.items)
              if (shown.add(row.snapshot.entry.id)) row,
          ],
          total: page.meta.total,
          moreStatus: UserCollectionMore.idle,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report(
        "Reading more of another user's collection failed",
        error,
        stackTrace,
      );
      emit(state.copyWith(moreStatus: UserCollectionMore.failed));
    }
  }

  /// Says a read failed. The server's own failures are expected and only
  /// logged. Anything else, such as an id that is no path segment, is the
  /// caller's bug: it is reported too, and the read still fails in place
  /// rather than escaping the load that nobody awaits.
  void _report(String message, Object error, StackTrace stackTrace) {
    _logger.warn(message, error: error, stackTrace: stackTrace);
    if (error is! GameCollectionRemoteException) addError(error, stackTrace);
  }

  /// Shows only [medium], or every medium for null, from page 1.
  Future<void> filterByMedium(GameMedium? medium) {
    if (isClosed) return Future.value();
    if (medium == state.medium && state.status != UserCollectionStatus.failed) {
      return Future.value();
    }
    emit(UserCollectionState(medium: medium));
    return load();
  }
}
