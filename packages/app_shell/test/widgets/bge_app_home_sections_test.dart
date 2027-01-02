import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:app_shell/src/home/added_shelf_builder.dart';
import 'package:app_shell/src/home/sync/home_layout_hydrator.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:data_gateway/data_gateway.dart';
import 'package:di/di.dart' show DependencyContainerImpl;
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_collection/game_collection.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:interfaces/sync.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_platform_bootstrap.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

class _MockSyncOperationSender extends Mock implements SyncOperationSender {}

Game _game(String id) => Game(
  id: id,
  title: 'Game $id',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// A server holding [games], which lists them and draws them at random in the
/// order given.
class _GamesRemote implements GamesRemoteDataSource {
  _GamesRemote(this.games);

  /// What the server answers with, for whoever is asking.
  List<Game> games;

  /// Games whose detail answers 404, as one deleted since the list loaded.
  final Set<String> gone = {};

  /// The platforms each game's detail answers with, by game id: none for a
  /// game not here.
  final Map<String, List<PlatformGame>> platformGames = {};

  /// The order each list read asked for.
  final List<GameSort> sorts = [];

  /// How many games each list read asked for, and each random one.
  final List<int> pageLimits = [];
  final List<int> randomSizes = [];

  int randomReads = 0;

  /// What a random read waits on, and what a list read does, so that a test
  /// can leave one running.
  Future<void>? holdRandom;
  Future<void>? holdPage;

  /// What a list read fails with, while set.
  GamesRemoteException? pageFailure;

  @override
  Future<PaginatedResult<Game>> fetchPage({
    int page = 1,
    int limit = GamesRemoteDataSource.maxPageSize,
    GameSort sort = GameSort.title,
  }) async {
    sorts.add(sort);
    pageLimits.add(limit);
    await holdPage;
    if (pageFailure case final failure?) throw failure;
    return PaginatedResult(
      items: games,
      meta: PaginationMeta(
        page: 1,
        limit: limit,
        total: games.length,
        totalPages: 1,
        hasMore: false,
      ),
    );
  }

  @override
  Future<List<GameSummary>> fetchRandom({
    int size = GamesRemoteDataSource.defaultSampleSize,
  }) async {
    randomReads++;
    randomSizes.add(size);
    await holdRandom;
    return [
      for (final game in games) GameSummary(id: game.id, title: game.title),
    ];
  }

  @override
  Future<GameWithPlatformGames> fetchGame(String id) async {
    if (gone.contains(id)) throw const GameNotFoundException('404');
    return (game: _game(id), platformGames: platformGames[id] ?? const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The households' shared pool: [gameCount] games, none of them sampled
/// unless [sampled] says, so that a shelf falls through to the server's
/// random ones.
class _Pool implements HouseholdRemoteDataSource {
  _Pool({this.gameCount = 0, this.sampled = const []});

  /// The ids of the games a sample holds.
  final List<String> sampled;
  int gameCount;
  int reads = 0;

  /// How many games each read asked for.
  final List<int> sizes = [];

  @override
  Future<GamePoolSample> fetchGamePoolSample({
    int size = GamesRemoteDataSource.defaultSampleSize,
  }) async {
    reads++;
    sizes.add(size);
    return (
      games: [
        for (final id in sampled) GameSummary(id: id, title: 'Game $id'),
      ],
      gameCount: gameCount,
    );
  }

  @override
  Future<List<GamePoolGame>> fetchGamePool(
    String householdId, {
    Future<void>? cancelled,
  }) => throw UnimplementedError('fetchGamePool was not expected');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A collection cache holding one entry per id in [gameIds]. Its stream stays
/// open, as Drift's does, or fails when [fails] says so.
class _Collection implements GameCollectionRepository {
  _Collection([this.gameIds = const []]) : fails = false;

  _Collection.failing() : gameIds = const [], fails = true;

  final List<String> gameIds;
  final bool fails;
  int watches = 0;

  /// Each set of platform games watched for what the user owns of them.
  final List<Set<String>> platformWatches = [];

  /// The entry on `pg-<id>` for each id in [gameIds].
  GameCollection _entry(String id) => GameCollection(
    id: 'entry-$id',
    userId: 'u1',
    platformGameId: 'pg-$id',
    medium: GameMedium.physical,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  @override
  Stream<List<GameCollection>> watchEntriesForPlatformGames(
    Set<String> platformGameIds,
  ) {
    platformWatches.add(platformGameIds);
    return Stream.multi(
      (stream) => stream.add([
        for (final id in gameIds)
          if (platformGameIds.contains('pg-$id')) _entry(id),
      ]),
    );
  }

  @override
  Stream<List<GameCollectionListItem>> watchCollectionListItems() {
    watches++;
    return Stream.multi((stream) {
      if (fails) {
        stream.addError(StateError('the collection failed'));
        return;
      }
      stream.add([
        for (final id in gameIds)
          GameCollectionListItem(
            entry: _entry(id),
            gameId: id,
            title: 'Game $id',
            platformName: 'Board game',
          ),
      ]);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A household cache holding one household per id in [ids].
class _Households implements HouseholdRepository {
  _Households([this.ids = const []]);

  final List<String> ids;

  @override
  Stream<List<Household>> watchHouseholds() => Stream.multi(
    (stream) => stream.add([
      for (final id in ids)
        Household(
          id: id,
          name: 'Household $id',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
    ]),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// An event cache that answers with nothing, or never answers at all.
class _Events implements EventRepository {
  _Events({this.answers = true});

  final bool answers;
  int watches = 0;

  @override
  Stream<List<EventListItem>> watchAttendingEventListItems() {
    watches++;
    return Stream.multi((stream) {
      if (answers) stream.add(const []);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// What a device knows of a user's Home layout (#1369, #1371). Each watcher
/// hears what is stored, unless it hasn't answered yet, then each change.
/// [answer] says the user's own for the first time or anew, and [say] all
/// there is to know. `save` stores at once.
class _HomeLayouts extends Fake implements HomeLayoutRepository {
  _HomeLayouts([HomeLayout? own]) : this.of(HomeLayouts(own: own));

  _HomeLayouts.of(this._stored) : _answered = true;

  /// A store that hasn't said what it holds yet.
  _HomeLayouts.unanswered() : _stored = const HomeLayouts(), _answered = false;

  HomeLayouts _stored;
  bool _answered;
  final _changes = StreamController<HomeLayouts>.broadcast();
  int watches = 0;
  int _saves = 0;

  HomeLayout? get stored => _stored.own;

  void say(HomeLayouts layouts) {
    _stored = layouts;
    _answered = true;
    _changes.add(layouts);
  }

  void answer(HomeLayout? own) => say(
    HomeLayouts(
      own: own,
      serverDefault: _stored.serverDefault,
      everRead: _stored.everRead,
      adoption: _stored.adoption,
      dropped: _stored.dropped,
    ),
  );

  @override
  Stream<HomeLayouts> watch() async* {
    watches++;
    if (_answered) yield _stored;
    yield* _changes.stream;
  }

  @override
  Future<QueuedHomeLayout?> save(
    HomeLayout? layout, {
    required int adoption,
  }) async {
    if (adoption != _stored.adoption) return null;
    answer(layout);
    return (
      entryId: 'q${++_saves}',
      operation: SaveHomeLayoutOperation(layout),
    );
  }

  /// Fails every watch's read, once.
  void fail(Object error) => _changes.addError(error);

  /// Ends every watch, as the real store does when its user scope pops.
  Future<void> close() => _changes.close();
}

/// A layout store whose read fails.
class _FailingHomeLayouts extends Fake implements HomeLayoutRepository {
  @override
  Stream<HomeLayouts> watch() =>
      Stream.error(StateError('the layout could not be read'));
}

/// A sender that takes every op, and keeps it.
class _Sender extends Fake implements SyncOperationSender {
  final List<(String, SyncOperation)> sent = [];

  @override
  Future<SyncDelivery> deliver(String entryId, SyncOperation operation) async {
    sent.add((entryId, operation));
    return const SyncDelivered();
  }
}

/// A games cache with nothing saved in it, standing for one user's session.
class _GameCache implements GameRepository {
  @override
  Future<List<Game>> getGamesPage({
    required int limit,
    int offset = 0,
    GameSort sort = GameSort.title,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Lists no DataGateways.
class _DataGateways implements DataGatewayRemoteDataSource {
  @override
  Future<PaginatedResult<DataGateway>> fetchPage({
    int page = 1,
    int limit = DataGatewayRemoteDataSource.maxPageSize,
  }) async => PaginatedResult(
    items: const [],
    meta: PaginationMeta(
      page: 1,
      limit: limit,
      total: 0,
      totalPages: 0,
      hasMore: false,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A [ConnectivityService] a test drives by hand. Like the real one, [watch]
/// replays [current] to each new subscriber before any change.
class _Connectivity implements ConnectivityService {
  _Connectivity(this.current);

  @override
  ConnectivityState current;

  final _changes = StreamController<ConnectivityState>.broadcast();

  @override
  Stream<ConnectivityState> watch() async* {
    yield current;
    yield* _changes.stream;
  }

  void change(ConnectivityState next) {
    current = next;
    _changes.add(next);
  }
}

/// Holds whoever the shell last activated, serialized like every real
/// [UserSessionScope], and runs [onActivate] where its installers would run.
class _UserSessionScope implements UserSessionScope {
  _UserSessionScope(this.onActivate, {this.holdActivation, this.onDeactivate});

  final void Function(String userId) onActivate;

  /// What [activate] waits on for a user, as a real scope waits on its
  /// installers. Null for no wait.
  final Future<void>? Function(String userId)? holdActivation;

  /// Runs inside [deactivate], where a real scope pops the user's services.
  final Future<void> Function()? onDeactivate;

  String? _activeUserId;
  Future<void> _ops = Future<void>.value();

  @override
  String? get activeUserId => _activeUserId;

  @override
  Future<void> activate(String userId) => _enqueue(() async {
    await holdActivation?.call(userId);
    onActivate(userId);
    _activeUserId = userId;
  });

  @override
  Future<void> deactivate() => _enqueue(() async {
    _activeUserId = null;
    await onDeactivate?.call();
  });

  Future<void> _enqueue(Future<void> Function() op) {
    final result = _ops.then((_) => op());
    _ops = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// A server's container with a user session's tier over it, as both
/// platforms compose theirs: what the user tier doesn't hold falls through to
/// the server's. Everything registered here goes into the user tier.
///
/// [popUser] ends the session as a sign-out does. The user's services are
/// gone at once, and then disposed, which closes what they hold open.
class _TieredContainer implements DependencyContainer {
  _TieredContainer(this._server);

  final DependencyContainer _server;
  DependencyContainerImpl _user = DependencyContainerImpl();

  Future<void> popUser() async {
    final popped = _user;
    _user = DependencyContainerImpl();
    await popped.dispose();
  }

  @override
  T get<T extends Object>() =>
      _user.isRegistered<T>() ? _user.get<T>() : _server.get<T>();

  @override
  bool isRegistered<T extends Object>() =>
      _user.isRegistered<T>() || _server.isRegistered<T>();

  @override
  void registerSingleton<T extends Object>(
    T instance, {
    FutureOr<void> Function(T instance)? dispose,
  }) => _user.registerSingleton<T>(instance, dispose: dispose);

  @override
  void registerLazySingleton<T extends Object>(
    T Function() factory, {
    FutureOr<void> Function(T instance)? dispose,
  }) => _user.registerLazySingleton<T>(factory, dispose: dispose);

  @override
  void registerFactory<T extends Object>(T Function() factory) =>
      _user.registerFactory<T>(factory);

  @override
  Future<void> dispose() async {
    await _user.dispose();
    await _server.dispose();
  }
}

/// One user's session on the server: their caches, as an installer would
/// register them anew for each sign-in.
class _Session {
  _Session({
    required this.games,
    required this.owned,
    required this.households,
    required this.poolCount,
    this.layouts,
    GameRepository? cache,
  }) : cache = cache ?? _GameCache();

  /// This user's Home layout (#1369), or null for a session keeping none.
  final HomeLayoutRepository? layouts;

  /// This session's lease, which a real user scope holds.
  final FakeSessionLease lease = FakeSessionLease();

  final GameRepository cache;

  /// What the server shows this user.
  final List<Game> games;
  final _Collection owned;
  final _Households households;
  final int poolCount;
}

/// The id of the shelf the user added that shows [source], in [_oneOfEach].
String _shelfId(HomeShelfSource source) =>
    '${HomeSectionIds.addedShelfPrefix}${source.wire}';

/// An added shelf (#1481) of [source].
HomeLayoutEntry _shelf(
  HomeShelfSource source, {
  int count = 5,
  bool hidden = false,
  String? id,
}) => HomeLayoutEntry(
  id ?? _shelfId(source),
  hidden: hidden,
  settings: HomeShelfSettings(source: source, count: count).writeOver(null),
);

final List<HomeLayoutEntry> _oneOfEach = [
  for (final source in HomeShelfSource.values) _shelf(source),
];

/// `BgeApp` composing home's sections (#614, #615, #616, #617, #707): what
/// each is given, and when. What the sections do with it is pinned in
/// `game_catalog` and `game_collection`. What only this file can check is that
/// the session's services reach them, and that one session's state ends with
/// it.
void main() {
  late _MockAppBootstrapCubit cubit;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  /// Pumps home, in a window narrow enough to stack its sections and tall
  /// enough to show them all. [settle] false is for a section that never stops
  /// animating.
  Future<void> pumpHome(
    WidgetTester tester, {
    GamesRemoteDataSource? games,
    GameRepository? gameCache,
    HouseholdRemoteDataSource? pool,
    GameCollectionRepository? collection,
    GameCollectionHydrationStatus? collectionHydration,
    SyncOperationSender? sender,
    HouseholdRepository? households,
    HouseholdHydrationStatus? householdHydration,
    EventRepository? events,
    FakeCallerAccessRepository? access,
    ConnectivityService? connectivity,
    HomeLayoutRepository? homeLayouts,
    void Function(ActiveServer server)? arrange,
    bool settle = true,
  }) async {
    useViewSize(tester, const Size(800, 2000));
    final server = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
      gamesRemoteDataSource: games,
      gameRepository: gameCache,
      householdRemoteDataSource: pool,
      gameCollectionRepository: collection,
      gameCollectionHydrationStatus: collectionHydration,
      syncOperationSender: sender,
      householdRepository: households,
      householdHydrationStatus: householdHydration,
      eventRepository: events,
      dataGatewayRemoteDataSource: access == null ? null : _DataGateways(),
      callerAccess: access,
      homeLayoutRepository: homeLayouts,
    );
    arrange?.call(server);
    when(
      () => cubit.activeServerScope,
    ).thenReturn(FakeActiveServerScope(server));
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    await tester.pumpWidget(
      BgeApp(
        bootstrapCubit: cubit,
        rootContainer: connectivity == null
            ? null
            : (DependencyContainerImpl()
                ..registerSingleton<ConnectivityService>(connectivity)),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  GoRouter routerOf(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
          as GoRouter;

  group('the slots', () {
    testWidgets('every slot filled, in order, for a full session', (
      tester,
    ) async {
      await pumpHome(
        tester,
        games: _GamesRemote([_game('a')]),
        pool: _Pool(gameCount: 3),
        collection: _Collection(['a']),
        households: _Households(['h']),
        events: _Events(),
      );

      double topOf(Type section) => tester.getTopLeft(find.byType(section)).dy;

      expect(topOf(UpcomingEventsSection), lessThan(topOf(StatsCard)));
      expect(topOf(StatsCard), lessThan(topOf(NewestGamesSection)));
      expect(
        topOf(NewestGamesSection),
        lessThan(topOf(SomethingToPlaySection)),
      );
    });

    testWidgets('no games remote: neither shelf', (tester) async {
      await pumpHome(tester, collection: _Collection(['a']));

      expect(find.byType(NewestGamesSection), findsNothing);
      expect(find.byType(SomethingToPlaySection), findsNothing);
      expect(find.byType(StatsCard), findsOneWidget);
    });

    testWidgets('no collection repository: no card', (tester) async {
      await pumpHome(tester, games: _GamesRemote([_game('a')]));

      expect(find.byType(StatsCard), findsNothing);
      expect(find.byType(NewestGamesSection), findsOneWidget);
      expect(find.byType(SomethingToPlaySection), findsOneWidget);
    });

    testWidgets("the shelf draws from the session's pool and own games", (
      tester,
    ) async {
      final pool = _Pool();
      await pumpHome(
        tester,
        games: _GamesRemote(const []),
        pool: pool,
        collection: _Collection(['mine']),
      );

      expect(pool.reads, 1);
      expect(
        find.byKey(SomethingToPlaySection.coverKey('mine')),
        findsOneWidget,
      );
    });
  });

  testWidgets('the connection coming back reaches every section', (
    tester,
  ) async {
    final connectivity = _Connectivity(ConnectivityState.offline);
    await pumpHome(
      tester,
      games: _GamesRemote([_game('a')]),
      pool: _Pool(gameCount: 3),
      collection: _Collection(),
      households: _Households(['h']),
      connectivity: connectivity,
    );
    final newest = find.byKey(NewestGamesSection.coverKey('a'));
    final toPlay = find.byKey(SomethingToPlaySection.coverKey('a'));
    final count = find.text('3 games and expansions across your households');
    expect(newest, findsNothing);
    expect(toPlay, findsNothing);
    expect(count, findsNothing);

    connectivity.change(ConnectivityState.online);
    await tester.pumpAndSettle();

    expect(newest, findsOneWidget);
    expect(toPlay, findsOneWidget);
    expect(count, findsOneWidget);
  });

  group('leaving home from a section', () {
    testWidgets('See all opens /games?sort=newest, and browse reads newest', (
      tester,
    ) async {
      final games = _GamesRemote([_game('a')]);
      await pumpHome(tester, games: games);
      games.sorts.clear();

      await tester.tap(find.byKey(NewestGamesSection.linkKey));
      await tester.pumpAndSettle();

      expect(find.byType(GameBrowseScreen), findsOneWidget);
      expect(
        routerOf(tester).state.uri.toString(),
        AppRoutes.gamesSorted(GameSort.newest),
      );
      expect(games.sorts, [GameSort.newest]);

      // A push: the browse screen reads its sort once, when it mounts, and the
      // way back is to the home page it was opened from.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.byType(GameBrowseScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('a cover opens the quick look, and a game found gone there '
        'leaves both shelves', (tester) async {
      final games = _GamesRemote([_game('a'), _game('b')])..gone.add('a');
      await pumpHome(tester, games: games);

      final newestA = find.byKey(NewestGamesSection.coverKey('a'));
      final toPlayA = find.byKey(SomethingToPlaySection.coverKey('a'));
      final toPlayB = find.byKey(SomethingToPlaySection.coverKey('b'));
      expect(newestA, findsOneWidget);
      expect(toPlayA, findsOneWidget);

      // A pop-up over home, not a page.
      await tester.tap(toPlayB);
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsOneWidget);
      expect(find.byType(GameDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(GameQuickLook.unavailableKey), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsNothing);

      await tester.tap(newestA);
      await tester.pumpAndSettle();
      expect(find.byKey(GameQuickLook.unavailableKey), findsOneWidget);
      // Down from both shelves under the quick look, which stays open.
      expect(newestA, findsNothing);
      expect(toPlayA, findsNothing);

      // The cover it was opened from has gone, and the quick look's title
      // still opens the page.
      await tester.tap(find.byKey(GameQuickLook.titleLinkKey));
      await tester.pumpAndSettle();
      expect(find.byKey(GameDetailScreen.unavailableKey), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.byType(GameQuickLook), findsNothing);
      expect(newestA, findsNothing);
      expect(toPlayA, findsNothing);
      expect(find.byKey(NewestGamesSection.coverKey('b')), findsOneWidget);
      expect(toPlayB, findsOneWidget);
    });

    group("a cover's quick look and the user's collection (#799)", () {
      PlatformGame platformGame(String id, String name) => PlatformGame(
        id: id,
        gameId: 'b',
        platformId: 'plat-$id',
        platformName: name,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );

      /// Game b, on a board and on Steam, owned on the board.
      _GamesRemote gamesOnTwoPlatforms() =>
          _GamesRemote([_game('a'), _game('b')])
            ..platformGames['b'] = [
              platformGame('pg-b', 'Board game'),
              platformGame('pg-b-steam', 'Steam'),
            ];

      Finder inQuickLook(Finder finder) =>
          find.descendant(of: find.byType(GameQuickLook), matching: finder);

      testWidgets('marks the platform the signed-in user owns', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final collection = _Collection(['b']);
        await pumpHome(
          tester,
          games: gamesOnTwoPlatforms(),
          collection: collection,
          sender: _MockSyncOperationSender(),
        );

        await tester.tap(find.byKey(NewestGamesSection.coverKey('b')));
        await tester.pumpAndSettle();

        expect(collection.platformWatches, [
          {'pg-b', 'pg-b-steam'},
        ]);
        expect(
          inQuickLook(find.bySemanticsLabel('Board game, in your collection')),
          findsOneWidget,
        );
        expect(
          inQuickLook(find.bySemanticsLabel('Steam, not in your collection')),
          findsOneWidget,
        );
        expect(inQuickLook(find.byIcon(Icons.check)), findsOneWidget);

        handle.dispose();
      });

      testWidgets("a session that can't write the collection names no "
          'ownership', (tester) async {
        final handle = tester.ensureSemantics();
        final collection = _Collection(['b']);
        // No sender to send a write through, as the detail page's add needs.
        await pumpHome(
          tester,
          games: gamesOnTwoPlatforms(),
          collection: collection,
        );

        await tester.tap(find.byKey(NewestGamesSection.coverKey('b')));
        await tester.pumpAndSettle();

        expect(collection.platformWatches, isEmpty);
        expect(
          inQuickLook(find.bySemanticsLabel('Board game')),
          findsOneWidget,
        );
        expect(
          inQuickLook(find.bySemanticsLabel(RegExp('collection'))),
          findsNothing,
        );
        expect(inQuickLook(find.byIcon(Icons.check)), findsNothing);

        handle.dispose();
      });
    });

    testWidgets("the quick look's title opens the game over the quick look, "
        'and back lands on home without it', (tester) async {
      await pumpHome(tester, games: _GamesRemote([_game('a')]));
      final cover = find.byKey(NewestGamesSection.coverKey('a'));
      final coverFocus = tester
          .widget<InkWell>(
            find.descendant(of: cover, matching: find.byType(InkWell)),
          )
          .focusNode!;
      expect(coverFocus.hasFocus, isFalse);

      await tester.tap(cover);
      await tester.pumpAndSettle();
      // Home is on the auth shell's nested navigator, and the quick look on
      // the root one, where the detail page is pushed: on the nested one, it
      // would never hear of the page.
      final root = Navigator.of(tester.element(cover), rootNavigator: true);
      expect(Navigator.of(tester.element(cover)), isNot(same(root)));
      expect(
        ModalRoute.of(tester.element(find.byType(GameQuickLook)))!.navigator,
        same(root),
      );

      await tester.tap(find.byKey(GameQuickLook.titleLinkKey));
      await tester.pumpAndSettle();

      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(
        routerOf(tester).state.uri.toString(),
        AppRoutes.gameDetailOf('a'),
      );
      // Gone once the page has arrived, not just hidden under it.
      expect(find.byType(GameQuickLook, skipOffstage: false), findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.byType(GameDetailScreen), findsNothing);
      expect(find.byType(GameQuickLook), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(cover, findsOneWidget);
      expect(find.byKey(SomethingToPlaySection.coverKey('a')), findsOneWidget);
      // The tap gave the cover focus, so that it comes back there.
      expect(FocusManager.instance.primaryFocus, same(coverFocus));
    });

    testWidgets('focus returns to the cover after the quick look and after '
        'the detail page', (tester) async {
      await pumpHome(tester, games: _GamesRemote([_game('a')]));
      final cover = tester
          .widget<InkWell>(
            find.descendant(
              of: find.byKey(NewestGamesSection.coverKey('a')),
              matching: find.byType(InkWell),
            ),
          )
          .focusNode!;
      Route<Object?>? focusedRoute() =>
          ModalRoute.of(FocusManager.instance.primaryFocus!.context!);
      Route<Object?>? quickLookRoute() =>
          ModalRoute.of(tester.element(find.byType(GameQuickLook)));

      // Tab to the cover, as a keyboard user gets there.
      for (var i = 0; i < 40 && !cover.hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(cover.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsOneWidget);
      expect(focusedRoute(), same(quickLookRoute()));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(cover));

      // Again, through the detail page, and back by the system's back.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(focusedRoute(), same(quickLookRoute()));
      await tester.tap(find.byKey(GameQuickLook.titleLinkKey));
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(
        focusedRoute(),
        same(ModalRoute.of(tester.element(find.byType(GameDetailScreen)))),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GameDetailScreen), findsNothing);
      expect(find.byType(GameQuickLook), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(cover));
    });

    testWidgets('the prompt opens /household', (tester) async {
      await pumpHome(
        tester,
        collection: _Collection(),
        households: _Households(),
      );

      await tester.tap(find.byKey(StatsCard.promptKey));
      await tester.pumpAndSettle();

      expect(find.byType(HouseholdListScreen), findsOneWidget);
      expect(routerOf(tester).state.uri.toString(), AppRoutes.household);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  });

  // A status that is registered must reach the card: with no stream it reads as
  // settled, and the prompt or a "0 games" would flash before the first
  // hydrate lands.
  group('the hydrates', () {
    testWidgets('a household hydrate still running shows no prompt', (
      tester,
    ) async {
      final status = HouseholdHydrationStatus()..started();
      addTearDown(status.close);
      await pumpHome(
        tester,
        collection: _Collection(),
        households: _Households(),
        householdHydration: status,
      );

      expect(find.byKey(StatsCard.promptKey), findsNothing);

      status.finished(HydrateOutcome.complete);
      await tester.pumpAndSettle();

      expect(find.byKey(StatsCard.promptKey), findsOneWidget);
    });

    testWidgets('a collection hydrate still running shows no count', (
      tester,
    ) async {
      final status = GameCollectionHydrationStatus()..started();
      addTearDown(status.close);
      await pumpHome(
        tester,
        collection: _Collection(),
        collectionHydration: status,
      );

      expect(find.byKey(StatsCard.ownedKey), findsNothing);

      status.finished(CollectionHydrateOutcome.complete);
      await tester.pumpAndSettle();

      expect(find.byKey(StatsCard.ownedKey), findsOneWidget);
    });
  });

  group('a server with no games', () {
    final card = find.byKey(NewestGamesSection.emptyActionKey);
    final message = find.byKey(NewestGamesSection.emptyKey);

    testWidgets('read and create: the card, and its action opens the '
        'DataGateway list', (tester) async {
      await pumpHome(
        tester,
        games: _GamesRemote(const []),
        access: FakeCallerAccessRepository(
          FakeCallerAccessRepository.dataGateway(
            create: AccessExtent.all,
            read: AccessExtent.all,
          ),
        ),
      );

      expect(card, findsOneWidget);

      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(find.byType(DataGatewayListScreen), findsOneWidget);
      expect(
        routerOf(tester).state.uri.toString(),
        AppRoutes.adminDataGateways,
      );
    });

    // The card opens the list, which a caller who may not read would find
    // refused.
    testWidgets('create alone: the plain message', (tester) async {
      await pumpHome(
        tester,
        games: _GamesRemote(const []),
        access: FakeCallerAccessRepository(
          FakeCallerAccessRepository.dataGateway(create: AccessExtent.all),
        ),
      );

      expect(message, findsOneWidget);
      expect(card, findsNothing);
    });

    testWidgets('read alone: the plain message', (tester) async {
      await pumpHome(
        tester,
        games: _GamesRemote(const []),
        access: FakeCallerAccessRepository(
          FakeCallerAccessRepository.dataGateway(read: AccessExtent.all),
        ),
      );

      expect(message, findsOneWidget);
      expect(card, findsNothing);
    });

    testWidgets('access unknown: the plain message', (tester) async {
      await pumpHome(
        tester,
        games: _GamesRemote(const []),
        access: FakeCallerAccessRepository(),
      );

      expect(message, findsOneWidget);
      expect(card, findsNothing);
    });

    testWidgets('no access to ask: the plain message', (tester) async {
      await pumpHome(tester, games: _GamesRemote(const []));

      expect(message, findsOneWidget);
      expect(card, findsNothing);
    });

    testWidgets('create falling with focus on the card hands focus to the '
        'message (#456)', (tester) async {
      final access = FakeCallerAccessRepository(
        FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
          read: AccessExtent.all,
        ),
      );
      await pumpHome(tester, games: _GamesRemote(const []), access: access);
      Focus.of(
        tester.element(find.descendant(of: card, matching: find.byType(Text))),
      ).requestFocus();
      await tester.pump();

      access.current = FakeCallerAccessRepository.dataGateway();
      await tester.pumpAndSettle();

      final focus = FocusManager.instance.primaryFocus;
      expect(card, findsNothing);
      expect(focus, isNot(isA<FocusScopeNode>()));
      expect(
        find.ancestor(
          of: message,
          matching: find.byElementPredicate(
            (element) => element == focus!.context,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('access landing swaps message for card with no new read', (
      tester,
    ) async {
      final games = _GamesRemote(const []);
      final pool = _Pool(gameCount: 3);
      final collection = _Collection();
      final events = _Events();
      final access = FakeCallerAccessRepository();
      await pumpHome(
        tester,
        games: games,
        pool: pool,
        collection: collection,
        households: _Households(['h']),
        events: events,
        access: access,
      );
      expect(message, findsOneWidget);
      expect(card, findsNothing);

      final listReads = games.sorts.length;
      final randomReads = games.randomReads;
      final poolReads = pool.reads;
      final collectionWatches = collection.watches;
      final eventWatches = events.watches;
      final newest = tester.element(message).read<NewestGamesCubit>();
      final stats = tester
          .element(find.byKey(StatsCard.headingKey))
          .read<StatsCubit>();

      access.current = FakeCallerAccessRepository.dataGateway(
        create: AccessExtent.all,
        read: AccessExtent.all,
      );
      await tester.pumpAndSettle();

      expect(card, findsOneWidget);
      expect(games.sorts, hasLength(listReads));
      expect(games.randomReads, randomReads);
      expect(pool.reads, poolReads);
      expect(collection.watches, collectionWatches);
      expect(events.watches, eventWatches);
      expect(tester.element(card).read<NewestGamesCubit>(), same(newest));
      expect(
        tester.element(find.byKey(StatsCard.headingKey)).read<StatsCubit>(),
        same(stats),
      );
    });
  });

  // Owed by #613's reconcile: the pair sit side by side, and neither waits on
  // the other.
  // The page's own rules are pinned in `home_screen_test.dart`; here, that the
  // two shelves that can go under a press leave by them.
  group('a shelf that goes with focus inside (#1505)', () {
    final reshuffle = find.byKey(SomethingToPlaySection.reshuffleKey);
    final seeAll = find.byKey(NewestGamesSection.linkKey);
    final retry = find.byKey(NewestGamesSection.retryKey);

    FocusNode nodeOf(WidgetTester tester, Finder button) => Focus.of(
      tester.element(find.descendant(of: button, matching: find.byType(Text))),
    );

    /// Focuses [button] from the keyboard and presses Enter.
    Future<void> press(WidgetTester tester, Finder button) async {
      nodeOf(tester, button).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    testWidgets('a reshuffle that finds nothing hands focus to the next '
        'section, and says what went', (tester) async {
      final games = _GamesRemote([_game('a')]);
      await pumpHome(
        tester,
        games: games,
        homeLayouts: _HomeLayouts(
          HomeLayout(const [
            HomeLayoutEntry(HomeSectionIds.somethingToPlay),
            HomeLayoutEntry(HomeSectionIds.newestGames),
          ]),
        ),
      );
      games.games = const [];

      await press(tester, reshuffle);

      expect(reshuffle, findsNothing);
      expect(nodeOf(tester, seeAll).hasPrimaryFocus, isTrue);
      expect(
        find.text('Something to play is no longer shown'),
        findsOneWidget,
      );
    });

    testWidgets('a refused retry hands focus to the next section, and says '
        'what went', (tester) async {
      final games = _GamesRemote([_game('a')])
        ..pageFailure = const GamesRemoteTransientException('down');
      await pumpHome(tester, games: games);
      games.pageFailure = const GamesForbiddenException('no');

      await press(tester, retry);

      expect(retry, findsNothing);
      expect(seeAll, findsNothing);
      expect(nodeOf(tester, reshuffle).hasPrimaryFocus, isTrue);
      expect(find.text('Recently added is no longer shown'), findsOneWidget);
    });
  });

  group('events and the card', () {
    testWidgets('events still loading does not hold up the card', (
      tester,
    ) async {
      await pumpHome(
        tester,
        collection: _Collection(['a']),
        events: _Events(answers: false),
        settle: false,
      );

      expect(find.byKey(UpcomingEventsSection.loadingKey), findsOneWidget);
      expect(find.text('1 game in your collection'), findsOneWidget);
    });

    testWidgets('the card failing draws nothing, and does not touch events', (
      tester,
    ) async {
      await pumpHome(
        tester,
        collection: _Collection.failing(),
        events: _Events(),
      );

      expect(find.byKey(StatsCard.headingKey), findsNothing);
      expect(find.byKey(StatsCard.ownedKey), findsNothing);
      expect(find.byKey(UpcomingEventsSection.emptyKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // On web a sign-in in another tab moves the shared cookie to another user
  // over a live session (#432). The server's remotes outlive that, and the
  // sections' cubits are made once per mount. A session that goes live before
  // the next frame never shows the splash, so home keeps its elements, and
  // only the keys on the session's own caches make the sections new.
  // The user scope pops while home is still on its way out, and the
  // session's access closes its changes as it goes.
  for (final withLayouts in [false, true]) {
    testWidgets('signing out resolves nothing from the popped scope as the '
        "session's access closes (#456)"
        '${withLayouts ? ', with a home layout (#1369)' : ''}', (tester) async {
      useViewSize(tester, const Size(800, 2000));
      final access = FakeCallerAccessRepository(
        FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
          read: AccessExtent.all,
        ),
      );
      late final _TieredContainer container;
      final lease = FakeSessionLease();
      final scope = _UserSessionScope(
        (userId) {
          container.registerSingleton<SessionLease>(lease);
          if (withLayouts) {
            container.registerSingleton<HomeLayoutRepository>(
              _HomeLayouts(),
              dispose: (layouts) => (layouts as _HomeLayouts).close(),
            );
          }
          container
            ..registerSingleton<GameCollectionRepository>(_Collection())
            ..registerSingleton<HouseholdRepository>(_Households())
            ..registerSingleton<GameRepository>(_GameCache())
            ..registerSingleton<CallerAccessRepository>(
              access,
              dispose: (_) => access.dispose(),
            );
        },
        onDeactivate: () {
          // As the real lease does: it ends before the user's services go.
          lease.isLive = false;
          return container.popUser();
        },
      );
      final server = buildActiveServer(
        FakeAuthRepository(initialSession: testAuthResponse()),
        userSessionScope: scope,
        gamesRemoteDataSource: _GamesRemote(const []),
        householdRemoteDataSource: _Pool(),
        dataGatewayRemoteDataSource: _DataGateways(),
      );
      container = _TieredContainer(server.container);
      final app = AppBootstrapCubit(
        platformBootstrap: FakePlatformBootstrap(
          activeServerScope: FakeActiveServerScope(
            ActiveServer(
              serverId: server.serverId,
              displayName: server.displayName,
              identity: server.identity,
              container: container,
            ),
          ),
        ),
        hydratedStorageInitializer: (_) async {},
      );
      addTearDown(app.close);
      await tester.pumpWidget(BgeApp(bootstrapCubit: app));
      await app.initialize();
      await tester.pumpAndSettle();
      // Home is built from the session's access.
      expect(find.byKey(NewestGamesSection.emptyActionKey), findsOneWidget);

      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MenuDrawer.entryKey('sign_out')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(HomeScreen), findsNothing);
    });
  }

  for (final (what, word) in [
    ('', null),
    (', with a shelf of each source (#1481)', HomeLayout(_oneOfEach)),
  ]) {
    testWidgets("the layout's first word, landing as the user signs out, "
        'resolves nothing from the popped scope (#456, #1369)$what', (
      tester,
    ) async {
      useViewSize(tester, const Size(800, 2000));
      final layouts = _HomeLayouts.unanswered();
      final lease = FakeSessionLease();
      late final _TieredContainer container;
      final scope = _UserSessionScope(
        (userId) {
          container
            ..registerSingleton<SessionLease>(lease)
            ..registerSingleton<HomeLayoutRepository>(
              layouts,
              dispose: (layouts) => (layouts as _HomeLayouts).close(),
            )
            ..registerSingleton<GameCollectionRepository>(_Collection())
            ..registerSingleton<HouseholdRepository>(_Households())
            ..registerSingleton<GameRepository>(_GameCache());
        },
        onDeactivate: () {
          // As the real lease does: it ends as deactivate starts, before the
          // user's services go.
          lease.isLive = false;
          return container.popUser();
        },
      );
      final server = buildActiveServer(
        FakeAuthRepository(initialSession: testAuthResponse()),
        userSessionScope: scope,
        gamesRemoteDataSource: _GamesRemote(const []),
        householdRemoteDataSource: _Pool(),
      );
      container = _TieredContainer(server.container);
      final app = AppBootstrapCubit(
        platformBootstrap: FakePlatformBootstrap(
          activeServerScope: FakeActiveServerScope(
            ActiveServer(
              serverId: server.serverId,
              displayName: server.displayName,
              identity: server.identity,
              container: container,
            ),
          ),
        ),
        hydratedStorageInitializer: (_) async {},
      );
      addTearDown(app.close);
      await tester.pumpWidget(BgeApp(bootstrapCubit: app));
      await app.initialize();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(StatsCard.headingKey), findsNothing);

      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      // The same turn: the layout's word marks home to draw its sections, and
      // the sign-out pops the scope before that frame.
      layouts.answer(word);
      await tester.tap(find.byKey(MenuDrawer.entryKey('sign_out')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(HomeScreen), findsNothing);
    });
  }

  group('another user on the same server', () {
    const cover = NewestGamesSection.coverKey;
    const toPlay = SomethingToPlaySection.coverKey;

    late _GamesRemote server;
    late _Pool pool;
    late FakeAuthRepository repo;
    late _Session first;
    late _Session second;

    /// Signs in as the first user, on a server that answers each user with
    /// their own games.
    Future<void> signedInAsFirstUser(
      WidgetTester tester, {
      Future<void>? Function(String userId)? holdActivation,
      bool sharedGamesCache = false,
      HomeLayout? firstLayout,
      HomeLayout? secondLayout,
      bool withLayouts = false,
    }) async {
      useViewSize(tester, const Size(800, 2000));
      first = _Session(
        games: [_game('first')],
        owned: _Collection(['first', 'first-too']),
        households: _Households(['first-h']),
        poolCount: 3,
        layouts: withLayouts ? _HomeLayouts(firstLayout) : null,
      );
      second = _Session(
        games: [_game('second')],
        owned: _Collection(['second']),
        households: _Households(['second-h']),
        poolCount: 5,
        layouts: withLayouts ? _HomeLayouts(secondLayout) : null,
        cache: sharedGamesCache ? first.cache : null,
      );
      server = _GamesRemote(const []);
      pool = _Pool();
      repo = FakeAuthRepository(initialSession: testAuthResponse());

      late final ActiveServer active;
      var current = first;
      final scope = _UserSessionScope((userId) {
        current = userId == 'u1' ? first : second;
        server.games = current.games;
        pool.gameCount = current.poolCount;
        if (userId == 'u1') {
          // A factory each, standing for the scope that a real session pops
          // and registers anew: what the shell resolves is the current
          // user's instance.
          (active.container as DependencyContainerImpl)
            ..registerFactory<SessionLease>(() => current.lease)
            ..registerFactory<GameRepository>(() => current.cache)
            ..registerFactory<GameCollectionRepository>(() => current.owned)
            ..registerFactory<HouseholdRepository>(() => current.households);
          if (withLayouts) {
            (active.container as DependencyContainerImpl)
                .registerFactory<HomeLayoutRepository>(() => current.layouts!);
          }
        }
      }, holdActivation: holdActivation);
      active = buildActiveServer(
        repo,
        userSessionScope: scope,
        gamesRemoteDataSource: server,
        householdRemoteDataSource: pool,
      );
      final app = AppBootstrapCubit(
        platformBootstrap: FakePlatformBootstrap(
          activeServerScope: FakeActiveServerScope(active),
        ),
        hydratedStorageInitializer: (_) async {},
      );
      addTearDown(app.close);

      await tester.pumpWidget(BgeApp(bootstrapCubit: app));
      await app.initialize();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    }

    void switchToSecondUser() {
      repo.emitAuthState(
        AuthStateAuthenticated(
          session: testAuthResponse()
              .copyWith(token: null)
              .copyWith
              .user(id: 'u2', username: 'other', email: 'u2@example.com'),
        ),
      );
    }

    SomethingToPlayCubit toPlayCubit(WidgetTester tester) => tester
        .element(find.byKey(SomethingToPlaySection.headingKey))
        .read<SomethingToPlayCubit>();

    NewestGamesCubit newestCubit(WidgetTester tester) => tester
        .element(find.byKey(NewestGamesSection.headingKey))
        .read<NewestGamesCubit>();

    StatsCubit statsCubit(WidgetTester tester) =>
        tester.element(find.byKey(StatsCard.headingKey)).read<StatsCubit>();

    /// Puts the first user's rows, a second draw and a count on the page.
    Future<void> firstUserHasLookedAround(WidgetTester tester) async {
      expect(find.byKey(cover('first')), findsOneWidget);
      expect(find.text('2 games in your collection'), findsOneWidget);
      expect(
        find.text('3 games and expansions across your households'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(SomethingToPlaySection.reshuffleKey));
      await tester.pumpAndSettle();
      expect(
        (toPlayCubit(tester).state as SomethingToPlayReady).draw,
        2,
        reason: 'the draw the second user must not inherit',
      );
    }

    void expectOnlySecondUser(WidgetTester tester) {
      expect(find.byKey(cover('first')), findsNothing);
      expect(find.byKey(toPlay('first')), findsNothing);
      expect(find.byKey(toPlay('first-too')), findsNothing);
      expect(find.text('2 games in your collection'), findsNothing);
      expect(
        find.text('3 games and expansions across your households'),
        findsNothing,
      );

      expect(find.byKey(cover('second')), findsOneWidget);
      expect(find.text('1 game in your collection'), findsOneWidget);
      expect(
        find.text('5 games and expansions across your households'),
        findsOneWidget,
      );
      expect((toPlayCubit(tester).state as SomethingToPlayReady).draw, 1);
    }

    testWidgets('another user on the same server gets new sections: no rows, '
        'draw or count carried over', (tester) async {
      await signedInAsFirstUser(tester);
      await firstUserHasLookedAround(tester);
      final oldNewest = newestCubit(tester);
      final oldToPlay = toPlayCubit(tester);
      final oldStats = statsCubit(tester);
      final firstWatches = first.owned.watches;
      expect(second.owned.watches, 0);

      switchToSecondUser();
      await tester.pumpAndSettle();
      // A cubit's close awaits the cancelling of its streams before it marks
      // itself closed, and the fake clock holds that await until real time
      // runs a turn.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));

      expectOnlySecondUser(tester);
      expect(oldNewest.isClosed, isTrue);
      expect(oldToPlay.isClosed, isTrue);
      expect(oldStats.isClosed, isTrue);
      expect(newestCubit(tester), isNot(same(oldNewest)));
      expect(toPlayCubit(tester), isNot(same(oldToPlay)));
      expect(statsCubit(tester), isNot(same(oldStats)));
      expect(first.owned.watches, firstWatches);
      expect(second.owned.watches, greaterThan(0));
    });

    // Home and sign-in share the auth shell's page, so a pop-up over home is
    // not taken down by the routing a session's end does (#707).
    testWidgets("a quick look open over home closes as another user's session "
        'replaces it', (tester) async {
      await signedInAsFirstUser(tester);
      await tester.tap(find.byKey(cover('first')));
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsOneWidget);

      switchToSecondUser();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(find.byType(GameQuickLook), findsNothing);
      expectOnlySecondUser(tester);
    });

    testWidgets('a quick look open over home closes as the session ends', (
      tester,
    ) async {
      await signedInAsFirstUser(tester);
      await tester.tap(find.byKey(cover('first')));
      await tester.pumpAndSettle();
      expect(find.byType(GameQuickLook), findsOneWidget);

      repo.emitAuthState(const AuthStateUnauthenticated());
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsNothing);
      expect(find.byType(GameQuickLook), findsNothing);
    });

    // The page the title opens covers the quick look before it removes it,
    // once it has arrived. A session ending in between reaches the quick
    // look only once the routing has taken the page down (#707).
    Future<void> detailsArriving(WidgetTester tester) async {
      await tester.tap(find.byKey(cover('first')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(GameQuickLook.titleLinkKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(GameDetailScreen), findsOneWidget);
      expect(find.byType(GameQuickLook, skipOffstage: false), findsOneWidget);
    }

    testWidgets("a quick look under its title's arriving page closes as "
        "another user's session replaces it", (tester) async {
      await signedInAsFirstUser(tester);
      await detailsArriving(tester);

      switchToSecondUser();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(find.byType(GameDetailScreen), findsNothing);
      expect(find.byType(GameQuickLook, skipOffstage: false), findsNothing);
      expectOnlySecondUser(tester);
    });

    testWidgets("a quick look under its title's arriving page closes as the "
        'session ends', (tester) async {
      await signedInAsFirstUser(tester);
      await detailsArriving(tester);

      repo.emitAuthState(const AuthStateUnauthenticated());
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsNothing);
      expect(find.byType(GameDetailScreen), findsNothing);
      expect(find.byType(GameQuickLook, skipOffstage: false), findsNothing);
    });

    testWidgets("Something to play is keyed on the session's collection, which "
        'is where half of its draw comes from: a new one is a new row even '
        'under the same games cache', (tester) async {
      await signedInAsFirstUser(tester, sharedGamesCache: true);
      await firstUserHasLookedAround(tester);
      final oldToPlay = toPlayCubit(tester);
      expect(find.byKey(toPlay('first')), findsOneWidget);

      switchToSecondUser();
      await tester.pumpAndSettle();

      expect(toPlayCubit(tester), isNot(same(oldToPlay)));
      expect(find.byKey(toPlay('first')), findsNothing);
      expect(find.byKey(toPlay('first-too')), findsNothing);
      expect(find.byKey(toPlay('second')), findsOneWidget);
      expect((toPlayCubit(tester).state as SomethingToPlayReady).draw, 1);
    });

    testWidgets('the same holds when the session starts slowly, behind the '
        'splash', (tester) async {
      final starting = Completer<void>();
      await signedInAsFirstUser(
        tester,
        holdActivation: (userId) => userId == 'u2' ? starting.future : null,
      );
      await firstUserHasLookedAround(tester);

      switchToSecondUser();
      await tester.pump();
      await tester.pump();
      expect(find.byType(HomeScreen), findsNothing);

      starting.complete();
      await tester.pumpAndSettle();

      expectOnlySecondUser(tester);
    });

    testWidgets('another user on the same server reads their own home layout '
        '(#1369)', (tester) async {
      await signedInAsFirstUser(
        tester,
        withLayouts: true,
        firstLayout: HomeLayout(const [
          HomeLayoutEntry(HomeSectionIds.somethingToPlay),
          HomeLayoutEntry(HomeSectionIds.stats, hidden: true),
        ]),
        secondLayout: HomeLayout(const [
          HomeLayoutEntry(HomeSectionIds.stats),
          HomeLayoutEntry(HomeSectionIds.somethingToPlay, hidden: true),
        ]),
      );
      double topOf(Type section) => tester.getTopLeft(find.byType(section)).dy;
      expect(find.byType(StatsCard), findsNothing);
      expect(
        topOf(SomethingToPlaySection),
        lessThan(topOf(NewestGamesSection)),
      );

      switchToSecondUser();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));

      expect(find.byType(SomethingToPlaySection), findsNothing);
      expect(topOf(StatsCard), lessThan(topOf(NewestGamesSection)));
      expect((second.layouts! as _HomeLayouts).watches, greaterThan(0));
    });

    // Under one id, the worst case: only the session tells them apart.
    testWidgets('another user on the same server gets their own added shelves '
        '(#1481)', (tester) async {
      const server = HomeShelfSource.serverRandom;
      const recent = HomeShelfSource.collectionRecent;
      final layout = HomeLayout([_shelf(server), _shelf(recent)]);
      await signedInAsFirstUser(
        tester,
        withLayouts: true,
        firstLayout: layout,
        secondLayout: layout,
      );
      Finder shown(HomeShelfSource source, String game) => find.byKey(
        AddedShelfSection.coverKey(_shelfId(source), game),
      );
      AddedShelfCubit cubitOf(HomeShelfSource source) => tester
          .element(find.byKey(AddedShelfSection.headingKey(_shelfId(source))))
          .read<AddedShelfCubit>();
      expect(shown(server, 'first'), findsOneWidget);
      expect(shown(recent, 'first-too'), findsOneWidget);
      final old = [cubitOf(server), cubitOf(recent)];

      switchToSecondUser();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));

      for (final source in [server, recent]) {
        expect(shown(source, 'first'), findsNothing);
        expect(shown(source, 'second'), findsOneWidget);
      }
      expect(shown(recent, 'first-too'), findsNothing);
      expect(old.map((cubit) => cubit.isClosed), everyElement(isTrue));
    });

    testWidgets("an open Customize screen never keeps the last user's "
        'layout (#1369)', (tester) async {
      await signedInAsFirstUser(
        tester,
        withLayouts: true,
        firstLayout: HomeLayout(const [
          HomeLayoutEntry(HomeSectionIds.somethingToPlay),
        ]),
        secondLayout: HomeLayout(const [
          HomeLayoutEntry(HomeSectionIds.stats),
        ]),
      );
      unawaited(routerOf(tester).push<void>(AppRoutes.homeCustomize));
      await tester.pumpAndSettle();
      final editor = find.byType(HomeCustomizeScreen);
      expect(editor, findsOneWidget);
      double rowTop(String id) =>
          tester.getTopLeft(find.byKey(HomeCustomizeScreen.rowKey(id))).dy;
      expect(
        rowTop(HomeSectionIds.somethingToPlay),
        lessThan(rowTop(HomeSectionIds.stats)),
      );

      switchToSecondUser();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      // The switch takes the user home, so the editor goes with the last
      // user's session, and Home follows the new user's layout.
      expect(editor, findsNothing);
      expect(routerOf(tester).state.uri.path, AppRoutes.home);
      expect(find.byType(SomethingToPlaySection), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(StatsCard)).dy,
        lessThan(tester.getTopLeft(find.byType(SomethingToPlaySection)).dy),
      );
    });
  });

  group('customizable layout (#1369)', () {
    const events = HomeSectionIds.upcomingEvents;
    const stats = HomeSectionIds.stats;
    const newest = HomeSectionIds.newestGames;
    const toPlay = HomeSectionIds.somethingToPlay;
    const welcome = 'Welcome to Board Games Empire';

    double topOf(WidgetTester tester, Type section) =>
        tester.getTopLeft(find.byType(section)).dy;

    /// Home for a full session, with [layouts].
    Future<_Events> pumpFullHome(
      WidgetTester tester,
      HomeLayoutRepository? layouts,
    ) async {
      final readEvents = _Events();
      await pumpHome(
        tester,
        games: _GamesRemote([_game('a')]),
        pool: _Pool(gameCount: 3),
        collection: _Collection(['a']),
        households: _Households(['h']),
        events: readEvents,
        homeLayouts: layouts,
      );
      return readEvents;
    }

    /// Focuses [finder]'s control from the keyboard and presses Enter.
    Future<void> press(WidgetTester tester, Finder finder) async {
      Focus.of(
        tester.element(
          find.descendant(of: finder, matching: find.byType(Icon)),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    bool customizeHasFocus(WidgetTester tester) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final button = tester.element(find.byKey(HomeScreen.customizeButtonKey));
      var found = identical(focused, button);
      focused.visitAncestorElements((element) {
        if (identical(element, button)) found = true;
        return !found;
      });
      return found;
    }

    testWidgets('no saved layout: the four sections in the default order', (
      tester,
    ) async {
      await pumpFullHome(tester, _HomeLayouts());

      expect(
        topOf(tester, UpcomingEventsSection),
        lessThan(topOf(tester, StatsCard)),
      );
      expect(
        topOf(tester, StatsCard),
        lessThan(topOf(tester, NewestGamesSection)),
      );
      expect(
        topOf(tester, NewestGamesSection),
        lessThan(topOf(tester, SomethingToPlaySection)),
      );
      expect(find.byKey(HomeScreen.customizeButtonKey), findsOneWidget);
    });

    testWidgets('no layout repository: the default order, and no Customize', (
      tester,
    ) async {
      await pumpFullHome(tester, null);

      expect(
        topOf(tester, UpcomingEventsSection),
        lessThan(topOf(tester, SomethingToPlaySection)),
      );
      expect(find.byKey(HomeScreen.customizeButtonKey), findsNothing);
    });

    testWidgets('a session that can draw no section: no Customize', (
      tester,
    ) async {
      await pumpHome(tester, homeLayouts: _HomeLayouts());

      expect(find.text(welcome), findsOneWidget);
      expect(find.byKey(HomeScreen.customizeButtonKey), findsNothing);
    });

    for (final hidden in [false, true]) {
      testWidgets(
        hidden
            ? 'with Recently added hidden, Something to play announces that it '
                  'is loading (#1410)'
            : 'with both shelves loading, one of them announces it (#1410)',
        (tester) async {
          final handle = tester.ensureSemantics();
          final hold = Completer<void>();
          await pumpHome(
            tester,
            games: _GamesRemote([_game('a')])
              ..holdRandom = hold.future
              ..holdPage = hold.future,
            pool: _Pool(),
            homeLayouts: _HomeLayouts(
              HomeLayout([HomeLayoutEntry(newest, hidden: hidden)]),
            ),
            settle: false,
          );

          bool isLive(Key spinner) => tester
              .getSemantics(
                find.descendant(
                  of: find.byKey(spinner),
                  matching: find.byType(CircularProgressIndicator),
                ),
              )
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion;

          if (hidden) {
            expect(find.byType(NewestGamesSection), findsNothing);
            expect(isLive(SomethingToPlaySection.loadingKey), isTrue);
          } else {
            expect(isLive(NewestGamesSection.loadingKey), isTrue);
            expect(isLive(SomethingToPlaySection.loadingKey), isFalse);
          }

          hold.complete();
          await tester.pumpAndSettle();
          handle.dispose();
        },
      );
    }

    testWidgets("a saved layout's order is honoured", (tester) async {
      await pumpFullHome(
        tester,
        _HomeLayouts(
          HomeLayout(const [
            HomeLayoutEntry(toPlay),
            HomeLayoutEntry(newest),
            HomeLayoutEntry(stats),
            HomeLayoutEntry(events),
          ]),
        ),
      );

      expect(
        topOf(tester, SomethingToPlaySection),
        lessThan(topOf(tester, NewestGamesSection)),
      );
      expect(
        topOf(tester, NewestGamesSection),
        lessThan(topOf(tester, StatsCard)),
      );
      expect(
        topOf(tester, StatsCard),
        lessThan(topOf(tester, UpcomingEventsSection)),
      );
    });

    for (final hidden in [true, false]) {
      testWidgets(
        hidden
            ? 'a hidden section is not built: nothing it reads is resolved, '
                  'and its readers never start'
            : 'a shown section resolves what it reads once',
        (tester) async {
          final readEvents = _Events();
          var resolved = 0;
          await pumpHome(
            tester,
            games: _GamesRemote([_game('a')]),
            collection: _Collection(['a']),
            households: _Households(['h']),
            homeLayouts: _HomeLayouts(
              HomeLayout([HomeLayoutEntry(events, hidden: hidden)]),
            ),
            arrange: (server) =>
                server.container.registerFactory<EventRepository>(() {
                  resolved++;
                  return readEvents;
                }),
          );

          if (hidden) {
            expect(find.byType(UpcomingEventsSection), findsNothing);
            expect(resolved, 0);
            expect(readEvents.watches, 0);
          } else {
            expect(find.byType(UpcomingEventsSection), findsOneWidget);
            expect(resolved, 1);
            expect(readEvents.watches, greaterThan(0));
          }
          expect(find.byType(StatsCard), findsOneWidget);
          expect(find.byType(SomethingToPlaySection), findsOneWidget);
        },
      );
    }

    testWidgets("a saved section the session can't read is not built", (
      tester,
    ) async {
      await pumpHome(
        tester,
        games: _GamesRemote([_game('a')]),
        events: _Events(),
        homeLayouts: _HomeLayouts(
          HomeLayout(const [HomeLayoutEntry(stats), HomeLayoutEntry(events)]),
        ),
      );

      expect(find.byType(StatsCard), findsNothing);
      expect(
        topOf(tester, UpcomingEventsSection),
        lessThan(topOf(tester, NewestGamesSection)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('cold start with a saved layout shows no default-order frame', (
      tester,
    ) async {
      final layouts = _HomeLayouts.unanswered();
      final readEvents = await pumpFullHome(tester, layouts);

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(HomeScreen.sectionsKey), findsNothing);
      expect(find.byType(UpcomingEventsSection), findsNothing);
      expect(find.byType(StatsCard), findsNothing);
      expect(find.text(welcome, skipOffstage: false), findsNothing);
      expect(readEvents.watches, 0);

      layouts.answer(
        HomeLayout(const [HomeLayoutEntry(stats), HomeLayoutEntry(events)]),
      );
      await tester.pumpAndSettle();

      expect(
        topOf(tester, StatsCard),
        lessThan(topOf(tester, UpcomingEventsSection)),
      );
      expect(
        topOf(tester, UpcomingEventsSection),
        lessThan(topOf(tester, NewestGamesSection)),
      );
    });

    testWidgets("a device that has never read the server's layouts draws "
        "nothing until the session's read lands (#1371)", (tester) async {
      final layouts = _HomeLayouts();
      final read = HomeLayoutHydrationStatus()..started();
      addTearDown(read.close);
      final readEvents = _Events();
      await pumpHome(
        tester,
        games: _GamesRemote([_game('a')]),
        collection: _Collection(['a']),
        events: readEvents,
        homeLayouts: layouts,
        arrange: (server) =>
            server.container.registerSingleton<HomeLayoutHydrationStatus>(read),
      );
      expect(find.byKey(HomeScreen.sectionsKey), findsNothing);
      expect(readEvents.watches, 0);

      layouts.say(
        HomeLayouts(
          serverDefault: HomeLayout(const [
            HomeLayoutEntry(stats),
            HomeLayoutEntry(events),
          ]),
          everRead: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        topOf(tester, StatsCard),
        lessThan(topOf(tester, UpcomingEventsSection)),
      );
    });

    testWidgets('nor does the Customize screen offer anything until then '
        '(#1371)', (tester) async {
      final layouts = _HomeLayouts();
      final read = HomeLayoutHydrationStatus()..started();
      addTearDown(read.close);
      await pumpHome(
        tester,
        collection: _Collection(['a']),
        events: _Events(),
        homeLayouts: layouts,
        arrange: (server) =>
            server.container.registerSingleton<HomeLayoutHydrationStatus>(read),
      );
      unawaited(routerOf(tester).push<void>(AppRoutes.homeCustomize));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HomeCustomizeScreen), findsOneWidget);
      expect(find.byKey(HomeCustomizeScreen.rowKey(stats)), findsNothing);

      layouts.say(const HomeLayouts(everRead: true));
      await tester.pumpAndSettle();
      expect(find.byKey(HomeCustomizeScreen.rowKey(stats)), findsOneWidget);
    });

    for (final byRouter in [false, true]) {
      testWidgets("the header's Customize opens /home/customize, and "
          '${byRouter ? 'going' : 'popping'} back returns home with the new '
          'order and focus on Customize', (tester) async {
        final layouts = _HomeLayouts();
        await pumpFullHome(tester, layouts);

        await press(tester, find.byKey(HomeScreen.customizeButtonKey));
        expect(find.byType(HomeCustomizeScreen), findsOneWidget);
        expect(
          routerOf(tester).state.uri.path,
          AppRoutes.homeCustomize,
        );
        // The rows are named by the sections' own headings.
        expect(find.text('Upcoming events'), findsOneWidget);

        await press(
          tester,
          find.byKey(
            HomeCustomizeScreen.buttonKey(events, HomeCustomizeButton.moveDown),
          ),
        );
        expect(layouts.stored?.entries.map((entry) => entry.id), [
          stats,
          events,
          newest,
          toPlay,
        ]);

        if (byRouter) {
          routerOf(tester).go(AppRoutes.home);
        } else {
          routerOf(tester).pop();
        }
        await tester.pumpAndSettle();

        expect(find.byType(HomeCustomizeScreen), findsNothing);
        expect(
          topOf(tester, StatsCard),
          lessThan(topOf(tester, UpcomingEventsSection)),
        );
        expect(customizeHasFocus(tester), isTrue);
      });
    }

    testWidgets('the Customize screen asks the server as it opens, and keeps '
        'and sends each change; built again, it goes on as it was '
        '(#1371)', (tester) async {
      final layouts = _HomeLayouts.of(
        const HomeLayouts(everRead: true, adoption: 3),
      );
      final sender = _Sender();
      var reads = 0;
      await pumpHome(
        tester,
        games: _GamesRemote([_game('a')]),
        collection: _Collection(['a']),
        events: _Events(),
        homeLayouts: layouts,
        arrange: (server) => server.container
          ..registerSingleton<HomeLayoutRefresher>(
            HomeLayoutRefresher(() async => reads++),
          )
          ..registerSingleton<HomeLayoutSaver>(HomeLayoutSaver(() => sender)),
      );
      expect(reads, 0);

      await press(tester, find.byKey(HomeScreen.customizeButtonKey));
      expect(reads, 1);
      final watches = layouts.watches;

      routerOf(tester).refresh();
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(layouts.watches, watches);

      await press(
        tester,
        find.byKey(
          HomeCustomizeScreen.buttonKey(events, HomeCustomizeButton.moveDown),
        ),
      );
      final saved = layouts.stored;
      expect(saved?.entries.map((entry) => entry.id), [
        stats,
        events,
        newest,
        toPlay,
      ]);
      final (entryId, operation) = sender.sent.single;
      expect(entryId, 'q1');
      expect((operation as SaveHomeLayoutOperation).layout, saved);
    });

    testWidgets('every section hidden: the emptied line, whose Customize '
        'opens the screen', (tester) async {
      await pumpFullHome(
        tester,
        _HomeLayouts(
          HomeLayout([
            for (final id in HomeSectionIds.defaultOrder)
              HomeLayoutEntry(id, hidden: true),
          ]),
        ),
      );

      expect(find.text('Your home page is empty'), findsOneWidget);
      await tester.tap(find.byKey(HomeScreen.emptiedCustomizeKey));
      await tester.pumpAndSettle();
      expect(find.byType(HomeCustomizeScreen), findsOneWidget);
    });

    group("a shelf's count (#1480)", () {
      testWidgets('saved while Home is up, it reads that shelf again and '
          'leaves the other as it is', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(gameCount: 3);
        final layouts = _HomeLayouts();
        await pumpHome(tester, games: games, pool: pool, homeLayouts: layouts);
        State<StatefulWidget> newestShelf() => tester.state(
          find.descendant(
            of: find.byType(NewestGamesSection),
            matching: find.byType(BgeShelf),
          ),
        );
        final before = newestShelf();
        expect(pool.sizes, [10]);
        expect(games.pageLimits, [10]);

        layouts.answer(
          HomeLayout(const [
            HomeLayoutEntry(newest),
            HomeLayoutEntry(toPlay, settings: '{"count":5}'),
          ]),
        );
        await tester.pumpAndSettle();

        expect(pool.sizes, [10, 5]);
        expect(games.randomSizes, [10, 5]);
        expect(games.pageLimits, [10]);
        expect(newestShelf(), same(before));
      });

      testWidgets('set on the Customize screen, it is saved with the layout '
          'and reaches that shelf alone', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(gameCount: 3);
        final layouts = _HomeLayouts();
        await pumpHome(tester, games: games, pool: pool, homeLayouts: layouts);
        unawaited(routerOf(tester).push<void>(AppRoutes.homeCustomize));
        await tester.pumpAndSettle();
        final button = HomeCustomizeScreen.buttonKey(
          toPlay,
          HomeCustomizeButton.settings,
        );

        await press(tester, find.byKey(button));
        expect(find.byKey(ShelfFormKeys.submit), findsOneWidget);
        await tester.tap(find.byKey(ShelfFormKeys.count));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(MenuItemButton),
            matching: find.text('15 games'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ShelfFormKeys.submit));
        await tester.pumpAndSettle();

        expect(find.byKey(ShelfFormKeys.submit), findsNothing);
        expect(layouts.stored!.entries, const [
          HomeLayoutEntry(newest),
          HomeLayoutEntry(toPlay, settings: '{"count":15}'),
        ]);
        expect(find.text('Something to play shows 15 games'), findsOneWidget);
        expect(
          Focus.of(
            tester.element(
              find.descendant(
                of: find.byKey(button),
                matching: find.byType(Icon),
              ),
            ),
          ).hasPrimaryFocus,
          isTrue,
        );
        // Home is still up beneath.
        expect(pool.sizes, [10, 15]);
        expect(games.pageLimits, [10]);
      });

      testWidgets('only the two shelves have settings', (tester) async {
        await pumpFullHome(tester, _HomeLayouts());
        unawaited(routerOf(tester).push<void>(AppRoutes.homeCustomize));
        await tester.pumpAndSettle();

        for (final id in HomeSectionIds.defaultOrder) {
          expect(
            find.byKey(
              HomeCustomizeScreen.buttonKey(id, HomeCustomizeButton.settings),
            ),
            id == newest || id == toPlay ? findsOneWidget : findsNothing,
          );
        }
      });

      testWidgets('each shelf asks for its own', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(gameCount: 3);
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          homeLayouts: _HomeLayouts(
            HomeLayout(const [
              HomeLayoutEntry(newest, settings: '{"count":20}'),
              HomeLayoutEntry(toPlay, settings: '{"count":15}'),
            ]),
          ),
        );

        expect(games.pageLimits, [20]);
        expect(pool.sizes, [15]);
      });

      testWidgets('one this version cannot offer is the default', (
        tester,
      ) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(gameCount: 3);
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          homeLayouts: _HomeLayouts(
            HomeLayout(const [
              HomeLayoutEntry(newest, settings: '{"count":7}'),
              HomeLayoutEntry(toPlay, settings: '{"count":7}'),
            ]),
          ),
        );

        expect(games.pageLimits, [10]);
        expect(pool.sizes, [10]);
      });
    });

    group('shelves the user added (#1481)', () {
      const server = HomeShelfSource.serverRandom;
      const households = HomeShelfSource.householdsRandom;
      const recent = HomeShelfSource.collectionRecent;

      Finder shelf(HomeShelfSource source) =>
          find.byKey(AddedShelfSection.headingKey(_shelfId(source)));
      Finder cover(HomeShelfSource source, String game) =>
          find.byKey(AddedShelfSection.coverKey(_shelfId(source), game));
      String message(WidgetTester tester, HomeShelfSource source) => tester
          .widget<Text>(
            find.byKey(AddedShelfSection.messageKey(_shelfId(source))),
          )
          .data!;
      AddedShelfCubit cubitOf(WidgetTester tester, HomeShelfSource source) =>
          tester.element(shelf(source)).read<AddedShelfCubit>();

      /// A layout with every built-in section hidden, and [shelves] shown.
      HomeLayout only(List<HomeLayoutEntry> shelves) => HomeLayout([
        for (final id in HomeSectionIds.defaultOrder)
          HomeLayoutEntry(id, hidden: true),
        ...shelves,
      ]);

      test('a session offers the sources it can read', () {
        Set<HomeShelfSource> sourcesOf(
          void Function(DependencyContainerImpl container) register,
        ) {
          final container = DependencyContainerImpl();
          register(container);
          return AddedShelfBuilder.sourcesOf(container);
        }

        expect(sourcesOf((_) {}), isEmpty);
        expect(
          sourcesOf(
            (container) => container.registerSingleton<GamesRemoteDataSource>(
              _GamesRemote(const []),
            ),
          ),
          {server},
        );
        expect(
          sourcesOf(
            (container) =>
                container.registerSingleton<HouseholdRemoteDataSource>(_Pool()),
          ),
          {households},
        );
        expect(
          sourcesOf(
            (container) => container
                .registerSingleton<GameCollectionRepository>(_Collection()),
          ),
          {
            recent,
            HomeShelfSource.collectionRandom,
            HomeShelfSource.collectionUnrated,
            HomeShelfSource.collectionTopRated,
          },
        );
      });

      // The remotes outlive a user on native, so a shelf keyed on one would
      // keep the last user's games.
      test('a shelf is keyed on what the session has of its own, and alike '
          'by each builder made in it', () {
        final games = _GamesRemote(const []);
        final pool = _Pool();
        Key? keyFor({
          GameCollectionRepository? collection,
          GameRepository? cache,
          GamesRemoteDataSource? remote,
        }) {
          final container = DependencyContainerImpl()
            ..registerSingleton<HouseholdRemoteDataSource>(pool);
          if (remote != null) {
            container.registerSingleton<GamesRemoteDataSource>(remote);
          }
          if (collection != null) {
            container.registerSingleton<GameCollectionRepository>(collection);
          }
          if (cache != null) container.registerSingleton<GameRepository>(cache);
          return AddedShelfBuilder(
            container,
            connectivity: null,
            gone: const Stream.empty(),
            onOpen: null,
          ).build(_shelf(households)).key;
        }

        final mine = _Collection();
        final cache = _GameCache();
        expect(
          keyFor(collection: mine, cache: cache, remote: games),
          keyFor(collection: mine, cache: _GameCache(), remote: games),
        );
        expect(
          keyFor(collection: mine, cache: cache, remote: games),
          isNot(keyFor(collection: _Collection(), cache: cache, remote: games)),
        );
        expect(
          keyFor(cache: cache, remote: games),
          isNot(keyFor(cache: _GameCache(), remote: games)),
        );
        expect(keyFor(remote: games), ObjectKey(games));
        expect(keyFor(), ObjectKey(pool));
      });

      testWidgets('one of each source draws six, each asking for as many as it '
          'shows', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(sampled: ['pooled']);
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          collection: _Collection(['mine']),
          homeLayouts: _HomeLayouts(
            only([
              for (final source in HomeShelfSource.values)
                _shelf(source, count: source == households ? 20 : 15),
            ]),
          ),
        );

        expect(find.byType(AddedShelfSection), findsNWidgets(6));
        expect(games.randomSizes, [15]);
        expect(pool.sizes, [20]);
        expect(cover(server, 'a'), findsOneWidget);
        expect(cover(households, 'pooled'), findsOneWidget);
        for (final source in [
          recent,
          HomeShelfSource.collectionRandom,
          HomeShelfSource.collectionUnrated,
        ]) {
          expect(cover(source, 'mine'), findsOneWidget);
        }
        expect(
          message(tester, HomeShelfSource.collectionTopRated),
          "You haven't rated any games yet.",
        );
        expect(find.text('Random from my households'), findsOneWidget);
      });

      testWidgets('shelves of one source share a read, on entry and when the '
          'connection comes back', (tester) async {
        final games = _GamesRemote([for (var n = 0; n < 60; n++) _game('g$n')]);
        final pool = _Pool(sampled: ['pooled']);
        final connectivity = _Connectivity(ConnectivityState.online);
        games.holdRandom = Future.error(StateError('down'))..ignore();
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          connectivity: connectivity,
          homeLayouts: _HomeLayouts(
            only([
              for (var n = 0; n < 4; n++)
                _shelf(server, id: '${_shelfId(server)}_$n', count: 10),
              for (var n = 0; n < 2; n++)
                _shelf(households, id: '${_shelfId(households)}_$n'),
            ]),
          ),
        );
        expect(games.randomSizes, [40]);
        expect(pool.sizes, [10]);

        games.holdRandom = null;
        connectivity
          ..change(ConnectivityState.offline)
          ..change(ConnectivityState.online);
        await tester.pumpAndSettle();

        expect(games.randomSizes, [40, 40]);
        expect(find.text("Couldn't load these games."), findsNothing);
      });

      testWidgets('offline, the collection ones draw and the others ask '
          'nothing until the connection comes back', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final connectivity = _Connectivity(ConnectivityState.offline);
        await pumpHome(
          tester,
          games: games,
          collection: _Collection(['mine']),
          connectivity: connectivity,
          homeLayouts: _HomeLayouts(only([_shelf(server), _shelf(recent)])),
        );

        expect(cover(recent, 'mine'), findsOneWidget);
        expect(message(tester, server), "Couldn't load these games.");
        expect(games.randomReads, 0);

        connectivity.change(ConnectivityState.online);
        await tester.pumpAndSettle();
        expect(cover(server, 'a'), findsOneWidget);
      });

      testWidgets('a hidden one reads nothing', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(sampled: ['pooled']);
        final collection = _Collection(['mine']);
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          collection: collection,
          homeLayouts: _HomeLayouts(
            only([
              for (final source in HomeShelfSource.values)
                _shelf(source, hidden: true),
            ]),
          ),
        );

        expect(find.byType(AddedShelfSection), findsNothing);
        expect(games.randomReads, 0);
        expect(pool.reads, 0);
        expect(collection.watches, 0);
        expect(find.text('Your home page is empty'), findsOneWidget);
      });

      testWidgets('an empty collection is not called empty until a sync has '
          'landed, for each mount of the shelf', (tester) async {
        final hydration = GameCollectionHydrationStatus()..started();
        addTearDown(hydration.close);
        final layouts = _HomeLayouts(only([_shelf(recent)]));
        await pumpHome(
          tester,
          collection: _Collection(),
          collectionHydration: hydration,
          homeLayouts: layouts,
        );
        const notSynced = "Your collection hasn't synced to this device yet.";
        expect(message(tester, recent), notSynced);

        // Another count is another cubit, and shown again another mount: each
        // needs a watch of its own.
        layouts.answer(only([_shelf(recent, count: 20)]));
        await tester.pumpAndSettle();
        layouts.answer(only([_shelf(recent, hidden: true)]));
        await tester.pumpAndSettle();
        expect(shelf(recent), findsNothing);
        layouts.answer(only([_shelf(recent)]));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(message(tester, recent), notSynced);

        hydration.finished(CollectionHydrateOutcome.complete);
        await tester.pumpAndSettle();
        expect(message(tester, recent), 'Your collection is empty.');
      });

      testWidgets('a cover opens the quick look, and a game found gone there '
          'comes down from every shelf', (tester) async {
        final games = _GamesRemote([_game('a'), _game('b')])..gone.add('a');
        await pumpHome(
          tester,
          games: games,
          collection: _Collection(['a', 'b']),
          homeLayouts: _HomeLayouts(only([_shelf(server), _shelf(recent)])),
        );

        await tester.tap(cover(server, 'a'));
        await tester.pumpAndSettle();

        expect(find.byType(GameQuickLook), findsOneWidget);
        expect(cover(server, 'a'), findsNothing);
        expect(cover(recent, 'a'), findsNothing);
        expect(cover(server, 'b'), findsOneWidget);
        expect(cover(recent, 'b'), findsOneWidget);
      });

      testWidgets('a game found gone stays down when the shelf is edited, '
          'though the user still has it in their collection', (tester) async {
        final layouts = _HomeLayouts(only([_shelf(recent)]));
        await pumpHome(
          tester,
          games: _GamesRemote([_game('a'), _game('b')])..gone.add('a'),
          collection: _Collection(['a', 'b']),
          homeLayouts: layouts,
        );
        await tester.tap(cover(recent, 'a'));
        await tester.pumpAndSettle();
        expect(cover(recent, 'a'), findsNothing);

        layouts.answer(only([_shelf(recent, count: 20)]));
        await tester.pumpAndSettle();

        expect(cover(recent, 'b'), findsOneWidget);
        expect(cover(recent, 'a'), findsNothing);
      });

      testWidgets('with no games remote, a households shelf draws, and its '
          'covers open nothing', (tester) async {
        final layouts = _HomeLayouts(HomeLayout([_shelf(households)]));
        await pumpHome(
          tester,
          pool: _Pool(sampled: ['pooled']),
          homeLayouts: layouts,
        );

        expect(cover(households, 'pooled'), findsOneWidget);
        expect(
          tester.widget<BgeCoverTile>(cover(households, 'pooled')).onTap,
          isNull,
        );
      });

      testWidgets('a session that can draw no section, and could add a shelf, '
          'is offered Customize', (tester) async {
        final layouts = _HomeLayouts();
        await pumpHome(
          tester,
          pool: _Pool(sampled: ['pooled']),
          homeLayouts: layouts,
        );
        expect(find.text(welcome), findsOneWidget);

        await press(tester, find.byKey(HomeScreen.customizeButtonKey));

        expect(find.byKey(HomeCustomizeScreen.addShelfKey), findsOneWidget);
      });

      testWidgets('added on the Customize screen, it is on Home, and edited '
          'there it reads what it now shows', (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(sampled: ['pooled']);
        final layouts = _HomeLayouts();
        await pumpHome(tester, games: games, pool: pool, homeLayouts: layouts);
        await press(tester, find.byKey(HomeScreen.customizeButtonKey));

        await tester.tap(find.byKey(HomeCustomizeScreen.addShelfKey));
        await tester.pumpAndSettle();
        // Named for a new shelf, and offering what the session can read.
        expect(find.text('Add'), findsOneWidget);
        await tester.tap(find.byKey(ShelfFormKeys.source));
        await tester.pumpAndSettle();
        expect(find.byType(MenuItemButton), findsNWidgets(2));
        await tester.tap(
          find.descendant(
            of: find.byType(MenuItemButton),
            matching: find.text('Random from my households'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ShelfFormKeys.submit));
        await tester.pumpAndSettle();

        final entries = layouts.stored!.entries;
        expect(entries.take(2), const [
          HomeLayoutEntry(newest),
          HomeLayoutEntry(toPlay),
        ]);
        final added = entries.last;
        expect(
          added.id,
          matches(RegExp(r'^core\.[a-z][a-z0-9_-]*$')),
        );
        expect(
          HomeShelfSettings.parse(added.settings),
          const HomeShelfSettings(source: households),
        );
        expect(find.text('Random from my households added'), findsOneWidget);

        await press(
          tester,
          find.byKey(
            HomeCustomizeScreen.buttonKey(
              added.id,
              HomeCustomizeButton.settings,
            ),
          ),
        );
        expect(find.byKey(ShelfFormKeys.source), findsOneWidget);
        await tester.enterText(find.byKey(ShelfFormKeys.title), 'Ours');
        await tester.tap(find.byKey(ShelfFormKeys.submit));
        await tester.pumpAndSettle();
        expect(find.text('Ours updated'), findsOneWidget);

        routerOf(tester).pop();
        await tester.pumpAndSettle();
        expect(find.byType(AddedShelfSection), findsOneWidget);
        expect(find.text('Ours'), findsOneWidget);
        expect(
          find.byKey(AddedShelfSection.coverKey(added.id, 'pooled')),
          findsOneWidget,
        );
      });

      testWidgets('one whose source the session cannot read is named under Not '
          'available, and not drawn', (tester) async {
        await pumpHome(
          tester,
          games: _GamesRemote([_game('a')]),
          homeLayouts: _HomeLayouts(HomeLayout([_shelf(recent)])),
        );
        expect(find.byType(AddedShelfSection), findsNothing);
        expect(find.byType(NewestGamesSection), findsOneWidget);

        await press(tester, find.byKey(HomeScreen.customizeButtonKey));

        expect(find.text('Not available'), findsOneWidget);
        expect(find.text('Recently added to my collection'), findsOneWidget);
      });

      testWidgets("Home's route built again in one session keeps every "
          "shelf's cubit and reads nothing", (tester) async {
        final games = _GamesRemote([_game('a')]);
        final pool = _Pool(sampled: ['pooled']);
        final collection = _Collection(['mine']);
        await pumpHome(
          tester,
          games: games,
          pool: pool,
          collection: collection,
          homeLayouts: _HomeLayouts(only(_oneOfEach)),
        );
        HomeLayoutView view() =>
            tester.widget<HomeLayoutView>(find.byType(HomeLayoutView));
        final built = view().buildSection;
        final cubits = [
          for (final source in HomeShelfSource.values) cubitOf(tester, source),
        ];
        final watches = collection.watches;

        // A page over Home and back: the router builds Home's again.
        unawaited(routerOf(tester).push<void>(AppRoutes.homeCustomize));
        await tester.pumpAndSettle();
        routerOf(tester).pop();
        await tester.pumpAndSettle();

        expect(view().buildSection, isNot(same(built)));
        expect([
          for (final source in HomeShelfSource.values) cubitOf(tester, source),
        ], cubits);
        expect(games.randomReads, 1);
        expect(pool.reads, 1);
        expect(collection.watches, watches);
      });
    });

    // A hydrate's watch is a single-subscription stream. A section hidden
    // and shown again is a new mount whose readers listen afresh, so each
    // mount needs a watch of its own: one kept from the first mount throws
    // "Stream has already been listened to".
    testWidgets('a section hidden and shown again reads its hydrate afresh', (
      tester,
    ) async {
      final eventHydration = EventHydrationStatus()..started();
      final collectionHydration = GameCollectionHydrationStatus()..started();
      final householdHydration = HouseholdHydrationStatus()..started();
      addTearDown(eventHydration.close);
      addTearDown(collectionHydration.close);
      addTearDown(householdHydration.close);
      Future<void> pumpFrames(WidgetTester tester) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      HomeLayout layout({required bool hidden}) => HomeLayout([
        HomeLayoutEntry(events, hidden: hidden),
        HomeLayoutEntry(stats, hidden: hidden),
      ]);
      final layouts = _HomeLayouts(layout(hidden: false));
      await pumpHome(
        tester,
        collection: _Collection(['a']),
        collectionHydration: collectionHydration,
        households: _Households(['h']),
        householdHydration: householdHydration,
        events: _Events(),
        homeLayouts: layouts,
        arrange: (server) => server.container
            .registerSingleton<EventHydrationStatus>(eventHydration),
        // A running hydrate's spinner never settles.
        settle: false,
      );
      expect(find.byType(UpcomingEventsSection), findsOneWidget);
      expect(find.byType(StatsCard), findsOneWidget);

      layouts.answer(layout(hidden: true));
      await pumpFrames(tester);
      expect(find.byType(UpcomingEventsSection), findsNothing);
      expect(find.byType(StatsCard), findsNothing);

      layouts.answer(layout(hidden: false));
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(UpcomingEventsSection), findsOneWidget);
      expect(find.byType(StatsCard), findsOneWidget);

      // The new mounts follow the hydrates: a count once its pass lands.
      expect(find.byKey(StatsCard.ownedKey), findsNothing);
      collectionHydration.finished(CollectionHydrateOutcome.complete);
      await pumpFrames(tester);
      expect(find.byKey(StatsCard.ownedKey), findsOneWidget);
    });

    group('the Settings entry', () {
      /// Settings, in an app whose settings controllers were made as the
      /// app became ready, for a session with [layouts] that can draw the
      /// upcoming events section, or none without [events].
      Future<void> pumpSettings(
        WidgetTester tester,
        HomeLayoutRepository? layouts, {
        bool events = true,
      }) async {
        useViewSize(tester, const Size(800, 1600));
        final states = StreamController<AppBootstrapState>();
        addTearDown(states.close);
        when(() => cubit.activeServerScope).thenReturn(
          FakeActiveServerScope(
            buildActiveServer(
              FakeAuthRepository(initialSession: testAuthResponse()),
              homeLayoutRepository: layouts,
              eventRepository: events ? _Events() : null,
            ),
          ),
        );
        whenListen(
          cubit,
          states.stream,
          initialState: const AppBootstrapInitializing(),
        );
        await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
        await tester.pump();
        states.add(const AppBootstrapReady());
        await tester.pumpAndSettle();
        routerOf(tester).go(AppRoutes.settings);
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
      }

      testWidgets('Settings shows Home page, which opens the screen beneath '
          'Settings, and Back returns to Settings', (tester) async {
        await pumpSettings(tester, _HomeLayouts());
        // Settings is no destination, so the shell shows no rail there.
        expect(find.byType(NavigationRail), findsNothing);

        expect(find.text('Home page'), findsOneWidget);
        await tester.tap(find.byKey(HomeLayoutSettingsEntry.rowKey));
        await tester.pumpAndSettle();
        expect(find.byType(HomeCustomizeScreen), findsOneWidget);
        expect(routerOf(tester).state.uri.path, AppRoutes.settingsHomePage);
        // Nor here: under Home's location the rail would appear, marking
        // Home, while Back leads to Settings.
        expect(find.byType(NavigationRail), findsNothing);

        routerOf(tester).pop();
        await tester.pumpAndSettle();
        expect(find.byType(HomeCustomizeScreen), findsNothing);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(routerOf(tester).state.uri.path, AppRoutes.settings);
      });

      testWidgets('a session keeping no layout has no Home page entry', (
        tester,
      ) async {
        await pumpSettings(tester, null);

        expect(find.byKey(HomeLayoutSettingsEntry.rowKey), findsNothing);
      });

      testWidgets('a session that can draw no section has no Home page '
          'entry', (tester) async {
        await pumpSettings(tester, _HomeLayouts(), events: false);

        expect(find.byKey(HomeLayoutSettingsEntry.rowKey), findsNothing);
      });
    });

    group('HomeLayoutView', () {
      final access = HomeSectionAccess(HomeSectionIds.defaultOrder.toSet());

      Widget Function(HomeLayoutEntry entry) sections([
        Map<String, int>? builds,
      ]) => (entry) {
        builds?.update(entry.id, (count) => count + 1, ifAbsent: () => 1);
        return SizedBox(key: ValueKey('section.${entry.id}'), height: 50);
      };

      /// A read of the server that is running.
      HomeLayoutHydrationStatus reading() {
        final status = HomeLayoutHydrationStatus()..started();
        addTearDown(status.close);
        return status;
      }

      Future<void> pumpView(
        WidgetTester tester,
        HomeLayoutRepository? repository, {
        HomeLayoutHydrationStatus? read,
        Map<String, int>? builds,
        Widget Function(HomeLayoutEntry entry)? buildSection,
      }) async {
        useViewSize(tester, const Size(400, 1200));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: ShellLocalizations.localizationsDelegates,
            supportedLocales: ShellLocalizations.supportedLocales,
            home: HomeLayoutView(
              repository: repository,
              hydration: read?.watch,
              access: access,
              labelOf: (_, entry) => entry.id,
              buildSection: buildSection ?? sections(builds),
              known: HomeSectionIds.defaultOrder,
              onCustomize: () {},
            ),
          ),
        );
        await tester.pump();
      }

      List<String> drawn(WidgetTester tester) {
        final tops = <(double, String)>[
          for (final id in HomeSectionIds.defaultOrder)
            if (find.byKey(ValueKey('section.$id')).evaluate().isNotEmpty)
              (tester.getTopLeft(find.byKey(ValueKey('section.$id'))).dy, id),
        ]..sort((a, b) => a.$1.compareTo(b.$1));
        return [for (final (_, id) in tops) id];
      }

      testWidgets('swapping repositories shows nothing until the new one '
          "answers, then its order, never the old one's", (tester) async {
        final a = _HomeLayouts(HomeLayout(const [HomeLayoutEntry(toPlay)]));
        await pumpView(tester, a);
        expect(drawn(tester).first, toPlay);

        final b = _HomeLayouts.unanswered();
        await pumpView(tester, b);
        expect(drawn(tester), isEmpty);
        expect(find.byKey(HomeScreen.sectionsKey), findsNothing);
        expect(find.text(welcome, skipOffstage: false), findsNothing);

        // Each word takes a turn to reach the view, and a frame to draw.
        a.answer(HomeLayout(const [HomeLayoutEntry(newest)]));
        await tester.pump();
        await tester.pump();
        expect(drawn(tester), isEmpty);

        b.answer(HomeLayout(const [HomeLayoutEntry(stats)]));
        await tester.pump();
        await tester.pump();
        expect(drawn(tester), [stats, events, newest, toPlay]);
      });

      testWidgets('swapping a repository for none shows the default order at '
          'once', (tester) async {
        await pumpView(
          tester,
          _HomeLayouts(HomeLayout(const [HomeLayoutEntry(toPlay)])),
        );
        expect(drawn(tester).first, toPlay);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: ShellLocalizations.localizationsDelegates,
            supportedLocales: ShellLocalizations.supportedLocales,
            home: HomeLayoutView(
              repository: null,
              access: access,
              labelOf: (_, entry) => entry.id,
              buildSection: sections(),
              known: HomeSectionIds.defaultOrder,
              onCustomize: () {},
            ),
          ),
        );
        expect(drawn(tester), HomeSectionIds.defaultOrder);
        expect(find.byKey(HomeScreen.customizeButtonKey), findsNothing);
      });

      testWidgets('a read that fails shows the default order, raises '
          'nothing, and is logged', (tester) async {
        final records = <LogRecord>[];
        final previousLevel = Logger.root.level;
        Logger.root.level = Level.ALL;
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await subscription.cancel();
          Logger.root.level = previousLevel;
        });

        await pumpView(tester, _FailingHomeLayouts());
        await tester.pump();

        expect(drawn(tester), HomeSectionIds.defaultOrder);
        expect(tester.takeException(), isNull);
        expect(
          records.where(
            (record) =>
                record.loggerName == 'bge.shell.home' &&
                record.level == Level.WARNING,
          ),
          isNotEmpty,
        );
      });

      testWidgets('a read that fails after a layout keeps that layout, raises '
          'nothing, and is logged', (tester) async {
        final records = <LogRecord>[];
        final previousLevel = Logger.root.level;
        Logger.root.level = Level.ALL;
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await subscription.cancel();
          Logger.root.level = previousLevel;
        });
        final layouts = _HomeLayouts(
          HomeLayout(const [
            HomeLayoutEntry(toPlay),
            HomeLayoutEntry(stats, hidden: true),
          ]),
        );

        await pumpView(tester, layouts);
        final shown = drawn(tester);
        expect(shown.first, toPlay);
        expect(shown, isNot(contains(stats)));

        layouts.fail(StateError('the layout could not be read'));
        await tester.pump();

        expect(drawn(tester), shown);
        expect(tester.takeException(), isNull);
        expect(
          records.where(
            (record) =>
                record.loggerName == 'bge.shell.home' &&
                record.level == Level.WARNING &&
                record.message.contains('keeping the one shown'),
          ),
          isNotEmpty,
        );
      });

      testWidgets("a hidden section's builder is never called", (
        tester,
      ) async {
        final builds = <String, int>{};
        final layouts = _HomeLayouts(
          HomeLayout(const [HomeLayoutEntry(stats, hidden: true)]),
        );
        await pumpView(tester, layouts, builds: builds);
        layouts.answer(
          HomeLayout(const [
            HomeLayoutEntry(stats, hidden: true),
            HomeLayoutEntry(toPlay),
          ]),
        );
        await tester.pump();
        await tester.pump();

        expect(builds.containsKey(stats), isFalse);
        expect(builds[events], greaterThan(0));
        expect(drawn(tester), [toPlay, events, newest]);
      });

      testWidgets('no builder is called before the layout is known', (
        tester,
      ) async {
        final builds = <String, int>{};
        await pumpView(tester, _HomeLayouts.unanswered(), builds: builds);

        expect(builds, isEmpty);
      });

      group('the first read of the server (#1371)', () {
        final toPlayFirst = HomeLayout(const [HomeLayoutEntry(toPlay)]);
        const toPlayFirstDrawn = [toPlay, events, stats, newest];

        /// A word from the store takes a turn to reach the view, and a frame
        /// to draw.
        Future<void> hear(WidgetTester tester) async {
          await tester.pump();
          await tester.pump();
        }

        void expectNothingDrawn(WidgetTester tester, {String? reason}) {
          expect(drawn(tester), isEmpty, reason: reason);
          expect(find.byKey(HomeScreen.sectionsKey), findsNothing);
          expect(find.text(welcome, skipOffstage: false), findsNothing);
        }

        for (final (what, read, order) in [
          (
            'the saved layout',
            HomeLayouts(own: toPlayFirst, everRead: true),
            toPlayFirstDrawn,
          ),
          (
            "the server's default",
            HomeLayouts(serverDefault: toPlayFirst, everRead: true),
            toPlayFirstDrawn,
          ),
          (
            "the app's order",
            const HomeLayouts(everRead: true),
            HomeSectionIds.defaultOrder,
          ),
        ]) {
          testWidgets('never read: nothing is drawn until the read lands, then '
              '$what', (tester) async {
            final builds = <String, int>{};
            final layouts = _HomeLayouts();
            await pumpView(tester, layouts, read: reading(), builds: builds);
            expectNothingDrawn(tester);
            expect(builds, isEmpty);

            layouts.say(read);
            await hear(tester);

            expect(drawn(tester), order);
          });
        }

        testWidgets('refreshed arrives before the stored layout: the app order '
            'is never drawn', (tester) async {
          final layouts = _HomeLayouts();
          final read = reading();
          await pumpView(tester, layouts, read: read);

          read.finished(HomeLayoutHydrateOutcome.stored);
          for (var frame = 1; frame <= 5; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expectNothingDrawn(tester, reason: 'frame $frame after refreshed');
          }

          layouts.say(HomeLayouts(serverDefault: toPlayFirst, everRead: true));
          for (var frame = 1; frame <= 5; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(
              drawn(tester),
              anyOf(isEmpty, toPlayFirstDrawn),
              reason: 'frame $frame after the stored layout',
            );
          }
          expect(drawn(tester), toPlayFirstDrawn);
        });

        testWidgets('never read: a failed read draws at once, and another read '
            'starting takes nothing away', (tester) async {
          final read = reading();
          await pumpView(tester, _HomeLayouts(), read: read);
          expectNothingDrawn(tester);

          read.finished(HomeLayoutHydrateOutcome.failed);
          await hear(tester);
          expect(drawn(tester), HomeSectionIds.defaultOrder);

          read.started();
          await hear(tester);
          expect(drawn(tester), HomeSectionIds.defaultOrder);
        });

        testWidgets('2 seconds without an answer draw the app order, and a '
            'later answer replaces it', (tester) async {
          final layouts = _HomeLayouts();
          await pumpView(tester, layouts, read: reading());

          await tester.pump(const Duration(milliseconds: 1999));
          expectNothingDrawn(tester);
          await tester.pump(const Duration(milliseconds: 1));
          expect(drawn(tester), HomeSectionIds.defaultOrder);

          layouts.say(HomeLayouts(serverDefault: toPlayFirst, everRead: true));
          await hear(tester);
          expect(drawn(tester), toPlayFirstDrawn);
        });

        testWidgets('the store has not answered by the end of the wait: what '
            'it then says is drawn at once', (tester) async {
          final layouts = _HomeLayouts.unanswered();
          await pumpView(tester, layouts, read: reading());
          await tester.pump(const Duration(seconds: 3));
          expectNothingDrawn(tester);

          layouts.answer(null);
          await hear(tester);

          expect(drawn(tester), HomeSectionIds.defaultOrder);
        });

        for (final (what, stored) in [
          (
            'read before: drawn at once while a pass runs',
            HomeLayouts(serverDefault: toPlayFirst, everRead: true),
          ),
          (
            'a saved layout is drawn at once though never read',
            HomeLayouts(own: toPlayFirst),
          ),
        ]) {
          testWidgets(what, (tester) async {
            await pumpView(tester, _HomeLayouts.of(stored), read: reading());

            expect(drawn(tester), toPlayFirstDrawn);
          });
        }

        testWidgets('a layout given up before the first read leaves the page '
            'drawn', (tester) async {
          final layouts = _HomeLayouts(toPlayFirst);
          await pumpView(tester, layouts, read: reading());

          layouts.answer(null);
          await hear(tester);

          expect(drawn(tester), HomeSectionIds.defaultOrder);
        });

        testWidgets('Home left while it waits: neither an answer nor the end '
            'of the wait reaches it', (tester) async {
          final read = reading();
          await pumpView(tester, _HomeLayouts(), read: read);
          await tester.pumpWidget(const SizedBox());

          read.finished(HomeLayoutHydrateOutcome.failed);
          await tester.pump(const Duration(seconds: 3));

          expect(tester.takeException(), isNull);
        });

        testWidgets('another user switched in place waits for their own '
            'read', (tester) async {
          final firstRead = reading();
          await pumpView(tester, _HomeLayouts(), read: firstRead);
          await tester.pump(const Duration(milliseconds: 1500));

          final layouts = _HomeLayouts();
          await pumpView(tester, layouts, read: reading());
          // Neither the last user's answer nor the time spent waiting for it
          // is this one's.
          firstRead.finished(HomeLayoutHydrateOutcome.failed);
          await tester.pump(const Duration(milliseconds: 1500));
          expectNothingDrawn(tester);

          layouts.say(HomeLayouts(own: toPlayFirst, everRead: true));
          await hear(tester);
          expect(drawn(tester), toPlayFirstDrawn);
        });
      });

      group("the server's default (#1371)", () {
        final read = HomeLayouts(
          serverDefault: HomeLayout(const [
            HomeLayoutEntry(newest),
            HomeLayoutEntry(stats, hidden: true),
          ]),
          everRead: true,
        );

        testWidgets('is followed by a user with no layout, with a built-in '
            'section it does not list at the end', (tester) async {
          await pumpView(tester, _HomeLayouts.of(read));

          expect(drawn(tester), [newest, events, toPlay]);
        });

        testWidgets('changes: a user with no layout follows it, a user with '
            'one does not', (tester) async {
          final changed = HomeLayout(const [HomeLayoutEntry(toPlay)]);
          for (final (own, before, after) in [
            (null, [newest, events, toPlay], [toPlay, events, stats, newest]),
            (
              HomeLayout(const [HomeLayoutEntry(stats)]),
              [stats, events, newest, toPlay],
              [stats, events, newest, toPlay],
            ),
          ]) {
            final layouts = _HomeLayouts.of(
              HomeLayouts(
                own: own,
                serverDefault: read.serverDefault,
                everRead: true,
              ),
            );
            await pumpView(tester, layouts);
            expect(drawn(tester), before, reason: 'own: $own');

            layouts.say(
              HomeLayouts(own: own, serverDefault: changed, everRead: true),
            );
            await tester.pump();
            await tester.pump();
            expect(drawn(tester), after, reason: 'own: $own');
          }
        });

        testWidgets('hiding everything does not say that the user did, and '
            'offers Customize', (tester) async {
          final nothing = HomeLayout([
            for (final id in HomeSectionIds.defaultOrder)
              HomeLayoutEntry(id, hidden: true),
          ]);
          await pumpView(
            tester,
            _HomeLayouts.of(
              HomeLayouts(serverDefault: nothing, everRead: true),
            ),
          );

          expect(
            find.text("This server's default home page shows no sections."),
            findsOneWidget,
          );
          expect(find.text("You've hidden every section."), findsNothing);
          expect(find.byKey(HomeScreen.emptiedCustomizeKey), findsOneWidget);
        });
      });

      testWidgets('a layout from another device takes the focused section off: '
          'focus moves on and it is said (#1505)', (tester) async {
        final layouts = _HomeLayouts.of(const HomeLayouts(everRead: true));
        await pumpView(
          tester,
          layouts,
          buildSection: (entry) =>
              TextButton(onPressed: () {}, child: Text('in ${entry.id}')),
        );
        FocusNode nodeIn(String id) =>
            Focus.of(tester.element(find.text('in $id')));
        nodeIn(stats).requestFocus();
        await tester.pump();

        layouts.say(
          HomeLayouts(
            own: HomeLayout(const [
              HomeLayoutEntry(events),
              HomeLayoutEntry(stats, hidden: true),
              HomeLayoutEntry(newest),
            ]),
            everRead: true,
            adoption: 1,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('in $stats'), findsNothing);
        expect(nodeIn(newest).hasPrimaryFocus, isTrue);
        expect(find.text('$stats is no longer shown'), findsOneWidget);
      });
    });
  });
}
