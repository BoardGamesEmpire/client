import 'dart:async';
import 'dart:convert';

import 'package:app_shell/app_shell.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:observability/observability.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    implements AppBootstrapCubit {}

/// Each change of page leaves a breadcrumb (#622), so a report says which
/// screen was up and how the user got there. It names the route's template:
/// never the location, an id or a query.
void main() {
  late _MockAppBootstrapCubit cubit;
  late StreamController<AppBootstrapState> states;
  late BreadcrumbBuffer buffer;

  setUp(() {
    final previousLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    buffer = BreadcrumbBuffer()..attach();
    addTearDown(() async {
      await buffer.detach();
      Logger.root.level = previousLevel;
    });
    cubit = _MockAppBootstrapCubit();
    states = StreamController<AppBootstrapState>.broadcast();
    addTearDown(states.close);
    when(() => cubit.stream).thenAnswer((_) => states.stream);
    when(() => cubit.state).thenReturn(const AppBootstrapReady());
  });

  Future<GoRouter> pumpRouter(
    WidgetTester tester, {
    WidgetBuilder? settings,
  }) async {
    final listenable = BootstrapStreamListenable(cubit.stream);
    final router = buildAppRouter(
      bootstrapCubit: cubit,
      refreshListenable: listenable,
      homeBuilder: (_) => const Scaffold(body: Center(child: Text('Home'))),
      settingsBuilder: settings,
      navigationShellBuilder: (context, location, child) => child,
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
    await tester.pumpAndSettle();
    return router;
  }

  List<Breadcrumb> crumbs() => [
    for (final crumb in buffer.snapshot())
      if (crumb.loggerName == 'bge.shell.navigation') crumb,
  ];

  testWidgets('each change of page leaves one crumb with its route template '
      'and how it changed, and nothing else does', (tester) async {
    final router = await pumpRouter(tester);
    expect(crumbs().last.message, 'Navigated');
    expect(crumbs().last.level, BgeLogLevel.info);
    expect(crumbs().last.sanitizedContext?['route'], '/home');

    var seen = crumbs().length;

    Future<void> expectCrumb(
      String what,
      void Function() act, {
      required String route,
      required String change,
    }) async {
      act();
      await tester.pumpAndSettle();
      final now = crumbs();
      expect(now, hasLength(seen + 1), reason: what);
      expect(now.last.sanitizedContext, {
        'route': route,
        'change': change,
      }, reason: what);
      seen = now.length;
    }

    Future<void> expectNoCrumb(String what, void Function() act) async {
      act();
      await tester.pumpAndSettle();
      expect(crumbs(), hasLength(seen), reason: what);
    }

    void push(String location) => unawaited(router.push<void>(location));
    const household = '/household/:householdId';

    await expectCrumb(
      'a go to a page that is nested deeper, from another section',
      () => router.go('/household/h-1'),
      route: household,
      change: 'replaced',
    );
    await expectCrumb(
      'a second household opened over the first',
      () => push('/household/h-2'),
      route: household,
      change: 'opened',
    );
    await expectCrumb(
      'back to the first',
      router.pop,
      route: household,
      change: 'closed',
    );
    await expectCrumb(
      'a go to another household',
      () => router.go('/household/h-3'),
      route: household,
      change: 'replaced',
    );
    await expectCrumb(
      'up to the list',
      router.pop,
      route: '/household',
      change: 'closed',
    );
    await expectCrumb(
      'a go from the list into one of its households',
      () => router.go('/household/h-1'),
      route: household,
      change: 'opened',
    );
    await expectCrumb(
      'settings opened over a household',
      () => push('/settings'),
      route: '/settings',
      change: 'opened',
    );
    await expectCrumb(
      'settings closed',
      router.pop,
      route: household,
      change: 'closed',
    );

    await expectNoCrumb(
      'bootstrap reports ready again, on the same page',
      () => states.add(const AppBootstrapReady()),
    );
    await expectNoCrumb(
      'a new query on the same page',
      () => router.go('/household/h-1?q=secret'),
    );

    await expectCrumb(
      'an unknown address opened over a page',
      () => push('/no-such/secret-8'),
      route: 'not found',
      change: 'opened',
    );
    await expectCrumb(
      'a go to an unknown address',
      () => router.go('/no-such/secret-9'),
      route: 'not found',
      change: 'replaced',
    );

    final sent = jsonEncode([for (final crumb in crumbs()) crumb.toJson()]);
    for (final private in ['h-1', 'h-2', 'h-3', 'secret']) {
      expect(sent, isNot(contains(private)));
    }
  });

  // As the browser's history can restore it.
  testWidgets('a change under a page that stays on top leaves no crumb, and '
      'the next change is still told right', (tester) async {
    final router = await pumpRouter(tester);
    router.go('/household/h-1');
    await tester.pumpAndSettle();
    unawaited(router.push<void>('/settings'));
    await tester.pumpAndSettle();
    final seen = crumbs().length;
    final settings =
        router.routerDelegate.currentConfiguration.last as ImperativeRouteMatch;

    router.restore(
      router.configuration
          .findMatch(Uri.parse('/household/h-2'))
          .push(settings),
    );
    await tester.pumpAndSettle();

    expect(router.state.uri.path, '/settings');
    expect(crumbs(), hasLength(seen));

    router.pop();
    await tester.pumpAndSettle();

    expect(router.state.uri.path, '/household/h-2');
    expect(crumbs(), hasLength(seen + 1));
    expect(crumbs().last.sanitizedContext, {
      'route': '/household/:householdId',
      'change': 'closed',
    });
  });

  testWidgets('a page that throws as it builds is named by the newest '
      'navigation crumb', (tester) async {
    List<Breadcrumb>? atThrow;
    final router = await pumpRouter(
      tester,
      settings: (_) {
        atThrow ??= crumbs();
        throw StateError('settings exploded');
      },
    );

    router.go('/settings');
    await tester.pump();

    expect(tester.takeException(), isStateError);
    expect(atThrow!.last.sanitizedContext?['route'], '/settings');
  });
}
