import 'package:app_shell/app_shell.dart';
import 'package:auth/auth.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';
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

class _MockProfileRemote extends Mock implements UserProfileRemoteDataSource {}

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

/// The page that changes the user's first and last name, and its Settings row
/// (#1478), through the real composition.
void main() {
  late _MockAppBootstrapCubit cubit;
  final row = find.byKey(const Key('settings_name'));

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  AuthResponse named(String? firstName, String? lastName) {
    final session = testAuthResponse();
    return session.copyWith(
      user: session.user.copyWith(firstName: firstName, lastName: lastName),
    );
  }

  Future<GoRouter> pumpApp(
    WidgetTester tester,
    FakeAuthRepository auth, {
    SessionIdentityGuard? guard,
  }) async {
    final households = _MockHouseholdRepository();
    when(households.watchHouseholds).thenAnswer((_) => Stream.value([]));
    final server = buildActiveServer(
      auth,
      householdRepository: households,
      userProfileRemoteDataSource: _MockProfileRemote(),
      userSessionScope: guard == null ? null : FakeUserSessionScope(),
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
    await tester.pumpAndSettle();
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  Future<void> go(WidgetTester tester, GoRouter router, String location) async {
    router.go(location);
    await tester.pumpAndSettle();
  }

  Future<void> rename(WidgetTester tester, Key field, String name) async {
    await tester.enterText(
      find.descendant(
        of: find.byKey(field),
        matching: find.byType(EditableText),
      ),
      name,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save name'));
    await tester.pumpAndSettle();
  }

  AuthBlocState authState(WidgetTester tester) =>
      tester.element(find.byType(YourNameScreen)).read<AuthBloc>().state;

  testWidgets('the row is straight after Your profile, and opens the page '
      'with the names in the session', (tester) async {
    final router = await pumpApp(
      tester,
      FakeAuthRepository(initialSession: named('Ada', 'Lovelace')),
    );
    await go(tester, router, AppRoutes.settings);

    final keys = [
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
        tile.key,
    ];
    expect(
      keys.indexOf(const Key('settings_name')),
      keys.indexOf(const Key('settings_profile')) + 1,
    );

    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(router.state.uri.path, '/settings/name');
    final page = tester.widget<YourNameScreen>(find.byType(YourNameScreen));
    expect((page.firstName, page.lastName), ('Ada', 'Lovelace'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoutes.settings);
  });

  testWidgets("a save puts the new names in the auth bloc's session, and the "
      'page stays', (tester) async {
    final auth = FakeAuthRepository(initialSession: named('Ada', 'Lovelace'));
    final router = await pumpApp(tester, auth);
    await go(tester, router, AppRoutes.settingsName);

    await rename(tester, YourNameScreen.firstNameKey, 'Grace');

    expect(auth.namePatches, const [
      OwnNamesPatch(firstName: SettingValue.set('Grace')),
    ]);
    expect(find.text('Name saved.'), findsOneWidget);
    final user = (authState(tester) as AuthAuthenticated).session.user;
    expect((user.firstName, user.lastName), ('Grace', 'Lovelace'));

    // Opened again, the page has them too.
    await go(tester, router, AppRoutes.settings);
    await go(tester, router, AppRoutes.settingsName);
    expect(
      tester.widget<YourNameScreen>(find.byType(YourNameScreen)).firstName,
      'Grace',
    );
  });

  testWidgets("a 401 whose session is over ends the auth bloc's session", (
    tester,
  ) async {
    final auth = FakeAuthRepository(initialSession: named('Ada', 'Lovelace'))
      ..updateNamesError = const AuthServerException(
        message: 'no',
        statusCode: 401,
      );
    final router = await pumpApp(tester, auth);
    await go(tester, router, AppRoutes.settingsName);
    auth.endSessionOnServer();

    await rename(tester, YourNameScreen.firstNameKey, 'Grace');

    // The bootstrap cubit is a mock, so nothing leaves the page here.
    expect(authState(tester), isA<AuthUnauthenticated>());
  });

  testWidgets("it confirms the session with the server's guard, as the "
      "scope's user, before a save (#432)", (tester) async {
    final auth = FakeAuthRepository(initialSession: named('Ada', 'Lovelace'));
    final guard = _RecordingGuard(SessionConfirmation.notThisUser);
    final router = await pumpApp(tester, auth, guard: guard);
    await go(tester, router, AppRoutes.settingsName);

    await rename(tester, YourNameScreen.firstNameKey, 'Grace');

    expect(guard.asked, ['u1']);
    expect(auth.namePatches, isEmpty);
    expect(find.text('Name not saved'), findsOneWidget);
  });

  testWidgets('with no one signed in, neither the row nor the page is there', (
    tester,
  ) async {
    final router = await pumpApp(tester, FakeAuthRepository());

    await go(tester, router, AppRoutes.settings);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(row, findsNothing);

    await go(tester, router, AppRoutes.settingsName);
    expect(find.byType(YourNameScreen), findsNothing);
    expect(find.text('Not yet available'), findsOneWidget);
  });
}
