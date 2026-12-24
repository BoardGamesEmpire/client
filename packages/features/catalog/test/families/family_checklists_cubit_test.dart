import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/families/family_checklists_cubit.dart';
import 'package:game_catalog/src/search/data_gateway_search_grant.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_games_remote.dart';

/// A family's page of the games with [ids].
GameFamilyPage _page(
  String family,
  List<String> ids, {
  String? name,
  GameFamilyKind kind = GameFamilyKind.unknown,
  bool? hasMore = false,
  Set<String> held = const {},
}) => GameFamilyPage(
  externalId: family,
  name: name,
  kind: kind,
  games: [
    for (final id in ids) hit(id, gameId: held.contains(id) ? 'g$id' : null),
  ],
  hasMore: hasMore,
);

GameFamilies _families(List<GameFamilyPage> families) =>
    GameFamilies(families: families);

void main() {
  late FakeGamesRemote remote;

  setUp(() => remote = FakeGamesRemote());

  /// The families of the searched game `searched` at `bgg`.
  FamilyChecklistsCubit make({DataGatewaySearchGrant? grant}) {
    final cubit = FamilyChecklistsCubit(
      remote: remote,
      gatewayId: 'bgg',
      externalId: 'searched',
      grant: grant,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  /// A cubit that has read [families].
  Future<FamilyChecklistsCubit> loaded(List<GameFamilyPage> families) async {
    remote.onFetchFamilies = (_, _) async => _families(families);
    final cubit = make();
    await cubit.load();
    return cubit;
  }

  FamilyChecklistsReady ready(FamilyChecklistsCubit cubit) =>
      cubit.state as FamilyChecklistsReady;

  List<String> rows(FamilyChecklistsCubit cubit, String family) => [
    for (final hit in ready(
      cubit,
    ).families.singleWhere((f) => f.externalId == family).games)
      hit.externalId,
  ];

  /// The games of [family] listed as on the server.
  List<String> held(FamilyChecklistsCubit cubit, String family) => [
    for (final hit in ready(
      cubit,
    ).families.singleWhere((f) => f.externalId == family).games)
      if (hit.isOnServer) hit.externalId,
  ];

  FamilyPaging paging(FamilyChecklistsCubit cubit, String family) => ready(
    cubit,
  ).families.singleWhere((f) => f.externalId == family).paging;

  List<String> ticked(FamilyChecklistsCubit cubit) => [
    for (final hit in cubit.tickedGames) hit.externalId,
  ];

  group('load', () {
    test('reads the families of the game, with nothing ticked', () async {
      final answer = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => answer.future;
      final cubit = make();
      expect(cubit.state, const FamilyChecklistsLoading());

      final load = cubit.load();
      answer.complete(
        _families([
          _page(
            'catan',
            ['1', '2'],
            name: 'Catan',
            kind: GameFamilyKind.series,
          ),
          _page('uni', ['3'], kind: GameFamilyKind.universe, hasMore: true),
          _page('cut', ['4'], hasMore: null),
        ]),
      );
      await load;

      expect(remote.calls, ['fetchFamilies(bgg/searched)']);
      expect(ready(cubit).families.map((f) => f.externalId), [
        'catan',
        'uni',
        'cut',
      ]);
      expect(ready(cubit).families.first.name, 'Catan');
      expect(ready(cubit).families.first.kind, GameFamilyKind.series);
      expect(ready(cubit).families.map((f) => f.paging), [
        FamilyPaging.complete,
        FamilyPaging.more,
        FamilyPaging.failed,
      ]);
      expect(ready(cubit).ticked, isEmpty);
      expect(cubit.tickedGames, isEmpty);
    });

    test('a game in no family is an empty answer', () async {
      final cubit = await loaded(const []);

      expect(ready(cubit).families, isEmpty);
    });

    test('a thrown read fails, and reading again recovers', () async {
      remote.onFetchFamilies = (_, _) async => throw unreachable();
      final cubit = make();
      await cubit.load();
      expect(cubit.state, const FamilyChecklistsFailed(unanswered: false));

      final answer = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => answer.future;
      final load = cubit.load();
      expect(cubit.state, const FamilyChecklistsLoading());
      answer.complete(
        _families([
          _page('catan', ['1']),
        ]),
      );
      await load;

      expect(rows(cubit, 'catan'), ['1']);
    });

    test('unanswered with no families is a failure, not no families', () async {
      remote.onFetchFamilies = (_, _) async =>
          const GameFamilies(unanswered: true);
      final cubit = make();

      await cubit.load();

      expect(cubit.state, const FamilyChecklistsFailed(unanswered: true));
    });

    test('unanswered beside some families lists them', () async {
      remote.onFetchFamilies = (_, _) async => GameFamilies(
        families: [
          _page('catan', ['1']),
        ],
        unanswered: true,
      );
      final cubit = make();

      await cubit.load();

      expect(rows(cubit, 'catan'), ['1']);
    });

    test('the searched game is never listed, and no game twice', () async {
      final cubit = await loaded([
        _page('catan', ['1', 'searched', '1']),
      ]);

      expect(rows(cubit, 'catan'), ['1']);
    });

    test('a 403 is recorded on the grant', () async {
      final grant = DataGatewaySearchGrant();
      remote.onFetchFamilies = (_, _) async =>
          throw const GamesForbiddenException('403', apiMessage: 'No.');
      final cubit = make(grant: grant);

      await cubit.load();

      expect(cubit.state, const FamilyChecklistsRefused());
      expect(grant.mayAsk, isFalse);
      expect(grant.serverMessage, 'No.');
    });

    test('a grant already refused asks nothing', () async {
      final cubit = make(grant: DataGatewaySearchGrant()..refuse(null));

      await cubit.load();

      expect(cubit.state, const FamilyChecklistsRefused());
      expect(remote.calls, isEmpty);
    });
  });

  group('showMore', () {
    test('asks for the next page, 20 rows on each time', () async {
      final cubit = await loaded([
        _page('catan', ['1'], name: 'Catan', hasMore: true),
      ]);
      remote.onFetchFamilyPage = (_, _, offset) async => _page(
        'catan',
        ['$offset'],
        hasMore: offset < 40,
      );

      await cubit.showMore('catan');
      expect(paging(cubit, 'catan'), FamilyPaging.more);
      await cubit.showMore('catan');

      expect(remote.calls.skip(1), [
        'fetchFamilyPage(bgg/catan, 20)',
        'fetchFamilyPage(bgg/catan, 40)',
      ]);
      expect(rows(cubit, 'catan'), ['1', '20', '40']);
      expect(paging(cubit, 'catan'), FamilyPaging.complete);
      // The first answer's name stays: a page names none.
      expect(ready(cubit).families.single.name, 'Catan');
    });

    test('is loading while the page is out, and takes one press', () async {
      final cubit = await loaded([
        _page('catan', ['1'], hasMore: true),
      ]);
      final answer = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => answer.future;

      final more = cubit.showMore('catan');
      expect(paging(cubit, 'catan'), FamilyPaging.loading);
      await cubit.showMore('catan');
      expect(remote.calls, hasLength(2));

      answer.complete(_page('catan', ['2']));
      await more;
      expect(rows(cubit, 'catan'), ['1', '2']);
    });

    test('asks nothing of a family read to its end', () async {
      final cubit = await loaded([
        _page('catan', ['1']),
      ]);

      await cubit.showMore('catan');
      await cubit.showMore('no-such-family');

      expect(remote.calls, hasLength(1));
    });

    test('a failed page keeps the rows and the ticks, and is asked for '
        'again', () async {
      final cubit = await loaded([
        _page('catan', ['1'], hasMore: true),
      ]);
      cubit.toggle('1');
      remote.onFetchFamilyPage = (_, _, _) async => throw unreachable();

      await cubit.showMore('catan');

      expect(paging(cubit, 'catan'), FamilyPaging.failed);
      expect(rows(cubit, 'catan'), ['1']);
      expect(ticked(cubit), ['1']);

      remote.onFetchFamilyPage = (_, _, _) async => _page('catan', ['2']);
      await cubit.showMore('catan');

      expect(remote.calls.skip(1), [
        'fetchFamilyPage(bgg/catan, 20)',
        'fetchFamilyPage(bgg/catan, 20)',
      ]);
      expect(rows(cubit, 'catan'), ['1', '2']);
      expect(ticked(cubit), ['1']);
    });

    test('a page with no hasMore keeps its rows, and the same offset is asked '
        'for again', () async {
      final cubit = await loaded([
        _page('catan', ['1'], hasMore: true),
      ]);
      remote.onFetchFamilyPage = (_, _, _) async =>
          _page('catan', ['2'], hasMore: null);

      await cubit.showMore('catan');
      expect(rows(cubit, 'catan'), ['1', '2']);
      expect(paging(cubit, 'catan'), FamilyPaging.failed);

      remote.onFetchFamilyPage = (_, _, _) async => _page('catan', ['2', '3']);
      await cubit.showMore('catan');

      expect(remote.calls.last, 'fetchFamilyPage(bgg/catan, 20)');
      expect(rows(cubit, 'catan'), ['1', '2', '3']);
      expect(paging(cubit, 'catan'), FamilyPaging.complete);
    });

    test('a first page with no hasMore is asked for again', () async {
      final cubit = await loaded([
        _page('catan', [], hasMore: null),
      ]);
      remote.onFetchFamilyPage = (_, _, _) async => _page('catan', ['1']);

      await cubit.showMore('catan');

      expect(remote.calls.last, 'fetchFamilyPage(bgg/catan, 0)');
      expect(rows(cubit, 'catan'), ['1']);
    });

    test('rows already listed are dropped, the searched game never listed, and '
        'new rows are unticked', () async {
      final cubit = await loaded([
        _page('catan', ['1', '2'], hasMore: true),
      ]);
      cubit.setAll('catan', ticked: true);
      // Paged by the family's id, the server lists the searched game too.
      remote.onFetchFamilyPage = (_, _, _) async =>
          _page('catan', ['2', 'searched', '3', '3']);

      await cubit.showMore('catan');

      expect(rows(cubit, 'catan'), ['1', '2', '3']);
      expect(ticked(cubit), ['1', '2']);
    });

    test('a listed game a page says the server holds by now is marked in every '
        'family, in its place, and loses its tick', () async {
      final cubit = await loaded([
        _page('a', ['1', '2', '3']),
        _page('b', ['2', '4'], hasMore: true),
      ]);
      cubit
        ..setAll('a', ticked: true)
        ..setAll('b', ticked: true);
      // Cut short, so the same page is asked for again.
      remote.onFetchFamilyPage = (_, _, _) async =>
          _page('b', ['5'], hasMore: null);
      await cubit.showMore('b');
      cubit.toggle('5');

      remote.onFetchFamilyPage = (_, _, _) async =>
          _page('b', ['5', '1', '6'], held: {'5', '1'});
      await cubit.showMore('b');

      expect(rows(cubit, 'a'), ['1', '2', '3']);
      expect(rows(cubit, 'b'), ['2', '4', '5', '1', '6']);
      expect(held(cubit, 'a'), ['1']);
      expect(held(cubit, 'b'), ['5', '1']);
      expect(ready(cubit).ticked, {'2', '3', '4'});
      expect(ticked(cubit), ['2', '3', '4']);
    });

    test('a 403 is recorded on the grant', () async {
      final grant = DataGatewaySearchGrant();
      remote
        ..onFetchFamilies = ((_, _) async => _families([
          _page('catan', ['1'], hasMore: true),
        ]))
        ..onFetchFamilyPage = ((_, _, _) async =>
            throw const GamesForbiddenException('403'));
      final cubit = make(grant: grant);
      await cubit.load();

      await cubit.showMore('catan');

      expect(cubit.state, const FamilyChecklistsRefused());
      expect(grant.mayAsk, isFalse);
    });

    test(
      'a page that answers once another was refused changes nothing',
      () async {
        final cubit = await loaded([
          _page('a', ['1'], hasMore: true),
          _page('b', ['2'], hasMore: true),
        ]);
        final held = Completer<GameFamilyPage>();
        remote.onFetchFamilyPage = (_, family, _) => family == 'a'
            ? held.future
            : Future.error(const GamesForbiddenException('403'));

        final first = cubit.showMore('a');
        await cubit.showMore('b');
        held.complete(_page('a', ['3']));
        await first;

        expect(cubit.state, const FamilyChecklistsRefused());
      },
    );

    for (final (name, end)
        in <(String, void Function(Completer<GameFamilyPage>))>[
          (
            'answers',
            (page) => page.complete(_page('a', ['3'], hasMore: true)),
          ),
          ('fails', (page) => page.completeError(unreachable())),
        ]) {
      test('a page that $name once the families were read again changes '
          'nothing', () async {
        final cubit = await loaded([
          _page('a', ['1'], hasMore: true),
        ]);
        final held = Completer<GameFamilyPage>();
        remote.onFetchFamilyPage = (_, _, _) => held.future;
        final page = cubit.showMore('a');

        // The family is gone from the new answer.
        remote.onFetchFamilies = (_, _) async => _families([
          _page('b', ['2']),
        ]);
        await cubit.load();
        final reloaded = cubit.state;
        end(held);
        await page;

        expect(cubit.state, reloaded);
        expect(rows(cubit, 'b'), ['2']);
      });
    }

    test('a page out through a reload leaves the same family its first '
        'page', () async {
      final cubit = await loaded([
        _page('a', ['1'], hasMore: true),
      ]);
      final held = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => held.future;
      final page = cubit.showMore('a');
      await cubit.load();
      held.complete(_page('a', ['3'], hasMore: true));
      await page;

      expect(rows(cubit, 'a'), ['1']);
      remote.onFetchFamilyPage = (_, _, _) async => _page('a', ['3']);
      await cubit.showMore('a');
      expect(remote.calls.last, 'fetchFamilyPage(bgg/a, 20)');
      expect(rows(cubit, 'a'), ['1', '3']);
    });
  });

  group('ticks', () {
    test('a game the server holds is never ticked', () async {
      final cubit = await loaded([
        _page('catan', ['1', '2'], held: {'1'}),
      ]);
      final games = ready(cubit).families.single.games;

      expect(games.map(cubit.isTickable), [false, true]);
      cubit.toggle('1');
      expect(ticked(cubit), isEmpty);
      cubit.setAll('catan', ticked: true);
      expect(ticked(cubit), ['2']);
      expect(ready(cubit).ticked, {'2'});
    });

    test('toggle ticks and unticks a listed game, and no other', () async {
      final cubit = await loaded([
        _page('catan', ['1', '2']),
      ]);

      cubit
        ..toggle('2')
        ..toggle('9');
      expect(ready(cubit).ticked, {'2'});

      cubit.toggle('2');
      expect(ready(cubit).ticked, isEmpty);
    });

    test('a game in two families has one tick', () async {
      final cubit = await loaded([
        _page('a', ['1', '2']),
        _page('b', ['2', '3']),
      ]);
      expect(rows(cubit, 'a'), ['1', '2']);
      expect(rows(cubit, 'b'), ['2', '3']);

      cubit.toggle('2');
      expect(ticked(cubit), ['2']);

      cubit.setAll('b', ticked: true);
      expect(ticked(cubit), ['2', '3']);

      // Unticking one family's games unticks the one it shares.
      cubit
        ..setAll('a', ticked: true)
        ..setAll('b', ticked: false);
      expect(ticked(cubit), ['1']);
    });

    test('the ticked games come once each, in the order listed', () async {
      final cubit = await loaded([
        _page('a', ['1', '2']),
        _page('b', ['3', '1']),
      ]);

      cubit
        ..toggle('3')
        ..toggle('2')
        ..toggle('1');

      expect(ticked(cubit), ['1', '2', '3']);
      expect(cubit.tickedGames.first.title, 'Hit 1');
    });
  });

  group('hideExpansions', () {
    test('leaves them out, and answers the ticked ones once', () async {
      final cubit = await loaded([
        _page('a', ['1', '2', '3']),
        _page('b', ['2', '4']),
      ]);
      cubit
        ..toggle('2')
        ..toggle('3');

      expect(cubit.hideExpansions({'2', '4'}), {'2'});

      expect(rows(cubit, 'a'), ['1', '3']);
      expect(rows(cubit, 'b'), isEmpty);
      expect(ticked(cubit), ['3']);
      expect(cubit.hideExpansions({'2', '4'}), isEmpty);
    });

    test(
      'before the families are read, on a later page and on a reload',
      () async {
        final answer = Completer<GameFamilies>();
        remote.onFetchFamilies = (_, _) => answer.future;
        final cubit = make();
        final load = cubit.load();

        expect(cubit.hideExpansions({'2', '5'}), isEmpty);
        answer.complete(
          _families([
            _page('a', ['1', '2'], hasMore: true),
          ]),
        );
        await load;
        expect(rows(cubit, 'a'), ['1']);

        remote.onFetchFamilyPage = (_, _, _) async => _page('a', ['5', '6']);
        await cubit.showMore('a');
        expect(rows(cubit, 'a'), ['1', '6']);

        remote.onFetchFamilies = (_, _) async => _families([
          _page('a', ['2', '5', '7']),
        ]);
        await cubit.load();
        expect(rows(cubit, 'a'), ['7']);
      },
    );
  });

  group('closed while a read is out, nothing is emitted or thrown', () {
    for (final (name, answer) in <(String, void Function(Completer<Object>))>[
      (
        'answered',
        (held) => held.complete(const GameFamilies()),
      ),
      ('failed', (held) => held.completeError(unreachable())),
      (
        'refused',
        (held) => held.completeError(const GamesForbiddenException('403')),
      ),
    ]) {
      test('the first read $name', () async {
        final held = Completer<Object>();
        remote.onFetchFamilies = (_, _) async =>
            await held.future as GameFamilies;
        final cubit = make();
        final states = <FamilyChecklistsState>[];
        final subscription = cubit.stream.listen(states.add);
        final load = cubit.load();

        await cubit.close();
        answer(held);
        await load;
        await subscription.cancel();

        expect(states, isEmpty);
      });
    }

    test('a page', () async {
      final cubit = await loaded([
        _page('a', ['1'], hasMore: true),
        _page('b', ['2'], hasMore: true),
      ]);
      final answered = Completer<GameFamilyPage>();
      final failed = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, family, _) =>
          family == 'a' ? answered.future : failed.future;
      final pages = [cubit.showMore('a'), cubit.showMore('b')];
      final last = cubit.state;

      await cubit.close();
      answered.complete(_page('a', ['3']));
      failed.completeError(unreachable());
      await Future.wait(pages);

      expect(cubit.state, last);
    });

    test('and every method then does nothing', () async {
      final cubit = await loaded([
        _page('a', ['1'], hasMore: true),
      ]);
      cubit.toggle('1');
      final last = cubit.state;
      await cubit.close();

      await cubit.load();
      await cubit.showMore('a');
      cubit
        ..toggle('1')
        ..setAll('a', ticked: false);
      expect(cubit.hideExpansions({'1'}), isEmpty);

      expect(cubit.state, last);
      expect(remote.calls, hasLength(1));
    });
  });
}
