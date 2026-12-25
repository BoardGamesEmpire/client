import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:di/di.dart' show DependencyContainerImpl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_settings/privacy_settings.dart';
import 'package:ui/ui.dart' show BgeLoadingState;

import '../support/active_server_fakes.dart';
import '../support/fake_platform_bootstrap.dart';

class _MockStorage extends Mock implements Storage {}

/// One server's settings remote. A read waits until the test answers it. It
/// is one object for every user of the server, as on native, so only the
/// session's lease tells their settings apart.
class _FakeRemote implements UserSettingsRemoteDataSource {
  final reads = <Completer<UserSettings>>[];
  final writes = <UserSettingsPatch>[];

  /// Set, the writes are answered by it.
  Completer<UserSettings>? heldWrite;

  @override
  Future<UserSettings> fetch() {
    final read = Completer<UserSettings>();
    reads.add(read);
    return read.future;
  }

  @override
  Future<UserSettings> update(UserSettingsPatch patch) {
    writes.add(patch);
    return heldWrite?.future ??
        Future.value(_settings(shareTyping: patch.shareTyping ?? true));
  }
}

UserSettings _settings({bool shareTyping = true}) => UserSettings(
  shareTyping: shareTyping,
  showCollectionToFriends: true,
  allowFriendRequests: true,
  allowHouseholdInvitesFrom: Reach.public,
  allowEventInvitesFrom: Reach.public,
  householdInviteLimit: Reach.public,
  eventInviteLimit: Reach.public,
);

/// A user session as the shell drives one: each activation registers a fresh
/// lease in the server's container, and deactivating ends it.
class _SessionScope implements UserSessionScope {
  _SessionScope(this._container);

  final DependencyContainerImpl Function() _container;

  _Lease? lease;
  String? _activeUserId;
  Future<void> _ops = Future<void>.value();

  @override
  String? get activeUserId => _activeUserId;

  @override
  Future<void> activate(String userId) => _enqueue(() {
    final next = lease = _Lease();
    final container = _container();
    if (!container.isRegistered<SessionLease>()) {
      container.registerFactory<SessionLease>(() => lease!);
    }
    assert(next.isLive, 'a fresh lease');
    _activeUserId = userId;
  });

  @override
  Future<void> deactivate() => _enqueue(() {
    lease?.end();
    _activeUserId = null;
  });

  Future<void> _enqueue(void Function() op) {
    final result = _ops.then((_) => op());
    _ops = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

class _Lease implements SessionLease {
  // Not a sync one, as UserScopeHost's isn't: the lease is over a turn before
  // what hangs on its end runs.
  final _ended = Completer<void>();

  @override
  bool get isLive => !_ended.isCompleted;

  @override
  Future<void> get ended => _ended.future;

  void end() {
    if (!_ended.isCompleted) _ended.complete();
  }
}

/// A guard that finds every session to be someone else's.
class _RefusingGuard implements SessionIdentityGuard {
  final asked = <String>[];

  @override
  Future<SessionConfirmation> confirm(String userId) async {
    asked.add(userId);
    return SessionConfirmation.notThisUser;
  }
}

/// One server, signed in as the first user.
class _Server {
  _Server({String id = 'server-uuid-1', bool withRemote = true}) {
    repo = FakeAuthRepository(initialSession: testAuthResponse());
    session = _SessionScope(
      () => active.container as DependencyContainerImpl,
    );
    active = buildActiveServer(repo, userSessionScope: session, serverId: id);
    if (withRemote) {
      (active.container as DependencyContainerImpl)
          .registerSingleton<UserSettingsRemoteDataSource>(remote);
    }
  }

  final remote = _FakeRemote();
  late final FakeAuthRepository repo;
  late final _SessionScope session;
  late final ActiveServer active;
}

AuthResponse _secondUser() => testAuthResponse()
    .copyWith(token: null)
    .copyWith
    .user(id: 'u2', username: 'other', email: 'u2@example.com');

/// The #1438 wiring that lives inside [BgeApp]: the Settings row, the route's
/// screen, and the one cubit a user session holds for a server. The router,
/// screen and entry tests use stand-ins and cannot see those lines.
void main() {
  late SwitchableActiveServerScope servers;

  // The settings page is offered once the theme and language can be kept.
  setUp(() {
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  Future<GoRouter> pumpApp(WidgetTester tester, _Server server) async {
    Future<void> noopHydrated(PlatformBootstrap _) async {}
    servers = SwitchableActiveServerScope(server.active);
    final cubit = AppBootstrapCubit(
      platformBootstrap: FakePlatformBootstrap(activeServerScope: servers),
      hydratedStorageInitializer: noopHydrated,
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
    await cubit.initialize();
    await tester.pumpAndSettle();
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  final entry = find.byKey(const Key('settings_privacy'));
  final page = find.byType(PrivacySettingsScreen);
  final loading = find.byType(BgeLoadingState);

  Finder typingSwitch() => find.byKey(
    PrivacySettingsScreen.switchKey(PrivacySetting.shareTyping),
  );

  bool typingShown(WidgetTester tester) =>
      tester.widget<SwitchListTile>(typingSwitch()).value;

  PrivacySettingsCubit cubitShown(WidgetTester tester) =>
      tester.widget<PrivacySettingsScreen>(page).cubit;

  Future<void> goTo(
    WidgetTester tester,
    GoRouter router,
    String location,
  ) async {
    router.go(location);
    // Not a settle: a read being held keeps the spinner turning.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('Settings opens the Privacy page, and Back returns to '
      'Settings', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settings);

    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(router.state.uri.path, AppRoutes.settingsPrivacy);
    expect(page, findsOneWidget);
    server.remote.reads.single.complete(_settings());
    await tester.pumpAndSettle();
    expect(typingShown(tester), isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoutes.settings);
    expect(page, findsNothing);
  });

  testWidgets('the row comes first of the server rows', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settings);

    expect(
      tester.getTopLeft(entry).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('settings_sign_in_methods'))).dy,
      ),
    );
  });

  testWidgets('no row and no page without the remote', (tester) async {
    final server = _Server(withRemote: false);
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settings);
    expect(entry, findsNothing);

    await goTo(tester, router, AppRoutes.settingsPrivacy);
    expect(page, findsNothing);
    expect(find.byType(NotYetAvailableScreen), findsOneWidget);
  });

  testWidgets('no row, page or read with no session open', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    server.session.lease!.end();

    await goTo(tester, router, AppRoutes.settings);
    expect(entry, findsNothing);
    await goTo(tester, router, AppRoutes.settingsPrivacy);

    expect(page, findsNothing);
    expect(server.remote.reads, isEmpty);
  });

  testWidgets('leaving the page and returning shows what was read, then '
      'reads again', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.single.complete(_settings(shareTyping: false));
    await tester.pumpAndSettle();
    await goTo(tester, router, AppRoutes.settings);

    await goTo(tester, router, AppRoutes.settingsPrivacy);

    expect(typingShown(tester), isFalse);
    expect(loading, findsNothing);
    expect(server.remote.reads, hasLength(2));
    server.remote.reads.last.complete(_settings());
    await tester.pumpAndSettle();
    expect(typingShown(tester), isTrue);
  });

  group('another user', () {
    testWidgets('who signs in after a sign-out sees nothing of the first '
        "user's read, however late it answers", (tester) async {
      final server = _Server();
      final router = await pumpApp(tester, server);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      final first = server.remote.reads.single;
      final firstCubit = cubitShown(tester);

      server.repo.emitAuthState(const AuthStateUnauthenticated());
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(firstCubit.isClosed, isTrue);
      server.repo.emitAuthState(
        AuthStateAuthenticated(session: _secondUser()),
      );
      await tester.pumpAndSettle();

      await goTo(tester, router, AppRoutes.settingsPrivacy);
      expect(loading, findsOneWidget);
      expect(server.remote.reads, hasLength(2));

      first.complete(_settings(shareTyping: false));
      await tester.pump();
      expect(loading, findsOneWidget);
      expect(typingSwitch(), findsNothing);

      server.remote.reads.last.complete(_settings());
      await tester.pumpAndSettle();
      expect(typingShown(tester), isTrue);
    });

    testWidgets('over a live session sees none of what the first user read', (
      tester,
    ) async {
      final server = _Server();
      final router = await pumpApp(tester, server);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      server.remote.reads.single.complete(_settings(shareTyping: false));
      await tester.pumpAndSettle();
      final firstCubit = cubitShown(tester);

      server.repo.emitAuthState(
        AuthStateAuthenticated(session: _secondUser()),
      );
      await tester.pumpAndSettle();
      expect(firstCubit.isClosed, isTrue);
      await goTo(tester, router, AppRoutes.settingsPrivacy);

      expect(cubitShown(tester), isNot(same(firstCubit)));
      expect(typingSwitch(), findsNothing);
      expect(loading, findsOneWidget);
    });
  });

  // Another session on the same server container: the remote is the same
  // object, so only the lease tells the pages apart.
  testWidgets('a new session gets a new page and a new cubit', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.single.complete(_settings(shareTyping: false));
    await tester.pumpAndSettle();
    State<PrivacySettingsScreen> state() => tester.state(page);
    final first = state();
    final firstCubit = cubitShown(tester);

    server.session.lease = _Lease();
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(state(), isNot(same(first)));
    expect(first.mounted, isFalse);
    expect(cubitShown(tester), isNot(same(firstCubit)));
    expect(firstCubit.isClosed, isTrue);
    expect(typingSwitch(), findsNothing);
  });

  // The session before can end after the next one has its cubit.
  testWidgets("an earlier session's end leaves the later one its "
      'cubit', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    final earlier = server.session.lease!;
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.single.complete(_settings());
    await tester.pumpAndSettle();

    server.session.lease = _Lease();
    await goTo(tester, router, AppRoutes.settings);
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.last.complete(_settings(shareTyping: false));
    await tester.pumpAndSettle();
    final later = cubitShown(tester);

    earlier.end();
    await goTo(tester, router, AppRoutes.settings);
    await goTo(tester, router, AppRoutes.settingsPrivacy);

    expect(cubitShown(tester), same(later));
    expect(later.isClosed, isFalse);
  });

  testWidgets('an answer that is in as the session ends is not taken', (
    tester,
  ) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.single.complete(_settings());
    await tester.pumpAndSettle();
    final cubit = cubitShown(tester);
    final write = server.remote.heldWrite = Completer<UserSettings>();
    await tester.tap(typingSwitch());
    await tester.pump();
    expect(server.remote.writes, hasLength(1));

    // In one turn: the answer is queued ahead of what closes the cubit.
    write.complete(_settings(shareTyping: false));
    server.session.lease!.end();
    await tester.pump();

    expect(cubit.isClosed, isTrue);
    expect(cubit.state.settings!.shareTyping, isTrue);
  });

  testWidgets('asks nothing of the server for a session it cannot confirm is '
      "still this user's", (tester) async {
    final server = _Server();
    final guard = _RefusingGuard();
    (server.active.container as DependencyContainerImpl)
        .registerSingleton<SessionIdentityGuard>(guard);
    final router = await pumpApp(tester, server);

    await goTo(tester, router, AppRoutes.settingsPrivacy);
    await tester.pumpAndSettle();

    expect(guard.asked, [testAuthResponse().user.id]);
    expect(server.remote.reads, isEmpty);
    expect(find.byKey(PrivacySettingsScreen.retryKey), findsOneWidget);
  });

  group('servers', () {
    /// Picks [server], as the Servers page does: it goes home.
    Future<void> switchTo(
      WidgetTester tester,
      GoRouter router,
      _Server server,
    ) async {
      servers.switchTo(server.active);
      await goTo(tester, router, AppRoutes.home);
    }

    testWidgets("another server's settings are its own, and a late answer "
        'from the one left shows nothing there', (tester) async {
      final a = _Server();
      final b = _Server(id: 'server-uuid-2');
      final router = await pumpApp(tester, a);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      final heldOnA = a.remote.reads.single;
      final cubitA = cubitShown(tester);

      await switchTo(tester, router, b);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      expect(cubitShown(tester), isNot(same(cubitA)));
      expect(loading, findsOneWidget);

      heldOnA.complete(_settings(shareTyping: false));
      await tester.pump();
      expect(typingSwitch(), findsNothing);
      b.remote.reads.single.complete(_settings());
      await tester.pumpAndSettle();
      expect(typingShown(tester), isTrue);
    });

    // A switch away ends the session on the server left, and the way back
    // opens a new one.
    testWidgets('going back to a server whose session ended reads it anew', (
      tester,
    ) async {
      final a = _Server();
      final b = _Server(id: 'server-uuid-2');
      final router = await pumpApp(tester, a);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      a.remote.reads.single.complete(_settings(shareTyping: false));
      await tester.pumpAndSettle();
      final cubitA = cubitShown(tester);

      await switchTo(tester, router, b);
      await a.session.deactivate();
      await tester.pumpAndSettle();
      expect(cubitA.isClosed, isTrue);
      await switchTo(tester, router, a);
      await tester.pumpAndSettle();
      await goTo(tester, router, AppRoutes.settingsPrivacy);

      expect(cubitShown(tester), isNot(same(cubitA)));
      expect(typingSwitch(), findsNothing);
      expect(loading, findsOneWidget);
    });

    testWidgets('a new identity for the server keeps its cubit, and a '
        'listener goes on hearing changes', (tester) async {
      final server = _Server();
      final router = await pumpApp(tester, server);
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      server.remote.reads.single.complete(_settings());
      await tester.pumpAndSettle();
      final cubit = cubitShown(tester);
      final heard = <bool?>[];
      final listening = cubit.stream.listen(
        (state) => heard.add(state.shown?.shareTyping),
      );
      addTearDown(listening.cancel);
      await goTo(tester, router, AppRoutes.home);

      servers.switchTo(
        ActiveServer(
          serverId: server.active.serverId,
          displayName: 'Renamed',
          identity: server.active.identity.copyWith(name: 'Renamed'),
          container: server.active.container,
        ),
      );
      await tester.pumpAndSettle();
      await goTo(tester, router, AppRoutes.settingsPrivacy);
      server.remote.reads.last.complete(_settings());
      await tester.pumpAndSettle();

      expect(cubitShown(tester), same(cubit));
      expect(cubit.isClosed, isFalse);
      await tester.tap(typingSwitch());
      await tester.pumpAndSettle();
      expect(heard.last, isFalse);
    });
  });

  testWidgets('the app closes its cubits as it goes', (tester) async {
    final server = _Server();
    final router = await pumpApp(tester, server);
    await goTo(tester, router, AppRoutes.settingsPrivacy);
    server.remote.reads.single.complete(_settings());
    await tester.pumpAndSettle();
    final cubit = cubitShown(tester);

    await tester.pumpWidget(const SizedBox());

    expect(cubit.isClosed, isTrue);
  });
}
