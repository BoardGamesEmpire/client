import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friends/friends.dart';
import 'package:game_collection/game_collection.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_user_session_scope.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

/// Records what is called on it, to show that nothing is written.
class _MockHouseholdRepository extends Mock implements HouseholdRepository {
  final called = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    called.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

/// As [_MockHouseholdRepository], for events.
class _MockEventRepository extends Mock implements EventRepository {
  final called = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    called.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

/// The members of [called] that are not reads.
Iterable<Symbol> _writes(List<Symbol> called) => called.where(
  (name) => !['Symbol("watch', 'Symbol("get'].any('$name'.startsWith),
);

const _onePage = PaginationMeta(
  page: 1,
  limit: 5,
  total: 2,
  totalPages: 1,
  hasMore: false,
);

/// Zed is in the viewer's household [_hh], and in one the viewer isn't.
class _FakeHouseholdRemote implements HouseholdRemoteDataSource {
  final asked = <String>[];

  @override
  Future<PaginatedResult<HouseholdWithMembers>> fetchUserHouseholds(
    String userId, {
    int page = 1,
    int limit = HouseholdRemoteDataSource.maxPageSize,
  }) async {
    asked.add(userId);
    return PaginatedResult(
      items: [
        for (final (id, name) in [(_hh, 'Sunday Crew'), ('hh_2', 'Theirs')])
          (
            household: Household(
              id: id,
              name: name,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            members: const <HouseholdMember>[],
            createKey: null,
          ),
      ],
      meta: _onePage,
    );
  }

  /// Home samples the game pool.
  @override
  Future<GamePoolSample> fetchGamePoolSample({
    int size = GamesRemoteDataSource.defaultSampleSize,
  }) async => (games: const <GameSummary>[], gameCount: 0);

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final _event = EventSnapshot(
  event: Event(
    id: 'ev_1',
    title: "Zed's night",
    createdById: 'u-2',
    type: EventType.casualGathering,
    reach: Reach.friends,
    status: EventStatus.scheduled,
    schedulingMode: EventSchedulingMode.fixed,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  ),
  occurrences: [
    EventOccurrence(
      id: 'o-1',
      eventId: 'ev_1',
      startDate: DateTime.utc(2099, 1, 1, 19),
      status: OccurrenceStatus.confirmed,
      sortOrder: 0,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ),
  ],
);

/// Zed's one upcoming event.
class _FakeEventRemote implements EventRemoteDataSource {
  final asked = <String>[];

  @override
  Future<PaginatedResult<EventSnapshot>> fetchUserEvents(
    String userId, {
    int page = 1,
    int limit = EventRemoteDataSource.maxPageSize,
  }) async {
    asked.add(userId);
    return PaginatedResult(items: [_event], meta: _onePage);
  }

  /// The event's own screen reads it.
  @override
  Future<EventSnapshot> fetchEvent(String id) async => _event;

  /// Home reads what is coming up.
  @override
  Future<PaginatedResult<EventSnapshot>> browseEvents({
    int page = 1,
    int limit = EventRemoteDataSource.maxPageSize,
  }) async => const PaginatedResult(items: [], meta: _onePage);

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _MockFriendshipRemote extends Mock
    implements FriendshipRemoteDataSource {}

/// The session's own user, as the auth fake signs in.
const _me = 'u1';

const _unavailable = UserProfileNotFoundException('none', statusCode: 404);

UserProfile _profile(String userId, {String? displayName}) => UserProfile(
  userId: userId,
  username: '${userId}_name',
  displayName: displayName,
  willingToTeach: false,
  openToNewPlayers: false,
  hostingCapability: false,
  reach: Reach.friends,
  isSearchable: true,
);

/// The owner's profile, and anyone else's from [others]; a person with none
/// there has none to show, and one in [closed] shows only their username.
class _FakeProfileRemote implements UserProfileRemoteDataSource {
  _FakeProfileRemote(this.others);

  final Map<String, UserProfile> others;
  final asked = <String>[];
  final closed = <String>{};

  /// What every read fails with, while it is set.
  Exception? failure;

  /// Set to hold every read until it completes.
  Completer<void>? held;

  @override
  Future<UserProfile> fetchOwn() async => _profile(_me, displayName: 'Me');

  @override
  Future<ViewedProfile> fetchById(String userId) async {
    asked.add(userId);
    await held?.future;
    if (failure case final failure?) throw failure;
    if (closed.contains(userId)) {
      return ClosedProfile(userId: userId, username: '${userId}_name');
    }
    return OpenProfile(others[userId] ?? (throw _unavailable));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Another user's collection: one entry a page of twelve, for anyone, so
/// the preview offers See all, and the same counts for their stats. Their
/// one favorite is another game.
class _FakeCollectionRemote implements GameCollectionRemoteDataSource {
  /// The users whose collection was asked for, and whose favorites alone.
  final asked = <String>[];
  final favoritesAsked = <String>[];

  /// The users the viewer may see nothing of.
  final hidden = <String>{};

  @override
  Future<CollectionCounts> fetchUserCollectionStats(String userId) async =>
      hidden.contains(userId)
      ? const CollectionCounts(games: 0, expansions: 0)
      : const CollectionCounts(games: 42, expansions: 17);

  @override
  Future<PaginatedResult<GameCollectionWithSummary>> fetchUserCollectionPage(
    String userId, {
    int page = 1,
    int limit = GameCollectionRemoteDataSource.maxPageSize,
    GameMedium? medium,
    String? storeId,
    bool? favorite,
  }) async {
    final favorites = favorite ?? false;
    (favorites ? favoritesAsked : asked).add(userId);
    if (hidden.contains(userId)) {
      return PaginatedResult(
        items: const [],
        meta: PaginationMeta(
          page: page,
          limit: limit,
          total: 0,
          totalPages: 0,
          hasMore: false,
        ),
      );
    }
    return PaginatedResult(
      items: [
        (
          snapshot: CollectionEntrySnapshot(
            entry: GameCollection(
              id: 'gc-1',
              userId: userId,
              platformGameId: 'pg-1',
              medium: GameMedium.physical,
              favorite: favorites,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            copies: const [CollectionCopy(id: 'copy-1')],
          ),
          summary: PlatformGameSummary(
            id: 'pg-1',
            platformId: 'plat-1',
            platformName: 'Board game',
            game: GameSummary(id: 'g-1', title: favorites ? 'Brass' : 'Azul'),
          ),
        ),
      ],
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: favorites ? 1 : 12,
        totalPages: favorites ? 1 : 12,
        hasMore: !favorites && page < 12,
      ),
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError(
    '${invocation.memberName} is not read for another user',
  );
}

/// The user's own collection, empty.
class _OwnCollection implements GameCollectionRepository {
  @override
  Stream<List<GameCollectionListItem>> watchCollectionListItems() =>
      Stream.multi((stream) => stream.add(const []));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const _hh = 'hh_1';

HouseholdMember _member(
  String userId, {
  String? displayName,
  String? username,
  HouseholdRole role = HouseholdRole.householdMember,
}) => HouseholdMember(
  id: 'm-$userId',
  userId: userId,
  householdId: _hh,
  role: role,
  displayName: displayName,
  username: username,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// #540 through the real composition: the `/users/:userId` route and its
/// child, the builders' sections and gates, and the rows that open it.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _FakeProfileRemote profiles;
  late _FakeCollectionRemote collections;
  late _FakeHouseholdRemote householdRemote;
  late _FakeEventRemote eventRemote;
  late _MockHouseholdRepository households;
  late _MockEventRepository events;
  late _MockFriendshipRemote friendships;
  late FriendshipStore store;

  const zed = UserSummary(id: 'u-2', username: 'zed', displayName: 'Zed');

  setUpAll(() {
    registerFallbackValue(_event);
    registerFallbackValue(EventAccessSource.read);
  });

  setUp(() {
    householdRemote = _FakeHouseholdRemote();
    eventRemote = _FakeEventRemote();
    households = _MockHouseholdRepository();
    events = _MockEventRepository();
    cubit = _MockAppBootstrapCubit();
    profiles = _FakeProfileRemote({'u-2': _profile('u-2', displayName: 'Zed')});
    collections = _FakeCollectionRemote();
    friendships = _MockFriendshipRemote();
    when(
      () => friendships.fetchFriendships(
        page: any(named: 'page'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => PaginatedResult(
        items: [
          Friendship(
            id: 'f_zed',
            requester: const UserSummary(id: _me, username: 'me'),
            addressee: zed,
            status: FriendshipStatus.accepted,
            createdAt: DateTime.utc(2026, 12),
            updatedAt: DateTime.utc(2026, 12),
            respondedAt: DateTime.utc(2026, 12),
          ),
        ],
        meta: const PaginationMeta(
          page: 1,
          limit: 100,
          total: 1,
          totalPages: 1,
          hasMore: false,
        ),
      ),
    );
    store = FriendshipStore(remote: friendships, userId: _me);
    addTearDown(store.dispose);

    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  /// The events' cache, as far as an event's own screen needs it.
  void stubEventCache() {
    when(events.watchAttendingEventListItems)
        .thenAnswer((_) => Stream.value(const []));
    when(() => events.watchHouseholdEventListItems(any()))
        .thenAnswer((_) => Stream.value(const []));
    when(() => events.watchEvent(any())).thenAnswer(
      (_) => Stream.multi((cache) => cache.add(EventDetail(snapshot: _event))),
    );
    when(
      () => events.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((_) async => true);
    when(() => events.getEvent(any())).thenAnswer((_) async => _event);
    when(() => events.lastWrite(any())).thenAnswer((_) async => 7);
  }

  /// Pumps home in a live session on a server with the profile client, the
  /// collection client, the household and event clients unless left out, the
  /// friendship store and a household [_hh] whose roster is the viewer and
  /// Zed.
  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    bool withHouseholdRemote = true,
    bool withEventRemote = true,
  }) async {
    stubEventCache();
    when(households.watchHouseholds).thenAnswer(
      (_) => Stream.value([
        Household(
          id: _hh,
          name: 'Sunday Crew',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ]),
    );
    final roster = [
      _member(_me, username: 'me', role: HouseholdRole.householdOwner),
      _member('u-2', displayName: 'Zed', username: 'zed'),
    ];
    when(
      () => households.watchMembers(any()),
    ).thenAnswer((_) => Stream.value(roster));
    when(
      () => households.getCurrentUserMember(any()),
    ).thenAnswer((_) async => roster.first);

    final server = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
      householdRepository: households,
      householdRemoteDataSource: withHouseholdRemote ? householdRemote : null,
      eventRepository: events,
      eventRemoteDataSource: withEventRemote ? eventRemote : null,
      userProfileRemoteDataSource: profiles,
      userSessionScope: FakeUserSessionScope()..activeUserId = _me,
      friendshipStore: store,
      gameCollectionRepository: _OwnCollection(),
    );
    server.container.registerSingleton<GameCollectionRemoteDataSource>(
      collections,
    );
    addTearDown(server.container.dispose);
    // Stubbing records calls too.
    households.called.clear();
    events.called.clear();
    when(
      () => cubit.activeServerScope,
    ).thenReturn(FakeActiveServerScope(server));
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
    await tester.pumpAndSettle();
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  UserProfileScreen shownProfile(WidgetTester tester) =>
      tester.widget<UserProfileScreen>(find.byType(UserProfileScreen));

  test('userOf encodes the id', () {
    expect(AppRoutes.userOf('u-2'), '/users/u-2');
    expect(AppRoutes.userOf('a b/c'), '/users/a%20b%2Fc');
    expect(AppRoutes.userCollectionOf('a b'), '/users/a%20b/collection');
  });

  testWidgets("/users/u-2 builds the other user's profile", (tester) async {
    final router = await pumpApp(tester);

    router.go(AppRoutes.userOf('u-2'));
    await tester.pumpAndSettle();

    expect(shownProfile(tester).userId, 'u-2');
    expect(shownProfile(tester).seed, isNull);
    expect(profiles.asked, ['u-2']);
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.headerKey),
        matching: find.text('Zed'),
      ),
      findsOneWidget,
    );
    expect(shownProfile(tester).onEdit, isNull);
    // Both sections, from the friends and the collection features.
    expect(find.byType(ProfileFriendSection), findsOneWidget);
    expect(find.byType(UserCollectionPreview), findsOneWidget);
    expect(collections.asked, ['u-2']);
  });

  testWidgets('a read that lands after the session closed rebuilds the '
      'friendship section', (tester) async {
    final router = await pumpApp(tester);
    profiles.held = Completer<void>();
    router.go(AppRoutes.userOf('u-2'));
    // A spinner shows while the read is held, so nothing settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ProfileFriendSection), findsOneWidget);

    // The user scope closes while the page is still up, as on sign-out
    // during its exit, and only then does the profile answer.
    final active = cubit.activeServerScope!.active!;
    await active.container.dispose();
    profiles.held!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.headerKey),
        matching: find.text('Zed'),
      ),
      findsOneWidget,
    );
    expect(find.byType(ProfileFriendSection), findsOneWidget);
  });

  testWidgets('own user id builds the own profile', (tester) async {
    final router = await pumpApp(tester);

    for (final id in [_me, 'me']) {
      router.go(AppRoutes.userOf(id));
      await tester.pumpAndSettle();

      expect(shownProfile(tester).onEdit, isNotNull, reason: id);
      expect(find.byType(ProfileFriendSection), findsNothing, reason: id);
    }
    expect(profiles.asked, isEmpty);
  });

  testWidgets('the seed passed as extra reaches the screen', (tester) async {
    final router = await pumpApp(tester);
    const seed = UserProfileSeed(
      userId: 'u-3',
      username: 'ann',
      displayName: 'Ann Seeded',
    );

    unawaited(router.push<void>(AppRoutes.userOf('u-3'), extra: seed));
    await tester.pumpAndSettle();

    // Unavailable: the header falls back on the name the opener knew.
    expect(shownProfile(tester).seed, seed);
    expect(find.byKey(UserProfileScreen.unavailableKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.headerKey),
        matching: find.text('Ann Seeded'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("See all opens the user's collection", (tester) async {
    final router = await pumpApp(tester);
    router.go(AppRoutes.userOf('u-2'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(UserCollectionPreview.seeAllKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(UserCollectionPreview.seeAllKey));
    await tester.pumpAndSettle();

    expect(router.state.uri.path, AppRoutes.userCollectionOf('u-2'));
    final screen = tester.widget<UserCollectionScreen>(
      find.byType(UserCollectionScreen),
    );
    expect(screen.userId, 'u-2');
    // Named by the profile's own name, which the section's seed carries.
    expect(screen.personName, 'Zed');
  });

  testWidgets('own user id on the collection route builds the own '
      'collection', (tester) async {
    final router = await pumpApp(tester);

    for (final id in [_me, 'me']) {
      router.go(AppRoutes.userCollectionOf(id));
      await tester.pumpAndSettle();

      expect(find.byType(GameCollectionListScreen), findsOneWidget, reason: id);
      expect(find.byType(UserCollectionScreen), findsNothing, reason: id);
    }
    expect(collections.asked, isEmpty);
  });

  group('households and events (#1330)', () {
    List<String> sections(WidgetTester tester) => [
      for (final section in shownProfile(tester).sections) section.id,
    ];

    /// `/users/u-2`, opened.
    Future<GoRouter> openZed(
      WidgetTester tester, {
      bool withHouseholdRemote = true,
      bool withEventRemote = true,
    }) async {
      final router = await pumpApp(
        tester,
        withHouseholdRemote: withHouseholdRemote,
        withEventRemote: withEventRemote,
      );
      router.go(AppRoutes.userOf('u-2'));
      await tester.pumpAndSettle();
      return router;
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('come after the friendship and the collection', (tester) async {
      await openZed(tester);

      expect(sections(tester), [
        'friends',
        'stats',
        'favorites',
        'collection',
        'households',
        'events',
      ]);
      expect(householdRemote.asked, ['u-2']);
      expect(eventRemote.asked, ['u-2']);
      expect(find.text('Theirs'), findsOneWidget);
      expect(find.text("Zed's night"), findsOneWidget);
    });

    testWidgets('a server without the household client has no households', (
      tester,
    ) async {
      await openZed(tester, withHouseholdRemote: false);

      expect(sections(tester), [
        'friends',
        'stats',
        'favorites',
        'collection',
        'events',
      ]);
    });

    testWidgets('a server without the event client has no events', (
      tester,
    ) async {
      await openZed(tester, withEventRemote: false);

      expect(sections(tester), [
        'friends',
        'stats',
        'favorites',
        'collection',
        'households',
      ]);
    });

    testWidgets('nothing read reaches either cache', (tester) async {
      await openZed(tester);

      expect(_writes(households.called), isEmpty);
      expect(_writes(events.called), isEmpty);
    });

    testWidgets("a profile that isn't available still shows both", (
      tester,
    ) async {
      final router = await pumpApp(tester);

      router.go(AppRoutes.userOf('u-3'));
      await tester.pumpAndSettle();

      expect(find.byKey(UserProfileScreen.unavailableKey), findsOneWidget);
      expect(find.byType(UserHouseholdsSection), findsOneWidget);
      expect(find.byType(UserEventsSection), findsOneWidget);
    });

    testWidgets('a household you belong to opens, and Back returns', (
      tester,
    ) async {
      final router = await openZed(tester);

      await tap(tester, find.byKey(UserHouseholdsSection.rowKey(_hh)));

      expect(router.state.uri.path, AppRoutes.householdDetailOf(_hh));

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.userOf('u-2'));
    });

    testWidgets('an event row opens the event, and Back returns to the '
        'profile', (tester) async {
      final router = await openZed(tester);

      await tap(tester, find.text("Zed's night"));

      expect(router.state.uri.path, AppRoutes.eventDetailOf('ev_1'));
      expect(find.byType(EventDetailScreen), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.userOf('u-2'));
      expect(find.byType(EventDetailScreen), findsNothing);
    });
  });

  group('stats and closed profiles (#1507)', () {
    const seed = UserProfileSeed(
      userId: 'u-3',
      username: 'ann',
      displayName: 'Ann Seeded',
    );

    /// The sections a closed profile leaves off.
    final closing = [
      find.byType(UserCollectionStats),
      find.byType(UserFavoritesSection),
      find.byType(UserCollectionPreview),
      find.byType(UserHouseholdsSection),
      find.byType(UserEventsSection),
    ];

    Future<void> openSeeded(WidgetTester tester, GoRouter router) async {
      unawaited(router.push<void>(AppRoutes.userOf('u-3'), extra: seed));
      await tester.pumpAndSettle();
    }

    testWidgets('stats come after the friendship and before the collection', (
      tester,
    ) async {
      final router = await pumpApp(tester);
      router.go(AppRoutes.userOf('u-2'));
      await tester.pumpAndSettle();

      expect(find.text('42 games, 17 expansions'), findsOneWidget);
      double top(Type type) => tester.getTopLeft(find.byType(type)).dy;
      expect(top(UserCollectionStats), greaterThan(top(ProfileFriendSection)));
      expect(top(UserCollectionStats), lessThan(top(UserCollectionPreview)));
    });

    testWidgets('favorites come after the stats and before the collection '
        '(#1546)', (tester) async {
      final router = await pumpApp(tester);
      router.go(AppRoutes.userOf('u-2'));
      await tester.pumpAndSettle();

      expect(collections.favoritesAsked, ['u-2']);
      final favorites = find.byType(UserFavoritesSection);
      expect(
        find.descendant(of: favorites, matching: find.text('Brass')),
        findsOneWidget,
      );
      final top = tester.getTopLeft(favorites).dy;
      expect(
        top,
        greaterThan(tester.getTopLeft(find.byType(UserCollectionStats)).dy),
      );
      expect(
        top,
        lessThan(tester.getTopLeft(find.byType(UserCollectionPreview)).dy),
      );
    });

    testWidgets('a closed profile shows the username and Add friend, and '
        'nothing else', (tester) async {
      profiles.closed.add('u-3');
      final router = await pumpApp(tester);

      await openSeeded(tester, router);

      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(UserProfileScreen.headerKey),
          matching: find.text('u-3_name'),
        ),
        findsOneWidget,
      );
      expect(find.text('Ann Seeded'), findsNothing);
      expect(
        find.byKey(ProfileFriendSection.actionKey(FriendVerb.send)),
        findsOneWidget,
      );
      for (final section in closing) {
        expect(section, findsNothing);
      }
    });

    /// A request from u-3 to the viewer, waiting. [onAccepted] runs on the
    /// server as it is accepted.
    void requestFromU3({required void Function() onAccepted}) {
      var status = FriendshipStatus.pending;
      Friendship request() => Friendship(
        id: 'i_u3',
        requester: const UserSummary(id: 'u-3', username: 'u-3_name'),
        addressee: const UserSummary(id: _me, username: 'me'),
        status: status,
        createdAt: DateTime.utc(2026, 12),
        updatedAt: DateTime.utc(2026, 12),
      );
      when(
        () => friendships.fetchFriendships(
          page: any(named: 'page'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => PaginatedResult(
          items: [request()],
          meta: const PaginationMeta(
            page: 1,
            limit: 100,
            total: 1,
            totalPages: 1,
            hasMore: false,
          ),
        ),
      );
      profiles.others['u-3'] = _profile('u-3', displayName: 'Ann');
      when(() => friendships.accept('i_u3')).thenAnswer((_) async {
        status = FriendshipStatus.accepted;
        onAccepted();
        return request();
      });
    }

    Future<void> tapIt(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> accept(WidgetTester tester) => tapIt(
      tester,
      find.byKey(ProfileFriendSection.actionKey(FriendVerb.accept)),
    );

    void expectOpenWithSections() {
      expect(find.byKey(UserProfileScreen.closedKey), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(UserProfileScreen.headerKey),
          matching: find.text('Ann'),
        ),
        findsOneWidget,
      );
      for (final section in closing) {
        expect(section, findsOneWidget);
      }
      expect(find.byKey(UserCollectionStats.countKey), findsOneWidget);
      expect(find.byKey(UserFavoritesSection.headingKey), findsOneWidget);
      expect(find.text('Azul'), findsOneWidget);
    }

    testWidgets('accepting a request from a closed profile opens it', (
      tester,
    ) async {
      profiles.closed.add('u-3');
      collections.hidden.add('u-3');
      requestFromU3(
        onAccepted: () {
          profiles.closed.remove('u-3');
          collections.hidden.remove('u-3');
        },
      );
      final router = await pumpApp(tester);
      await openSeeded(tester, router);
      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);

      await accept(tester);

      expect(profiles.asked, ['u-3', 'u-3']);
      expectOpenWithSections();
    });

    testWidgets('one accepted by them as the page first reads opens it too', (
      tester,
    ) async {
      profiles.closed.add('u-3');
      profiles.others['u-3'] = _profile('u-3', displayName: 'Ann');
      final friends = Completer<void>();
      final router = await pumpApp(tester);
      when(
        () => friendships.fetchFriendships(
          page: any(named: 'page'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer((_) async {
        await friends.future;
        return PaginatedResult(
          items: [
            Friendship(
              id: 'o_u3',
              requester: const UserSummary(id: _me, username: 'me'),
              addressee: const UserSummary(id: 'u-3', username: 'u-3_name'),
              status: FriendshipStatus.accepted,
              createdAt: DateTime.utc(2026, 12),
              updatedAt: DateTime.utc(2026, 12),
            ),
          ],
          meta: const PaginationMeta(
            page: 1,
            limit: 100,
            total: 1,
            totalPages: 1,
            hasMore: false,
          ),
        );
      });
      await openSeeded(tester, router);
      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);

      // They accept, and the friendships read that was out says so.
      profiles.closed.remove('u-3');
      friends.complete();
      await tester.pumpAndSettle();

      expect(profiles.asked, ['u-3', 'u-3']);
      expectOpenWithSections();
    });

    testWidgets('accepting a request from an open profile reads what is under '
        'it again', (tester) async {
      collections.hidden.add('u-3');
      requestFromU3(onAccepted: () => collections.hidden.remove('u-3'));
      final router = await pumpApp(tester);
      await openSeeded(tester, router);
      expect(find.byKey(UserCollectionStats.countKey), findsNothing);
      expect(find.byKey(UserCollectionPreview.emptyKey), findsOneWidget);

      await accept(tester);

      expect(profiles.asked, ['u-3']);
      expect(householdRemote.asked, ['u-3', 'u-3']);
      expect(eventRemote.asked, ['u-3', 'u-3']);
      expectOpenWithSections();
    });

    testWidgets('a request accepted while the profile could not be read counts '
        'for what is under it too', (tester) async {
      profiles
        ..closed.add('u-3')
        ..failure = const UserProfileTransientException('down');
      collections.hidden.add('u-3');
      requestFromU3(
        onAccepted: () {
          profiles.closed.remove('u-3');
          collections.hidden.remove('u-3');
        },
      );
      final router = await pumpApp(tester);
      await openSeeded(tester, router);
      expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);

      await accept(tester);
      profiles.failure = null;
      await tapIt(tester, find.text('Try again'));

      expectOpenWithSections();
    });

    testWidgets('a closed profile that could not be read again once friends '
        'says so, and tries again', (tester) async {
      profiles.closed.add('u-3');
      requestFromU3(
        onAccepted: () => profiles
          ..closed.remove('u-3')
          ..failure = const UserProfileTransientException('down'),
      );
      final router = await pumpApp(tester);
      await openSeeded(tester, router);

      await accept(tester);
      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      expect(find.byKey(UserProfileScreen.refreshKey), findsOneWidget);

      profiles.failure = null;
      await tapIt(tester, find.byKey(UserProfileScreen.refreshKey));

      expect(find.byKey(UserProfileScreen.refreshKey), findsNothing);
      expectOpenWithSections();
    });
  });

  group('rows that open it', () {
    Finder memberRow(String userId) =>
        find.byKey(HouseholdDetailScreen.memberKey(userId));

    FocusNode rowFocus(WidgetTester tester, String userId) => tester
        .widget<InkWell>(
          find.descendant(
            of: memberRow(userId),
            matching: find.byType(InkWell),
          ),
        )
        .focusNode!;

    testWidgets('a roster row tap opens /users/<id>', (tester) async {
      final router = await pumpApp(tester);
      router.go(AppRoutes.householdDetailOf(_hh));
      await tester.pumpAndSettle();

      await tester.tap(memberRow('u-2'));
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.userOf('u-2'));
      expect(
        shownProfile(tester).seed,
        const UserProfileSeed(
          userId: 'u-2',
          username: 'zed',
          displayName: 'Zed',
        ),
      );
    });

    testWidgets('your own roster row opens /profile', (tester) async {
      final router = await pumpApp(tester);
      router.go(AppRoutes.householdDetailOf(_hh));
      await tester.pumpAndSettle();

      await tester.tap(memberRow(_me));
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.profile);
      expect(shownProfile(tester).onEdit, isNotNull);
    });

    testWidgets('a friend row tap opens /users/<id>', (tester) async {
      final router = await pumpApp(tester);
      router.go(AppRoutes.friends);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Zed'));
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.userOf('u-2'));
      expect(shownProfile(tester).userId, 'u-2');
    });

    testWidgets('Back from the profile returns to the roster', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final router = await pumpApp(tester);
        router.go(AppRoutes.householdDetailOf(_hh));
        await tester.pumpAndSettle();

        // As a screen reader taps, which moves no input focus of its own.
        final opener = tester.getSemantics(memberRow('u-2'));
        opener.owner!.performAction(opener.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(find.byType(UserProfileScreen), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(router.state.uri.path, AppRoutes.householdDetailOf(_hh));
        expect(find.byType(UserProfileScreen), findsNothing);
        expect(rowFocus(tester, 'u-2').hasPrimaryFocus, isTrue);
      } finally {
        semantics.dispose();
      }
    });
  });
}
