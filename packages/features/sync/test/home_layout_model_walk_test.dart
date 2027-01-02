import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:di/di.dart' show LocalClockService;
import 'package:drift_storage/drift_storage.dart';
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/sync_queue.dart';

import 'support/fake_remotes.dart';
import 'support/harness.dart' show homeLayout, kUserId;

/// Another user signed in to the same server on each device, whose home
/// layout the walk must never touch.
const _kOtherUserId = 'user-other';

/// What a user with no layout of their own has, among the values of layouts.
const _kNone = 'none';

/// The layouts everyone saves. They are few, so that two devices often save
/// equal ones, and one often comes back to one it had.
final _kLayouts = <HomeLayout>[
  homeLayout(['core.stats', 'core.newest_games']),
  homeLayout(['core.newest_games', 'core.stats']),
  HomeLayout(const [
    HomeLayoutEntry('core.stats', hidden: true),
    HomeLayoutEntry('core.newest_games'),
  ]),
  HomeLayout(const [
    HomeLayoutEntry('core.stats', settings: '{"count":5,"title":"Mine"}'),
    HomeLayoutEntry('plugin.dice.recent', settings: '{"a":1,"b":[1,2]}'),
  ]),
  HomeLayout(const [
    HomeLayoutEntry('core.stats', settings: '{"count":5,"title":"Yours"}'),
    HomeLayoutEntry('plugin.dice.recent', settings: '{"a":1,"b":[1,2]}'),
  ]),
];

/// A random walk of one user's home layout changes on two devices, through
/// the real sender, drain and stuck ops recovery, over real drift storage,
/// against a small model server whose versions jump (#1371).
///
/// The moves, each on one of the devices: save a layout, or go back to the
/// default; save from rows whose layout has since been replaced; a drain
/// pass; a read of the server, now, or started now and landing later, as each
/// session starts with one; a retry or a discard of a stuck change; and a
/// restart, which can cut off a request on its way. Elsewhere, an admin
/// changes the default, and a newer app saves a layout this one can't show.
/// Some devices start with a layout saved before the server kept them. The
/// device clock moves on every step, and sometimes by hours.
///
/// A request can be dropped, throttled, refused, or meet a server error. Its
/// answer can be lost, and it can stay on its way while the walk goes on, as
/// when the user presses again. None is still on its way when its claim runs
/// out, since a real one times out long before. Nor does one reach the server
/// after its device gave up on it: a save made from no layout names no
/// version, so the server can't tell that another was saved and removed in
/// between.
///
/// The oracle is the walk's own record of what each device should hold, kept
/// by the rules on the issue. The server checks each request as it arrives:
/// - it holds the newest change a device can send, over the version that
///   device last heard of;
/// - and what it replaces is a layout that device has seen, or made itself.
///   Nor does an older change of a device's replace a newer one of its own.
///
/// After every step the walk checks each device:
/// - what the app is told: the layout, the default, and whether a change was
///   lost to another device;
/// - the changes still queued, read from the table: which, and whether each
///   is stuck. One the server holds another layout for is never stuck, and no
///   more than one is waiting to be sent;
/// - that a change handed to the sender has gone out, once nothing is ahead
///   of it;
/// - that a read with nothing queued leaves it as the server has it;
/// - and the other user's rows, as they were seeded.
///
/// At the end every change is sent, or given up, and both devices hold what
/// the server does.
void main() {
  // A failed walk prints its seed and its steps.
  // `--dart-define=WALKS=200` searches further, `--dart-define=FIRST_WALK=17
  // --dart-define=WALKS=1` walks one again, and `--dart-define=STEPS=600`
  // walks longer. Odd seeds send what is stuck at the end, and even ones
  // discard it.
  const first = int.fromEnvironment('FIRST_WALK', defaultValue: 1);
  const walks = int.fromEnvironment('WALKS', defaultValue: 8);
  const steps = int.fromEnvironment('STEPS', defaultValue: 300);
  for (var seed = first; seed < first + walks; seed++) {
    test(
      'a random walk of home layout changes ends with both devices as the '
      'server has it (seed $seed)',
      () async {
        final walk = await _Walk.open(seed);
        addTearDown(walk.close);
        await walk.run(steps, giveUp: seed.isEven);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
}

/// What tells the layouts a server or a device can hold apart: the layout,
/// [_kNone], or for one this app can't show, its version, since it is only
/// ever equal to itself.
Object _valueOf(VersionedHomeLayout? held) => held == null
    ? _kNone
    : held.layout ?? 'one this app cannot show, at ${held.version}';

String _named(HomeLayout? layout) => layout == null
    ? _kNone
    : 'layout ${_kLayouts.indexWhere((known) => known == layout)}';

// ── The server ───────────────────────────────────────────────────────────

/// The user's home layout and the default, as the backend keeps them.
class _Server {
  _Server(this._random);

  final Random _random;
  VersionedHomeLayout? own;
  VersionedHomeLayout? theDefault;
  int _version = 0;

  /// [layout] as it is stored, at a version from the one sequence every layout
  /// on the server shares. Null is one this app can't show.
  VersionedHomeLayout keep(HomeLayout? layout) => VersionedHomeLayout(
    layout: layout == null ? null : _reordered(layout),
    version: _version += 1 + _random.nextInt(9),
  );

  VersionedHomeLayout save(HomeLayout layout, int? baseVersion) {
    final held = own;
    if (held != null && held.layout == layout) return held;
    if (held?.version != baseVersion) throw HomeLayoutChangedException(held);
    return own = keep(layout);
  }

  void remove(int baseVersion) {
    final held = own;
    if (held == null) return;
    if (held.version != baseVersion) throw HomeLayoutChangedException(held);
    own = null;
  }

  /// [layout] with the keys of its settings in an order of the server's own.
  static HomeLayout _reordered(HomeLayout layout) => HomeLayout([
    for (final entry in layout.entries)
      switch (entry.settings) {
        null => entry,
        final settings => entry.copyWith(
          settings: jsonEncode(
            Map.fromEntries(
              (jsonDecode(settings) as Map<String, Object?>).entries
                  .toList()
                  .reversed,
            ),
          ),
        ),
      },
  ]);
}

/// What befalls one request.
enum _Fault {
  /// Answered.
  none,

  /// Never reached the server.
  dropped,

  /// Done by the server, and its answer lost.
  lost,

  /// A 429: not done, and not counted.
  throttled,

  /// A 503: not done, and counted.
  broken,

  /// A 400 or a 403: refused, which parks the change.
  refused,
}

/// What a request comes to for the change it was sent for.
sealed class _Outcome {
  const _Outcome();
}

/// The server did it, or had it already, and holds [stored].
final class _Landed extends _Outcome {
  const _Landed(this.stored);

  final VersionedHomeLayout? stored;
}

/// The server holds [current], which the change wasn't made from.
final class _Changed extends _Outcome {
  const _Changed(this.current);

  final VersionedHomeLayout? current;
}

/// It failed: for good when [refused], and otherwise to be tried again,
/// counted or not.
final class _Failed extends _Outcome {
  const _Failed({this.counted = false, this.refused = false});

  final bool counted;
  final bool refused;
}

/// The session's remote, which puts each request to the walk.
class _Remote implements HomeLayoutRemoteDataSource {
  _Remote(this._device);

  final _Device _device;

  _Server get _server => _device.walk.server;

  @override
  Future<HomeLayoutRead> fetch() => _device.request(
    'a read',
    layout: null,
    baseVersion: null,
    () {
      final held = _server.own;
      return (
        HomeLayoutRead(own: held, serverDefault: _server.theDefault),
        held == null ? const _Landed(null) : _Changed(held),
      );
    },
  );

  @override
  Future<VersionedHomeLayout> save(
    HomeLayout layout, {
    required int? baseVersion,
  }) => _device.request(
    'a save of ${_named(layout)} over $baseVersion',
    layout: layout,
    baseVersion: baseVersion,
    () {
      final stored = _server.save(layout, baseVersion);
      return (stored, _Landed(stored));
    },
  );

  @override
  Future<void> remove({required int baseVersion}) => _device.request(
    'a removal of $baseVersion',
    layout: null,
    baseVersion: baseVersion,
    () {
      _server.remove(baseVersion);
      return (null, const _Landed(null));
    },
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not a send');
}

// ── A device ─────────────────────────────────────────────────────────────

/// One change as the walk expects it in the queue.
class _Change {
  _Change(this.id, this.layout, this.number);

  /// Its queue entry's id.
  final String id;
  final HomeLayout? layout;

  /// Its place among every change made in the walk.
  final int number;

  int failures = 0;
  bool refused = false;

  /// When the claim it is on its way under was made, and null when it isn't.
  DateTime? claimedAt;

  /// Whether this session's sender was given it, and how often it has gone
  /// out since it was made.
  bool handedOver = false;
  int requests = 0;

  Object get value => layout ?? _kNone;

  bool get stuck => refused || failures >= SyncQueueEntry.maxRetries;

  bool isOnItsWay(DateTime now) {
    final claimedAt = this.claimedAt;
    return claimedAt != null &&
        !claimedAt.isBefore(now.subtract(SyncQueueEntry.claimLease));
  }
}

/// A request that stays on its way while the walk goes on.
class _Flight {
  _Flight(this.reach);

  /// Has the server do what it asks, unless it has already.
  final void Function() reach;

  /// Completed for the answer to arrive.
  final Completer<void> landed = Completer<void>();
}

/// One of the user's devices: its storage and session, and what the walk
/// expects them to hold.
class _Device {
  _Device(this.walk, this.name);

  final _Walk walk;
  final String name;
  final ServerDatabase db = inMemoryServerDatabase();

  late SyncQueueRepositoryImpl _queue;
  late HouseholdRepositoryImpl _households;
  late GameCollectionRepositoryImpl _collection;
  late EventRepositoryImpl _events;
  late CollectionSharingRepositoryImpl _sharing;
  late HomeLayoutRepositoryImpl _homeLayouts;
  late SyncOperationSenderImpl _sender;
  late SyncQueueDrain _drain;
  late SyncRecovery _recovery;

  /// Goes up as a session ends. What an older one still does is not heard.
  int _session = 0;

  /// The calls of this session that haven't ended.
  int _running = 0;

  // ── The record ─────────────────────────────────────────────────────────

  HomeLayout? own;
  HomeLayout? serverDefault;
  bool everRead = false;
  int adoption = 0;
  int dropped = 0;

  /// The changes queued, in order.
  final List<_Change> queued = [];

  /// The user's layout as the server last told this device, or null for none,
  /// which a device that was never told assumes.
  VersionedHomeLayout? known;

  /// The value of each layout sent since then.
  final Set<Object> sent = {};

  /// Whether [own] was saved before the server kept layouts, and nothing has
  /// been sent or read since.
  bool unsynced = false;

  /// Goes up with every change to what is known of the user's own layout. A
  /// read that started before is out of date.
  int _turns = 0;

  /// A read whose answer hasn't arrived.
  ({HomeLayoutRead answer, int mark, int turns})? slowRead;

  /// The request that hasn't been answered.
  _Flight? flight;

  /// The change the server holds an older layout of this device's for, which
  /// has to go again at once.
  _Change? _resending;

  /// The newest change of this device's that the server has taken.
  int _newestTaken = 0;

  /// Whether this step met a 429, and whether the sender asked for a later
  /// pass, which [_passDue] says when to run.
  bool _throttled = false;
  bool _askedForPass = false;
  DateTime? _passDue;

  int _refreshesAsked = 0;

  late final String _others;

  _Change? get stuck {
    for (final change in queued) {
      if (change.stuck) return change;
    }
    return null;
  }

  // ── Its session ────────────────────────────────────────────────────────

  /// The storage of a device that was used before: another user's layout, with
  /// a change of theirs waiting, and for some, one of this user's from before
  /// the server kept them.
  Future<void> seed() async {
    _open();
    final theirQueue = SyncQueueRepositoryImpl(
      db,
      const LocalClockService(),
      userId: _kOtherUserId,
      localNowUtc: () => walk.now,
    );
    final theirs = HomeLayoutRepositoryImpl(
      db,
      userId: _kOtherUserId,
      syncQueue: theirQueue,
      localNowUtc: () => walk.now,
    );
    await theirs.recordRead(
      HomeLayoutRead(
        own: VersionedHomeLayout(layout: _kLayouts[0], version: 90),
        serverDefault: VersionedHomeLayout(layout: _kLayouts[1], version: 91),
      ),
      mark: await theirs.readMark(),
    );
    final adoption = (await theirs.watch().first).adoption;
    final waiting = await theirs.save(_kLayouts[2], adoption: adoption);
    await theirs.beginSend(waiting!.operation);
    await theirs.onDispose();
    await theirQueue.onDispose();
    _others = await _othersNow();

    if (walk.random.nextBool()) {
      own = _kLayouts[walk.random.nextInt(_kLayouts.length)];
      unsynced = true;
      await db
          .into(db.homeLayoutsTable)
          .insert(
            HomeLayoutsTableCompanion.insert(
              userId: kUserId,
              entries: jsonEncode(encodeHomeLayout(own!)),
            ),
          );
    }
  }

  void _open() {
    const clock = LocalClockService();
    _queue = SyncQueueRepositoryImpl(
      db,
      clock,
      userId: kUserId,
      localNowUtc: () => walk.now,
    );
    _households = HouseholdRepositoryImpl(
      db: db,
      currentUserId: () => kUserId,
      syncQueue: _queue,
      clock: clock,
    );
    _collection = GameCollectionRepositoryImpl(
      db: db,
      syncQueue: _queue,
      games: GameRepositoryImpl(db, userId: kUserId),
      currentUserId: kUserId,
      clock: clock,
    );
    _events = EventRepositoryImpl(
      db,
      userId: kUserId,
      syncQueue: _queue,
      clock: clock,
    );
    _sharing = CollectionSharingRepositoryImpl(
      db,
      userId: kUserId,
      syncQueue: _queue,
      clock: clock,
    );
    _homeLayouts = HomeLayoutRepositoryImpl(
      db,
      userId: kUserId,
      syncQueue: _queue,
      localNowUtc: () => walk.now,
    );
    _sender = SyncOperationSenderImpl(
      queue: _queue,
      households: _households,
      householdRemote: FakeHouseholdRemote(
        (_) => throw UnimplementedError('no household is created'),
      ),
      collection: _collection,
      collectionRemote: FakeCollectionRemote(
        (_) => throw UnimplementedError('nothing is collected'),
      ),
      events: _events,
      eventRemote: FakeEventRemote(
        (_) => throw UnimplementedError('no event is created'),
      ),
      sharing: _sharing,
      sharingRemote: FakeSharingRemote(),
      homeLayouts: _homeLayouts,
      homeLayoutRemote: _Remote(this),
      // As the installers wire the two.
      onHeldOpMayGo: () => _start(_drain.drainAfterChange()),
      onHomeLayoutThrottled: () {
        _askedForPass = true;
        _passDue ??= walk.now.add(const Duration(seconds: 60));
      },
    );
    _drain = SyncQueueDrain(
      queue: _queue,
      sender: _sender,
      collection: _collection,
      now: () => walk.now,
    );
    _recovery = SyncRecovery(
      queue: _queue,
      collection: _collection,
      households: _households,
      events: _events,
      drain: _drain.drainAfterChange,
      homeLayouts: _homeLayouts,
      refreshHomeLayout: () async => _refreshesAsked++,
    );
  }

  Future<void> _closeSession() async {
    await _drain.close();
    await _homeLayouts.onDispose();
    await _sharing.onDispose();
    await _events.onDispose();
    await _collection.onDispose();
    await _households.onDispose();
    await _queue.onDispose();
  }

  Future<void> close() async {
    await _closeSession();
    await db.close();
  }

  /// Runs [call] on while the walk goes on.
  void _start(Future<Object?> call) {
    final session = _session;
    _running++;
    unawaited(
      call.then<void>(
        (_) {
          if (session == _session) _running--;
        },
        onError: (Object error, StackTrace stackTrace) => walk.violations.add(
          '$name: a call that never throws threw $error\n$stackTrace',
        ),
      ),
    );
  }

  // ── The user's moves ───────────────────────────────────────────────────

  Future<void> save(HomeLayout? layout) async {
    walk.say('$name saves ${_named(layout)}');
    final made = await _homeLayouts.save(layout, adoption: adoption);
    expect(made, isNotNull, reason: walk.describe());
    // One that is on its way keeps its place. The rest hold nothing this one
    // doesn't.
    queued.removeWhere((change) => !change.isOnItsWay(walk.now));
    own = layout;
    unsynced = false;
    _turns++;
    _made(made!.entryId, layout);
    // The app can be gone before the change is handed over.
    if (walk.random.nextInt(6) == 0) return;
    _handOver(made.entryId, made.operation);
  }

  /// A press on rows that came from a layout since replaced.
  Future<void> saveFromOldRows() async {
    walk.say('$name saves from rows that are out of date');
    final old = adoption - 1 - walk.random.nextInt(adoption);
    final layout = _kLayouts[walk.random.nextInt(_kLayouts.length)];
    expect(
      await _homeLayouts.save(layout, adoption: old),
      isNull,
      reason: walk.describe(),
    );
  }

  _Change _made(String id, HomeLayout? layout) {
    final change = _Change(id, layout, walk.nextNumber());
    queued.add(change);
    return change;
  }

  void _handOver(String id, SaveHomeLayoutOperation operation) {
    queued.singleWhere((change) => change.id == id).handedOver = true;
    _start(_sender.deliver(id, operation));
  }

  void drainPass() {
    walk.say('$name runs a pass');
    _start(_drain.drain());
  }

  void retry(_Change change) {
    walk.say('$name retries ${_named(change.layout)}');
    change
      ..failures = 0
      ..refused = false;
    // It reads the change again once that is sent, which it can't when the
    // session has ended by then. Its screen takes that for a failure.
    final session = _session;
    _start(
      _recovery
          .retry(change.id)
          .onError<StateError>(
            (_, _) => false,
            test: (_) => session != _session,
          ),
    );
  }

  Future<void> discard(_Change change) async {
    walk.say('$name discards ${_named(change.layout)}');
    final newest = identical(change, queued.last);
    queued.remove(change);
    if (newest) {
      own = queued.isEmpty ? known?.layout : queued.last.layout;
      adoption++;
      _turns++;
    }
    final asked = _refreshesAsked;
    await _recovery.discard(change.id);
    expect(_refreshesAsked, asked + 1, reason: walk.describe());
    // The read it asks for waits for one already on its way, and can fail.
    if (slowRead != null) await landRead();
    if (walk.random.nextInt(3) > 0) await readNow();
  }

  /// Ends the session and starts another over the same storage. One that
  /// crashed never hears the answer to a request on its way, which may or may
  /// not have reached the server. One that ended hears it too late.
  Future<void> restart() async {
    final crashed = walk.random.nextBool();
    walk.say('$name ${crashed ? 'crashes' : 'signs out'} and starts again');
    final cutOff = flight;
    flight = null;
    slowRead = null;
    _resending = null;
    _passDue = null;
    _running = 0;
    for (final change in queued) {
      change.handedOver = false;
    }
    if (cutOff != null && (!crashed || walk.random.nextBool())) cutOff.reach();
    _session++;
    await _closeSession();
    _open();
    if (!crashed) cutOff?.landed.complete();
    await begin();
  }

  /// The read each session starts with, which can fail.
  Future<void> begin() async {
    if (walk.random.nextInt(4) > 0) await startRead();
  }

  // ── Reads ──────────────────────────────────────────────────────────────

  HomeLayoutRead _answerNow() {
    final withheld = walk.random.nextInt(12) == 0;
    return HomeLayoutRead(
      own: withheld ? null : walk.server.own,
      serverDefault: walk.server.theDefault,
      ownWithheld: withheld,
    );
  }

  Future<void> readNow() async {
    walk.say('$name reads');
    final read = _answerNow();
    await _record(read, mark: await _homeLayouts.readMark(), turns: _turns);
    if (read.ownWithheld || queued.isNotEmpty) return;
    expect(
      (await _homeLayouts.watch().first).own,
      walk.server.own?.layout,
      reason: 'a read with nothing queued; ${walk.describe()}',
    );
  }

  Future<void> startRead() async {
    walk.say('$name starts a read');
    slowRead = (
      answer: _answerNow(),
      mark: await _homeLayouts.readMark(),
      turns: _turns,
    );
  }

  Future<void> landRead() async {
    walk.say('$name has the answer to its read');
    final (:answer, :mark, :turns) = slowRead!;
    slowRead = null;
    await _record(answer, mark: mark, turns: turns);
  }

  void loseRead() {
    walk.say('$name loses the answer to its read');
    slowRead = null;
  }

  /// Stores [read], which started when [_turns] was [turns].
  Future<void> _record(
    HomeLayoutRead read, {
    required int mark,
    required int turns,
  }) async {
    final made = await _homeLayouts.recordRead(read, mark: mark);
    everRead = true;
    serverDefault = read.serverDefault?.layout;
    final tells = !read.ownWithheld && turns == _turns && queued.isEmpty;
    if (tells && unsynced && read.own == null) {
      expect(made, isNotNull, reason: walk.describe());
      unsynced = false;
      _made(made!.entryId, own);
      _handOver(made.entryId, made.operation);
      return;
    }
    expect(made, isNull, reason: walk.describe());
    if (!tells) return;
    if (own != read.own?.layout) {
      own = read.own?.layout;
      adoption++;
      if (unsynced) dropped++;
    }
    unsynced = false;
    known = read.own;
    sent.clear();
    _turns++;
  }

  // ── Requests ───────────────────────────────────────────────────────────

  /// Answers a request for the change on its way, as the walk's dice have it.
  /// [reach] has the server do it, and says what it answers.
  Future<T> request<T>(
    String what,
    (T, _Outcome) Function() reach, {
    required HomeLayout? layout,
    required int? baseVersion,
  }) async {
    final session = _session;
    final change = await _changeOnItsWay();
    if (change == null) {
      walk.violations.add('$name sent $what for no change it has');
      throw const HomeLayoutTransientException('not one the walk knows');
    }
    change.requests++;
    final again = _resending;
    _resending = null;
    if (again != null && !identical(again, change)) {
      walk.violations.add('$name sent $what, and not ${_named(again.layout)}');
    }
    if (change.layout != layout || baseVersion != known?.version) {
      walk.violations.add(
        '$name sent $what for ${_named(change.layout)}, having heard of '
        '${known?.version}',
      );
    }
    sent.add(change.value);

    final fault = walk.nextFault();
    final stays =
        walk.now.difference(change.claimedAt!) < const Duration(seconds: 50) &&
        walk.mayStayOnItsWay();
    walk.say('  $name sends $what: ${fault.name}${stays ? ', slowly' : ''}');

    final reaches = fault == _Fault.none || fault == _Fault.lost;
    (T?, _Outcome)? done;
    (T?, _Outcome) reachServer() => done ??= _reach(change, reach);
    if (stays) {
      final slow = flight = _Flight(() {
        if (reaches) reachServer();
      });
      if (walk.random.nextBool()) slow.reach();
      await slow.landed.future;
      if (session == _session) flight = null;
    }
    if (reaches) reachServer();

    void hear(_Outcome outcome) {
      if (session != _session) return;
      _hear(change, outcome, again: again != null);
    }

    switch (fault) {
      case _Fault.none:
        final (answer, outcome) = reachServer();
        hear(outcome);
        if (answer != null || outcome is _Landed) return answer as T;
        throw HomeLayoutChangedException((outcome as _Changed).current);
      case _Fault.dropped || _Fault.lost:
        hear(const _Failed());
        throw const HomeLayoutTransientException('no answer');
      case _Fault.throttled:
        if (session == _session) _throttled = true;
        hear(const _Failed());
        throw const HomeLayoutTransientException('slow down', statusCode: 429);
      case _Fault.broken:
        hear(const _Failed(counted: true));
        throw const HomeLayoutTransientException('broken', statusCode: 503);
      case _Fault.refused:
        hear(const _Failed(refused: true));
        throw HomeLayoutPermanentException(
          'refused',
          statusCode: walk.random.nextBool() ? 400 : 403,
        );
    }
  }

  /// Has the server do what a request for [change] asks, and checks what that
  /// replaced. A refusal because it holds another layout has no answer.
  (T?, _Outcome) _reach<T>(_Change change, (T, _Outcome) Function() reach) {
    final before = walk.server.own;
    final (T?, _Outcome) found;
    try {
      found = reach();
    } on HomeLayoutChangedException catch (refusal) {
      return (null, _Changed(refusal.current));
    }
    if (identical(walk.server.own, before)) return found;
    final replaced = _valueOf(before);
    if (replaced != _valueOf(known) && !sent.contains(replaced)) {
      walk.violations.add(
        '$name put ${_named(change.layout)} over $replaced, which it never saw',
      );
    }
    if (change.number < _newestTaken) {
      walk.violations.add(
        '$name put ${_named(change.layout)} over a newer change of its own',
      );
    }
    _newestTaken = change.number;
    return found;
  }

  /// The change the queue says is on its way, which is never more than one.
  Future<_Change?> _changeOnItsWay() async {
    final held = [
      for (final row in await _queueRows())
        if (row.claimedAt case final at? when row.status == 'inProgress')
          if (!at.isBefore(walk.now.subtract(SyncQueueEntry.claimLease)))
            (id: row.id, at: at),
    ];
    if (held.length != 1) {
      walk.violations.add('$name has ${held.length} changes on their way');
      return null;
    }
    for (final change in queued) {
      if (change.id == held.single.id) {
        return change..claimedAt = held.single.at;
      }
    }
    return null;
  }

  /// Takes in what a request for [change] came to. [again] is whether it was
  /// sent over an older layout of this device's own.
  void _hear(_Change change, _Outcome outcome, {required bool again}) {
    switch (outcome) {
      case _Landed(:final stored):
        queued.removeRange(0, queued.indexOf(change) + 1);
        known = stored;
        sent.clear();
        _turns++;
      case _Changed(:final current)
          when !again && sent.contains(_valueOf(current)):
        known = current;
        _resending = change;
      case _Changed(:final current):
        queued.clear();
        own = current?.layout;
        known = current;
        sent.clear();
        adoption++;
        dropped++;
        _turns++;
      case _Failed(:final counted, :final refused):
        change.claimedAt = null;
        if (!identical(change, queued.last)) {
          // A newer one waits behind it, and holds the whole layout.
          queued.remove(change);
          return;
        }
        if (counted) change.failures++;
        change.refused = refused;
    }
  }

  void landAnswer() {
    walk.say('$name has the answer to its request');
    flight!.landed.complete();
  }

  // ── Time and checks ────────────────────────────────────────────────────

  /// What the clock brings: an answer that has been on its way for long, and
  /// the pass asked for after a 429.
  void tick() {
    if (flight != null) {
      final claimedAt = [
        for (final change in queued) ?change.claimedAt,
      ].reduce((a, b) => a.isAfter(b) ? a : b);
      if (walk.now.difference(claimedAt) > const Duration(seconds: 60)) {
        landAnswer();
      }
    }
    final due = _passDue;
    if (due != null && !walk.now.isBefore(due)) {
      _passDue = null;
      drainPass();
    }
  }

  Future<List<({String id, String status, int retries, DateTime? claimedAt})>>
  _queueRows() async => [
    for (final entry in await _rowsOf(kUserId))
      (
        id: entry.id,
        status: entry.status,
        retries: entry.retryCount,
        claimedAt: entry.lastAttemptAt?.toUtc(),
      ),
  ];

  /// [userId]'s queue entries not yet completed, in queue order: the order
  /// they were made in, which is the table's own.
  Future<List<SyncQueueTableData>> _rowsOf(String userId) async => [
    for (final row in await db.select(db.syncQueueTable).get())
      if (row.userId == userId && row.status != 'completed') row,
  ];

  Future<String> _othersNow() async => [
    ...await _rowsOf(_kOtherUserId),
    for (final row in await db.select(db.homeLayoutsTable).get())
      if (row.userId == _kOtherUserId) row,
    for (final row in await db.select(db.homeLayoutSyncTable).get())
      if (row.userId == _kOtherUserId) row,
  ].join('\n');

  Future<void> check(String when) async {
    final why = '$name, $when; ${walk.describe()}';

    expect(
      await _homeLayouts.watch().first,
      HomeLayouts(
        own: own,
        serverDefault: serverDefault,
        everRead: everRead,
        adoption: adoption,
        dropped: dropped,
      ),
      reason: why,
    );

    final rows = await _rowsOf(kUserId);
    expect(
      rows.where((row) => row.status != 'inProgress').length,
      lessThanOrEqualTo(1),
      reason: 'the changes waiting to be sent: $rows; $why',
    );
    expect(
      [
        for (final row in rows)
          (
            row.id,
            (SyncOperation.deserialize(
              row.payload,
            ) as SaveHomeLayoutOperation).layout,
            row.retryCount >= SyncQueueEntry.maxRetries,
          ),
      ],
      [
        for (final change in queued) (change.id, change.layout, change.stuck),
      ],
      reason: why,
    );
    for (final row in rows) {
      expect(
        row.lastError ?? '',
        isNot(contains('HomeLayoutChanged')),
        reason: why,
      );
    }

    if (flight == null) {
      expect(_running, 0, reason: 'something has not ended; $why');
      expect(_resending, isNull, reason: 'it has to go again; $why');
      if (queued.length == 1 && queued.single.handedOver) {
        expect(
          queued.single.requests,
          isPositive,
          reason: 'handed over, and never sent; $why',
        );
      }
    }
    expect(_askedForPass, _throttled, reason: 'a pass after a 429; $why');
    _askedForPass = _throttled = false;

    expect(await _othersNow(), _others, reason: why);
  }
}

// ── The walk ─────────────────────────────────────────────────────────────

class _Walk {
  _Walk._(this.seed) : random = Random(seed);

  static Future<_Walk> open(int seed) async {
    final walk = _Walk._(seed);
    for (final device in walk.devices) {
      await device.seed();
    }
    return walk;
  }

  final int seed;
  final Random random;
  late final _Server server = _Server(random);
  late final List<_Device> devices = [
    _Device(this, 'phone'),
    _Device(this, 'laptop'),
  ];

  /// The devices' clock.
  DateTime now = DateTime.utc(2026, 12, 3, 9);

  /// What the walk found wrong where it couldn't fail at once: inside the
  /// sender's calls, whose throws the sender would judge.
  final List<String> violations = [];

  final List<String> _steps = [];
  int _changes = 0;

  /// Whether every request is answered, at once: the end of the walk.
  bool _calm = false;

  void say(String step) => _steps.add(step);

  int nextNumber() => ++_changes;

  _Fault nextFault() => _calm
      ? _Fault.none
      : switch (random.nextInt(20)) {
          < 11 => _Fault.none,
          < 13 => _Fault.dropped,
          < 16 => _Fault.lost,
          16 => _Fault.throttled,
          17 => _Fault.broken,
          _ => _Fault.refused,
        };

  bool mayStayOnItsWay() => !_calm && random.nextInt(4) == 0;

  Future<void> close() async {
    for (final device in devices) {
      await device.close();
    }
  }

  Future<void> run(int stepCount, {required bool giveUp}) async {
    for (final device in devices) {
      await device.begin();
    }
    for (var step = 0; step < stepCount; step++) {
      now = now.add(Duration(seconds: 1 + random.nextInt(40)));
      say('$step:');
      for (final device in devices) {
        device.tick();
      }
      await _settle();
      await _move(devices[random.nextInt(devices.length)]);
      await _check('after step $step');
    }
    await _finish(giveUp: giveUp);
  }

  Future<void> _move(_Device device) async {
    final options = <(int, FutureOr<void> Function())>[];
    void offer(int weight, FutureOr<void> Function() move) =>
        options.add((weight, move));

    offer(
      6,
      () => device.save(_kLayouts[random.nextInt(_kLayouts.length)]),
    );
    offer(2, () => device.save(null));
    if (device.adoption > 0) offer(1, device.saveFromOldRows);
    offer(4, device.drainPass);
    if (device.slowRead == null) {
      offer(3, device.readNow);
      offer(3, device.startRead);
    } else {
      offer(4, device.landRead);
      offer(1, device.loseRead);
    }
    if (device.flight != null) offer(6, device.landAnswer);
    if (device.stuck case final stuck?) {
      offer(4, () => device.retry(stuck));
      offer(4, () => device.discard(stuck));
    }
    offer(1, device.restart);
    offer(1, _changeDefault);
    offer(1, _saveFromNewerApp);
    if (devices.every((device) => device.flight == null)) offer(2, _waitLong);

    final total = options.fold(0, (sum, option) => sum + option.$1);
    var roll = random.nextInt(total);
    for (final (weight, move) in options) {
      if (roll < weight) return move();
      roll -= weight;
    }
  }

  void _changeDefault() {
    final layout = random.nextInt(4) == 0
        ? null
        : _kLayouts[random.nextInt(_kLayouts.length)];
    say('an admin makes ${_named(layout)} the default');
    server.theDefault = layout == null ? null : server.keep(layout);
  }

  void _saveFromNewerApp() {
    say('a newer app saves a layout this one cannot show');
    server.own = server.keep(null);
  }

  void _waitLong() {
    say('hours go by');
    now = now.add(Duration(minutes: 1 + random.nextInt(500)));
  }

  /// Lets everything under way go as far as it can.
  Future<void> _settle() => pumpEventQueue(times: 30);

  Future<void> _check(String when) async {
    await _settle();
    expect(violations, isEmpty, reason: '$when; ${describe()}');
    for (final device in devices) {
      await device.check(when);
    }
  }

  /// Has every answer arrive, sends what is queued, or with [giveUp] discards
  /// what is stuck, and reads each device again.
  Future<void> _finish({required bool giveUp}) async {
    _calm = true;
    say('the end:');
    for (final device in devices) {
      if (device.flight != null) device.landAnswer();
      await _settle();
      if (device.slowRead != null) await device.landRead();
      await _check('as the answers arrive');
    }
    for (final device in devices) {
      if (device.stuck case final stuck?) {
        if (giveUp) {
          await device.discard(stuck);
        } else {
          device.retry(stuck);
        }
        await _check('as the last stuck change goes');
      }
      // Long enough for any wait after a failure.
      now = now.add(const Duration(hours: 7));
      device.drainPass();
      await _check('after the last pass');
      expect(device.queued, isEmpty, reason: describe());
    }
    for (final device in devices) {
      // A read can find its own layout withheld.
      do {
        await device.readNow();
        await _check('after the last read');
      } while (device.known != server.own);
      expect(device.own, server.own?.layout, reason: describe());
      expect(
        device.serverDefault,
        server.theDefault?.layout,
        reason: describe(),
      );
    }
  }

  String describe() {
    final shown = _steps.length > 120
        ? _steps.sublist(_steps.length - 120)
        : _steps;
    final cut = shown.length < _steps.length
        ? ' (the last ${shown.length} lines)'
        : '';
    return 'seed $seed; the walk so far$cut:\n  ${shown.join('\n  ')}';
  }
}
