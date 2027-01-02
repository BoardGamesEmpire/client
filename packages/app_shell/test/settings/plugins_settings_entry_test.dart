import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:plugins/l10n/plugins_localizations.dart';

const _pushedKey = Key('plugins_route_marker');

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
            body: PluginsSettingsEntry(serverName: serverName).build(context),
          ),
        ),
        GoRoute(
          path: AppRoutes.settingsPlugins,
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
          PluginsLocalizations.delegate,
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

  test('has the stable id plugins', () {
    expect(const PluginsSettingsEntry(serverName: 'x').id, 'plugins');
  });

  testWidgets('the entry opens /settings/plugins and names the server', (
    tester,
  ) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(find.byKey(const Key('settings_plugins')), findsOneWidget);
    expect(find.text('Your plugins'), findsOneWidget);
    expect(
      find.text('What plugins do for you on Game Night HQ'),
      findsOneWidget,
    );

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();

    expect(AppRoutes.settingsPlugins, '/settings/plugins');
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

  testWidgets('a focused Your plugins row is ringed', (tester) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(
      await keyboardFocusShowsRing(tester, find.text('Your plugins')),
      isTrue,
    );
  });
}
