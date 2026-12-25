import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/home/added_shelf_state.dart';
import 'package:game_catalog/src/home/server_shelf_cubit.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_connectivity.dart';
import '../support/fake_game_pool.dart';
import '../support/fake_games_remote.dart';

/// A shelf the user added that asks the server, for its random games or the
/// households' (#1481).
void main() {
  late FakeConnectivity connectivity;

  /// How many reads have been asked for.
  late int reads;

  /// What the next read answers.
  late Future<List<GameSummary>> Function() onRead;

  Future<List<GameSummary>> read() {
    reads++;
    return onRead();
  }

  /// A read that answers with [ids].
  Future<List<GameSummary>> Function() sends(List<String> ids) =>
      () async => [for (final id in ids) summary(id)];

  Future<List<GameSummary>> Function() throws(Object error) =>
      () async => Error.throwWithStackTrace(error, StackTrace.current);

  const forbidden = GamesForbiddenException('no', statusCode: 403);
  const householdForbidden = HouseholdRemotePermanentException(
    'no',
    statusCode: 403,
  );

  setUp(() {
    connectivity = FakeConnectivity();
    reads = 0;
    onRead = sends(['g-1', 'g-2']);
  });

  tearDown(() => connectivity.close());

  ServerShelfCubit cubit({Stream<String>? gone, Set<String>? goneIds}) {
    final made = ServerShelfCubit(
      read: read,
      connectivity: connectivity,
      gone: gone,
      goneIds: goneIds,
    );
    addTearDown(made.close);
    return made;
  }

  Future<ServerShelfCubit> landed({Stream<String>? gone}) async {
    final made = cubit(gone: gone);
    await pumpEventQueue();
    return made;
  }

  List<AddedShelfState> record(ServerShelfCubit cubit) {
    final states = <AddedShelfState>[];
    cubit.stream.listen(states.add);
    return states;
  }

  List<String> ids(ServerShelfCubit cubit) => [
    for (final game in (cubit.state as AddedShelfReady).games) game.id,
  ];

  AddedShelfReady rows(ServerShelfCubit cubit) =>
      cubit.state as AddedShelfReady;

  Future<void> goes(ConnectivityState next) async {
    connectivity.change(next);
    await pumpEventQueue();
  }

  group('the first read', () {
    test('is loading until it answers, then holds its games', () async {
      final made = cubit();
      expect(made.state, const AddedShelfLoading());

      await pumpEventQueue();

      expect(reads, 1);
      expect(ids(made), ['g-1', 'g-2']);
      expect(rows(made).draw, 1);
    });

    test('shows a game once', () async {
      onRead = sends(['g-1', 'g-1', 'g-2']);

      expect(ids(await landed()), ['g-1', 'g-2']);
    });

    test('with no connectivity service reads as connected', () async {
      final made = ServerShelfCubit(read: read, connectivity: null);
      addTearDown(made.close);
      await pumpEventQueue();

      expect(reads, 1);
    });

    test('an empty answer is no games', () async {
      onRead = sends([]);

      expect(
        (await landed()).state,
        const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
      );
    });

    for (final (what, error) in [
      ("the games API's refusal", forbidden),
      ("a household 403 carrying the API's envelope", householdForbidden),
    ]) {
      test('$what is refused', () async {
        onRead = throws(error);

        expect((await landed()).state, const AddedShelfRefused());
      });
    }

    for (final (what, error) in [
      (
        'a household 403 without the envelope',
        const HouseholdRemoteTransientException('no', statusCode: 403),
      ),
      (
        'another permanent household failure',
        const HouseholdRemotePermanentException('bad', statusCode: 400),
      ),
      ('a lost connection', unreachable()),
      ('anything unforeseen', StateError('broken')),
    ]) {
      test('$what is a failure', () async {
        onRead = throws(error);

        expect((await landed()).state, const AddedShelfFailed());
      });
    }

    test('offline, it fails without a request', () async {
      connectivity.current = ConnectivityState.offline;

      expect((await landed()).state, const AddedShelfFailed());
      expect(reads, 0);
    });
  });

  group('reading again without rows', () {
    for (final (name, first, state) in [
      (
        'Failed',
        throws(StateError('broken')),
        const AddedShelfFailed() as AddedShelfState,
      ),
      (
        'Empty',
        sends([]),
        const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
      ),
      ('Refused', throws(forbidden), const AddedShelfRefused()),
    ]) {
      for (final how in ['reconnecting', 'uncovering']) {
        test('$how reads from $name, leaving it up until the answer '
            'lands', () async {
          onRead = first;
          final made = await landed();
          expect(made.state, state);
          if (how == 'reconnecting') await goes(ConnectivityState.offline);
          expect(made.state, state);
          final answer = Completer<List<GameSummary>>();
          onRead = () => answer.future;
          final states = record(made);

          if (how == 'reconnecting') {
            await goes(ConnectivityState.online);
          } else {
            made.uncovered();
            await pumpEventQueue();
          }
          expect(reads, 2);
          expect(states, isEmpty);

          answer.complete([summary('g-3')]);
          await pumpEventQueue();
          expect(ids(made), ['g-3']);
        });
      }
    }

    test('with rows up, neither reads', () async {
      final made = await landed();
      final states = record(made);

      made.uncovered();
      await goes(ConnectivityState.offline);
      await goes(ConnectivityState.online);

      expect(reads, 1);
      expect(states, isEmpty);
    });

    test('uncovering starts no second first read', () async {
      onRead = () => Completer<List<GameSummary>>().future;
      cubit().uncovered();
      await pumpEventQueue();

      expect(reads, 1);
    });

    test('reconnecting starts again a read the connection may have '
        'taken', () async {
      final lost = Completer<List<GameSummary>>();
      onRead = () => lost.future;
      final made = await landed();
      await goes(ConnectivityState.offline);
      onRead = sends(['g-3']);

      await goes(ConnectivityState.online);
      expect(reads, 2);
      expect(ids(made), ['g-3']);

      lost.completeError(unreachable());
      await pumpEventQueue();
      expect(ids(made), ['g-3']);
    });

    test('offline, uncovering fails without a request', () async {
      onRead = sends([]);
      final made = await landed();
      await goes(ConnectivityState.offline);

      made.uncovered();
      await pumpEventQueue();

      expect(made.state, const AddedShelfFailed());
      expect(reads, 1);
    });
  });

  group('reshuffle', () {
    test('keeps the rows up while it draws, then shows the new draw', () async {
      final made = await landed();
      final states = record(made);
      onRead = sends(['g-3']);

      made.reshuffle();
      await pumpEventQueue();

      expect(states, hasLength(2));
      final during = states.first as AddedShelfReady;
      expect(during.drawing, isTrue);
      expect(during.draw, 1);
      expect([for (final game in during.games) game.id], ['g-1', 'g-2']);
      expect(ids(made), ['g-3']);
      expect(rows(made).draw, 2);
      expect(rows(made).drawing, isFalse);
      expect(rows(made).offlineKept, 0);
    });

    test('offline, each press keeps the rows and is counted, without a '
        'request', () async {
      final made = await landed();
      await goes(ConnectivityState.offline);
      final states = record(made);

      made.reshuffle();
      await pumpEventQueue();
      made.reshuffle();
      await pumpEventQueue();

      expect(
        [
          for (final state in states.cast<AddedShelfReady>())
            (state.drawing, state.offlineKept, state.draw),
        ],
        [(true, 0, 1), (false, 1, 1), (true, 1, 1), (false, 2, 1)],
      );
      expect(reads, 1);

      // A connection puts the count back at once.
      await goes(ConnectivityState.online);
      expect(rows(made).offlineKept, 0);
      expect(reads, 1);
    });

    test('a failed press online keeps the rows and the count', () async {
      final made = await landed();
      onRead = throws(unreachable());

      made.reshuffle();
      await pumpEventQueue();

      expect(ids(made), ['g-1', 'g-2']);
      expect(rows(made).drawing, isFalse);
      expect(rows(made).offlineKept, 0);
    });

    test('reconnecting starts again a press whose read the connection may '
        'have taken', () async {
      final made = await landed();
      final lost = Completer<List<GameSummary>>();
      onRead = () => lost.future;
      made.reshuffle();
      await goes(ConnectivityState.offline);
      final answer = Completer<List<GameSummary>>();
      onRead = () => answer.future;

      await goes(ConnectivityState.online);

      expect(reads, 3);
      expect(rows(made).drawing, isTrue);
      answer.complete([summary('g-3')]);
      await pumpEventQueue();
      expect(ids(made), ['g-3']);
      expect(rows(made).drawing, isFalse);

      lost.completeError(unreachable());
      await pumpEventQueue();
      expect(ids(made), ['g-3']);
    });

    test('a landed draw puts the count back', () async {
      final made = await landed();
      await goes(ConnectivityState.offline);
      made.reshuffle();
      await pumpEventQueue();
      // Online again without the service having said so yet.
      connectivity.current = ConnectivityState.online;

      made.reshuffle();
      await pumpEventQueue();

      expect(rows(made).offlineKept, 0);
    });

    test('a refusal replaces the rows', () async {
      final made = await landed();
      onRead = throws(forbidden);

      made.reshuffle();
      await pumpEventQueue();

      expect(made.state, const AddedShelfRefused());
    });

    test('an answer of no games replaces the rows', () async {
      final made = await landed();
      onRead = sends([]);

      made.reshuffle();
      await pumpEventQueue();

      expect(
        made.state,
        const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
      );
    });

    test('a second press discards the first draw', () async {
      final made = await landed();
      final first = Completer<List<GameSummary>>();
      onRead = () => first.future;
      made.reshuffle();
      onRead = sends(['g-4']);
      made.reshuffle();
      await pumpEventQueue();

      first.complete([summary('g-3')]);
      await pumpEventQueue();

      expect(ids(made), ['g-4']);
      expect(rows(made).draw, 2);
    });

    test('with no rows up, does nothing', () async {
      onRead = sends([]);
      final made = await landed();

      made.reshuffle();
      await pumpEventQueue();

      expect(reads, 1);
    });
  });

  group('retry', () {
    const dwell = AddedShelfCubit.retryDwell;
    final justUnder = dwell - const Duration(milliseconds: 1);

    /// A cubit that has failed, under the test's fake clock.
    Future<(ServerShelfCubit, List<AddedShelfState>)> failed(
      WidgetTester tester,
    ) async {
      onRead = throws(unreachable());
      final made = ServerShelfCubit(read: read, connectivity: connectivity);
      addTearDown(() => unawaited(made.close()));
      await tester.pump();
      expect(made.state, const AddedShelfFailed());
      return (made, record(made));
    }

    test('the dwell is at least 300 ms', () {
      expect(dwell, greaterThanOrEqualTo(const Duration(milliseconds: 300)));
    });

    testWidgets('says it is retrying until the dwell is over, and ignores a '
        'second press', (tester) async {
      final (made, states) = await failed(tester);
      onRead = sends(['g-1']);

      made
        ..retry()
        ..retry();
      await tester.pump(justUnder);
      expect(reads, 2);
      expect(states, [const AddedShelfFailed(retrying: true)]);

      await tester.pump(const Duration(milliseconds: 1));
      expect(ids(made), ['g-1']);
      expect(states, hasLength(2));
    });

    testWidgets('that fails again says so', (tester) async {
      final (made, states) = await failed(tester);

      made.retry();
      await tester.pump(dwell);

      expect(states, [
        const AddedShelfFailed(retrying: true),
        const AddedShelfFailed(),
      ]);
    });

    testWidgets('offline, is held though the answer is known', (tester) async {
      final (made, states) = await failed(tester);
      connectivity.current = ConnectivityState.offline;

      made.retry();
      await tester.pump(justUnder);
      expect(states, [const AddedShelfFailed(retrying: true)]);

      await tester.pump(const Duration(milliseconds: 1));
      expect(states.last, const AddedShelfFailed());
      expect(reads, 1);
    });

    testWidgets('does nothing with rows up', (tester) async {
      final (made, _) = await failed(tester);
      onRead = sends(['g-1']);
      made.uncovered();
      await tester.pump();

      made.retry();
      await tester.pump();

      expect(reads, 2);
      expect(ids(made), ['g-1']);
    });
  });

  group('a game found gone', () {
    late StreamController<String> gone;

    setUp(() => gone = StreamController<String>.broadcast());
    tearDown(() => gone.close());

    Future<void> found(String id) async {
      gone.add(id);
      await pumpEventQueue();
    }

    test('comes down and stays down, keeping the draw', () async {
      final made = await landed(gone: gone.stream);

      await found('g-1');
      expect(ids(made), ['g-2']);
      expect(rows(made).draw, 1);
      expect(reads, 1);

      made.reshuffle();
      await pumpEventQueue();
      expect(ids(made), ['g-2']);
    });

    test('keeps what is said of a press', () async {
      onRead = sends(['g-1', 'g-2', 'g-3']);
      final made = await landed(gone: gone.stream);
      await goes(ConnectivityState.offline);
      made.reshuffle();
      await pumpEventQueue();

      await found('g-1');
      expect(ids(made), ['g-2', 'g-3']);
      expect(rows(made).offlineKept, 1);

      // A press whose read is still out.
      onRead = () => Completer<List<GameSummary>>().future;
      connectivity.current = ConnectivityState.online;
      made.reshuffle();
      await found('g-2');

      expect(ids(made), ['g-3']);
      expect(rows(made).drawing, isTrue);
      expect(rows(made).offlineKept, 1);
    });

    test('found before the answer, is left out of it', () async {
      final made = cubit(gone: gone.stream);
      gone.add('g-1');
      await pumpEventQueue();

      expect(ids(made), ['g-2']);
    });

    test('the last one is loading, and a new read', () async {
      final made = await landed(gone: gone.stream);
      final answer = Completer<List<GameSummary>>();
      onRead = () => answer.future;

      await found('g-1');
      await found('g-2');

      expect(made.state, const AddedShelfLoading());
      expect(reads, 2);
      answer.complete([summary('g-3')]);
      await pumpEventQueue();
      expect(ids(made), ['g-3']);
    });

    test('the last one, offline, is a failure', () async {
      final made = await landed(gone: gone.stream);
      await goes(ConnectivityState.offline);
      final states = record(made);

      await found('g-1');
      await found('g-2');

      expect(states.last, const AddedShelfFailed());
      expect(states, isNot(contains(const AddedShelfLoading())));
      expect(reads, 1);
    });

    test('one that takes over from another leaves out what that one was told '
        'of', () async {
      final made = cubit(goneIds: {'g-1'});
      await pumpEventQueue();

      expect(ids(made), ['g-2']);
    });

    test('an answer whose games are all gone is a failure, never no games, '
        'and reads no more', () async {
      final made = await landed(gone: gone.stream);

      await found('g-1');
      await found('g-2');

      expect(made.state, const AddedShelfFailed());
      expect(reads, 2);
    });
  });

  test('nothing is emitted after close', () async {
    final gone = StreamController<String>();
    addTearDown(gone.close);
    final answer = Completer<List<GameSummary>>();
    onRead = () => answer.future;
    final made = ServerShelfCubit(
      read: read,
      connectivity: connectivity,
      gone: gone.stream,
    );
    await pumpEventQueue();

    final closing = made.close();
    answer.complete([summary('g-1')]);
    gone.add('g-1');
    connectivity
      ..change(ConnectivityState.offline)
      ..change(ConnectivityState.online);
    made
      ..reshuffle()
      ..retry()
      ..uncovered();
    await closing;
    await pumpEventQueue();

    expect(made.state, const AddedShelfLoading());
    expect(reads, 1);
  });
}
