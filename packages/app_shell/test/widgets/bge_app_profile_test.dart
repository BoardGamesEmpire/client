import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friends/friends.dart' show ProfileFriendSection;
import 'package:game_collection/game_collection.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_user_session_scope.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

/// Holds the owner's profile, which a save changes. No one else's is read
/// here.
class _FakeProfileRemote implements UserProfileRemoteDataSource {
  UserProfile profile = const UserProfile(
    userId: 'u1',
    username: 'testuser',
    displayName: 'Tess',
    willingToTeach: false,
    openToNewPlayers: false,
    hostingCapability: false,
    reach: Reach.friends,
    isSearchable: true,
  );

  int reads = 0;

  /// Set to hold every read until it completes.
  Completer<void>? held;

  /// Set to fail every read.
  Exception? error;

  @override
  Future<UserProfile> fetchOwn() async {
    reads++;
    await held?.future;
    if (error case final error?) throw error;
    return profile;
  }

  /// Set to hold every save until it completes: the server has taken none of
  /// it before then.
  Completer<void>? heldSave;

  @override
  Future<UserProfile> updateOwn(ProfilePatch patch) async {
    await heldSave?.future;
    return profile = profile.copyWith(displayName: patch.displayName);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A cache of [count] games, the first [favorites] of them marked as a
/// favorite, whose watch stays open, as Drift's does.
class _Collection implements GameCollectionRepository {
  _Collection([this.count = 0, this.favorites = 0]);

  final int count;
  final int favorites;

  @override
  Stream<List<GameCollectionListItem>> watchCollectionListItems() =>
      Stream.multi(
        (stream) => stream.add([
          for (var i = 0; i < count; i++)
            GameCollectionListItem(
              entry: GameCollection(
                id: 'gc-$i',
                userId: 'u1',
                platformGameId: 'pg-$i',
                medium: GameMedium.physical,
                favorite: i < favorites,
                reach: Reach.friends,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
              gameId: 'g-$i',
              title: 'Game $i',
              platformName: 'Board game',
            ),
        ]),
      );

  /// No entry has moved to an id of the server's.
  @override
  String? reconciledCollectionEntryId(String localId) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A cache that says [items] once and then nothing, however often the page
/// is built, and counts who listened.
class _Events extends Mock implements EventRepository {
  _Events(this.items);

  final List<EventListItem> items;
  int listened = 0;

  @override
  Stream<List<EventListItem>> watchAttendingEventListItems() =>
      Stream.multi((stream) {
        listened++;
        stream.add(items);
      });
}

/// An event [by] someone, far enough out to stay upcoming.
EventListItem _event(String id, {String by = 'u1'}) {
  final at = DateTime.utc(2026);
  return EventListItem(
    event: Event(
      id: id,
      title: 'Game night $id',
      createdById: by,
      householdId: 'h-1',
      type: EventType.casualGathering,
      reach: Reach.friends,
      status: EventStatus.scheduled,
      schedulingMode: EventSchedulingMode.fixed,
      createdAt: at,
      updatedAt: at,
    ),
    occurrences: [
      EventOccurrence(
        id: 'o-$id',
        eventId: id,
        startDate: DateTime.utc(2099, 1, 1, 19),
        status: OccurrenceStatus.confirmed,
        sortOrder: 0,
        createdAt: at,
        updatedAt: at,
      ),
    ],
  );
}

/// A user scope that never names the user the shell activates: still being
/// installed, where [names] is null, or taken by another user.
class _OtherwiseNamedScope implements UserSessionScope {
  _OtherwiseNamedScope(this.names);

  final String? names;

  @override
  String? get activeUserId => names;

  @override
  Future<void> activate(String userId) async {}

  @override
  Future<void> deactivate() async {}
}

/// A session guard that gives [answer] and records whom it was asked about.
class _RecordingGuard implements SessionIdentityGuard {
  _RecordingGuard(this.answer);

  final SessionConfirmation answer;
  final asked = <String>[];

  @override
  Future<SessionConfirmation> confirm(String userId) async {
    asked.add(userId);
    return answer;
  }
}

/// The user's own profile through the real composition: the menu entry, the
/// page at `/profile` (#1477), and its form at `/settings/profile` (#547).
void main() {
  late _MockAppBootstrapCubit cubit;
  late _FakeProfileRemote profiles;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    profiles = _FakeProfileRemote();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    bool withProfile = true,
    bool withSession = true,
    bool signedIn = true,
    List<Household> households = const [],
    GameCollectionRepository? collection,
    EventRepository? events,
    GameCollectionHydrationStatus? collectionHydration,
    HouseholdHydrationStatus? householdHydration,
    EventHydrationStatus? eventHydration,
    EventRefresher? eventRefresher,
    UserSessionScope? scope,
    SessionIdentityGuard? guard,
  }) async {
    final repository = _MockHouseholdRepository();
    when(
      repository.watchHouseholds,
    ).thenAnswer((_) => Stream.multi((stream) => stream.add(households)));

    final server = buildActiveServer(
      FakeAuthRepository(initialSession: signedIn ? testAuthResponse() : null),
      householdRepository: withSession ? repository : null,
      userProfileRemoteDataSource: withProfile ? profiles : null,
      gameCollectionRepository: collection,
      eventRepository: events,
      gameCollectionHydrationStatus: collectionHydration,
      householdHydrationStatus: householdHydration,
      eventHydrationStatus: eventHydration,
      eventRefresher: eventRefresher,
      userSessionScope:
          scope ?? (guard == null ? null : FakeUserSessionScope()),
      sessionIdentityGuard: guard,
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
    // Not settled: home's splash never lets it while a scope names no one.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  Future<void> go(WidgetTester tester, GoRouter router, String location) async {
    router.go(location);
    await tester.pumpAndSettle();
  }

  UserProfileScreen page(WidgetTester tester) =>
      tester.widget<UserProfileScreen>(find.byType(UserProfileScreen));

  List<String> sectionIds(WidgetTester tester) => [
    for (final section in page(tester).sections) section.id,
  ];

  Finder inHeader(String text) => find.descendant(
    of: find.byKey(UserProfileScreen.headerKey),
    matching: find.text(text),
  );

  /// Scrolls to [finder] and taps it.
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
  }

  testWidgets('the menu offers Your profile first of its entries while a '
      'session is active', (tester) async {
    await pumpApp(tester);
    await openDrawer(tester);

    final entry = find.byKey(MenuDrawer.entryKey('profile'));
    expect(entry, findsOneWidget);
    expect(
      find.descendant(of: entry, matching: find.text('Your profile')),
      findsOneWidget,
    );

    // Every other entry the menu gives, sign out included, sits below it.
    // Each is a ListTile; the shell's destinations, which the drawer lists
    // above the entries only where no bar or rail shows them, are not.
    final tiles = find.descendant(
      of: find.byKey(MenuDrawer.drawerKey),
      matching: find.byType(ListTile),
    );
    final others = [
      for (final element in tiles.evaluate())
        if (element.widget.key != MenuDrawer.entryKey('profile'))
          element.widget,
    ];
    // The drawer built them all, the last one too.
    expect(
      others.map((tile) => tile.key),
      containsAll([
        MenuDrawer.entryKey('households'),
        MenuDrawer.entryKey('send_feedback'),
        MenuDrawer.entryKey('settings'),
        MenuDrawer.entryKey('sign_out'),
      ]),
    );
    final top = tester.getTopLeft(entry).dy;
    for (final tile in others) {
      expect(
        tester.getTopLeft(find.byWidget(tile)).dy,
        greaterThan(top),
        reason: '${tile.key}',
      );
    }
  });

  testWidgets('no session, no entry', (tester) async {
    await pumpApp(tester, withSession: false);
    await openDrawer(tester);

    expect(find.byKey(MenuDrawer.entryKey('profile')), findsNothing);
  });

  testWidgets('the entry opens your profile page', (tester) async {
    await pumpApp(tester);
    await openDrawer(tester);

    await tester.tap(find.byKey(MenuDrawer.entryKey('profile')));
    await tester.pumpAndSettle();

    expect(page(tester).onEdit, isNotNull);
    expect(find.byType(ProfileScreen), findsNothing);
  });

  group('the page (#1477)', () {
    testWidgets('/profile, /users/<own id> and /users/me are your own page, '
        'with your sections in order', (tester) async {
      final router = await pumpApp(
        tester,
        collection: _Collection(1),
        events: _Events([_event('e-1')]),
        scope: FakeUserSessionScope(),
      );

      for (final location in [
        AppRoutes.profile,
        AppRoutes.userOf('u1'),
        AppRoutes.userOf('me'),
      ]) {
        await go(tester, router, location);

        expect(page(tester).onEdit, isNotNull, reason: location);
        expect(page(tester).userId, 'u1', reason: location);
        expect(sectionIds(tester), [
          'stats',
          'favorites',
          'collection',
          'households',
          'events',
        ], reason: location);
        expect(find.byType(OwnCollectionStats), findsOneWidget);
        expect(find.byType(OwnFavoritesSection), findsOneWidget);
        expect(find.byType(OwnCollectionSection), findsOneWidget);
        expect(find.byType(OwnHouseholdsSection), findsOneWidget);
        expect(find.byType(OwnEventsSection), findsOneWidget);
        expect(find.byType(ProfileFriendSection), findsNothing);
        expect(inHeader('Tess'), findsOneWidget);
      }
    });

    testWidgets('a session without the collection leaves out its sections', (
      tester,
    ) async {
      final router = await pumpApp(tester, events: _Events(const []));
      await go(tester, router, AppRoutes.profile);

      expect(sectionIds(tester), ['households', 'events']);
    });

    testWidgets('a session without the events leaves out their section', (
      tester,
    ) async {
      final router = await pumpApp(tester, collection: _Collection());
      await go(tester, router, AppRoutes.profile);

      expect(sectionIds(tester), [
        'stats',
        'favorites',
        'collection',
        'households',
      ]);
    });

    testWidgets('a session without the households leaves out their section', (
      tester,
    ) async {
      final router = await pumpApp(
        tester,
        withSession: false,
        collection: _Collection(),
        events: _Events(const []),
      );
      await go(tester, router, AppRoutes.profile);

      expect(sectionIds(tester), [
        'stats',
        'favorites',
        'collection',
        'events',
      ]);
    });

    testWidgets('a session without the households, which the form is kept to, '
        'offers no Edit', (tester) async {
      final router = await pumpApp(
        tester,
        withSession: false,
        collection: _Collection(),
      );
      await go(tester, router, AppRoutes.profile);

      expect(page(tester).own, isTrue);
      expect(find.byKey(UserProfileScreen.editKey), findsNothing);
      await go(tester, router, AppRoutes.settingsProfile);
      expect(find.text('Not yet available'), findsOneWidget);
    });

    testWidgets('the seed is the signed-in user, so the header names you '
        'before the read lands', (tester) async {
      final router = await pumpApp(tester);
      profiles.held = Completer<void>();
      router.go(AppRoutes.profile);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        page(tester).seed,
        const UserProfileSeed(userId: 'u1', username: 'testuser'),
      );
      expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
      expect(inHeader('testuser'), findsOneWidget);

      profiles.held!.complete();
      await tester.pumpAndSettle();
      expect(inHeader('Tess'), findsOneWidget);
    });

    testWidgets('offline, the header still names you and your sections show '
        'their rows', (tester) async {
      profiles.error = const UserProfileTransientException('down');
      final router = await pumpApp(
        tester,
        collection: _Collection(2),
        events: _Events([_event('e-1')]),
      );
      await go(tester, router, AppRoutes.profile);

      expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
      expect(inHeader('testuser'), findsOneWidget);
      expect(find.text('Game 0'), findsOneWidget);
      expect(find.byKey(OwnEventsSection.rowKey('e-1')), findsOneWidget);
    });

    testWidgets('a page built while the session is being installed is still '
        'yours, and gains Edit and your sections once it is live', (
      tester,
    ) async {
      for (final location in [AppRoutes.profile, AppRoutes.userOf('u1')]) {
        final events = _Events([_event('e-1'), _event('e-2', by: 'u-2')]);
        final starting = Completer<void>();
        final reads = profiles.reads;
        await tester.pumpWidget(const SizedBox());
        final router = await pumpApp(
          tester,
          events: events,
          scope: StartingUserSessionScope(starting.future),
        );
        await go(tester, router, location);

        // What the session has registered so far is no answer: without its
        // hydrate, an unsynced cache would read as empty.
        expect(page(tester).own, isTrue, reason: location);
        expect(
          find.byKey(UserProfileScreen.editKey),
          findsNothing,
          reason: location,
        );
        expect(sectionIds(tester), isEmpty, reason: location);

        starting.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(UserProfileScreen.editKey),
          findsOneWidget,
          reason: location,
        );
        expect(sectionIds(tester), ['households', 'events'], reason: location);
        // From the one emission: the section was given its user as it was
        // made, and nothing builds it again.
        expect(events.listened, 1);
        expect(find.byKey(OwnEventsSection.rowKey('e-1')), findsOneWidget);
        expect(find.byKey(OwnEventsSection.rowKey('e-2')), findsNothing);
        // The same page, so the profile isn't read again.
        expect(profiles.reads, reads + 1, reason: location);
      }
    });

    testWidgets('a scope naming someone else shows Not yet available', (
      tester,
    ) async {
      final router = await pumpApp(tester, scope: _OtherwiseNamedScope('u-9'));

      for (final location in [AppRoutes.profile, AppRoutes.userOf('me')]) {
        await go(tester, router, location);
        expect(find.byType(UserProfileScreen), findsNothing, reason: location);
        expect(find.text('Not yet available'), findsOneWidget);
      }
    });

    testWidgets('with no one signed in it shows Not yet available', (
      tester,
    ) async {
      final router = await pumpApp(tester, signedIn: false);
      await go(tester, router, AppRoutes.profile);

      expect(find.byType(UserProfileScreen), findsNothing);
      expect(find.text('Not yet available'), findsOneWidget);
    });

    testWidgets('without the remote it shows Not yet available', (
      tester,
    ) async {
      final router = await pumpApp(tester, withProfile: false);
      await go(tester, router, AppRoutes.profile);

      expect(find.byType(UserProfileScreen), findsNothing);
      expect(find.text('Not yet available'), findsOneWidget);
    });

    testWidgets('each section follows its own hydrate: no count until the '
        'first sync lands, and the events can be asked for again', (
      tester,
    ) async {
      final collectionHydration = GameCollectionHydrationStatus()..started();
      final householdHydration = HouseholdHydrationStatus()..started();
      final eventHydration = EventHydrationStatus()
        ..started()
        ..finished(EventHydrateOutcome.failed);
      addTearDown(collectionHydration.close);
      addTearDown(householdHydration.close);
      addTearDown(eventHydration.close);
      var passes = 0;
      final router = await pumpApp(
        tester,
        collection: _Collection(2, 1),
        events: _Events(const []),
        collectionHydration: collectionHydration,
        householdHydration: householdHydration,
        eventHydration: eventHydration,
        eventRefresher: EventRefresher(() async => passes++),
      );
      router.go(AppRoutes.profile);
      // Not settled: the households are still loading.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull);
      // A favorite, and in the collection.
      expect(find.text('Game 0'), findsNWidgets(2));
      expect(find.text('Game 1'), findsOneWidget);
      expect(find.byKey(OwnCollectionStats.countKey), findsNothing);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);
      expect(find.byType(BgeEmptyState), findsNothing);

      collectionHydration.finished(CollectionHydrateOutcome.complete);
      householdHydration.finished(HydrateOutcome.complete);
      await tester.pumpAndSettle();

      expect(find.byKey(OwnCollectionStats.countKey), findsOneWidget);
      expect(find.byKey(OwnCollectionSection.countKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(OwnHouseholdsSection),
          matching: find.byType(BgeEmptyState),
        ),
        findsOneWidget,
      );

      await tapOn(tester, find.byKey(OwnEventsSection.retryKey));
      expect(passes, 1);
    });

    testWidgets('a read that lands after the session closed keeps your '
        'sections', (tester) async {
      final router = await pumpApp(
        tester,
        collection: _Collection(1),
        events: _Events([_event('e-1')]),
      );
      profiles.held = Completer<void>();
      router.go(AppRoutes.profile);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // The user scope closes while the page is still up, as on sign-out
      // during its exit, and only then does the profile answer.
      await cubit.activeServerScope!.active!.container.dispose();
      profiles.held!.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(inHeader('Tess'), findsOneWidget);
      expect(find.byType(OwnEventsSection), findsOneWidget);
    });

    testWidgets('your favorites come between your stats and your collection, '
        'and open their entry, with Back to the profile (#1546)', (
      tester,
    ) async {
      final router = await pumpApp(tester, collection: _Collection(3, 1));
      await go(tester, router, AppRoutes.profile);

      final favorites = find.byType(OwnFavoritesSection);
      final row = find.byKey(OwnFavoritesSection.rowKey('g-0'));
      expect(
        find.descendant(of: favorites, matching: find.byType(ListTile)),
        findsOneWidget,
      );
      final top = tester.getTopLeft(favorites).dy;
      expect(
        top,
        greaterThan(tester.getTopLeft(find.byType(OwnCollectionStats)).dy),
      );
      expect(
        top,
        lessThan(tester.getTopLeft(find.byType(OwnCollectionSection)).dy),
      );

      await tapOn(tester, row);
      expect(router.state.uri.path, AppRoutes.collectionEntryOf('gc-0'));

      router.pop();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, AppRoutes.profile);
      expect(row, findsOneWidget);
    });

    testWidgets('See all opens the collection, the households and the events, '
        'and Back returns', (tester) async {
      final router = await pumpApp(
        tester,
        collection: _Collection(6),
        events: _Events([for (var i = 0; i < 6; i++) _event('e-$i')]),
        households: [
          for (var i = 0; i < 6; i++)
            Household(
              id: 'h-$i',
              name: 'Crew $i',
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
        ],
      );
      await go(tester, router, AppRoutes.profile);

      for (final (key, location) in [
        (OwnCollectionSection.seeAllKey, AppRoutes.collection),
        (OwnHouseholdsSection.seeAllKey, AppRoutes.household),
        (OwnEventsSection.seeAllKey, AppRoutes.events),
      ]) {
        await tapOn(tester, find.byKey(key));
        expect(router.state.uri.path, location);
        expect(find.text('Not yet available'), findsNothing);

        router.pop();
        await tester.pumpAndSettle();
        expect(router.state.uri.path, AppRoutes.profile);
      }
    });
  });

  group('the form, at /settings/profile (#1477)', () {
    testWidgets('Edit opens it over the page, and a save shows on the way '
        'back', (tester) async {
      final router = await pumpApp(tester);
      await go(tester, router, AppRoutes.profile);
      expect(inHeader('Tess'), findsOneWidget);

      await tapOn(tester, find.byKey(UserProfileScreen.editKey));
      expect(router.state.uri.path, '/settings/profile');
      expect(find.byType(ProfileScreen), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Tess'),
        'Tess Renamed',
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save profile'));
      expect(find.text('Profile saved.'), findsOneWidget);

      await tester.ensureVisible(find.byType(BackButton));
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.profile);
      expect(find.byType(ProfileScreen), findsNothing);
      expect(inHeader('Tess Renamed'), findsOneWidget);
    });

    testWidgets('a save that lands after Back still shows on the page', (
      tester,
    ) async {
      final router = await pumpApp(tester);
      await go(tester, router, AppRoutes.profile);
      await tapOn(tester, find.byKey(UserProfileScreen.editKey));
      await tester.enterText(
        find.widgetWithText(TextField, 'Tess'),
        'Tess Renamed',
      );
      await tester.pumpAndSettle();
      final save = find.text('Save profile');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      final held = profiles.heldSave = Completer<void>();
      await tester.tap(save);
      // Not settled: the save's spinner never lets it.
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // The read as the form left came before the write.
      expect(find.byType(ProfileScreen), findsNothing);
      expect(inHeader('Tess'), findsOneWidget);
      final reads = profiles.reads;

      held.complete();
      await tester.pumpAndSettle();

      expect(inHeader('Tess Renamed'), findsOneWidget);
      expect(find.byType(BgeRefreshBanner), findsNothing);
      expect(profiles.reads, reads + 1);
    });

    testWidgets('opened directly it has Settings beneath it', (tester) async {
      final router = await pumpApp(tester);
      await go(tester, router, AppRoutes.settingsProfile);
      expect(find.byType(ProfileScreen), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.settings);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets("it confirms the session with the server's guard, as the "
        "scope's user, before a save (#432)", (tester) async {
      final guard = _RecordingGuard(SessionConfirmation.notThisUser);
      final router = await pumpApp(tester, guard: guard);
      await go(tester, router, AppRoutes.settingsProfile);

      final confirm = tester
          .widget<ProfileScreen>(find.byType(ProfileScreen))
          .confirmSession!;
      expect(await confirm(), isFalse);
      expect(guard.asked, ['u1']);
    });

    testWidgets('without a guard, as on native, it has no session check', (
      tester,
    ) async {
      final router = await pumpApp(tester);
      await go(tester, router, AppRoutes.settingsProfile);

      expect(
        tester.widget<ProfileScreen>(find.byType(ProfileScreen)).confirmSession,
        isNull,
      );
    });

    testWidgets('without the remote, or a session, it shows Not yet '
        'available', (tester) async {
      for (final (withProfile, withSession) in [(false, true), (true, false)]) {
        await tester.pumpWidget(const SizedBox());
        final router = await pumpApp(
          tester,
          withProfile: withProfile,
          withSession: withSession,
        );
        await go(tester, router, AppRoutes.settingsProfile);

        expect(find.byType(ProfileScreen), findsNothing);
        expect(find.text('Not yet available'), findsOneWidget);
      }
    });
  });
}
