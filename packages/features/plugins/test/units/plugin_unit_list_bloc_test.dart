import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart' show forbidden, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_units.dart';

void main() {
  late FakePluginUnitRemote remote;

  setUp(() => remote = FakePluginUnitRemote());

  void listing(List<PluginUnitRow> rows) =>
      remote.onFetchPage = (_) async => unitPage(rows);

  /// Lets every queued event and answer land.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<PluginUnitListBloc> loaded([PluginUnit unit = household]) async {
    final list = PluginUnitListBloc(remote: remote, unit: unit)
      ..add(const PluginUnitListLoadRequested());
    addTearDown(list.close);
    await settle();
    return list;
  }

  List<String> slugs(PluginUnitListBloc list) => [
    for (final row in (list.state as PluginUnitListReady).visible) row.slug,
  ];

  test('reads every page, and sorts the rows by what they are '
      'called', () async {
    remote.onFetchPage = (page) async => switch (page) {
      1 => unitPage([
        unitRow('alice.zeta', displayName: 'zeta'),
        unitRow('carol.same', displayName: 'Same'),
      ], hasMore: true),
      _ => unitPage([
        unitRow('bob.same', displayName: 'Same'),
        unitRow('alice.alpha', displayName: 'Alpha'),
        unitRow('dave.broken', displayName: null),
      ]),
    };

    final list = await loaded();

    expect(slugs(list), [
      'alice.alpha',
      'dave.broken',
      'bob.same',
      'carol.same',
      'alice.zeta',
    ]);
    expect(remote.calls, ['fetchPage(1)', 'fetchPage(2)']);
  });

  test('a list that never ends is a failed read, not a part of one', () async {
    remote.onFetchPage = (page) async =>
        unitPage([unitRow('alice.p$page')], hasMore: true);

    final list = await loaded();

    expect(list.state, isA<PluginUnitListFailed>());
    expect(remote.calls, hasLength(pluginListMaxPages));
  });

  group('whose list it is', () {
    final asksNothing = unitRow('alice.quiet', enabled: false);
    final elsewhere = unitRow(
      'alice.elsewhere',
      enabled: false,
      outstanding: [lacking(PluginConsentKind.outstandingElsewhere)],
    );
    final asks = unitRow(
      'alice.asks',
      enabled: false,
      optionalOff: [lacking(PluginConsentKind.neverAsked, required: false)],
    );
    final before = unitRow('alice.before', enabled: false, anchored: true);

    test("a user's list leaves out a plugin that asks nothing of "
        'users', () async {
      listing([asksNothing, elsewhere, asks]);

      expect(slugs(await loaded(user)), ['alice.asks']);
    });

    test('a plugin the user switched on before stays listed', () async {
      listing([before]);

      expect(slugs(await loaded(user)), ['alice.before']);
    });

    test("a household's list keeps them all", () async {
      listing([asksNothing, elsewhere, asks, before]);

      expect(slugs(await loaded()), hasLength(4));
    });
  });

  test('each filter keeps the rows it names, and reads nothing', () async {
    listing([
      unitRow('a.on', displayName: '1'),
      unitRow('a.off', displayName: '2', enabled: false),
      unitRow(
        'a.review',
        displayName: '3',
        state: PluginUnitState.reviewPending,
      ),
      unitRow(
        'a.settings',
        displayName: '4',
        state: PluginUnitState.needsConfiguration,
      ),
      unitRow(
        'a.stuck',
        displayName: '5',
        state: PluginUnitState.unavailable,
      ),
      unitRow(
        'a.broken',
        displayName: '6',
        enabled: false,
        manifestUnreadable: true,
      ),
      unitRow('a.odd', displayName: '7', state: PluginUnitState.unknown),
    ]);
    final list = await loaded();

    for (final (filter, kept) in [
      (
        PluginUnitListFilter.on,
        ['a.on', 'a.review', 'a.settings', 'a.stuck', 'a.odd'],
      ),
      (PluginUnitListFilter.off, ['a.off', 'a.broken']),
      (
        PluginUnitListFilter.needsAttention,
        ['a.review', 'a.settings', 'a.stuck', 'a.broken'],
      ),
      (
        PluginUnitListFilter.all,
        [
          'a.on',
          'a.off',
          'a.review',
          'a.settings',
          'a.stuck',
          'a.broken',
          'a.odd',
        ],
      ),
    ]) {
      list.add(PluginUnitListFilterChanged(filter));
      await settle();
      expect(list.state.filter, filter);
      expect(slugs(list), kept, reason: '$filter');
    }
    expect(remote.calls, ['fetchPage(1)']);
  });

  test('the filter chosen while the list is read holds once it is', () async {
    final answer = Completer<PaginatedResult<PluginUnitRow>>();
    remote.onFetchPage = (_) => answer.future;
    final list = await loaded();

    list.add(const PluginUnitListFilterChanged(PluginUnitListFilter.off));
    await settle();
    expect(list.state, isA<PluginUnitListLoading>());
    answer.complete(
      unitPage([unitRow('a.on'), unitRow('a.off', enabled: false)]),
    );
    await settle();

    expect(slugs(list), ['a.off']);
  });

  test('a refused read is denied, and read once', () async {
    remote.onFetchPage = (_) async => throw forbidden();

    final list = await loaded();
    await settle();

    expect(list.state, isA<PluginUnitListDenied>());
    expect(remote.calls, hasLength(1));
  });

  test('a failed read is retried on request', () async {
    remote.onFetchPage = (_) async => throw unreachable();
    final list = await loaded();
    expect(list.state, isA<PluginUnitListFailed>());

    listing([unitRow('alice.bgg')]);
    list.add(const PluginUnitListLoadRequested());
    await settle();

    expect(slugs(list), ['alice.bgg']);
  });

  test('a read over rows shown keeps them while it is out, and the last one '
      'asked for wins', () async {
    listing([unitRow('alice.bgg')]);
    final list = await loaded();
    final answers = <Completer<PaginatedResult<PluginUnitRow>>>[];
    remote.onFetchPage = (_) {
      answers.add(Completer());
      return answers.last.future;
    };

    list
      ..add(const PluginUnitListLoadRequested())
      ..add(const PluginUnitListLoadRequested());
    await settle();
    expect(slugs(list), ['alice.bgg']);

    answers.last.complete(unitPage([unitRow('alice.new')]));
    await settle();
    answers.first.complete(unitPage([unitRow('alice.old')]));
    await settle();

    expect(slugs(list), ['alice.new']);
  });

  test('a read that lands after the bloc closed changes nothing', () async {
    final held = Completer<PaginatedResult<PluginUnitRow>>();
    remote.onFetchPage = (_) => held.future;
    final list = await loaded();

    final closing = list.close();
    held.complete(unitPage([unitRow('alice.bgg')]));
    await closing;

    expect(list.state, isA<PluginUnitListLoading>());
  });
}
