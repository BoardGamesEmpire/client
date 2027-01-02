import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:di/di.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_connectivity.dart';
import '../support/fake_user_session_scope.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

const String _stats = HomeSectionIds.stats;
const String _newest = HomeSectionIds.newestGames;

/// A server holding a default home page, which a save waits for [hold] to
/// reach.
class _HomeLayouts extends Fake implements HomeLayoutRemoteDataSource {
  VersionedHomeLayout? held;
  Completer<void>? hold;
  int reads = 0;
  final List<HomeLayout> saves = [];

  @override
  Future<VersionedHomeLayout?> fetchDefault() async {
    reads++;
    return held;
  }

  @override
  Future<VersionedHomeLayout> saveDefault(
    HomeLayout layout, {
    required int? baseVersion,
  }) async {
    saves.add(layout);
    await hold?.future;
    return held = VersionedHomeLayout(
      layout: layout,
      version: (held?.version ?? 0) + 1,
    );
  }
}

/// Registered so that the session can draw games. Its reads never answer.
class _Games implements GamesRemoteDataSource {
  @override
  Future<PaginatedResult<Game>> fetchPage({
    int page = 1,
    int limit = GamesRemoteDataSource.maxPageSize,
    GameSort sort = GameSort.title,
  }) => Completer<PaginatedResult<Game>>().future;

  @override
  Future<List<GameSummary>> fetchRandom({
    int size = GamesRemoteDataSource.defaultSampleSize,
  }) => Completer<List<GameSummary>>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Registered so that the session can draw events.
class _Events extends Fake implements EventRepository {}

ResourceAccess _access({
  AccessExtent read = AccessExtent.none,
  AccessExtent manage = AccessExtent.none,
}) => ResourceAccess(
  create: AccessExtent.none,
  read: read,
  update: AccessExtent.none,
  delete: AccessExtent.none,
  manage: manage,
);

/// The default home page an admin designs, as the app puts it together
/// (#1371): its entry on the admin dashboard, its route, and what becomes of
/// a save as the page is left.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _HomeLayouts layouts;
  late FakeSessionLease lease;

  /// Whether the session has opened far enough to have a lease.
  late bool leased;
  late int ownReads;

  /// How many times the session's lease has been asked for, as each build of
  /// the page's route does.
  late int routeBuilds;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    layouts = _HomeLayouts();
    lease = FakeSessionLease();
    leased = true;
    ownReads = 0;
    routeBuilds = 0;
  });

  /// Reads the admin's own home page, which [ownReads] counts.
  HomeLayoutRefresher refresher() => HomeLayoutRefresher(
    () async => fail('joins a read from before the save'),
    afterChange: () async => ownReads++,
  );

  /// Home on a server whose caller's access to the default home page is
  /// [access]. The session can draw games, and nothing else.
  Future<void> pumpHome(
    WidgetTester tester, {
    ResourceAccess? access,
    bool withClient = true,
    bool ownRefresher = true,
    UserSessionScope? scope,
    SessionIdentityGuard? guard,
    ConnectivityService? connectivity,
  }) async {
    final server = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
      gamesRemoteDataSource: _Games(),
      homeLayoutRefresher: ownRefresher ? refresher() : null,
      callerAccess: FakeCallerAccessRepository(
        CallerAccess.known({
          ResourceType.defaultHomeLayout:
              access ??
              _access(read: AccessExtent.all, manage: AccessExtent.all),
        }),
      ),
      userSessionScope: scope,
    );
    server.container.registerFactory<SessionLease>(() {
      routeBuilds++;
      // What a scope with no session open answers.
      return leased ? lease : (FakeSessionLease()..isLive = false);
    });
    if (withClient) {
      server.container.registerFactory<HomeLayoutRemoteDataSource>(
        () => layouts,
      );
    }
    if (guard != null) {
      server.container.registerSingleton<SessionIdentityGuard>(guard);
    }
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(server),
    );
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
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  GoRouter routerOf(WidgetTester tester) =>
      GoRouter.of(tester.element(find.byType(Navigator).last));

  /// Lets a route, or the drawer and then a route, move. Home's shelves load
  /// for ever here, so nothing settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> go(WidgetTester tester, String location) async {
    routerOf(tester).go(location);
    await settle(tester);
  }

  /// Has the page's route built again, as a page pushed over it does.
  Future<void> buildAgain(WidgetTester tester) async {
    final before = routeBuilds;
    routerOf(tester).go('${AppRoutes.adminHomePage}?again=$before');
    await tester.pump();
    await tester.pump();
    expect(routeBuilds, greaterThan(before));
  }

  Future<void> hideNewest(WidgetTester tester) async {
    final hide = find.byKey(
      HomeCustomizeScreen.buttonKey(_newest, HomeCustomizeButton.hide),
    );
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pump();
  }

  final adminEntry = find.byKey(MenuDrawer.entryKey('admin'));
  final section = find.byKey(AdminDashboardScreen.entryKey('home_page'));

  group('its section of the admin dashboard', () {
    testWidgets('shows for who may manage the default, and opens the page', (
      tester,
    ) async {
      await pumpHome(tester);
      await tester.tap(find.byIcon(Icons.menu));
      await settle(tester);
      await tester.tap(adminEntry);
      await settle(tester);

      for (final text in [
        'Default home page',
        'What people see until they customize their own',
      ]) {
        expect(
          find.descendant(of: section, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      expect(
        find.descendant(
          of: section,
          matching: find.byIcon(Icons.dashboard_customize_outlined),
        ),
        findsOneWidget,
      );

      await tester.tap(section);
      await settle(tester);
      final screen = tester.widget<HomeCustomizeScreen>(
        find.byType(HomeCustomizeScreen),
      );
      expect(screen.audience, HomeCustomizeFor.everyone);

      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
    });

    testWidgets('is not there for who can only read it, as everyone can', (
      tester,
    ) async {
      await pumpHome(tester, access: _access(read: AccessExtent.all));
      await tester.tap(find.byIcon(Icons.menu));
      await settle(tester);

      expect(adminEntry, findsNothing);
    });

    testWidgets('is not there on a server with no home layout client', (
      tester,
    ) async {
      await pumpHome(tester, withClient: false);
      await go(tester, AppRoutes.admin);

      expect(find.byType(AdminDashboardScreen), findsOneWidget);
      expect(section, findsNothing);
    });
  });

  group('/admin/home-page', () {
    testWidgets('opens for anyone: the server says who may save', (
      tester,
    ) async {
      await pumpHome(tester, access: _access(read: AccessExtent.all));
      await go(tester, AppRoutes.adminHomePage);

      expect(find.byType(HomeCustomizeScreen), findsOneWidget);
    });

    testWidgets('is not yet available with no home layout client', (
      tester,
    ) async {
      await pumpHome(tester, withClient: false);
      await go(tester, AppRoutes.adminHomePage);

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    });

    testWidgets("offers what the admin's own session can draw, and keeps the "
        'rest', (tester) async {
      layouts.held = VersionedHomeLayout(
        layout: HomeLayout(const [
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_newest),
        ]),
        version: 4,
      );
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      expect(
        find.byKey(
          HomeCustomizeScreen.buttonKey(_stats, HomeCustomizeButton.remove),
        ),
        findsOneWidget,
      );
      // A shelf can be added of what the session can read.
      expect(find.byKey(HomeCustomizeScreen.addShelfKey), findsOneWidget);

      await hideNewest(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(
        layouts.saves.single.entries.take(2),
        const [
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_newest, hidden: true),
        ],
      );
    });

    testWidgets('built again, it keeps a save that waits', (tester) async {
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      await hideNewest(tester);

      await buildAgain(tester);
      expect((layouts.reads, layouts.saves.length), (1, 0));

      await tester.pump(const Duration(seconds: 1));
      expect((layouts.reads, layouts.saves.length), (1, 1));
    });

    testWidgets("left, it sends what waits, then reads the admin's own home "
        'page', (tester) async {
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      final hold = layouts.hold = Completer<void>();
      await hideNewest(tester);

      await go(tester, AppRoutes.home);
      expect((layouts.saves.length, ownReads), (1, 0));

      hold.complete();
      await tester.pump();
      expect(ownReads, 1);
    });

    testWidgets('left by signing out, it sends nothing', (tester) async {
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      await hideNewest(tester);

      lease.isLive = false;
      await go(tester, AppRoutes.home);
      await tester.pump(const Duration(seconds: 5));

      expect((layouts.saves.length, ownReads), (0, 0));
    });

    testWidgets('left by signing out with a save landed, it reads nothing', (
      tester,
    ) async {
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      await hideNewest(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(layouts.saves, hasLength(1));

      lease.isLive = false;
      await go(tester, AppRoutes.home);

      expect(ownReads, 0);
    });

    testWidgets('a new session gets a new page, and nothing of the last '
        "one's", (tester) async {
      await pumpHome(tester);
      await go(tester, AppRoutes.adminHomePage);
      await hideNewest(tester);

      lease.isLive = false;
      lease = FakeSessionLease();
      await buildAgain(tester);

      expect(layouts.reads, 2);
      expect(
        find.byKey(
          HomeCustomizeScreen.buttonKey(_newest, HomeCustomizeButton.hide),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      expect(layouts.saves, isEmpty);
    });

    testWidgets('a save stops for a session that is now another user', (
      tester,
    ) async {
      final guard = _Guard();
      await pumpHome(
        tester,
        scope: FakeUserSessionScope(),
        guard: guard,
      );
      await go(tester, AppRoutes.adminHomePage);
      expect(layouts.reads, 1);
      await hideNewest(tester);

      guard.answer = SessionConfirmation.notThisUser;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump();

      expect(layouts.saves, isEmpty);
      expect(find.text("That change wasn't saved."), findsOneWidget);
    });

    testWidgets('opened while the session is still being installed, it waits, '
        'then is read and offers what the session can draw', (tester) async {
      final installed = Completer<void>();
      await pumpHome(
        tester,
        scope: StartingUserSessionScope(installed.future),
        guard: _Guard(),
        ownRefresher: false,
      );
      await go(tester, AppRoutes.adminHomePage);
      expect(
        tester
            .widget<HomeCustomizeLoadingPage>(
              find.byType(HomeCustomizeLoadingPage),
            )
            .audience,
        HomeCustomizeFor.everyone,
      );
      expect(layouts.reads, 0);

      cubit.activeServerScope!.active!.container
        ..registerSingleton<EventRepository>(_Events())
        ..registerSingleton<HomeLayoutRefresher>(refresher());
      installed.complete();
      await settle(tester);

      expect(layouts.reads, 1);
      for (final id in [HomeSectionIds.upcomingEvents, _newest]) {
        expect(
          find.byKey(
            HomeCustomizeScreen.buttonKey(id, HomeCustomizeButton.hide),
          ),
          findsOneWidget,
          reason: id,
        );
      }

      // And a save from it refreshes the admin's own, as from any other.
      await hideNewest(tester);
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect((layouts.saves.length, ownReads), (1, 1));
    });

    testWidgets('opened before the session has its own client and lease, it '
        'reads and saves through those, not the ones it was built over', (
      tester,
    ) async {
      final installed = Completer<void>();
      // The server's, which on web sends nothing.
      final servers = layouts;
      leased = false;
      await pumpHome(
        tester,
        scope: StartingUserSessionScope(installed.future),
        guard: _Guard(),
      );
      await go(tester, AppRoutes.adminHomePage);
      expect(find.byType(HomeCustomizeLoadingPage), findsOneWidget);

      final sessions = layouts = _HomeLayouts();
      leased = true;
      installed.complete();
      await settle(tester);
      expect((servers.reads, sessions.reads), (0, 1));

      await hideNewest(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect((servers.saves.length, sessions.saves.length), (0, 1));

      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(ownReads, 1);
    });

    testWidgets('waits with its buttons disabled while there is no '
        'connection', (tester) async {
      final connectivity = FakeConnectivity();
      await pumpHome(tester, connectivity: connectivity);
      await go(tester, AppRoutes.adminHomePage);
      OutlinedButton useApps() => tester.widget<OutlinedButton>(
        find.byKey(HomeCustomizeScreen.useDefaultKey),
      );
      expect(useApps().onPressed, isNotNull);

      connectivity.change(ConnectivityState.offline);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(useApps().onPressed, isNull);
      expect(find.byType(BgeOnlineOnlyNote), findsOneWidget);
    });
  });
}

class _Guard extends Fake implements SessionIdentityGuard {
  SessionConfirmation answer = SessionConfirmation.confirmed;

  @override
  Future<SessionConfirmation> confirm(String userId) async => answer;
}
