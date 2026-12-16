import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Where the first page of another user's collection stands (#540).
enum UserCollectionStatus {
  /// The first page, or the first page of a new filter, is being read.
  loading,

  /// [UserCollectionState.rows] is what the server said, which may be none.
  ready,

  /// The first page could not be read. Not the same as an empty collection.
  failed,
}

/// Where the read of a page after the first stands (#540).
enum UserCollectionMore {
  idle,

  /// The next page is being read. The rows already shown stay.
  loading,

  /// The next page could not be read. The rows already shown stay.
  failed,
}

/// Another user's collection as one screen holds it (#540): the pages read so
/// far, in the server's order, for one medium filter. Held in memory only.
final class UserCollectionState extends Equatable {
  const UserCollectionState({
    this.rows = const [],
    this.total,
    this.medium,
    this.status = UserCollectionStatus.loading,
    this.moreStatus = UserCollectionMore.idle,
    this.complete = false,
  });

  /// The entries read so far.
  final List<GameCollectionWithSummary> rows;

  /// How many entries match the filter in all, or null before a page has
  /// answered.
  final int? total;

  /// The medium the list is filtered to, or null for every medium.
  final GameMedium? medium;

  final UserCollectionStatus status;

  final UserCollectionMore moreStatus;

  /// Whether the server has no page after the last one read.
  final bool complete;

  /// The same list with the pages, counts or status given, and the same
  /// filter.
  UserCollectionState copyWith({
    List<GameCollectionWithSummary>? rows,
    int? total,
    UserCollectionStatus? status,
    UserCollectionMore? moreStatus,
    bool? complete,
  }) => UserCollectionState(
    rows: rows ?? this.rows,
    total: total ?? this.total,
    medium: medium,
    status: status ?? this.status,
    moreStatus: moreStatus ?? this.moreStatus,
    complete: complete ?? this.complete,
  );

  @override
  List<Object?> get props => [
    rows,
    total,
    medium,
    status,
    moreStatus,
    complete,
  ];
}
