import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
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

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _MockFriendshipRemote extends Mock
    implements FriendshipRemoteDataSource {}

/// The session's own user, as the auth fake signs in.
const _me = 'u1';

const _hidden = UserProfileNotFoundException('none', statusCode: 404);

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
/// there has hidden theirs.
class _FakeProfileRemote implements UserProfileRemoteDataSource {
  _FakeProfileRemote(this.others);

  final Map<String, UserProfile> others;
  final asked = <String>[];

  /// Set to hold every read until it completes.
  Completer<void>? held;

  @override
  Future<UserProfile> fetchOwn() async => _profile(_me, displayName: 'Me');

  @override
  Future<UserProfile> fetchById(String userId) async {
    asked.add(userId);
    await held?.future;
    return others[userId] ?? (throw _hidden);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Another user's collection: one entry a page of twelve, for anyone, so
/// the preview offers See all.
class _FakeCollectionRemote implements GameCollectionRemoteDataSource {
  final asked = <String>[];

  @override
  Future<PaginatedResult<GameCollectionWithSummary>> fetchUserCollectionPage(
    String userId, {
    int page = 1,
    int limit = GameCollectionRemoteDataSource.maxPageSize,
    GameMedium? medium,
    String? storeId,
  }) async {
    asked.add(userId);
    return PaginatedResult(
      items: [
        (
          snapshot: CollectionEntrySnapshot(
            entry: GameCollection(
              id: 'gc-1',
              userId: userId,
              platformGameId: 'pg-1',
              medium: GameMedium.physical,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
            copies: const [CollectionCopy(id: 'copy-1')],
          ),
          summary: const PlatformGameSummary(
            id: 'pg-1',
            platformId: 'plat-1',
            platformName: 'Board game',
            game: GameSummary(id: 'g-1', title: 'Azul'),
          ),
        ),
      ],
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: 12,
        totalPages: 12,
        hasMore: page < 12,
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
/// child, the builders' slots and gates, and the rows that open it.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _FakeProfileRemote profiles;
  late _FakeCollectionRemote collections;
  late _MockFriendshipRemote friendships;
  late FriendshipStore store;

  const zed = UserSummary(id: 'u-2', username: 'zed', displayName: 'Zed');

  setUp(() {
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

  /// Pumps home in a live session on a server with the profile client, the
  /// collection client, the friendship store and a household [_hh] whose
  /// roster is the viewer and Zed.
  Future<GoRouter> pumpApp(WidgetTester tester) async {
    final households = _MockHouseholdRepository();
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
      userProfileRemoteDataSource: profiles,
      userSessionScope: FakeUserSessionScope()..activeUserId = _me,
      friendshipStore: store,
      gameCollectionRepository: _OwnCollection(),
    );
    server.container.registerSingleton<GameCollectionRemoteDataSource>(
      collections,
    );
    addTearDown(server.container.dispose);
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
    // Both slots, from the friends and the collection features.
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

      expect(find.byType(ProfileScreen), findsOneWidget, reason: id);
      expect(find.byType(UserProfileScreen), findsNothing, reason: id);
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

    // Hidden: the header falls back on the name the opener knew.
    expect(shownProfile(tester).seed, seed);
    expect(find.byKey(UserProfileScreen.hiddenKey), findsOneWidget);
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
    // Named by the profile's own name, which the slot's seed carries.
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
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.byType(UserProfileScreen), findsNothing);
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
