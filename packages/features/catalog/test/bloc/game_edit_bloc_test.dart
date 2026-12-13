import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/fake_games_remote.dart';

/// The answer of a caller with [update] on games.
CallerAccess _mayUpdate(AccessExtent update) => CallerAccess.known({
  ResourceType.game: ResourceAccess(
    create: AccessExtent.none,
    read: AccessExtent.all,
    update: update,
    delete: AccessExtent.none,
    manage: AccessExtent.none,
  ),
});

void main() {
  late FakeGamesRemote remote;
  late _HeldAccess access;
  late String? userId;
  late Completer<Game> gate;

  setUp(() {
    gate = Completer<Game>();
    remote = FakeGamesRemote();
    access = _HeldAccess(_mayUpdate(AccessExtent.all));
    userId = null;
  });

  tearDown(() => access.dispose());

  final catan = game('g_catan', title: 'Catan');

  GameEditBloc build({String gameId = 'g_catan'}) => GameEditBloc(
    gameId: gameId,
    remote: remote,
    access: access,
    userId: () => userId,
  );

  void serve() =>
      remote.onFetchGame = (_) async =>
          (game: catan, platformGames: const <PlatformGame>[]);

  const patch = GameEditPatch(title: 'Catan: Revised');

  group('load', () {
    blocTest<GameEditBloc, GameEditState>(
      'reads the game from the server and offers it for editing',
      setUp: serve,
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), GameEditEditing(catan)],
      verify: (_) => expect(remote.calls, ['fetchGame(g_catan)']),
    );

    blocTest<GameEditBloc, GameEditState>(
      'a game the caller may not edit is not allowed',
      setUp: () {
        serve();
        access.current = _mayUpdate(AccessExtent.none);
      },
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), GameEditNotAllowed(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'with no access to ask, the game is not allowed',
      setUp: serve,
      build: () => GameEditBloc(gameId: 'g_catan', remote: remote),
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), GameEditNotAllowed(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'a game the user created, with update on their own, is offered',
      setUp: () {
        serve();
        access.current = _mayUpdate(AccessExtent.some);
        remote.onFetchGame = (_) async => (
          game: catan.copyWith(createdById: 'u1'),
          platformGames: const <PlatformGame>[],
        );
      },
      build: build,
      act: (bloc) {
        // Named after the bloc was made: asked as the game arrives.
        userId = 'u1';
        bloc.add(const GameEditLoadRequested());
      },
      expect: () => [
        const GameEditLoading(),
        GameEditEditing(catan.copyWith(createdById: 'u1')),
      ],
    );

    blocTest<GameEditBloc, GameEditState>(
      "someone else's game, with update on their own, is not allowed",
      setUp: () {
        serve();
        access.current = _mayUpdate(AccessExtent.some);
        userId = 'u2';
      },
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), GameEditNotAllowed(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'a missing game is unavailable',
      setUp: () =>
          remote.onFetchGame = (_) async =>
              throw const GameNotFoundException('gone', statusCode: 404),
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), const GameEditUnavailable()],
    );

    blocTest<GameEditBloc, GameEditState>(
      'a game the caller may not read is unavailable',
      setUp: () =>
          remote.onFetchGame = (_) async =>
              throw const GamesForbiddenException('no', statusCode: 403),
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), const GameEditUnavailable()],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an id the remote cannot send is unavailable',
      setUp: () =>
          remote.onFetchGame = (_) async => throw ArgumentError('bad id'),
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), const GameEditUnavailable()],
    );

    blocTest<GameEditBloc, GameEditState>(
      'any other failure is a failed load, and a retry reads again',
      setUp: () {
        var first = true;
        remote.onFetchGame = (_) async {
          if (first) {
            first = false;
            throw const GamesRemoteTransientException('offline');
          }
          return (game: catan, platformGames: const <PlatformGame>[]);
        };
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const GameEditLoadRequested());
      },
      expect: () => [
        const GameEditLoading(),
        const GameEditLoadFailed(),
        const GameEditLoading(),
        GameEditEditing(catan),
      ],
    );

    test('an unexpected failure is logged', () async {
      final failure = StateError('boom');
      final logger = _WarnedLogger();
      remote.onFetchGame = (_) async => throw failure;
      final bloc = GameEditBloc(
        gameId: 'g_catan',
        remote: remote,
        access: access,
        logger: logger,
      )..add(const GameEditLoadRequested());
      await bloc.stream.firstWhere((s) => s is GameEditLoadFailed);
      expect(logger.warned, [same(failure)]);
      await bloc.close();
    });
  });

  group('access not yet answered', () {
    setUp(() {
      serve();
      access = _HeldAccess();
    });

    blocTest<GameEditBloc, GameEditState>(
      'asks again, and shows loading, not a refusal, while it waits',
      setUp: () => access.held = Completer<void>(),
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      wait: Duration.zero,
      expect: () => [const GameEditLoading()],
      verify: (_) => expect(access.refreshCount, 1),
    );

    blocTest<GameEditBloc, GameEditState>(
      'an answer that allows it, while it waits, opens the form',
      setUp: () => access.held = Completer<void>(),
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await pumpEventQueue();
        access.current = _mayUpdate(AccessExtent.all);
        await pumpEventQueue();
        // The ask lands after the change: nothing more.
        access.held!.complete();
      },
      expect: () => [const GameEditLoading(), GameEditEditing(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an answer that refuses it, while it waits, is not allowed',
      setUp: () => access.held = Completer<void>(),
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await pumpEventQueue();
        access.current = _mayUpdate(AccessExtent.none);
        await pumpEventQueue();
        access.held!.complete();
      },
      expect: () => [const GameEditLoading(), GameEditNotAllowed(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an ask that answers it decides',
      setUp: () =>
          access.onRefresh = () =>
              access.current = _mayUpdate(AccessExtent.all),
      build: build,
      act: (bloc) => bloc.add(const GameEditLoadRequested()),
      expect: () => [const GameEditLoading(), GameEditEditing(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an ask that leaves it unknown offers a retry, which reads again',
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditAccessUnknown);
        access.onRefresh = () => access.current = _mayUpdate(AccessExtent.all);
        bloc.add(const GameEditLoadRequested());
      },
      expect: () => [
        const GameEditLoading(),
        GameEditAccessUnknown(catan),
        const GameEditLoading(),
        GameEditEditing(catan),
      ],
      verify: (_) => expect(access.refreshCount, 2),
    );

    blocTest<GameEditBloc, GameEditState>(
      'an answer that arrives after the retry was offered opens the form',
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditAccessUnknown);
        access.current = _mayUpdate(AccessExtent.all);
      },
      expect: () => [
        const GameEditLoading(),
        GameEditAccessUnknown(catan),
        GameEditEditing(catan),
      ],
    );
  });

  group('a refusal follows the access', () {
    blocTest<GameEditBloc, GameEditState>(
      'a change that allows it opens the form',
      setUp: () {
        serve();
        access.current = _mayUpdate(AccessExtent.none);
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditNotAllowed);
        access.current = _mayUpdate(AccessExtent.all);
      },
      expect: () => [
        const GameEditLoading(),
        GameEditNotAllowed(catan),
        GameEditEditing(catan),
      ],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an open form stays open when the access falls: the save answers',
      setUp: serve,
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        access.current = _mayUpdate(AccessExtent.none);
      },
      expect: () => [const GameEditLoading(), GameEditEditing(catan)],
    );
  });

  group('submit', () {
    blocTest<GameEditBloc, GameEditState>(
      'saves the patch and says it changed',
      setUp: () {
        serve();
        remote.onUpdateGame = (_, _) async => catan;
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc.add(const GameEditSubmitted(patch));
      },
      skip: 2,
      expect: () => [GameEditSaving(catan), const GameEditSaved(changed: true)],
      verify: (_) => expect(remote.updates, [
        const GameUpdate(id: 'g_catan', title: 'Catan: Revised'),
      ]),
    );

    blocTest<GameEditBloc, GameEditState>(
      'sends each field of the patch, and the fields to clear',
      setUp: () {
        serve();
        remote.onUpdateGame = (_, _) async => catan;
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc.add(
          const GameEditSubmitted(
            GameEditPatch(
              description: 'A new description',
              minPlayers: 2,
              complexity: 2.5,
              clear: {ClearableGameField.subtitle},
            ),
          ),
        );
      },
      skip: 2,
      expect: () => [GameEditSaving(catan), const GameEditSaved(changed: true)],
      verify: (_) => expect(remote.updates, [
        const GameUpdate(
          id: 'g_catan',
          description: 'A new description',
          minPlayers: 2,
          complexity: 2.5,
          clear: {ClearableGameField.subtitle},
        ),
      ]),
    );

    blocTest<GameEditBloc, GameEditState>(
      'unchanged save emits saved(changed: false) without calling remote',
      setUp: serve,
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc.add(const GameEditSubmitted(GameEditPatch()));
      },
      skip: 2,
      expect: () => [const GameEditSaved(changed: false)],
      verify: (_) => expect(remote.updates, isEmpty),
    );

    void failure(
      String name,
      Object error,
      List<GameEditState> Function() expected,
    ) {
      blocTest<GameEditBloc, GameEditState>(
        name,
        setUp: () {
          serve();
          remote.onUpdateGame = (_, _) => Future<Game>.error(error);
        },
        build: build,
        act: (bloc) async {
          bloc.add(const GameEditLoadRequested());
          await bloc.stream.firstWhere((s) => s is GameEditEditing);
          bloc.add(const GameEditSubmitted(patch));
        },
        skip: 2,
        expect: () => [GameEditSaving(catan), ...expected()],
      );
    }

    failure(
      'a transient failure is unreachable',
      const GamesRemoteTransientException('offline'),
      () => [GameEditFailed(catan, GameEditFailure.unreachable)],
    );
    failure(
      'a forbidden save is refused',
      const GamesForbiddenException('no', statusCode: 403),
      () => [GameEditFailed(catan, GameEditFailure.refused)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'a forbidden save asks the access again',
      setUp: () {
        serve();
        remote.onUpdateGame = (_, _) async =>
            throw const GamesForbiddenException('no', statusCode: 403);
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        expect(access.refreshCount, 0);
        bloc.add(const GameEditSubmitted(patch));
        await bloc.stream.firstWhere((s) => s is GameEditFailed);
      },
      verify: (_) => expect(access.refreshCount, 1),
    );
    failure(
      'a game gone since the load is unavailable',
      const GameNotFoundException('gone', statusCode: 404),
      () => [const GameEditUnavailable()],
    );
    failure(
      'a permanent failure is invalid',
      const GamesRemotePermanentException('bad', statusCode: 400),
      () => [GameEditFailed(catan, GameEditFailure.invalid)],
    );
    failure(
      'anything else is unexpected',
      StateError('boom'),
      () => [GameEditFailed(catan, GameEditFailure.unexpected)],
    );

    test('an unexpected save failure is logged', () async {
      final failure = StateError('boom');
      final logger = _WarnedLogger();
      serve();
      remote.onUpdateGame = (_, _) async => throw failure;
      final bloc = GameEditBloc(
        gameId: 'g_catan',
        remote: remote,
        access: access,
        logger: logger,
      )..add(const GameEditLoadRequested());
      await bloc.stream.firstWhere((s) => s is GameEditEditing);
      bloc.add(const GameEditSubmitted(patch));
      await bloc.stream.firstWhere((s) => s is GameEditFailed);
      expect(logger.warned, [same(failure)]);
      await bloc.close();
    });

    blocTest<GameEditBloc, GameEditState>(
      'an edit after a failure goes back to editing',
      setUp: () {
        serve();
        remote.onUpdateGame = (_, _) async =>
            throw const GamesRemoteTransientException('offline');
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc.add(const GameEditSubmitted(patch));
        await bloc.stream.firstWhere((s) => s is GameEditFailed);
        bloc.add(const GameEditEdited());
      },
      skip: 4,
      expect: () => [GameEditEditing(catan)],
    );

    blocTest<GameEditBloc, GameEditState>(
      'an edit while editing changes nothing',
      setUp: serve,
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc.add(const GameEditEdited());
      },
      skip: 2,
      expect: () => <GameEditState>[],
    );

    blocTest<GameEditBloc, GameEditState>(
      'a submit before the game has loaded is ignored',
      build: build,
      act: (bloc) => bloc.add(const GameEditSubmitted(patch)),
      expect: () => <GameEditState>[],
      verify: (_) => expect(remote.updates, isEmpty),
    );

    blocTest<GameEditBloc, GameEditState>(
      'a submit while one is saving is dropped',
      setUp: () {
        serve();
        remote.onUpdateGame = (_, _) => gate.future;
      },
      build: build,
      act: (bloc) async {
        bloc.add(const GameEditLoadRequested());
        await bloc.stream.firstWhere((s) => s is GameEditEditing);
        bloc
          ..add(const GameEditSubmitted(patch))
          ..add(const GameEditSubmitted(patch));
        await Future<void>.delayed(Duration.zero);
        gate.complete(catan);
      },
      skip: 2,
      expect: () => [GameEditSaving(catan), const GameEditSaved(changed: true)],
      verify: (_) => expect(remote.updates, hasLength(1)),
    );
  });
}

/// A [FakeCallerAccessRepository] whose [refresh] can be held open by
/// [held], or answer through [onRefresh], as the session's reader's ask
/// does.
class _HeldAccess extends FakeCallerAccessRepository {
  _HeldAccess([super.initial]);

  Completer<void>? held;
  void Function()? onRefresh;

  @override
  Future<void> refresh() async {
    await super.refresh();
    await held?.future;
    onRefresh?.call();
  }
}

/// A logger that keeps the errors it is warned of.
class _WarnedLogger extends BgeLogger {
  _WarnedLogger() : super('test.catalog.edit');

  final List<Object?> warned = [];

  @override
  void warn(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? context,
  }) => warned.add(error);
}
