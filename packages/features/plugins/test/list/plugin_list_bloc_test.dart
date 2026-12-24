import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart';

void main() {
  late FakePluginRemote remote;
  late FakeCallerAccessRepository access;

  final bgg = plugin('bgg');
  final gone = plugin('gone', uninstalledAt: DateTime.utc(2026, 12, 2));

  setUp(() {
    remote = FakePluginRemote()..listing([bgg, gone]);
    access = FakeCallerAccessRepository(pluginAccess());
  });

  PluginListBloc bloc({bool withAccess = true}) {
    final bloc = PluginListBloc(
      remote: remote,
      access: withAccess ? access : null,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  /// Lets every queued event and answer land.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<PluginListBloc> loaded() async {
    final list = bloc()..add(const PluginListLoadRequested());
    await settle();
    return list;
  }

  test('reads every page', () async {
    remote.onFetchPage = (page, {required includeUninstalled}) async =>
        pageOf([plugin('p$page')], hasMore: page < 3);

    final list = await loaded();

    final ready = list.state as PluginListReady;
    expect(ready.plugins.map((p) => p.slug), ['p1', 'p2', 'p3']);
    expect(remote.calls, hasLength(3));
  });

  test('a list that never ends is a failed read, not a part of one', () async {
    remote.onFetchPage = (page, {required includeUninstalled}) async =>
        pageOf([plugin('p$page')], hasMore: true);

    final list = await loaded();

    expect(list.state, isA<PluginListFailed>());
    expect(remote.calls, hasLength(50));
  });

  test('offers adding only to a caller who manages every plugin', () async {
    for (final (manage, mayAdd) in [
      (AccessExtent.all, true),
      (AccessExtent.some, false),
      (AccessExtent.none, false),
    ]) {
      access.current = pluginAccess(manage: manage);
      final list = await loaded();
      expect((list.state as PluginListReady).mayAdd, mayAdd, reason: '$manage');
    }
  });

  test('offers adding once access rises', () async {
    access.current = const CallerAccess.unknown();
    final list = await loaded();
    expect((list.state as PluginListReady).mayAdd, isFalse);
    // The server answered, so the access is asked again.
    expect(access.refreshCount, 1);

    access.current = pluginAccess();
    await settle();

    expect((list.state as PluginListReady).mayAdd, isTrue);
    expect(remote.calls, hasLength(1));
  });

  test('a refused read is denied, and asks access again', () async {
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw forbidden();

    final list = await loaded();

    expect(list.state, isA<PluginListDenied>());
    expect(access.refreshCount, 1);
  });

  test('access rising after a refusal reads again', () async {
    access.current = pluginAccess(
      read: AccessExtent.none,
      manage: AccessExtent.none,
    );
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw forbidden();
    final list = await loaded();
    expect(list.state, isA<PluginListDenied>());

    remote.listing([bgg]);
    access.current = pluginAccess();
    await settle();

    expect((list.state as PluginListReady).plugins, [bgg]);
  });

  test('an answer that landed while the refused read was out reads again, '
      'once', () async {
    access.current = const CallerAccess.unknown();
    final answers = <Completer<PaginatedResult<InstalledPlugin>>>[];
    remote.onFetchPage = (_, {required includeUninstalled}) {
      final answer = Completer<PaginatedResult<InstalledPlugin>>();
      answers.add(answer);
      return answer.future;
    };
    final list = await loaded();

    access.current = pluginAccess();
    await settle();
    answers.single.completeError(forbidden());
    await settle();
    expect(answers, hasLength(2));

    answers.last.completeError(forbidden());
    await settle();

    expect(answers, hasLength(2));
    expect(list.state, isA<PluginListDenied>());
  });

  test('a failed read is retried on request', () async {
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw unreachable();
    final list = await loaded();
    expect(list.state, isA<PluginListFailed>());

    remote.listing([bgg]);
    list.add(const PluginListLoadRequested());
    await settle();

    expect((list.state as PluginListReady).plugins, [bgg]);
  });

  test('the filter is sent as includeUninstalled', () async {
    final list = await loaded();
    expect((list.state as PluginListReady).plugins, [bgg]);

    list.add(const PluginListUninstalledFilterChanged(shown: true));
    await settle();

    final ready = list.state as PluginListReady;
    expect(ready.includeUninstalled, isTrue);
    expect(ready.plugins, [bgg, gone]);
    expect(remote.calls, ['fetchPage(1, false)', 'fetchPage(1, true)']);
  });

  test('the last filter wins over a read that answers late', () async {
    final answers = <bool, Completer<PaginatedResult<InstalledPlugin>>>{};
    remote.onFetchPage = (_, {required includeUninstalled}) =>
        (answers[includeUninstalled] = Completer()).future;
    final list = await loaded();

    list.add(const PluginListUninstalledFilterChanged(shown: true));
    await settle();
    answers[true]!.complete(pageOf([bgg, gone]));
    await settle();
    answers[false]!.complete(pageOf([bgg]));
    await settle();

    final ready = list.state as PluginListReady;
    expect(ready.includeUninstalled, isTrue);
    expect(ready.plugins, [bgg, gone]);
  });

  test('a new filter drops the rows read under the old one', () async {
    final list = await loaded();
    final held = Completer<PaginatedResult<InstalledPlugin>>();
    remote.onFetchPage = (_, {required includeUninstalled}) => held.future;

    list.add(const PluginListUninstalledFilterChanged(shown: true));
    await settle();

    expect(list.state, isA<PluginListLoading>());
    expect(list.state.includeUninstalled, isTrue);
    held.complete(pageOf([gone]));
  });

  test('a read over rows shown keeps them while it is out', () async {
    final list = await loaded();
    final held = Completer<PaginatedResult<InstalledPlugin>>();
    remote.onFetchPage = (_, {required includeUninstalled}) => held.future;

    list.add(const PluginListLoadRequested());
    await settle();

    expect(list.state, isA<PluginListReady>());
    held.complete(pageOf([bgg]));
  });

  test(
    'with no session to ask, the rows show and nothing is offered',
    () async {
      final list = bloc(withAccess: false)
        ..add(const PluginListLoadRequested());
      await settle();

      final ready = list.state as PluginListReady;
      expect(ready.plugins, [bgg]);
      expect(ready.mayAdd, isFalse);
    },
  );

  test('a read that lands after the bloc closed changes nothing', () async {
    final held = Completer<PaginatedResult<InstalledPlugin>>();
    remote.onFetchPage = (_, {required includeUninstalled}) => held.future;
    final list = await loaded();

    final closing = list.close();
    held.complete(pageOf([bgg]));
    await closing;

    expect(list.state, isA<PluginListLoading>());
  });
}
