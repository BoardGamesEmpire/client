import 'dart:async';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What one read of another user's collection asked for.
typedef UserCollectionRequest = ({
  String userId,
  int page,
  int limit,
  GameMedium? medium,
  bool? favorite,
});

/// A collection remote that answers another user's collection pages from
/// [respond] and records each request. Anything else throws.
class FakeUserCollectionRemote implements GameCollectionRemoteDataSource {
  FakeUserCollectionRemote(this.respond);

  /// Swappable mid-test, so a server can fail and then "come back".
  FutureOr<PaginatedResult<GameCollectionWithSummary>> Function(
    UserCollectionRequest request,
  )
  respond;

  final List<UserCollectionRequest> requests = [];

  /// Answers another user's stats. Swappable as [respond] is.
  FutureOr<CollectionCounts> Function() respondStats = () =>
      const CollectionCounts(games: 0, expansions: 0);

  /// The user ids the stats were asked for.
  final List<String> statsRequests = [];

  @override
  Future<CollectionCounts> fetchUserCollectionStats(String userId) async {
    statsRequests.add(userId);
    return respondStats();
  }

  @override
  Future<PaginatedResult<GameCollectionWithSummary>> fetchUserCollectionPage(
    String userId, {
    int page = 1,
    int limit = GameCollectionRemoteDataSource.maxPageSize,
    GameMedium? medium,
    String? storeId,
    bool? favorite,
  }) async {
    final request = (
      userId: userId,
      page: page,
      limit: limit,
      medium: medium,
      favorite: favorite,
    );
    requests.add(request);
    return respond(request);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError(
    '${invocation.memberName} is not read for another user',
  );
}

/// One entry of another user's collection, as the server shows it to a
/// viewer: its copies carry only an edition and a condition.
GameCollectionWithSummary userEntry(
  String id, {
  String? title,
  String? subtitle,
  GameMedium medium = GameMedium.physical,
  List<CollectionCopy>? copies,
  bool? favorite,
}) => (
  snapshot: CollectionEntrySnapshot(
    entry: GameCollection(
      id: 'gc-$id',
      userId: 'user-9',
      platformGameId: 'pg-$id',
      medium: medium,
      quantity: copies?.length ?? 1,
      favorite: favorite,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ),
    copies: copies ?? [CollectionCopy(id: 'copy-$id')],
  ),
  summary: PlatformGameSummary(
    id: 'pg-$id',
    platformId: 'plat-1',
    platformName: 'Board game',
    game: GameSummary(
      id: 'g-$id',
      title: title ?? 'Game $id',
      subtitle: subtitle,
    ),
  ),
);

/// A page of [rows], with [total] rows in all and [hasMore] said as the
/// server does.
PaginatedResult<GameCollectionWithSummary> userPage(
  List<GameCollectionWithSummary> rows, {
  int? total,
  int page = 1,
  int limit = 20,
  bool? hasMore,
}) {
  final all = total ?? rows.length;
  return PaginatedResult(
    items: rows,
    meta: PaginationMeta(
      page: page,
      limit: limit,
      total: all,
      totalPages: all == 0 ? 0 : (all / limit).ceil(),
      hasMore: hasMore ?? page * limit < all,
    ),
  );
}
