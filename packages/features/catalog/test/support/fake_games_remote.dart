import 'package:flutter/foundation.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A [GamesRemoteDataSource] whose every answer the test scripts.
///
/// Each method records its call in [calls] and then runs the matching
/// handler. An unscripted call throws [StateError], so a test can't pass by
/// reaching a route it never meant to.
class FakeGamesRemote implements GamesRemoteDataSource {
  final List<String> calls = [];

  Future<PaginatedResult<Game>> Function(int page, int limit)? onFetchPage;
  Future<List<GameSummary>> Function(int size)? onFetchRandom;
  Future<GameWithPlatformGames> Function(String id)? onFetchGame;
  Future<Game> Function(String id, GameUpdate update)? onUpdateGame;
  Future<GameSearchResults> Function(
    String query,
    GameSearchFilter filter,
    // The handler's shape is positional like its neighbours'.
    // ignore: avoid_positional_boolean_parameters
    bool includeExternal,
  )?
  onSearch;
  Future<GameImportReceipt> Function(
    List<ImportGame> games,
    String correlationId,
  )?
  onStartImport;
  Future<ImportBatch> Function(String batchId)? onFetchImport;
  Future<List<ImportBatch>> Function(int limit)? onFetchImports;

  /// Answers [fetchExpansions]; unscripted, it answers no expansions.
  Future<GameSearchResults> Function(GameExpansionsTarget target)?
  onFetchExpansions;

  /// Answers [fetchFamilies]; unscripted, it answers no families.
  Future<GameFamilies> Function(String gatewayId, String externalId)?
  onFetchFamilies;

  Future<GameFamilyPage> Function(
    String gatewayId,
    String familyExternalId,
    int offset,
  )?
  onFetchFamilyPage;

  /// Every [updateGame] asked for, in order, with exactly what it was given.
  final List<GameUpdate> updates = [];

  /// The targets every [fetchExpansions] asked for, in order.
  final List<GameExpansionsTarget> expansionTargets = [];

  /// The games every [startImport] was asked for, in order.
  final List<List<ImportGame>> startedGames = [];

  /// The expansions of every game every [startImport] was asked for, in
  /// order: one entry a game.
  final List<List<String>> importedExpansions = [];

  @override
  Future<PaginatedResult<Game>> fetchPage({
    int page = 1,
    int limit = GamesRemoteDataSource.maxPageSize,
    GameSort sort = GameSort.title,
  }) {
    // Title is the default, so its calls read as they always have.
    calls.add(
      sort == GameSort.title
          ? 'fetchPage($page, $limit)'
          : 'fetchPage($page, $limit, ${sort.name})',
    );
    return _run(onFetchPage, 'fetchPage')(page, limit);
  }

  @override
  Future<List<GameSummary>> fetchRandom({
    int size = GamesRemoteDataSource.defaultSampleSize,
  }) {
    calls.add('fetchRandom($size)');
    return _run(onFetchRandom, 'fetchRandom')(size);
  }

  @override
  Future<GameWithPlatformGames> fetchGame(String id) {
    calls.add('fetchGame($id)');
    return _run(onFetchGame, 'fetchGame')(id);
  }

  @override
  Future<Game> updateGame(
    String id, {
    String? title,
    String? subtitle,
    String? description,
    String? image,
    String? thumbnail,
    int? publishYear,
    int? minPlayers,
    int? maxPlayers,
    int? minPlayTime,
    int? maxPlayTime,
    int? minAge,
    double? complexity,
    Set<ClearableGameField> clear = const {},
  }) {
    final update = GameUpdate(
      id: id,
      title: title,
      subtitle: subtitle,
      description: description,
      image: image,
      thumbnail: thumbnail,
      publishYear: publishYear,
      minPlayers: minPlayers,
      maxPlayers: maxPlayers,
      minPlayTime: minPlayTime,
      maxPlayTime: maxPlayTime,
      minAge: minAge,
      complexity: complexity,
      clear: clear,
    );
    updates.add(update);
    calls.add('updateGame($update)');
    return _run(onUpdateGame, 'updateGame')(id, update);
  }

  @override
  Future<GameSearchResults> search(
    String query, {
    int limit = GamesRemoteDataSource.searchPageSize,
    int offset = 0,
    GameSearchFilter filter = const GameSearchFilter(),
    GameSearchSources sources = const GameSearchSources(),
  }) {
    final described = describeSearch(query, filter, sources: sources);
    calls.add('search($described)');
    return _run(onSearch, 'search')(
      query,
      filter,
      sources.includesDataGateways,
    );
  }

  @override
  Future<GameSearchResults> fetchExpansions(GameExpansionsTarget target) {
    expansionTargets.add(target);
    calls.add('fetchExpansions($target)');
    return onFetchExpansions?.call(target) ??
        Future.value(const GameSearchResults());
  }

  @override
  Future<GameFamilies> fetchFamilies({
    required String gatewayId,
    required String externalId,
  }) {
    calls.add('fetchFamilies($gatewayId/$externalId)');
    return onFetchFamilies?.call(gatewayId, externalId) ??
        Future.value(const GameFamilies());
  }

  @override
  Future<GameFamilyPage> fetchFamilyPage({
    required String gatewayId,
    required String familyExternalId,
    required int offset,
  }) {
    calls.add('fetchFamilyPage($gatewayId/$familyExternalId, $offset)');
    return _run(onFetchFamilyPage, 'fetchFamilyPage')(
      gatewayId,
      familyExternalId,
      offset,
    );
  }

  @override
  Future<GameImportReceipt> startImport({
    required List<ImportGame> games,
    required String correlationId,
  }) {
    startedGames.add(games);
    importedExpansions.addAll(games.map((game) => game.expansionExternalIds));
    final named = games
        .map((game) => '${game.gatewayId}/${game.externalId}')
        .join(',');
    calls.add('startImport($named $correlationId)');
    return _run(onStartImport, 'startImport')(games, correlationId);
  }

  @override
  Future<ImportBatch> fetchImport(String batchId) {
    calls.add('fetchImport($batchId)');
    return _run(onFetchImport, 'fetchImport')(batchId);
  }

  @override
  Future<List<ImportBatch>> fetchImports({
    int limit = GamesRemoteDataSource.importsPageSize,
  }) {
    calls.add('fetchImports($limit)');
    return _run(onFetchImports, 'fetchImports')(limit);
  }

  static T _run<T>(T? handler, String name) =>
      handler ?? (throw StateError('$name was not scripted'));
}

/// One [GamesRemoteDataSource.updateGame] call as [FakeGamesRemote] recorded
/// it: the id, every field as it was passed, and the fields to [clear].
@immutable
class GameUpdate {
  const GameUpdate({
    required this.id,
    this.title,
    this.subtitle,
    this.description,
    this.image,
    this.thumbnail,
    this.publishYear,
    this.minPlayers,
    this.maxPlayers,
    this.minPlayTime,
    this.maxPlayTime,
    this.minAge,
    this.complexity,
    this.clear = const {},
  });

  final String id;
  final String? title;
  final String? subtitle;
  final String? description;
  final String? image;
  final String? thumbnail;
  final int? publishYear;
  final int? minPlayers;
  final int? maxPlayers;
  final int? minPlayTime;
  final int? maxPlayTime;
  final int? minAge;
  final double? complexity;
  final Set<ClearableGameField> clear;

  /// The fields that were set, by wire name, as the request body carries
  /// them, with each cleared one as null.
  Map<String, Object?> get body => {
    'title': ?title,
    'subtitle': ?subtitle,
    'description': ?description,
    'image': ?image,
    'thumbnail': ?thumbnail,
    'publishYear': ?publishYear,
    'minPlayers': ?minPlayers,
    'maxPlayers': ?maxPlayers,
    'minPlayTime': ?minPlayTime,
    'maxPlayTime': ?maxPlayTime,
    'minAge': ?minAge,
    'complexity': ?complexity,
    for (final field in clear) field.name: null,
  };

  @override
  bool operator ==(Object other) =>
      other is GameUpdate && other.id == id && mapEquals(other.body, body);

  @override
  int get hashCode => Object.hash(
    id,
    // Unordered, like `mapEquals`; a `MapEntry` has no hash of its own.
    Object.hashAllUnordered(
      body.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() => '$id $body';
}

/// A search as the fakes record it, over REST or the socket alike: [query],
/// then [filter] as ` [content] {platform}`, then ` <game type>` for each
/// chosen, or ` <all>` for every one (#1138), then `year(…)`, `players(…)` and
/// `time(…)` for each range that narrows, as `min..max`, with `+?` when it
/// keeps unknown values, then ` -external` when it leaves the DataGateways
/// out, ` -local` when it leaves this server out, and ` gateways=a,b` (ids
/// sorted) when it names DataGateways.
String describeSearch(
  String query,
  GameSearchFilter filter, {
  GameSearchSources sources = const GameSearchSources(),
}) {
  String names(Iterable<Enum> types) =>
      (types.map((t) => t.name).toList()..sort()).join(',');
  String range(String name, GameSearchRange range) => range.narrows
      ? ' $name(${range.min ?? ''}..${range.max ?? ''}'
            '${range.includeUnknown ? '+?' : ''})'
      : '';

  final GameSearchFilter(:contentTypes, :platformTypes, :gameTypes) = filter;
  return [
    query,
    if (contentTypes.isNotEmpty) ' [${names(contentTypes)}]',
    if (platformTypes.isNotEmpty) ' {${names(platformTypes)}}',
    if (gameTypes.isNotEmpty) ' <${names(gameTypes)}>',
    if (filter.allGameTypes) ' <all>',
    range('year', filter.publishYear),
    range('players', filter.playerCount),
    range('time', filter.playTime),
    if (!sources.includesDataGateways) ' -external',
    if (!sources.includesServer) ' -local',
    if (sources.namesDataGateways)
      ' gateways=${(sources.gatewayIds.toList()..sort()).join(',')}',
  ].join();
}

final _seeded = DateTime.utc(2026, 10);

/// A full game record.
Game game(
  String id, {
  String? title,
  ContentType contentType = ContentType.baseGame,
  GameType? gameType,
  List<ExpansionLink> baseGames = const [],
}) => Game(
  id: id,
  title: title ?? 'Game $id',
  contentType: contentType,
  gameType: gameType,
  baseGames: baseGames,
  createdAt: _seeded,
  updatedAt: _seeded,
);

/// One catalog page.
PaginatedResult<Game> pageOf(
  List<Game> games, {
  int page = 1,
  int limit = 2,
  bool hasMore = false,
}) => PaginatedResult(
  items: games,
  meta: PaginationMeta(
    page: page,
    limit: limit,
    total: games.length,
    totalPages: 1,
    hasMore: hasMore,
  ),
);

/// A search result. [gameId] marks one the server holds.
GameSearchHit hit(
  String externalId, {
  String? gameId,
  String? title,
  ContentType contentType = ContentType.baseGame,
  GameType? gameType,
}) => GameSearchHit(
  externalId: externalId,
  title: title ?? 'Hit $externalId',
  contentType: contentType,
  gameType: gameType,
  gameId: gameId,
);

/// The remote's answer when the server could not be reached.
GamesRemoteException unreachable() =>
    const GamesRemoteTransientException('unreachable');
