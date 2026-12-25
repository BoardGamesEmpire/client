import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/home/added_shelf_state.dart';
import 'package:game_catalog/src/home/collection_shelf_cubit.dart';
import 'package:models/domain.dart';

import '../support/fake_game_pool.dart';

/// A shelf the user added that reads the collection (#1481).
void main() {
  late FakeOwnGames own;

  setUp(() => own = FakeOwnGames());
  tearDown(() => own.close());

  CollectionShelfCubit cubit(
    HomeShelfSource source, {
    int count = HomeShelfSettings.defaultCount,
    int? players,
    Stream<bool>? confirmed,
    Stream<String>? gone,
    Set<String>? goneIds,
  }) {
    final made = CollectionShelfCubit(
      collection: own,
      settings: HomeShelfSettings(
        source: source,
        count: count,
        players: players,
      ),
      confirmed: confirmed,
      gone: gone,
      goneIds: goneIds,
      random: Random(1),
    );
    addTearDown(made.close);
    return made;
  }

  Future<void> holds(List<GameCollectionListItem> items) async {
    own.emit(items);
    await pumpEventQueue();
  }

  List<String> ids(CollectionShelfCubit cubit) => [
    for (final game in (cubit.state as AddedShelfReady).games) game.id,
  ];

  int draw(CollectionShelfCubit cubit) => (cubit.state as AddedShelfReady).draw;

  AddedShelfEmptyReason reason(CollectionShelfCubit cubit) =>
      (cubit.state as AddedShelfEmpty).reason;

  List<GameCollectionListItem> games(int count) => [
    for (var n = 0; n < count; n++) ownItem('g-$n'),
  ];

  const sources = [
    HomeShelfSource.collectionRecent,
    HomeShelfSource.collectionRandom,
    HomeShelfSource.collectionUnrated,
    HomeShelfSource.collectionTopRated,
  ];

  group('before an answer', () {
    test('it is loading', () async {
      final made = cubit(HomeShelfSource.collectionRecent);
      await pumpEventQueue();

      expect(made.state, const AddedShelfLoading());
    });

    test('a confirmation alone says nothing', () async {
      final made = cubit(
        HomeShelfSource.collectionRecent,
        confirmed: Stream.value(true),
      );
      await pumpEventQueue();

      expect(made.state, const AddedShelfLoading());
    });
  });

  group('an empty collection', () {
    for (final source in sources) {
      test('is not synced until a sync is confirmed, for '
          '${source.wire}', () async {
        final confirmed = StreamController<bool>();
        addTearDown(confirmed.close);
        final made = cubit(source, confirmed: confirmed.stream);
        await holds(const []);
        expect(reason(made), AddedShelfEmptyReason.notSynced);

        confirmed.add(false);
        await pumpEventQueue();
        expect(reason(made), AddedShelfEmptyReason.notSynced);

        confirmed.add(true);
        await pumpEventQueue();
        expect(reason(made), AddedShelfEmptyReason.noGames);
      });
    }

    test('is empty at once with nothing to confirm it', () async {
      final made = cubit(HomeShelfSource.collectionUnrated);
      await holds(const []);

      expect(reason(made), AddedShelfEmptyReason.noGames);
    });

    test('a confirmation before the answer counts', () async {
      final made = cubit(
        HomeShelfSource.collectionRecent,
        confirmed: Stream.value(true),
      );
      await pumpEventQueue();

      await holds(const []);

      expect(reason(made), AddedShelfEmptyReason.noGames);
    });

    test('entries that own nothing are an empty collection', () async {
      final made = cubit(HomeShelfSource.collectionUnrated);

      await holds([ownItem('a', quantity: 0)]);

      expect(reason(made), AddedShelfEmptyReason.noGames);
    });

    test('a confirmation stream that fails leaves it not synced', () async {
      final made = cubit(
        HomeShelfSource.collectionRecent,
        confirmed: Stream.error(StateError('no flag')),
      );
      await holds(const []);

      expect(reason(made), AddedShelfEmptyReason.notSynced);
    });
  });

  group('owned games, none for the shelf', () {
    test('nothing fits', () async {
      final made = cubit(HomeShelfSource.collectionRandom, players: 4);

      await holds([ownItem('a', minPlayers: 2, maxPlayers: 2)]);

      expect(reason(made), AddedShelfEmptyReason.nothingFits);
    });

    test('all rated', () async {
      final made = cubit(HomeShelfSource.collectionUnrated);

      await holds([ownItem('a', rating: 5)]);

      expect(reason(made), AddedShelfEmptyReason.allRated);
    });

    test('none rated', () async {
      final made = cubit(HomeShelfSource.collectionTopRated);

      await holds([ownItem('a')]);

      expect(reason(made), AddedShelfEmptyReason.noneRated);
    });
  });

  group('before a sync has landed', () {
    for (final (source, players, items, after) in [
      (
        HomeShelfSource.collectionRandom,
        4,
        [ownItem('a', minPlayers: 2, maxPlayers: 2)],
        AddedShelfEmptyReason.nothingFits,
      ),
      (
        HomeShelfSource.collectionUnrated,
        null,
        [ownItem('a', rating: 5)],
        AddedShelfEmptyReason.allRated,
      ),
      (
        HomeShelfSource.collectionTopRated,
        null,
        [ownItem('a')],
        AddedShelfEmptyReason.noneRated,
      ),
    ]) {
      test('${source.wire} with nothing to show among the games here says it '
          'is not synced', () async {
        final confirmed = StreamController<bool>();
        addTearDown(confirmed.close);
        final made = cubit(
          source,
          players: players,
          confirmed: confirmed.stream,
        );

        await holds(items);
        expect(reason(made), AddedShelfEmptyReason.notSynced);

        confirmed.add(true);
        await pumpEventQueue();
        expect(reason(made), after);
      });
    }

    test('games there are to show are shown', () async {
      final made = cubit(
        HomeShelfSource.collectionUnrated,
        confirmed: Stream.value(false),
      );

      await holds(games(2));

      expect(ids(made), hasLength(2));
    });
  });

  group('a list', () {
    test('shows the first of its games, up to the count', () async {
      final made = cubit(HomeShelfSource.collectionRecent, count: 5);

      await holds([
        for (var n = 1; n <= 8; n++) ownItem('g-$n', addedOn: n),
      ]);

      expect(ids(made), ['g-8', 'g-7', 'g-6', 'g-5', 'g-4']);
      expect(draw(made), 1);
    });

    test('rating a shown game takes it off unrated at once, and the next '
        'fills its place', () async {
      final made = cubit(HomeShelfSource.collectionUnrated, count: 5);
      final items = [
        for (var n = 1; n <= 6; n++) ownItem('g-$n', addedOn: n),
      ];
      await holds(items);
      expect(ids(made), ['g-6', 'g-5', 'g-4', 'g-3', 'g-2']);

      await holds([
        for (final item in items)
          if (item.gameId == 'g-5')
            ownItem('g-5', addedOn: 5, rating: 8)
          else
            item,
      ]);

      expect(ids(made), ['g-6', 'g-4', 'g-3', 'g-2', 'g-1']);
      expect(draw(made), 1);
    });

    test('a new rating moves a game up top rated at once', () async {
      final made = cubit(HomeShelfSource.collectionTopRated);
      await holds([ownItem('a', rating: 8), ownItem('b', rating: 4)]);
      expect(ids(made), ['a', 'b']);

      await holds([ownItem('a', rating: 8), ownItem('b', rating: 9)]);

      expect(ids(made), ['b', 'a']);
    });

    test('reshuffling it does nothing', () async {
      final made = cubit(HomeShelfSource.collectionRecent);
      await holds(games(5));
      final shown = made.state;

      made.reshuffle();
      await pumpEventQueue();

      expect(made.state, same(shown));
    });
  });

  group('a random draw', () {
    test('is shuffled, and holds the count', () async {
      final made = cubit(HomeShelfSource.collectionRandom, count: 5);

      await holds(games(20));

      expect(ids(made), hasLength(5));
      expect(ids(made).toSet(), hasLength(5));
      expect(ids(made), isNot(['g-0', 'g-1', 'g-2', 'g-3', 'g-4']));
      expect(draw(made), 1);
    });

    test('keeps its games and its draw when another game is added', () async {
      final made = cubit(HomeShelfSource.collectionRandom, count: 5);
      await holds(games(20));
      final drawn = ids(made);

      await holds([...games(20), ownItem('new')]);

      expect(ids(made), drawn);
      expect(draw(made), 1);
    });

    test('is not topped up when it holds fewer than the count', () async {
      final made = cubit(HomeShelfSource.collectionRandom);
      await holds(games(3));
      final drawn = ids(made);

      await holds(games(5));

      expect(ids(made), drawn);
      expect(draw(made), 1);
    });

    group('during the first sync', () {
      late StreamController<bool> confirmed;

      setUp(() => confirmed = StreamController<bool>()..add(false));
      tearDown(() => confirmed.close());

      Future<void> landed() async {
        confirmed.add(true);
        await pumpEventQueue();
      }

      test('fills up as pages land, keeping the games up and its '
          'draw', () async {
        final made = cubit(
          HomeShelfSource.collectionRandom,
          count: 5,
          confirmed: confirmed.stream,
        );
        await holds(games(2));
        final first = ids(made);

        await holds(games(4));
        final second = ids(made);
        expect(second, hasLength(4));
        expect(second.take(2), first);

        await holds(games(20));
        expect(ids(made), hasLength(5));
        expect(ids(made).toSet(), hasLength(5));
        expect(ids(made).take(4), second);
        expect(draw(made), 1);
      });

      test('a last page heard after the confirmation still fills it, and '
          'nothing after that does', () async {
        final made = cubit(
          HomeShelfSource.collectionRandom,
          confirmed: confirmed.stream,
        );
        await holds(games(2));
        await landed();
        expect(ids(made), hasLength(2));

        await holds(games(6));
        final filled = ids(made);
        expect(filled, hasLength(6));

        await holds(games(8));
        expect(ids(made), filled);
        expect(draw(made), 1);
      });

      test('a full one is left alone', () async {
        final made = cubit(
          HomeShelfSource.collectionRandom,
          count: 5,
          confirmed: confirmed.stream,
        );
        await holds(games(5));
        final drawn = ids(made);

        await holds(games(20));
        await landed();

        expect(ids(made), drawn);
      });
    });

    test('is not topped up on a device an earlier sync reached', () async {
      final made = cubit(
        HomeShelfSource.collectionRandom,
        confirmed: Stream.value(true),
      );
      await holds(games(3));
      final drawn = ids(made);

      await holds(games(5));

      expect(ids(made), drawn);
    });

    test('drops a game that no longer fits, without redrawing', () async {
      final made = cubit(
        HomeShelfSource.collectionRandom,
        count: 5,
        players: 4,
      );
      GameCollectionListItem four(int n, {int max = 4}) =>
          ownItem('g-$n', minPlayers: 2, maxPlayers: max);
      await holds([for (var n = 0; n < 20; n++) four(n)]);
      final drawn = ids(made);
      final dropped = drawn[2];

      await holds([
        for (var n = 0; n < 20; n++) four(n, max: 'g-$n' == dropped ? 2 : 4),
      ]);

      expect(ids(made), [...drawn]..remove(dropped));
      expect(draw(made), 1);

      // And it does not come back into this draw.
      await holds([for (var n = 0; n < 20; n++) four(n)]);
      expect(ids(made), [...drawn]..remove(dropped));
    });

    test('drops a game removed from the collection', () async {
      final made = cubit(HomeShelfSource.collectionRandom);
      await holds(games(4));
      final drawn = ids(made);

      await holds([
        for (final item in games(4))
          if (item.gameId != drawn.first) item,
      ]);

      expect(ids(made), drawn.skip(1));
      expect(draw(made), 1);
    });

    test('shows the new name of a game it keeps', () async {
      final made = cubit(HomeShelfSource.collectionRandom);
      await holds([ownItem('a', title: 'Old')]);

      await holds([ownItem('a', title: 'New')]);

      expect((made.state as AddedShelfReady).games.single.title, 'New');
    });

    test('draws when it goes from empty to filled', () async {
      final made = cubit(HomeShelfSource.collectionRandom);
      await holds(const []);

      await holds(games(3));
      expect(ids(made), unorderedEquals(['g-0', 'g-1', 'g-2']));
      expect(draw(made), 1);

      await holds(const []);
      await holds(games(3));
      expect(draw(made), 2);
    });

    test('reshuffling draws again, at once, saying nothing of being '
        'offline', () async {
      final made = cubit(HomeShelfSource.collectionRandom, count: 5);
      await holds(games(20));
      final drawn = ids(made);
      final states = <AddedShelfState>[];
      made.stream.listen(states.add);

      made.reshuffle();
      await pumpEventQueue();

      expect(ids(made), hasLength(5));
      expect(ids(made), isNot(drawn));
      expect(draw(made), 2);
      expect(states, hasLength(1));
      final rows = made.state as AddedShelfReady;
      expect(rows.drawing, isFalse);
      expect(rows.offlineKept, 0);
    });

    test('uncovering leaves it as it was', () async {
      final made = cubit(HomeShelfSource.collectionRandom);
      await holds(games(3));
      final shown = made.state;

      made.uncovered();
      await pumpEventQueue();

      expect(made.state, same(shown));
      expect(own.watches, 1);
    });
  });

  group('a stream error', () {
    test('with rows up keeps them', () async {
      final made = cubit(HomeShelfSource.collectionRecent);
      await holds(games(2));

      own.fail();
      await pumpEventQueue();

      expect(ids(made), ['g-0', 'g-1']);
    });

    test('with nothing answered yet is a failure', () async {
      final made = cubit(HomeShelfSource.collectionRecent);

      own.fail();
      await pumpEventQueue();

      expect(made.state, const AddedShelfFailed());
    });

    test('with an empty answer up is a failure, which a confirmation does '
        'not undo', () async {
      final confirmed = StreamController<bool>();
      addTearDown(confirmed.close);
      final made = cubit(
        HomeShelfSource.collectionRecent,
        confirmed: confirmed.stream,
      );
      await holds(const []);

      own.fail();
      await pumpEventQueue();
      confirmed.add(true);
      await pumpEventQueue();

      expect(made.state, const AddedShelfFailed());
    });

    test('an answer after it is shown', () async {
      final made = cubit(HomeShelfSource.collectionRecent);
      own.fail();
      await pumpEventQueue();

      await holds(games(2));

      expect(ids(made), ['g-0', 'g-1']);
    });

    test('a stream that closes before answering is a failure', () async {
      final made = cubit(HomeShelfSource.collectionRecent);

      await own.close();
      await pumpEventQueue();

      expect(made.state, const AddedShelfFailed());
    });

    test('one that closes after answering changes nothing', () async {
      final made = cubit(HomeShelfSource.collectionRecent);
      await holds(games(2));

      await own.close();
      await pumpEventQueue();

      expect(ids(made), ['g-0', 'g-1']);
    });
  });

  group('retry', () {
    const dwell = AddedShelfCubit.retryDwell;
    final justUnder = dwell - const Duration(milliseconds: 1);

    /// A cubit that has failed, under the test's fake clock.
    Future<(CollectionShelfCubit, List<AddedShelfState>)> failed(
      WidgetTester tester,
    ) async {
      final made = CollectionShelfCubit(
        collection: own,
        settings: const HomeShelfSettings(
          source: HomeShelfSource.collectionRecent,
        ),
      );
      addTearDown(() => unawaited(made.close()));
      own.fail();
      await tester.pump();
      expect(made.state, const AddedShelfFailed());
      final states = <AddedShelfState>[];
      made.stream.listen(states.add);
      return (made, states);
    }

    testWidgets('listens again, and holds that it is retrying', (tester) async {
      final (made, states) = await failed(tester);

      made
        ..retry()
        ..retry();
      await tester.pump();
      expect(own.watches, 2);
      own.emit(games(1));
      await tester.pump(justUnder);
      expect(states, [const AddedShelfFailed(retrying: true)]);

      await tester.pump(const Duration(milliseconds: 1));
      expect(ids(made), ['g-0']);
      expect(states, hasLength(2));
    });

    testWidgets('that fails again says so after the dwell', (tester) async {
      final (made, states) = await failed(tester);

      made.retry();
      own.fail();
      await tester.pump(justUnder);
      expect(states, [const AddedShelfFailed(retrying: true)]);

      await tester.pump(const Duration(milliseconds: 1));
      expect(states, [
        const AddedShelfFailed(retrying: true),
        const AddedShelfFailed(),
      ]);
    });

    testWidgets('with no answer by the end of the dwell is still retrying', (
      tester,
    ) async {
      final (made, states) = await failed(tester);

      made.retry();
      await tester.pump(dwell);
      expect(states, [const AddedShelfFailed(retrying: true)]);

      own.emit(games(1));
      await tester.pump();
      expect(ids(made), ['g-0']);
    });
  });

  group('a game found gone', () {
    late StreamController<String> gone;

    setUp(() => gone = StreamController<String>.broadcast());
    tearDown(() => gone.close());

    Future<void> goes(String id) async {
      gone.add(id);
      await pumpEventQueue();
    }

    for (final source in [
      HomeShelfSource.collectionRecent,
      HomeShelfSource.collectionUnrated,
      HomeShelfSource.collectionTopRated,
    ]) {
      test('lets the next game fill its place, for ${source.wire}', () async {
        final made = cubit(source, count: 5, gone: gone.stream);
        // Newest, unrated or highest rated in this order: g-1 first.
        final items = [
          for (var n = 1; n <= 7; n++)
            ownItem(
              'g-$n',
              addedOn: 10 - n,
              rating: source == HomeShelfSource.collectionTopRated
                  ? 10 - n
                  : null,
            ),
        ];
        await holds(items);
        expect(ids(made), ['g-1', 'g-2', 'g-3', 'g-4', 'g-5']);

        await goes('g-2');
        expect(ids(made), ['g-1', 'g-3', 'g-4', 'g-5', 'g-6']);

        // It stays down.
        await holds(items);
        expect(ids(made), ['g-1', 'g-3', 'g-4', 'g-5', 'g-6']);
      });
    }

    test('a random shelf only drops it', () async {
      final made = cubit(
        HomeShelfSource.collectionRandom,
        count: 5,
        gone: gone.stream,
      );
      await holds(games(20));
      final drawn = ids(made);

      await goes(drawn[1]);

      expect(ids(made), [...drawn]..removeAt(1));
      expect(draw(made), 1);

      await holds(games(20));
      expect(ids(made), [...drawn]..removeAt(1));
    });

    test("a random shelf's last game has it draw from what is left", () async {
      final made = cubit(
        HomeShelfSource.collectionRandom,
        count: 5,
        gone: gone.stream,
      );
      await holds(games(7));
      final drawn = ids(made);

      for (final id in drawn) {
        await goes(id);
      }

      expect(
        ids(made),
        unorderedEquals(
          [for (var n = 0; n < 7; n++) 'g-$n']..removeWhere(drawn.contains),
        ),
      );
      expect(draw(made), 2);
    });

    test('one that takes over from another leaves out what that one was told '
        'of', () async {
      final goneIds = <String>{};
      final first = cubit(
        HomeShelfSource.collectionRecent,
        gone: gone.stream,
        goneIds: goneIds,
      );
      await holds(games(2));
      gone.add('g-0');
      await pumpEventQueue();
      expect(ids(first), ['g-1']);
      await first.close();

      final second = cubit(
        HomeShelfSource.collectionRecent,
        count: 5,
        gone: gone.stream,
        goneIds: goneIds,
      );
      await holds(games(2));

      expect(ids(second), ['g-1']);
    });

    test('gone before the answer, it is never shown', () async {
      final made = cubit(HomeShelfSource.collectionRecent, gone: gone.stream);
      await goes('g-0');

      await holds(games(2));

      expect(ids(made), ['g-1']);
    });

    for (final (source, items, left) in [
      (
        HomeShelfSource.collectionRecent,
        [ownItem('a')],
        AddedShelfEmptyReason.noGames,
      ),
      (
        HomeShelfSource.collectionRandom,
        [ownItem('a', minPlayers: 4, maxPlayers: 4), ownItem('b')],
        AddedShelfEmptyReason.nothingFits,
      ),
      (
        HomeShelfSource.collectionUnrated,
        [ownItem('a'), ownItem('b', rating: 3)],
        AddedShelfEmptyReason.allRated,
      ),
      (
        HomeShelfSource.collectionTopRated,
        [ownItem('a', rating: 3), ownItem('b')],
        AddedShelfEmptyReason.noneRated,
      ),
    ]) {
      test(
        'with nothing left, ${source.wire} says why from the rest',
        () async {
          final made = cubit(
            source,
            players: source == HomeShelfSource.collectionRandom ? 4 : null,
            gone: gone.stream,
          );
          await holds(items);

          await goes('a');

          expect(reason(made), left);
        },
      );
    }
  });

  test('nothing is emitted after close', () async {
    final confirmed = StreamController<bool>();
    final gone = StreamController<String>();
    addTearDown(confirmed.close);
    addTearDown(gone.close);
    final made = CollectionShelfCubit(
      collection: own,
      settings: const HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
      ),
      confirmed: confirmed.stream,
      gone: gone.stream,
    );
    await holds(games(2));

    final closing = made.close();
    own
      ..emit(games(3))
      ..fail();
    confirmed.add(true);
    gone.add('g-0');
    made
      ..reshuffle()
      ..retry()
      ..uncovered();
    await closing;
    await pumpEventQueue();

    expect(ids(made), unorderedEquals(['g-0', 'g-1']));
    expect(own.watches, 1);
  });
}
