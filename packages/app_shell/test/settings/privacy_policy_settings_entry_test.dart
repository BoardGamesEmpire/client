import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:privacy_policy/privacy_policy.dart';

const _pushedKey = Key('privacy_policy_route_marker');

void main() {
  Future<void> pumpEntry(
    WidgetTester tester, {
    required String serverName,
    Size size = const Size(800, 600),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: PrivacyPolicySettingsEntry(serverName: serverName)
                .build(context),
          ),
        ),
        GoRoute(
          path: AppRoutes.privacyPolicy,
          builder: (_, _) => const Scaffold(body: SizedBox(key: _pushedKey)),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: const [
          ...ShellLocalizations.localizationsDelegates,
          PrivacyPolicyLocalizations.delegate,
        ],
        supportedLocales: ShellLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('has the stable id privacyPolicy', () {
    expect(
      const PrivacyPolicySettingsEntry(serverName: 'x').id,
      'privacyPolicy',
    );
  });

  testWidgets('the entry opens the privacy policy page and names the server', (
    tester,
  ) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(find.byKey(const Key('settings_privacy_policy')), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(
      find.text('What Game Night HQ keeps about you, and why'),
      findsOneWidget,
    );

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();

    expect(AppRoutes.privacyPolicy, '/privacy-policy');
    expect(find.byKey(_pushedKey), findsOneWidget);
  });

  testWidgets('fits at 320dp and 2.0× text scale with a long server name', (
    tester,
  ) async {
    await pumpEntry(
      tester,
      serverName: List.filled(60, 'n').join(),
      size: const Size(320, 640),
      textScale: 2,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('a focused privacy policy row is ringed', (tester) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(
      await keyboardFocusShowsRing(tester, find.text('Privacy policy')),
      isTrue,
    );
  });
}
