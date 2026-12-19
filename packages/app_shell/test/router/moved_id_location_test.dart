import 'dart:async';

import 'package:app_shell/src/navigation/shell_modal_guard.dart';
import 'package:app_shell/src/router/moved_id_location.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/fake_browser_history.dart';

/// The address of a page follows an id the server replaced (#642, #1077).
///
/// A small router stands in for the app's, which `route_url_reflection_test`
/// covers: a list, a page of one record, and a page nested beneath it, in a
/// shell with the modal guard the app's router has.
void main() {
  /// Where each id has moved. A test adds to it while its page is open, as a
  /// sync does.
  late Map<String, String> moves;

  /// How many times a page's State was made, by the route it is on.
  late Map<String, int> built;

  /// The last router's.
  late _Rechecks rechecks;

  setUp(() {
    moves = {};
    built = {'record': 0, 'nested': 0};
  });

  // The flag [FakeBrowserHistory] sets is global, and test order is random.
  tearDown(() => GoRouter.optionURLReflectsImperativeAPIs = false);

  final record = find.byKey(const Key('record'));

  Future<GoRouter> pumpRouter(WidgetTester tester) async {
    final guard = ShellModalGuard();
    rechecks = _Rechecks();
    Widget movable(GoRouterState state, String name) => MovedIdLocation(
      id: state.pathParameters['id']!,
      param: 'id',
      movedTo: (id) => moves[id],
      modals: guard,
      rechecks: rechecks,
      child: _Probe(
        key: Key(name),
        onInit: () => built[name] = built[name]! + 1,
        extra: state.extra,
      ),
    );
    Page<void> page(GoRouterState state, Widget child) => MaterialPage<void>(
      key: state.pageKey,
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
      },
      child: child,
    );
    final router = GoRouter(
      initialLocation: '/c',
      observers: [guard.rootObserver],
      routes: [
        ShellRoute(
          observers: [guard.shellObserver],
          builder: (_, _, child) => guard.wrapShell(child),
          routes: [
            GoRoute(
              path: '/c',
              pageBuilder: (_, state) =>
                  page(state, const Scaffold(body: Text('List'))),
              routes: [
                GoRoute(
                  path: ':id',
                  pageBuilder: (_, state) =>
                      page(state, movable(state, 'record')),
                  routes: [
                    GoRoute(
                      path: 'n/:nestedId',
                      pageBuilder: (_, state) =>
                          page(state, movable(state, 'nested')),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    return router;
  }

  Future<void> push(
    WidgetTester tester,
    GoRouter router,
    String location, {
    Object? extra,
  }) async {
    unawaited(router.push<void>(location, extra: extra));
    await tester.pumpAndSettle();
  }

  Future<void> recheck(WidgetTester tester, Finder page) async {
    MovedIdLocation.recheck(tester.element(page));
    await tester.pumpAndSettle();
  }

  group('a page built on an id that has moved takes its history entry with '
      'the server id', () {
    testWidgets('pushed', (tester) async {
      final history = FakeBrowserHistory.install(tester);
      final router = await pumpRouter(tester);
      moves['local'] = 'server';

      await push(tester, router, '/c/local');

      expect(history.locations, ['/c', '/c/server']);
      expect(built['record'], 1);
    });

    testWidgets('by go', (tester) async {
      final history = FakeBrowserHistory.install(tester);
      final router = await pumpRouter(tester);
      moves['local'] = 'server';

      router.go('/c/local');
      await tester.pumpAndSettle();

      expect(history.locations, ['/c', '/c/server']);
      expect(built['record'], 1);
    });
  });

  group('withPathParameter changes one segment and keeps the rest', () {
    String changed(String uri, String fullPath, String id) =>
        withPathParameter(Uri.parse(uri), fullPath, 'id', id).toString();

    test('in a nested path', () {
      expect(
        changed('/c/local/copies/k1', '/c/:id/copies/:copyId', 'server'),
        '/c/server/copies/k1',
      );
    });

    test('with a query', () {
      expect(
        changed('/e/local?tab=games&date=d1', '/e/:id', 'server'),
        '/e/server?tab=games&date=d1',
      );
    });

    test('beside an encoded segment and query', () {
      expect(
        changed(
          '/c/local/copies/a%2Fb%20c?q=x%26y',
          '/c/:id/copies/:copyId',
          'server',
        ),
        '/c/server/copies/a%2Fb%20c?q=x%26y',
      );
    });

    test('where another segment reads the same as the id', () {
      expect(
        changed('/copies/copies/copies', '/copies/:id/copies', 'server'),
        '/copies/server/copies',
      );
    });

    test('encoding the id it puts in', () {
      expect(changed('/c/local/x', '/c/:id/x', 'a/b?c'), '/c/a%2Fb%3Fc/x');
    });
  });

  testWidgets('recheck after a live move replaces in place', (tester) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local?tab=games');
    final state = tester.state(record);

    moves['local'] = 'server';
    await recheck(tester, record);

    expect(history.locations, ['/c', '/c/server?tab=games']);
    expect(history.allLocations, hasLength(2));
    expect(tester.state(record), same(state));
    expect(built['record'], 1);
  });

  testWidgets('a page that has gone no longer listens for one', (
    tester,
  ) async {
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local');
    await push(tester, router, '/c/local/n/1');
    expect(rechecks.listeners, 2);

    router.pop();
    await tester.pumpAndSettle();
    expect(rechecks.listeners, 1);

    router.pop();
    await tester.pumpAndSettle();
    expect(rechecks.listeners, 0);
  });

  testWidgets('recheck with no page above is no error', (tester) async {
    await tester.pumpWidget(const SizedBox());
    MovedIdLocation.recheck(tester.element(find.byType(SizedBox)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a covered page waits, and is corrected when it is uncovered', (
    tester,
  ) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local');
    await push(tester, router, '/c/local/n/1');

    moves['local'] = 'server';
    MovedIdLocation.recheck(
      tester.element(find.byKey(const Key('record'), skipOffstage: false)),
    );
    await tester.pumpAndSettle();
    // The page on top is corrected at once. The covered one isn't yet.
    expect(history.locations, ['/c', '/c/local', '/c/server/n/1']);

    router.pop();
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/c/server');
    expect(history.locations.last, '/c/server');
    expect(history.locations.where((l) => l.startsWith('/c/local')), [
      '/c/local',
    ]);
    expect(built, {'record': 1, 'nested': 1});
  });

  // A cold load: no page knows of the move as it builds, and the nested page
  // has nothing that would tell it.
  testWidgets("a covered page's recheck corrects the page on top", (
    tester,
  ) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    router.go('/c/local/n/1');
    await tester.pumpAndSettle();
    expect(history.locations.last, '/c/local/n/1');
    final entries = history.allLocations.length;

    moves['local'] = 'server';
    MovedIdLocation.recheck(
      tester.element(find.byKey(const Key('record'), skipOffstage: false)),
    );
    await tester.pumpAndSettle();

    expect(history.locations.last, '/c/server/n/1');
    expect(history.allLocations, hasLength(entries));
    expect(built['nested'], 1);

    router.pop();
    await tester.pumpAndSettle();
    expect(history.locations.last, '/c/server');
  });

  // The page beneath is never out of sight here, so nothing says it came
  // back into view.
  testWidgets('a page uncovered before the one over it had arrived is '
      'corrected too', (tester) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local');
    unawaited(router.push<void>('/c/other/n/1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    moves['local'] = 'server';
    MovedIdLocation.recheck(tester.element(record));
    await tester.pump();
    expect(history.locations.last, '/c/other/n/1');

    router.pop();
    await tester.pumpAndSettle();

    expect(history.locations.last, '/c/server');
  });

  testWidgets('an open dialog stays open; the address changes once it closes', (
    tester,
  ) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local');
    unawaited(
      showDialog<void>(
        context: tester.element(record),
        builder: (_) => const AlertDialog(content: TextField()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'typed');

    moves['local'] = 'server';
    await recheck(tester, record);

    expect(find.text('typed'), findsOneWidget);
    expect(history.locations, ['/c', '/c/local']);

    Navigator.of(tester.element(find.byType(TextField))).pop();
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(history.locations, ['/c', '/c/server']);
    expect(built['record'], 1);
  });

  testWidgets('browser Back to an entry with the local id shows the server '
      'id', (tester) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    await push(tester, router, '/c/local');
    router.go('/c');
    await tester.pumpAndSettle();
    expect(history.locations, ['/c', '/c/local', '/c']);

    moves['local'] = 'server';
    await history.back();

    expect(history.locations, ['/c', '/c/server']);
    expect(history.allLocations, ['/c', '/c/server', '/c']);
    expect(record, findsOneWidget);

    await history.back();
    expect(history.locations, ['/c']);
  });

  testWidgets('extra survives', (tester) async {
    FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    const extra = ('kept',);
    await push(tester, router, '/c/local', extra: extra);

    moves['local'] = 'server';
    await recheck(tester, record);

    expect(router.state.uri.path, '/c/server');
    expect(router.state.extra, same(extra));
    expect(tester.widget<_Probe>(record).extra, same(extra));
  });

  // go_router gives a replaced page a new future, and leaves the push's
  // waiting for good.
  testWidgets('what the page pops with still reaches whoever pushed it', (
    tester,
  ) async {
    final router = await pumpRouter(tester);
    moves['local'] = 'server';
    String? answer;
    unawaited(router.push<String>('/c/local').then((a) => answer = a));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/c/server');

    router.pop('answered');
    await tester.pumpAndSettle();

    expect(answer, 'answered');
  });

  // Until the next frame the navigator still has the page the push made, so
  // the first pop answers the push itself. It can't take the replacement page
  // away, whose completer is not the push's: that one waits for a second pop.
  // Back needing a second press in that one frame is the cost of the replace,
  // as the pull request says; this pins it, and that the push is answered once.
  testWidgets('pops in the frame the address changes in answer once', (
    tester,
  ) async {
    final router = await pumpRouter(tester);
    final answers = <String?>[];
    unawaited(router.push<String>('/c/local').then(answers.add));
    await tester.pumpAndSettle();

    moves['local'] = 'server';
    MovedIdLocation.recheck(tester.element(record));
    await tester.pump();
    expect(router.state.uri.path, '/c/server');
    router.pop('first');
    await tester.pumpAndSettle();
    expect(answers, ['first']);
    expect(router.state.uri.path, '/c/server');

    router.pop('second');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(answers, ['first']);
    expect(router.state.uri.path, '/c');
    expect(router.canPop(), isFalse);
  });

  testWidgets('moves that loop settle', (tester) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    moves.addAll({'a': 'b', 'b': 'a'});

    await push(tester, router, '/c/a');
    expect(history.locations, ['/c', '/c/b']);

    await recheck(tester, record);
    expect(history.locations, ['/c', '/c/b']);
    expect(built['record'], 1);
  });

  testWidgets('a go to another record builds the page afresh', (tester) async {
    final router = await pumpRouter(tester);
    router.go('/c/one');
    await tester.pumpAndSettle();
    expect(built['record'], 1);

    router.go('/c/two');
    await tester.pumpAndSettle();

    expect(built['record'], 2);
  });

  testWidgets('a go to another record that has moved is corrected too', (
    tester,
  ) async {
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpRouter(tester);
    moves.addAll({'one': 'server1', 'two': 'server2'});
    router.go('/c/one');
    await tester.pumpAndSettle();

    router.go('/c/two');
    await tester.pumpAndSettle();

    expect(history.locations.last, '/c/server2');
    expect(built['record'], 2);
  });
}

/// Counts the pages that listen.
class _Rechecks extends MovedIdRechecks {
  int listeners = 0;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }
}

class _Probe extends StatefulWidget {
  const _Probe({required this.onInit, this.extra, super.key});

  final VoidCallback onInit;
  final Object? extra;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Page'));
}
