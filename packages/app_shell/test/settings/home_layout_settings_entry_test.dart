import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _pushedKey = Key('customize_route_marker');

void main() {
  Future<GoRouter> pumpEntry(
    WidgetTester tester, {
    Size size = const Size(800, 600),
    double textScale = 1,
  }) async {
    useViewSize(tester, size);
    final router = GoRouter(
      initialLocation: AppRoutes.settings,
      routes: [
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, _) => Scaffold(
            body: const HomeLayoutSettingsEntry().build(context),
          ),
          routes: [
            GoRoute(
              path: 'home-page',
              builder: (_, _) =>
                  const Scaffold(body: SizedBox(key: _pushedKey)),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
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
    return router;
  }

  test('has the stable id homeLayout', () {
    expect(const HomeLayoutSettingsEntry().id, 'homeLayout');
  });

  testWidgets('shows its title and what it does (#1369)', (tester) async {
    await pumpEntry(tester);

    expect(find.text('Home page'), findsOneWidget);
    expect(
      find.text('Choose and arrange what your home page shows'),
      findsOneWidget,
    );
  });

  testWidgets('tapping pushes /settings/home-page, and Back returns to '
      'Settings', (tester) async {
    final router = await pumpEntry(tester);

    await tester.tap(find.byKey(HomeLayoutSettingsEntry.rowKey));
    await tester.pumpAndSettle();
    expect(find.byKey(_pushedKey), findsOneWidget);
    expect(router.state.uri.path, AppRoutes.settingsHomePage);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(HomeLayoutSettingsEntry.rowKey), findsOneWidget);
  });

  testWidgets('fits at 320dp and 2.0× text scale', (tester) async {
    await pumpEntry(tester, size: const Size(320, 640), textScale: 2);

    expect(tester.takeException(), isNull);
  });

  testWidgets('a focused row is ringed (#758)', (tester) async {
    await pumpEntry(tester);

    expect(
      await keyboardFocusShowsRing(tester, find.text('Home page')),
      isTrue,
    );
  });
}
