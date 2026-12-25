import 'package:app_shell/app_shell.dart';
import 'package:app_shell/src/settings/entries/privacy_settings_entry.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:privacy_settings/privacy_settings.dart';

const _pushedKey = Key('privacy_route_marker');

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
            body: PrivacySettingsEntry(serverName: serverName).build(context),
          ),
        ),
        GoRoute(
          path: AppRoutes.settingsPrivacy,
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
          PrivacySettingsLocalizations.delegate,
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

  test('has the stable id privacySettings', () {
    expect(
      const PrivacySettingsEntry(serverName: 'x').id,
      'privacySettings',
    );
  });

  testWidgets('the entry opens /settings/privacy and names the server', (
    tester,
  ) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(find.text('Privacy'), findsOneWidget);
    expect(
      find.text('Who can reach you on Game Night HQ, and what they see'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('settings_privacy')));
    await tester.pumpAndSettle();

    expect(AppRoutes.settingsPrivacy, '/settings/privacy');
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

  testWidgets('a focused Privacy row is ringed', (tester) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(
      await keyboardFocusShowsRing(tester, find.text('Privacy')),
      isTrue,
    );
  });
}
