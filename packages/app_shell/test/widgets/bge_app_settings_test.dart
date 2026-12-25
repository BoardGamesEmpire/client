import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';

import '../support/active_server_fakes.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

/// Has no profile for the user yet.
class _MockProfileRemote extends Mock implements UserProfileRemoteDataSource {
  @override
  Future<UserProfile> fetchOwn() async =>
      throw const UserProfileNotFoundException('none');
}

/// Exercises the #120 settings wiring that lives inside [BgeApp] —
/// `_createSettingsControllers`, `_buildSettingsRoute`, and the reactive
/// theme/locale binding — which the whole-`runBgeApp` bootstrap test can't
/// reach (it stubs hydrated storage to a no-op, so the controllers never
/// get created). These drive a mock cubit to a storage-ready state with a
/// real (mocked) `HydratedBloc.storage`, which is what makes the
/// controllers materialize.
void main() {
  late _MockAppBootstrapCubit cubit;
  late StreamController<AppBootstrapState> states;
  late Storage storage;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    states = StreamController<AppBootstrapState>();
    storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  tearDown(() => states.close());

  /// Pumps [BgeApp] starting at [AppBootstrapInitializing] (production's
  /// first frame — `initialize()` suspends before `runApp`).
  Future<void> pumpBooting(
    WidgetTester tester, {
    ThemeMode themeMode = ThemeMode.system,
    Locale? locale,
    HouseholdRepository? households,
    UserProfileRemoteDataSource? profiles,
  }) async {
    // A faithful Ready state carries an active-server scope: the bootstrap
    // attempt sets the scope before it can emit NeedsAuth, and
    // onAuthenticated (the only path to Ready) fires only from NeedsAuth.
    // Stubbing it lets `/home` resolve the real HomeScreen (static, so
    // pumpAndSettle terminates) instead of the defensive builder-null
    // fallback — the mock previously drove a state the app can't reach.
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(
        buildActiveServer(
          FakeAuthRepository(initialSession: testAuthResponse()),
          householdRepository: households,
          userProfileRemoteDataSource: profiles,
        ),
      ),
    );
    whenListen(
      cubit,
      states.stream,
      initialState: const AppBootstrapInitializing(),
    );
    await tester.pumpWidget(
      BgeApp(bootstrapCubit: cubit, themeMode: themeMode, locale: locale),
    );
    // Splash animates at Initializing, so a single frame (not settle).
    await tester.pump();
  }

  MaterialApp materialApp(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp));

  group('BgeApp settings wiring (#120)', () {
    testWidgets('resolves the settings route through _buildSettingsRoute once '
        'the controllers exist', (tester) async {
      await pumpBooting(tester);

      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();

      (materialApp(tester).routerConfig! as GoRouter).go(AppRoutes.settings);
      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(NotYetAvailableScreen), findsNothing);
    });

    testWidgets('honors the themeMode seed and does not discard it once '
        'storage is ready (regression)', (tester) async {
      await pumpBooting(tester, themeMode: ThemeMode.dark);
      expect(materialApp(tester).themeMode, ThemeMode.dark);

      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();

      // Nothing persisted (read → null), so the seed stands — it must NOT
      // flip to ThemeMode.system when the controller is created.
      expect(materialApp(tester).themeMode, ThemeMode.dark);
    });

    testWidgets('a persisted theme-mode overrides the seed', (tester) async {
      when(() => storage.read('ThemeModeCubit'))
          .thenReturn({'themeMode': 'light'});

      await pumpBooting(tester, themeMode: ThemeMode.dark);

      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();

      expect(materialApp(tester).themeMode, ThemeMode.light);
    });

    testWidgets('creating the controllers does not remount MaterialApp — the '
        'element is preserved across Initializing → Ready (regression)', (
      tester,
    ) async {
      await pumpBooting(tester);
      final before = tester.element(find.byType(MaterialApp));

      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();

      final after = tester.element(find.byType(MaterialApp));
      expect(identical(before, after), isTrue);
    });
  });

  group('Your profile (#1477)', () {
    final row = find.byKey(const Key('settings_profile'));

    Future<GoRouter> openSettings(
      WidgetTester tester, {
      bool session = true,
      bool remote = true,
    }) async {
      final households = _MockHouseholdRepository();
      when(households.watchHouseholds).thenAnswer((_) => Stream.value([]));
      await pumpBooting(
        tester,
        households: session ? households : null,
        profiles: remote ? _MockProfileRemote() : null,
      );
      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();
      final router = (materialApp(tester).routerConfig! as GoRouter)
        ..go(AppRoutes.settings);
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets("is the first of the server's rows, and opens the form", (
      tester,
    ) async {
      final router = await openSettings(tester);

      expect(row, findsOneWidget);
      expect(
        tester.getTopLeft(row).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const Key('settings_sign_in_methods')))
              .dy,
        ),
      );

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, AppRoutes.settingsProfile);
      expect(find.byType(ProfileScreen), findsOneWidget);
    });

    testWidgets('has no row without a session', (tester) async {
      await openSettings(tester, session: false);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(row, findsNothing);
    });

    testWidgets('has no row without the profile client', (tester) async {
      await openSettings(tester, remote: false);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(row, findsNothing);
    });
  });
}
