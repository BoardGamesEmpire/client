import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:linked_accounts/linked_accounts.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/privacy_policy.dart';

import '../support/active_server_fakes.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

/// A server's upstream accounts: none, with BoardGameGeek linkable and its
/// policy at [policyUrl].
class _FakeUpstreamAccountRemote implements UpstreamAccountRemoteDataSource {
  String policyUrl = '/api/privacy-policy';

  final List<String?> reads = [];

  /// The answer to the one link a test sends. Made as it is sent, in the
  /// test's own zone, which one made in setUp would not be.
  late Completer<UpstreamAccount> link;

  @override
  Future<UpstreamAccount> linkBoardGameGeek(String username) =>
      (link = Completer<UpstreamAccount>()).future;

  @override
  Future<UpstreamAccounts> fetch({String? acceptLanguage}) async {
    reads.add(acceptLanguage);
    return UpstreamAccounts(
      privacyPolicy: UpstreamPrivacyPolicy(
        url: policyUrl,
        language: 'en',
        updatedAt: DateTime.utc(2026, 11, 18),
      ),
      linkableUpstreams: const [UpstreamKeys.boardGameGeek],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A server's privacy policy, answered at once, and a record of where it was
/// asked for.
class _FakePrivacyPolicyRemote implements PrivacyPolicyRemoteDataSource {
  final List<String> endpoints = [];

  @override
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  }) async {
    endpoints.add(endpoint);
    return PrivacyPolicy(
      language: 'en',
      markdown: '# What the server keeps',
      updatedAt: DateTime.utc(2026, 11, 18),
      source: PrivacyPolicySource.operator,
      availableLanguages: const ['en'],
    );
  }
}

/// The #1051 wiring that lives inside [BgeApp]: the Settings row, the route's
/// screen over the active server's remote, and the privacy policy that screen
/// opens at the address the server's list names. The router, screen and entry
/// tests use stand-ins and cannot see those lines.
void main() {
  late _MockAppBootstrapCubit cubit;
  late StreamController<AppBootstrapState> states;
  late _FakeUpstreamAccountRemote accounts;
  late _FakePrivacyPolicyRemote policy;

  /// The session lease the active server's container answers with, read
  /// whenever the shell asks for it.
  late SessionLease lease;
  late ActiveServer active;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    states = StreamController<AppBootstrapState>();
    accounts = _FakeUpstreamAccountRemote();
    policy = _FakePrivacyPolicyRemote();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  tearDown(() => states.close());

  /// A signed-in server whose identity names [endpoint] for its policy, with
  /// the accounts remote when [withRemote].
  ActiveServer server({String? endpoint, bool withRemote = true}) {
    final base = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
    );
    base.container
      ..registerFactory<SessionLease>(() => lease)
      ..registerSingleton<PrivacyPolicyRemoteDataSource>(policy);
    if (withRemote) {
      base.container.registerSingleton<UpstreamAccountRemoteDataSource>(
        accounts,
      );
    }
    return ActiveServer(
      serverId: base.serverId,
      displayName: base.displayName,
      identity: base.identity.copyWith(privacyPolicyEndpoint: endpoint),
      container: base.container,
    );
  }

  Future<GoRouter> pumpSettings(
    WidgetTester tester, {
    String? endpoint = '/api/privacy-policy',
    bool withRemote = true,
  }) async {
    lease = FakeSessionLease();
    active = server(endpoint: endpoint, withRemote: withRemote);
    when(
      () => cubit.activeServerScope,
    ).thenReturn(FakeActiveServerScope(active));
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

  final entry = find.byKey(const Key('settings_linked_accounts'));

  Future<void> openLinkedAccounts(WidgetTester tester) async {
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(LinkedAccountsScreen), findsOneWidget);
  }

  Future<void> openPolicy(WidgetTester tester) async {
    final link = find.byKey(LinkedAccountsScreen.policyKey);
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
  }

  group('Linked accounts (#1051)', () {
    testWidgets('Settings opens Linked accounts, and Back returns to '
        'Settings', (tester) async {
      final router = await pumpSettings(tester);

      await openLinkedAccounts(tester);
      expect(router.state.uri.path, AppRoutes.settingsLinkedAccounts);
      // Read in the app's language.
      expect(accounts.reads, ['en']);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(LinkedAccountsScreen), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('the entry sits after Sign-in methods', (tester) async {
      await pumpSettings(tester);

      final signIn = tester.getTopLeft(
        find.byKey(const Key('settings_sign_in_methods')),
      );
      final here = tester.getTopLeft(entry);
      expect(here.dy, greaterThan(signIn.dy));
      expect(
        find.text('Your accounts at other sites, linked on Test BGE Server'),
        findsOneWidget,
      );
    });

    testWidgets('no entry without the remote', (tester) async {
      final router = await pumpSettings(tester, withRemote: false);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(entry, findsNothing);

      router.go(AppRoutes.settingsLinkedAccounts);
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    });

    testWidgets('a server whose identity has no policy address opens the '
        'policy from Linked accounts', (tester) async {
      await pumpSettings(tester, endpoint: null);
      expect(find.byKey(const Key('settings_privacy_policy')), findsNothing);

      await openLinkedAccounts(tester);
      await openPolicy(tester);

      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      expect(policy.endpoints, ['/api/privacy-policy']);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(LinkedAccountsScreen), findsOneWidget);
    });

    testWidgets("the identity's address wins over the fallback", (
      tester,
    ) async {
      accounts.policyUrl = '/api/from-the-list';
      await pumpSettings(tester, endpoint: '/api/from-the-identity');

      await openLinkedAccounts(tester);
      await openPolicy(tester);

      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      expect(policy.endpoints, ['/api/from-the-identity']);
    });

    for (final extra in <Object>['https://x.test/p', '//x.test/p', 42]) {
      testWidgets('a fallback on another host shows the not-found page and '
          'asks nothing: $extra', (tester) async {
        final router = await pumpSettings(tester, endpoint: null);

        unawaited(router.push<void>(AppRoutes.privacyPolicy, extra: extra));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(RouteNotFoundScreen), findsOneWidget);
        expect(policy.endpoints, isEmpty);
      });
    }

    testWidgets('Back from the policy keeps the username typed', (
      tester,
    ) async {
      await pumpSettings(tester, endpoint: null);
      await openLinkedAccounts(tester);
      final field = find.descendant(
        of: find.byKey(LinkedAccountsScreen.usernameKey),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'BGFan');
      await tester.pumpAndSettle();

      await openPolicy(tester);
      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(field).controller!.text, 'BGFan');
      expect(accounts.reads, hasLength(1));
    });

    // The policy goes over the shell that holds Linked accounts, not over the
    // page's own navigator, so only the app can show the page hears of it.
    testWidgets('a link that ends under the policy hands the title the focus '
        'on Back', (tester) async {
      await pumpSettings(tester);
      await openLinkedAccounts(tester);
      await tester.enterText(
        find.descendant(
          of: find.byKey(LinkedAccountsScreen.usernameKey),
          matching: find.byType(TextField),
        ),
        'bgfan',
      );
      await tester.pumpAndSettle();
      final submit = find.byKey(LinkedAccountsScreen.submitKey);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pump();
      // The spinner never settles.
      final policyLink = find.byKey(LinkedAccountsScreen.policyKey);
      await tester.ensureVisible(policyLink);
      await tester.tap(policyLink);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);

      accounts.link.complete(
        UpstreamAccount(
          upstream: UpstreamKeys.boardGameGeek,
          externalId: 'BGFan',
          verified: false,
          linkedAt: DateTime.utc(2026, 11, 19),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(submit, findsNothing);
      final title = find.descendant(
        of: find.byType(LinkedAccountsScreen),
        matching: find.text('Linked accounts'),
      );
      expect(
        tester
            .widget<Focus>(
              find.ancestor(of: title, matching: find.byType(Focus)).first,
            )
            .focusNode!
            .hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets("another user's session gets a fresh page", (tester) async {
      final router = await pumpSettings(tester);
      router.go(AppRoutes.settingsLinkedAccounts);
      await tester.pumpAndSettle();
      State<LinkedAccountsScreen> page() =>
          tester.state(find.byType(LinkedAccountsScreen));
      final first = page();

      // Another session on the same server container: the remote is the
      // same object, so only the lease tells the pages apart.
      lease = FakeSessionLease();
      unawaited(router.push(AppRoutes.settings));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<LinkedAccountsScreen>(find.byType(LinkedAccountsScreen))
            .key,
        ValueKey((active, lease)),
      );
      expect(page(), isNot(same(first)));
      expect(first.mounted, isFalse);
    });
  });
}
