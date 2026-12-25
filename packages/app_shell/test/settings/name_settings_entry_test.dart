import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:profile/profile.dart';

const _pushedKey = Key('name_route_marker');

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
            body: NameSettingsEntry(
              serverName: serverName,
            ).build(context),
          ),
        ),
        GoRoute(
          path: AppRoutes.settingsName,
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
          ProfileLocalizations.delegate,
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

  test('has the stable id name', () {
    expect(
      const NameSettingsEntry(serverName: 'x').id,
      'name',
    );
  });

  testWidgets('shows the title and the server name', (tester) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(find.byKey(const Key('settings_name')), findsOneWidget);
    expect(find.text('Your name'), findsOneWidget);
    expect(
      find.text('Your first and last name on Game Night HQ'),
      findsOneWidget,
    );
  });

  testWidgets('tapping pushes /settings/name', (tester) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();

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

  testWidgets('a focused name row is ringed (#758)', (
    tester,
  ) async {
    await pumpEntry(tester, serverName: 'Game Night HQ');

    expect(
      await keyboardFocusShowsRing(tester, find.text('Your name')),
      isTrue,
    );
  });
}
