import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

enum UserHouseholdsStatus { loading, failed, ready }

/// The page after the first.
enum UserHouseholdsMore { idle, loading, failed }

final class UserHouseholdsState extends Equatable {
  const UserHouseholdsState({
    this.households = const [],
    this.own = const {},
    this.status = UserHouseholdsStatus.loading,
    this.moreStatus = UserHouseholdsMore.idle,
    this.complete = false,
  });

  /// The other user's households, in the server's order.
  final List<Household> households;

  /// The ids of the viewer's own households.
  final Set<String> own;

  final UserHouseholdsStatus status;
  final UserHouseholdsMore moreStatus;

  /// Whether the last page has landed.
  final bool complete;

  UserHouseholdsState copyWith({
    List<Household>? households,
    Set<String>? own,
    UserHouseholdsStatus? status,
    UserHouseholdsMore? moreStatus,
    bool? complete,
  }) => UserHouseholdsState(
    households: households ?? this.households,
    own: own ?? this.own,
    status: status ?? this.status,
    moreStatus: moreStatus ?? this.moreStatus,
    complete: complete ?? this.complete,
  );

  @override
  List<Object?> get props => [households, own, status, moreStatus, complete];
}

/// Reads another user's households, a page at a time, for the section of
/// their profile (#1330), and follows which of them the viewer belongs to.
///
/// Nothing is written to the cache: the rows are the server's answer to this
/// viewer now. The viewer's own households are only read.
///
/// A failed read says so, and is never an empty list. A failed page after the
/// first keeps the rows already shown. A row a later page repeats is shown
/// once.
class UserHouseholdsCubit extends Cubit<UserHouseholdsState> {
  UserHouseholdsCubit({
    required this._remote,
    required this._userId,
    required Stream<List<Household>> ownHouseholds,
    this._pageSize = 20,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.household.people'),
       super(const UserHouseholdsState()) {
    _own = ownHouseholds.listen(
      (households) {
        if (isClosed) return;
        emit(
          state.copyWith(
            own: {for (final household in households) household.id},
          ),
        );
      },
      // The rows stay openable as they were last known to be.
      onError: (Object error, StackTrace stackTrace) => _logger.warn(
        "Reading the viewer's households failed",
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  final HouseholdRemoteDataSource _remote;
  final String _userId;
  final int _pageSize;
  final BgeLogger _logger;
  late final StreamSubscription<List<Household>> _own;

  /// Counts the reads from page 1, so that an answer to an older one changes
  /// nothing.
  int _generation = 0;

  /// The page [loadMore] asks for.
  int _nextPage = 2;

  /// Reads page 1, replacing what is shown.
  Future<void> load() async {
    if (isClosed) return;
    final generation = ++_generation;
    emit(UserHouseholdsState(own: state.own));

    try {
      final page = await _remote.fetchUserHouseholds(_userId, limit: _pageSize);
      if (isClosed || generation != _generation) return;
      _nextPage = 2;
      emit(
        state.copyWith(
          households: _unseen(page.items, const []),
          status: UserHouseholdsStatus.ready,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report("Reading another user's households failed", error, stackTrace);
      emit(state.copyWith(status: UserHouseholdsStatus.failed));
    }
  }

  /// Reads the next page and appends it. Does nothing while a page is being
  /// read, before the first has landed, or once the last has.
  Future<void> loadMore() async {
    if (isClosed ||
        state.status != UserHouseholdsStatus.ready ||
        state.moreStatus == UserHouseholdsMore.loading ||
        state.complete) {
      return;
    }
    final generation = _generation;
    emit(state.copyWith(moreStatus: UserHouseholdsMore.loading));

    try {
      final page = await _remote.fetchUserHouseholds(
        _userId,
        page: _nextPage,
        limit: _pageSize,
      );
      if (isClosed || generation != _generation) return;
      _nextPage++;
      emit(
        state.copyWith(
          households: [
            ...state.households,
            ..._unseen(page.items, state.households),
          ],
          moreStatus: UserHouseholdsMore.idle,
          complete: !page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || generation != _generation) return;
      _report(
        "Reading more of another user's households failed",
        error,
        stackTrace,
      );
      emit(state.copyWith(moreStatus: UserHouseholdsMore.failed));
    }
  }

  /// The households of [page] not in [shown], each once: a household made or
  /// removed between two reads moves rows across the page break.
  static List<Household> _unseen(
    List<HouseholdWithMembers> page,
    List<Household> shown,
  ) {
    final ids = {for (final household in shown) household.id};
    return [
      for (final row in page)
        if (ids.add(row.household.id)) row.household,
    ];
  }

  /// Says a read failed. The server's own failures are expected and only
  /// logged. Anything else, such as an id that is no path segment, is the
  /// caller's bug: it is reported too, and the read still fails in place
  /// rather than escaping the load that nobody awaits.
  void _report(String message, Object error, StackTrace stackTrace) {
    _logger.warn(message, error: error, stackTrace: stackTrace);
    if (error is! HouseholdRemoteException) addError(error, stackTrace);
  }

  @override
  Future<void> close() async {
    await _own.cancel();
    return super.close();
  }
}
