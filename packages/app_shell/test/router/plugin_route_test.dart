import 'package:app_shell/app_shell.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    implements AppBootstrapCubit {}

const _listMarkerKey = Key('plugin_list_route_marker');
const _dashboardMarkerKey = Key('admin_dashboard_route_marker');

/// The plugin admin routes (#238): the list at `/admin/plugins`, and one
/// plugin's page beneath it at `/admin/plugins/installed/<slug>`, both beneath
/// the admin dashboard.
void main() {
  late _MockAppBootstrapCubit cubit;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
  });

  Future<GoRouter> pumpRouter(
    WidgetTester tester, {
    AdminDashboardScreenBuilder? adminDashboardBuilder,
    PluginListScreenBuilder? pluginListBuilder,
    PluginDetailScreenBuilder? pluginDetailBuilder,
  }) async {
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    final listenable = BootstrapStreamListenable(cubit.stream);
    final router = buildAppRouter(
      bootstrapCubit: cubit,
      refreshListenable: listenable,
      adminDashboardBuilder: adminDashboardBuilder,
      pluginListBuilder: pluginListBuilder,
      pluginDetailBuilder: pluginDetailBuilder,
    );
    addTearDown(() {
      router.dispose();
      listenable.dispose();
    });
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
      ),
    );
    await tester.pump();
    return router;
  }

  test('the plugin locations, with the slug encoded under installed', () {
    expect(AppRoutes.adminPlugins, '/admin/plugins');
    expect(AppRoutes.pluginDetailOf('bgg'), '/admin/plugins/installed/bgg');
    // A slug that reads like another route of the list's stays a slug.
    expect(AppRoutes.pluginDetailOf('add'), '/admin/plugins/installed/add');
    expect(
      AppRoutes.pluginDetailOf('a b/c'),
      '/admin/plugins/installed/a%20b%2Fc',
    );
  });

  testWidgets('a deep link to a plugin builds the list and the dashboard '
      'beneath it, and hands the page the slug decoded', (tester) async {
    String? askedFor;
    final router = await pumpRouter(
      tester,
      adminDashboardBuilder: (_) =>
          const Scaffold(body: SizedBox(key: _dashboardMarkerKey)),
      pluginListBuilder: (_) =>
          const Scaffold(body: SizedBox(key: _listMarkerKey)),
      pluginDetailBuilder: (_, slug) {
        askedFor = slug;
        return const Scaffold(body: Text('detail'));
      },
    );

    router.go(AppRoutes.pluginDetailOf('a b'));
    await tester.pumpAndSettle();

    expect(askedFor, 'a b');
    expect(find.text('detail'), findsOneWidget);
    expect(find.byKey(_listMarkerKey, skipOffstage: false), findsOneWidget);
    expect(
      find.byKey(_dashboardMarkerKey, skipOffstage: false),
      findsOneWidget,
    );

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(_listMarkerKey), findsOneWidget);
  });

  for (final (name, location) in [
    ('the list', AppRoutes.adminPlugins),
    ('a plugin', AppRoutes.pluginDetailOf('bgg')),
  ]) {
    testWidgets('$name falls back to NotYetAvailableScreen with no builder', (
      tester,
    ) async {
      final router = await pumpRouter(tester);

      router.go(location);
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    });

    testWidgets('$name falls back to NotYetAvailableScreen when the builder '
        'answers null', (tester) async {
      final router = await pumpRouter(
        tester,
        pluginListBuilder: (_) => null,
        pluginDetailBuilder: (_, _) => null,
      );

      router.go(location);
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    });
  }
}
