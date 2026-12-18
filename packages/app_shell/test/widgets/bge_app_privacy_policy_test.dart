import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:auth/auth.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/privacy_policy.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_platform_bootstrap.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

/// A server's privacy policy, answered at once, and a record of what it was
/// asked.
class _FakePrivacyPolicyRemote implements PrivacyPolicyRemoteDataSource {
  final List<({String endpoint, String? lang, String? acceptLanguage})> reads =
      [];

  @override
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  }) async {
    reads.add((
      endpoint: endpoint,
      lang: lang,
      acceptLanguage: acceptLanguage,
    ));
    return PrivacyPolicy(
      language: 'en',
      markdown: '# What the server keeps\n\nYour account details.',
      updatedAt: DateTime.utc(2026, 11, 18),
      source: PrivacyPolicySource.operator,
      availableLanguages: const ['en'],
    );
  }
}

/// A server whose identity names [endpoint], and whose scope holds [remote]
/// when it is given.
ActiveServer _server(
  AuthRepository repo, {
  String? endpoint = '/api/privacy-policy',
  PrivacyPolicyRemoteDataSource? remote,
}) {
  final base = buildActiveServer(repo);
  if (remote != null) {
    base.container.registerSingleton<PrivacyPolicyRemoteDataSource>(remote);
  }
  return ActiveServer(
    serverId: base.serverId,
    displayName: base.displayName,
    identity: base.identity.copyWith(privacyPolicyEndpoint: endpoint),
    container: base.container,
  );
}

/// The #593 wiring that lives inside [BgeApp]: the sign-in screen's link and
/// Settings' row, the route's page over the active server's remote, and that
/// the page needs no session. The router, screen and entry tests use
/// stand-ins and cannot see those lines.
void main() {
  late _FakePrivacyPolicyRemote remote;

  setUp(() {
    remote = _FakePrivacyPolicyRemote();
  });

  group('signed out', () {
    Future<void> noopHydrated(PlatformBootstrap _) async {}

    Future<void> startApp(
      WidgetTester tester, {
      String? endpoint = '/api/privacy-policy',
      bool withRemote = true,
    }) async {
      final cubit = AppBootstrapCubit(
        platformBootstrap: FakePlatformBootstrap(
          activeServerScope: FakeActiveServerScope(
            _server(
              FakeAuthRepository(),
              endpoint: endpoint,
              remote: withRemote ? remote : null,
            ),
          ),
        ),
        hydratedStorageInitializer: noopHydrated,
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
      await cubit.initialize();
      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsOneWidget);
    }

    testWidgets('the sign-in screen opens the policy, and Back returns to '
        'sign-in', (tester) async {
      await startApp(tester);
      final link = find.widgetWithText(TextButton, 'Privacy policy');
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();

      await tester.tap(link);
      await tester.pumpAndSettle();

      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);
      // Read with no session, from the server's endpoint, in the app's
      // language, and with no language the reader did not pick.
      expect(remote.reads, hasLength(1));
      expect(remote.reads.single.endpoint, '/api/privacy-policy');
      expect(remote.reads.single.lang, isNull);
      expect(remote.reads.single.acceptLanguage, 'en');
      expect(find.text('Privacy policy of Test BGE Server'), findsOneWidget);
      expect(find.text('Last changed November 18, 2026'), findsOneWidget);
      expect(
        find.text('What the server keeps', findRichText: true),
        findsOneWidget,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(PrivacyPolicyScreen), findsNothing);
      expect(find.byType(AuthScreen), findsOneWidget);
    });

    testWidgets('the page opened at its address (no page under it) has a Back '
        'to sign-in', (tester) async {
      await startApp(tester);
      // `go` replaces the stack, as a browser's address does.
      final router =
          tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
                as GoRouter
            ..go(AppRoutes.privacyPolicy);
      await tester.pumpAndSettle();
      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.auth);
      expect(find.byType(AuthScreen), findsOneWidget);
    });

    testWidgets('a server that names no policy offers no link', (
      tester,
    ) async {
      await startApp(tester, endpoint: null);

      expect(find.text('Privacy policy'), findsNothing);
    });

    testWidgets('a policy at another host is never linked or read', (
      tester,
    ) async {
      await startApp(tester, endpoint: 'https://elsewhere.test/policy');

      expect(find.text('Privacy policy'), findsNothing);
      expect(remote.reads, isEmpty);
    });

    testWidgets('a visit to the location with no remote shows not-found, and '
        'reads nothing', (tester) async {
      await startApp(tester, withRemote: false);
      final router =
          tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
                as GoRouter
            ..go(AppRoutes.privacyPolicy);
      await tester.pumpAndSettle();

      expect(router.state.uri.path, AppRoutes.privacyPolicy);
      expect(find.byType(RouteNotFoundScreen), findsOneWidget);
      expect(remote.reads, isEmpty);
    });
  });

  group('in Settings', () {
    late _MockAppBootstrapCubit cubit;
    late StreamController<AppBootstrapState> states;

    setUp(() {
      cubit = _MockAppBootstrapCubit();
      states = StreamController<AppBootstrapState>();
      final storage = _MockStorage();
      when(() => storage.read(any())).thenReturn(null);
      when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
      when(() => storage.delete(any())).thenAnswer((_) async {});
      HydratedBloc.storage = storage;
    });

    tearDown(() => states.close());

    Future<GoRouter> pumpSettings(
      WidgetTester tester, {
      String? endpoint = '/api/privacy-policy',
      bool withRemote = true,
    }) async {
      final server = _server(
        FakeAuthRepository(initialSession: testAuthResponse()),
        endpoint: endpoint,
        remote: withRemote ? remote : null,
      );
      when(
        () => cubit.activeServerScope,
      ).thenReturn(FakeActiveServerScope(server));
      whenListen(
        cubit,
        states.stream,
        initialState: const AppBootstrapInitializing(),
      );
      await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
      await tester.pump();
      states.add(const AppBootstrapReady());
      await tester.pumpAndSettle();
      final router =
          tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
                as GoRouter
            ..go(AppRoutes.settings);
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('lists the privacy policy entry when the server has an '
        'endpoint', (tester) async {
      await pumpSettings(tester);

      expect(find.byKey(const Key('settings_privacy_policy')), findsOneWidget);
      expect(find.text('Privacy policy'), findsOneWidget);
      // The identity's name, not the display name ("My Server").
      expect(
        find.text('What Test BGE Server keeps about you, and why'),
        findsOneWidget,
      );
    });

    testWidgets('not without an endpoint, or without the remote', (
      tester,
    ) async {
      await pumpSettings(tester, endpoint: null);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(const Key('settings_privacy_policy')), findsNothing);
    });

    testWidgets('not without the remote', (tester) async {
      await pumpSettings(tester, withRemote: false);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(const Key('settings_privacy_policy')), findsNothing);
    });

    testWidgets('opens the page, signed in, and Back returns to Settings', (
      tester,
    ) async {
      await pumpSettings(tester);

      await tester.tap(find.byKey(const Key('settings_privacy_policy')));
      await tester.pumpAndSettle();

      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      expect(
        find.text('What the server keeps', findRichText: true),
        findsOneWidget,
      );
      expect(remote.reads.single.endpoint, '/api/privacy-policy');

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(PrivacyPolicyScreen), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });
}
