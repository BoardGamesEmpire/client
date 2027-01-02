import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:di/di.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What the repository, the remote and the guard were asked, in order.
typedef _Calls = List<String>;

/// A store that records each call, and hands back [presync] from a read, as
/// one with a layout from before home layouts were synced does.
class _FakeHomeLayouts extends Fake implements HomeLayoutRepository {
  _FakeHomeLayouts(this.calls);

  final _Calls calls;
  final reads = <(HomeLayoutRead, int)>[];
  int mark = 7;
  QueuedHomeLayout? presync;

  /// Set once the session has ended, after which every call throws.
  bool disposed = false;

  void _check() {
    if (disposed) throw StateError('HomeLayoutRepository was disposed');
  }

  @override
  Future<int> readMark() async {
    _check();
    calls.add('mark');
    return mark;
  }

  @override
  Future<QueuedHomeLayout?> recordRead(
    HomeLayoutRead read, {
    required int mark,
  }) async {
    _check();
    calls.add('record');
    reads.add((read, mark));
    return presync;
  }
}

class _FakeRemote extends Fake implements HomeLayoutRemoteDataSource {
  _FakeRemote(this.calls);

  final _Calls calls;

  /// What the next read answers. A test swaps it.
  FutureOr<HomeLayoutRead> Function() answer = HomeLayoutRead.new;

  int get requests => calls.where((call) => call == 'fetch').length;

  @override
  Future<HomeLayoutRead> fetch() async {
    calls.add('fetch');
    return answer();
  }
}

/// Answers each question from [answers], the last one repeating (#432).
class _FakeIdentityGuard implements SessionIdentityGuard {
  _FakeIdentityGuard(this.calls, this.answers);

  final _Calls calls;
  final List<SessionConfirmation> answers;
  int _asked = 0;

  @override
  Future<SessionConfirmation> confirm(String userId) async {
    calls.add('confirm $userId');
    final answer =
        answers[_asked < answers.length ? _asked : answers.length - 1];
    _asked++;
    return answer;
  }
}

class _FakeSender extends Fake implements SyncOperationSender {
  final sent = <(String, SyncOperation)>[];

  /// While set, a delivery ends only once it completes.
  Future<void>? until;

  @override
  Future<SyncDelivery> deliver(String entryId, SyncOperation operation) async {
    sent.add((entryId, operation));
    await until;
    return const SyncDelivered();
  }
}

/// Keeps what an installer registers with the rehydrator.
class _RecordingRehydrator implements SessionRehydrator {
  final entries =
      <String, ({bool Function() isStale, Future<void> Function() run})>{};

  @override
  void register(
    String key, {
    required bool Function() isStale,
    required Future<void> Function() run,
  }) => entries[key] = (isStale: isStale, run: run);

  @override
  Future<void> rehydrateStale() async {}
}

const _server = ScopedServer(serverId: 'server-1', displayName: 'My Server');
const _userId = 'user-1';

HomeLayout _layout(String id) => HomeLayout([HomeLayoutEntry(id)]);

/// Reading the user's home layout when a session starts (#1371).
void main() {
  late _Calls calls;
  late _FakeHomeLayouts layouts;
  late _FakeRemote remote;
  late DependencyContainerImpl container;
  late DateTime clock;

  setUp(() {
    calls = [];
    layouts = _FakeHomeLayouts(calls);
    remote = _FakeRemote(calls);
    container = DependencyContainerImpl();
    clock = DateTime.utc(2027, 1, 2, 12);
  });

  tearDown(() => container.dispose());

  void register() => container
    ..registerSingleton<HomeLayoutRepository>(layouts)
    ..registerSingleton<HomeLayoutRemoteDataSource>(remote);

  Future<void> install() => HomeLayoutHydrateInstaller(
    now: () => clock,
  ).install(container, _server, _userId);

  /// The reading the status settles on once no pass is in flight.
  Future<Hydration> settled() => container
      .get<HomeLayoutHydrationStatus>()
      .watch()
      .firstWhere((h) => h.state != HydrationState.running)
      .timeout(const Duration(seconds: 5));

  /// Holds the answer to the next read until the returned completer does.
  Completer<HomeLayoutRead> hold() {
    final release = Completer<HomeLayoutRead>();
    remote.answer = () => release.future;
    return release;
  }

  test('reads the mark, asks the server, and stores the answer under that '
      'mark', () async {
    register();
    final read = HomeLayoutRead(
      own: VersionedHomeLayout(layout: _layout('core.stats'), version: 4),
      serverDefault: VersionedHomeLayout(
        layout: _layout('core.events'),
        version: 2,
      ),
    );
    // A change saved while the request is out moves the mark on.
    remote.answer = () {
      layouts.mark = 8;
      return read;
    };

    await install();
    final reading = await settled();

    expect(calls, ['mark', 'fetch', 'record']);
    expect(layouts.reads, [(read, 7)]);
    expect(reading.state, HydrationState.refreshed);
  });

  test('starts on install, which returns without waiting for it', () async {
    register();
    final release = hold();

    final installing = install();
    // Before the pass takes its first turn, since Home can be built in that
    // window.
    expect(
      container.get<HomeLayoutHydrationStatus>().state,
      HydrationState.running,
    );
    await installing.timeout(const Duration(seconds: 1));

    release.complete(const HomeLayoutRead());
    expect((await settled()).state, HydrationState.refreshed);
  });

  test("an answer that withholds the user's own layout still lands: it has "
      'the default', () async {
    register();
    const read = HomeLayoutRead(ownWithheld: true);
    remote.answer = () => read;

    await install();

    expect((await settled()).state, HydrationState.refreshed);
    expect(layouts.reads, [(read, 7)]);
  });

  test('a read that fails stores nothing, and reads as failed', () async {
    register();
    remote.answer = () => throw const HomeLayoutTransientException('offline');

    await install();

    expect((await settled()).state, HydrationState.failed);
    expect(calls, ['mark', 'fetch']);
  });

  group('whose session it is (#432)', () {
    test('is asked before the request, and a no sends none', () async {
      register();
      container.registerSingleton<SessionIdentityGuard>(
        _FakeIdentityGuard(calls, [SessionConfirmation.notThisUser]),
      );

      await install();

      expect((await settled()).state, HydrationState.failed);
      expect(calls, ['confirm $_userId']);
    });

    test('is asked again before the answer is stored, and a no stores '
        'nothing', () async {
      register();
      container.registerSingleton<SessionIdentityGuard>(
        _FakeIdentityGuard(calls, [
          SessionConfirmation.confirmed,
          SessionConfirmation.notThisUser,
        ]),
      );

      await install();

      expect((await settled()).state, HydrationState.failed);
      expect(calls, [
        'confirm $_userId',
        'mark',
        'fetch',
        'confirm $_userId',
      ]);
    });
  });

  group('a layout from before home layouts were synced', () {
    final queued = (
      entryId: 'q1',
      operation: SaveHomeLayoutOperation(_layout('core.stats')),
    );

    test('is sent after the read, which does not wait for it', () async {
      register();
      layouts.presync = queued;
      await install();
      // Registered later than the read that needs it, as in a real session.
      final sender = _FakeSender()..until = Completer<void>().future;
      container.registerSingleton<SyncOperationSender>(sender);

      expect((await settled()).state, HydrationState.refreshed);

      expect(sender.sent, [(queued.entryId, queued.operation)]);
    });

    test('stays queued with no sender, and the read still lands', () async {
      register();
      layouts.presync = queued;

      await install();

      expect((await settled()).state, HydrationState.refreshed);
    });
  });

  test('registers nothing and sends nothing without the repository or the '
      'client', () async {
    for (final (label, repository, client) in [
      ('the repository', false, true),
      ('the client', true, false),
    ]) {
      final bare = DependencyContainerImpl();
      addTearDown(bare.dispose);
      if (repository) bare.registerSingleton<HomeLayoutRepository>(layouts);
      if (client) bare.registerSingleton<HomeLayoutRemoteDataSource>(remote);
      final rehydrator = _RecordingRehydrator();
      bare.registerSingleton<SessionRehydrator>(rehydrator);

      await const HomeLayoutHydrateInstaller().install(bare, _server, _userId);
      await pumpEventQueue();

      expect(calls, isEmpty, reason: 'without $label');
      expect(rehydrator.entries, isEmpty, reason: 'without $label');
      for (final registered in [
        bare.isRegistered<HomeLayoutHydrationStatus>(),
        bare.isRegistered<HomeLayoutRefresher>(),
        bare.isRegistered<HomeLayoutSaver>(),
      ]) {
        expect(registered, isFalse, reason: 'without $label');
      }
    }
  });

  test('a session that ends while the server is asked throws '
      'nothing', () async {
    register();
    final release = hold();
    await install();
    final status = container.get<HomeLayoutHydrationStatus>();
    final refresher = container.get<HomeLayoutRefresher>();
    await pumpEventQueue();

    await container.dispose();
    layouts.disposed = true;
    release.complete(const HomeLayoutRead());
    // Joins the pass in flight, so this returns once it has ended.
    await refresher.refresh();

    expect(layouts.reads, isEmpty);
    // Closed with the session, so the late outcome is dropped.
    expect(status.state, HydrationState.running);
  });

  test('is asked for again when nothing has landed, and once what did is 5 '
      'minutes old', () async {
    final rehydrator = _RecordingRehydrator();
    container.registerSingleton<SessionRehydrator>(rehydrator);
    register();
    remote.answer = () => throw const HomeLayoutTransientException('offline');

    await install();
    await settled();

    expect(rehydrator.entries.keys, ['home_layout']);
    final entry = rehydrator.entries['home_layout']!;
    expect(entry.isStale(), isTrue);

    remote.answer = HomeLayoutRead.new;
    await entry.run();
    expect(entry.isStale(), isFalse);
    clock = clock.add(const Duration(minutes: 4, seconds: 59));
    expect(entry.isStale(), isFalse);
    clock = clock.add(const Duration(seconds: 1));
    expect(entry.isStale(), isTrue);
  });

  group('the refresher', () {
    test('runs a pass though one has just landed, and joins one already '
        'running', () async {
      register();
      await install();
      await settled();
      expect(remote.requests, 1);

      final release = hold();
      final first = container.get<HomeLayoutRefresher>().refresh();
      await pumpEventQueue();
      expect(remote.requests, 2);
      // Its request is out, and a read asked for now still joins it.
      final second = container.get<HomeLayoutRefresher>().refresh();
      release.complete(const HomeLayoutRead());
      await Future.wait([first, second]);

      expect(remote.requests, 2);
    });

    test('after a change, waits out a running pass and starts its '
        'own', () async {
      register();
      final release = hold();
      await install();
      await pumpEventQueue();

      // The pass in flight read its mark before the change, so it can't
      // bring the server's layout back.
      final refresh = container.get<HomeLayoutRefresher>().refreshAfterChange();
      await pumpEventQueue();
      expect(remote.requests, 1);

      remote.answer = HomeLayoutRead.new;
      release.complete(const HomeLayoutRead());
      await refresh;
      expect(remote.requests, 2);
    });
  });
}
