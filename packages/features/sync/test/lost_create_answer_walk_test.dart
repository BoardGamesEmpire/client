import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart' show EventAccessSource;
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/sync_queue.dart';

import 'support/harness.dart';

/// Another user whose household or event can carry the same create key as
/// one of this user's: keys are unique per creator only.
const _kOtherUserId = 'user-other';

/// A random walk of household and event creates whose answers get lost,
/// through the real sender, drain and repositories over real drift storage,
/// against a small model server (#599).
///
/// The moves: create a household or an event offline; send one by hand,
/// which may leave its request in flight; run the drain; let a request in
/// flight be answered, or fail, however late; start a hydrate, and land it
/// later; rename a record whose create has settled; retry or discard a stuck
/// create; an outage that loses every answer
/// until the queue is stuck; another user's record turning up
/// with the same key; and a device clock that moves past cooldowns and
/// claims. The server may apply a create and lose the answer, which the
/// sender hands back or counts, never hear of it, or refuse it, which parks
/// the op.
///
/// The oracle is the walk's own record of what each request came to and
/// what each hydrate read, never the repositories' answers. After every step
/// it checks:
/// - each household and event is listed once, under the local id until this
///   device has heard the server's, and under that one afterwards;
/// - it has the last name the user gave it, whatever arrives after;
/// - every create still queued is queued once, with its retry count;
/// - a local id answers with the server's id once its create has settled,
///   and not before.
///
/// A send whose create a hydrate settled meanwhile says it was delivered, under
/// the server's id, whatever its request came to.
///
/// The lists' own streams are watched throughout, and no emission may hold
/// both copies of a record, or drop one that wasn't discarded.
///
/// Each walk ends by answering everything in flight and sending everything
/// queued, stuck ones retried. The queue is then empty, and the lists are the
/// server's.
void main() {
  // A failed walk prints its seed and its steps.
  // `--dart-define=WALKS=200` searches further, `--dart-define=FIRST_WALK=17
  // --dart-define=WALKS=1` walks one again, and `--dart-define=STEPS=600`
  // walks longer.
  const first = int.fromEnvironment('FIRST_WALK', defaultValue: 1);
  const walks = int.fromEnvironment('WALKS', defaultValue: 16);
  const steps = int.fromEnvironment('STEPS', defaultValue: 400);

  final covered = <String>{};
  var finished = 0;

  for (var seed = first; seed < first + walks; seed++) {
    test(
      'a create whose answer was lost settles once, in any order '
      '(seed $seed)',
      () async {
        final walk = await _Walk.open(seed, covered);
        addTearDown(walk.close);
        await walk.run(steps);
        finished++;
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  // A walk that never reached a case proves nothing about it. Only the
  // default walks promise them all, whichever order they run in.
  tearDownAll(() {
    if (first != 1 || finished < 16 || steps < 400) return;
    expect(covered, containsAll(_cases));
  });
}

/// What the walks have to have met between them, for each kind of record.
final Set<String> _cases = {
  for (final kind in _Kind.values) ...{
    '${kind.name}: a hydrate settled a pending create',
    '${kind.name}: a hydrate settled a create being sent',
    '${kind.name}: a hydrate settled a create counted for a retry',
    '${kind.name}: a hydrate settled a stuck create',
    '${kind.name}: a retry settled a create whose answer was lost',
    '${kind.name}: an answer came after a hydrate settled its create',
    '${kind.name}: an answer came after a hydrate, then a rename',
    '${kind.name}: a failure came after a hydrate settled its create',
    '${kind.name}: a discarded create came back from the server',
    "${kind.name}: another creator's record had the same key",
  },
};

enum _Kind { household, event }

/// Which copy of a record this device lists.
enum _Copy { none, local, server }

/// A household or event this device created, as the walk expects it.
class _Record {
  _Record(this.kind, this.localId, this.opId, this.name);

  final _Kind kind;
  final String localId;

  /// The name its create sends.
  final String name;

  /// Its create's queue entry.
  final String opId;

  _Copy listed = _Copy.local;

  /// Whether its create's op was completed, or discarded.
  bool completed = false;
  bool discarded = false;

  /// Whether the local id answers with the server's.
  bool moved = false;

  int retryCount = 0;

  /// Whether the server applied an attempt whose answer was lost.
  bool lost = false;

  /// Whether a hydrate, not an answer, settled it.
  bool hydrated = false;

  /// Whether the user renamed it since its create settled.
  bool renamed = false;

  bool get queued => !completed && !discarded;
  bool get stuck => queued && retryCount >= SyncQueueEntry.maxRetries;

  @override
  String toString() => '${kind.name} $localId';
}

/// What befalls one create request.
enum _Fault {
  answered,

  /// Never reached the server.
  offline,

  /// Applied, and no answer came back: handed back, uncounted.
  lost,

  /// Applied, and a 500 came back: counted.
  errored,

  /// Refused, which parks the op. Only for a create never applied, since a
  /// repeat of one that was answers with what it made.
  refused,
}

/// One row the server lists for this user.
typedef _Row = ({_Kind kind, String id, String? key, String createdBy});

/// A request in flight, and what it will come to.
typedef _InFlight = ({
  _Record record,
  Completer<void> answer,
  _Fault fault,
  Future<SyncDelivery> delivery,
});

/// A hydrate that has read its page and not written it.
typedef _Page = ({
  _Kind kind,
  List<_Row> rows,
  Map<String, String> names,
  int ticket,
  Map<String, String> memberships,
  Map<String, int> attendance,
});

class _Walk {
  _Walk._(this.seed, this.covered, this.h) : random = Random(seed);

  static Future<_Walk> open(int seed, Set<String> covered) async {
    return _Walk._(seed, covered, await Harness.open()).._start();
  }

  final int seed;
  final Set<String> covered;
  final Random random;
  final Harness h;

  late final SyncQueueDrain drain;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  final List<String> steps = [];
  final List<_Record> records = [];

  /// What the server lists, and the id it gave each key of this user's.
  final List<_Row> server = [];
  final Map<String, String> applied = {};

  /// The name the server has for each id.
  final Map<String, String> names = {};

  /// Another user's records this device has read.
  final Set<_Row> others = {};

  /// Each request the server saw and what it came to, not yet recorded.
  final List<({_Record record, _Fault fault})> outcomes = [];
  final List<_InFlight> inFlight = [];
  _Page? page;

  /// What the next request comes to, and whether its answer is held back.
  _Fault Function(_Record record) decide = (_) => _Fault.answered;
  bool holdNext = false;
  late Completer<void> _held;
  late _Fault _heldFault;
  Completer<void> _arrived = Completer<void>();

  /// Emissions that held both copies of a record, or lost one.
  final List<String> violations = [];
  final Set<_Record> _seen = {};

  void _start() {
    h.householdRemote.respond = (create) async {
      final made = await _request(create.clientRequestId, _Kind.household);
      return serverHousehold(id: made.id, name: made.name);
    };
    h.eventRemote.respond = (create) async {
      final made = await _request(create.clientRequestId, _Kind.event);
      return (
        snapshot: serverEvent(id: made.id, title: made.name),
        deletedAt: null,
      );
    };
    drain = SyncQueueDrain(
      queue: h.queue,
      sender: h.sender,
      collection: h.collection,
      now: h.deviceNow,
    );
    _subscriptions
      ..add(
        h.households.watchHouseholds().listen(
          (all) => _emitted(_Kind.household, [for (final it in all) it.id]),
        ),
      )
      ..add(
        h.events.watchAttendingEvents().listen(
          (all) => _emitted(_Kind.event, [for (final it in all) it.id]),
        ),
      );
  }

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await drain.close();
    await h.close();
  }

  void _emitted(_Kind kind, List<String> ids) {
    for (final record in records) {
      if (record.kind != kind) continue;
      final copies = [
        for (final id in ids)
          if (id == record.localId || id == applied[record.localId]) id,
      ];
      if (copies.length > 1) violations.add('$record listed as $copies');
      if (copies.isNotEmpty) _seen.add(record);
      if (copies.isEmpty && _seen.contains(record) && !record.discarded) {
        violations.add('$record dropped from $ids');
      }
    }
  }

  // ── The server ─────────────────────────────────────────────────────────

  /// One create request keyed by [key]: the server's id for it and its name
  /// as the server answered, which may be well before the answer arrives, or
  /// the failure the sender sees.
  Future<({String id, String name})> _request(String key, _Kind kind) async {
    final record = records.singleWhere((r) => r.localId == key);
    final fault = decide(record);
    if (fault != _Fault.offline && fault != _Fault.refused) {
      applied.putIfAbsent(key, () {
        final id = '${kind.name}-server-${applied.length + 1}';
        server.add((kind: kind, id: id, key: key, createdBy: kUserId));
        names[id] = record.name;
        return id;
      });
    }
    final name = names[applied[key]];
    if (holdNext) {
      holdNext = false;
      _heldFault = fault;
      final held = _held = Completer<void>();
      _arrived.complete();
      await held.future;
    }
    outcomes.add((record: record, fault: fault));
    return switch (fault) {
      _Fault.answered => (id: applied[key]!, name: name!),
      _Fault.offline || _Fault.lost => throw _transient(kind, null),
      _Fault.errored => throw _transient(kind, 500),
      _Fault.refused => throw switch (kind) {
        _Kind.household => const HouseholdRemotePermanentException(
          'refused',
          statusCode: 400,
        ),
        _Kind.event => const EventCreateRefusedException(
          'refused',
          statusCode: 403,
        ),
      },
    };
  }

  static Exception _transient(_Kind kind, int? statusCode) => switch (kind) {
    _Kind.household => HouseholdRemoteTransientException(
      'no answer',
      statusCode: statusCode,
    ),
    _Kind.event => EventRemoteTransientException(
      'no answer',
      statusCode: statusCode,
    ),
  };

  // ── The record ─────────────────────────────────────────────────────────

  void _cover(_Kind kind, String what) => covered.add('${kind.name}: $what');

  /// Records what each request that has ended did.
  void _recordOutcomes() {
    for (final (:record, :fault) in outcomes) {
      if (record.hydrated) {
        _cover(
          record.kind,
          fault == _Fault.answered
              ? 'an answer came after a hydrate settled its create'
              : 'a failure came after a hydrate settled its create',
        );
        if (record.renamed && fault == _Fault.answered) {
          _cover(record.kind, 'an answer came after a hydrate, then a rename');
        }
      }
      switch (fault) {
        case _Fault.answered:
          if (record.lost && record.queued) {
            _cover(
              record.kind,
              'a retry settled a create whose answer was lost',
            );
          }
          // A discard took this user's member row with the local household,
          // and the answer brings none, so it is listed again only by the
          // next hydrate. An event's answer carries its creator's place.
          if (!record.discarded || record.kind == _Kind.event) {
            record.listed = _Copy.server;
          }
          record.moved = true;
          if (!record.discarded) record.completed = true;
        case _Fault.offline:
          break;
        case _Fault.lost:
          record.lost = true;
        case _Fault.errored:
          record.lost = true;
          if (record.queued) record.retryCount++;
        case _Fault.refused:
          if (record.queued) {
            record.retryCount = max(
              record.retryCount,
              SyncQueueEntry.maxRetries,
            );
          }
      }
    }
    outcomes.clear();
  }

  // ── The moves ──────────────────────────────────────────────────────────

  Future<void> run(int count) async {
    for (var i = 0; i < count; i++) {
      await _step();
      await _verify();
    }
    await _finish();
  }

  Future<void> _step() => switch (random.nextInt(100)) {
    < 10 => _create(),
    < 30 => _send(),
    < 48 => _drain(),
    < 60 => _answer(),
    < 72 => _readPage(),
    < 84 => _landPage(),
    < 88 => _settleStuck(),
    < 90 => _twin(),
    < 93 => _outage(),
    < 98 => _rename(),
    _ => _advance(),
  };

  _Fault _anyFault(_Record record) => switch (random.nextInt(100)) {
    < 25 => _Fault.answered,
    < 33 => _Fault.offline,
    < 50 => _Fault.lost,
    < 92 => _Fault.errored,
    _ => applied.containsKey(record.localId) ? _Fault.errored : _Fault.refused,
  };

  T? _pick<T>(Iterable<T> from) {
    final all = [...from];
    return all.isEmpty ? null : all[random.nextInt(all.length)];
  }

  Future<void> _create() async {
    if (records.where((r) => r.queued).length >= 6) return;
    final name = 'Record ${records.length}';
    final kind = _pick(_Kind.values)!;
    switch (kind) {
      case _Kind.household:
        final made = await h.households.create(name: name);
        records.add(_Record(kind, made.household.id, made.syncQueueId, name));
      case _Kind.event:
        final made = await h.events.create(eventDraft(title: name));
        records.add(_Record(kind, made.event.id, made.syncQueueId, name));
    }
    steps.add('create ${records.last}');
  }

  /// Sends one create as a form does, its answer perhaps held back.
  Future<void> _send() async {
    final record = _pick(records.where((r) => r.queued));
    if (record == null) return;
    decide = _anyFault;
    holdNext = random.nextBool();
    _arrived = Completer<void>();
    final operation = (await h.entry(record.opId)).operation;
    final delivery = h.sender.deliver(record.opId, operation);
    await Future.any([delivery, _arrived.future]);
    holdNext = false;
    if (_arrived.isCompleted) {
      inFlight.add((
        record: record,
        answer: _held,
        fault: _heldFault,
        delivery: delivery,
      ));
      steps.add('send $record, in flight: ${_heldFault.name}');
      return;
    }
    steps.add('send $record: ${_outcomes()}');
    _recordOutcomes();
  }

  Future<void> _drain() async {
    decide = _anyFault;
    await drain.drainAfterChange();
    steps.add('drain: ${_outcomes()}');
    _recordOutcomes();
  }

  /// Every answer is lost for long enough that each queued create gets stuck.
  Future<void> _outage() async {
    decide = (_) => _Fault.errored;
    for (var i = 0; i < SyncQueueEntry.maxRetries; i++) {
      h.advance(const Duration(hours: 7));
      // A pass stops at the first failure, so one per create is enough.
      for (var pass = 0; pass < records.length; pass++) {
        await drain.drainAfterChange();
      }
      _recordOutcomes();
    }
    steps.add('an outage');
  }

  String _outcomes() => outcomes.isEmpty
      ? 'nothing sent'
      : outcomes.map((o) => '${o.record} ${o.fault.name}').join(', ');

  /// Ends one request in flight.
  Future<void> _answer() async {
    final ending = _pick(inFlight);
    if (ending == null) return;
    inFlight.remove(ending);
    // Days can pass here with a request still out, and the drain deletes a
    // completed entry after one. None is left to say the create settled then.
    final kept = await h.queue.getEntry(ending.record.opId) != null;
    ending.answer.complete();
    final delivery = await ending.delivery;
    steps.add('late ${ending.fault.name} for ${ending.record}');
    if (ending.record.completed && kept) {
      final id = applied[ending.record.localId];
      expect(
        delivery,
        switch (ending.record.kind) {
          _Kind.household => isA<SyncDelivered>().having(
            (d) => d.householdId,
            'householdId',
            id,
          ),
          _Kind.event => isA<SyncDelivered>().having(
            (d) => d.eventId,
            'eventId',
            id,
          ),
        },
        reason: _describe(),
      );
    }
    _recordOutcomes();
  }

  /// Reads one list as its hydrator does: what it may purge, then the
  /// ticket, then the page.
  Future<void> _readPage() async {
    if (page != null) return;
    final kind = _pick(_Kind.values)!;
    page = (
      kind: kind,
      memberships: await h.households.purgeableMemberships(),
      attendance: await h.events.purgeableAttendance(),
      ticket: switch (kind) {
        _Kind.household => h.households.readTicket(),
        _Kind.event => h.events.readTicket(),
      },
      rows: [
        for (final row in server)
          if (row.kind == kind) row,
      ]..shuffle(random),
      names: {...names},
    );
    steps.add('read a ${kind.name} page of ${page!.rows.length}');
  }

  /// Writes the page read, as its hydrator does, and purges against it.
  Future<void> _landPage() async {
    final read = page;
    if (read == null) return;
    page = null;
    final ids = {for (final row in read.rows) row.id};

    // What each create this page settles was waiting on, before it lands.
    final settles = <_Record, String>{};
    for (final record in records) {
      if (!record.queued || !ids.contains(applied[record.localId])) continue;
      final status = (await h.entry(record.opId)).status;
      settles[record] = record.stuck
          ? 'a stuck create'
          : switch (status) {
              SyncStatus.failed => 'a create counted for a retry',
              SyncStatus.inProgress => 'a create being sent',
              _ => 'a pending create',
            };
    }

    final Set<String> purged;
    switch (read.kind) {
      case _Kind.household:
        for (final row in read.rows) {
          await h.households.cacheHouseholdWithRoster(
            serverHousehold(id: row.id, name: read.names[row.id]!),
            [
              for (final userId in [kUserId, _kOtherUserId])
                _member(row.id, userId),
            ],
            ticket: read.ticket,
            createKey: switch (row.key) {
              final key? => (clientRequestId: key, createdById: row.createdBy),
              null => null,
            },
          );
        }
        purged = await h.households.purgeHouseholdsAbsentFrom(
          ids,
          purgeable: read.memberships,
        );
      case _Kind.event:
        await h.events.cacheEvents(
          [for (final row in read.rows) _listRow(row, read.names[row.id]!)],
          source: EventAccessSource.attending,
          ticket: read.ticket,
        );
        purged = await h.events.purgeAttendanceAbsentFrom(
          ids,
          purgeable: read.attendance,
          ticket: read.ticket,
        );
    }
    steps.add('land a ${read.kind.name} page of ${ids.length}');
    expect(purged, isEmpty, reason: _describe());

    for (final MapEntry(key: record, value: state) in settles.entries) {
      _cover(record.kind, 'a hydrate settled $state');
      record
        ..completed = true
        ..moved = true
        ..hydrated = true;
    }
    for (final record in records) {
      if (record.kind != read.kind || !ids.contains(applied[record.localId])) {
        continue;
      }
      if (record.discarded && record.listed == _Copy.none) {
        _cover(record.kind, 'a discarded create came back from the server');
      }
      record.listed = _Copy.server;
    }
    for (final row in read.rows) {
      if (row.createdBy == kUserId) continue;
      others.add(row);
      if (records.any((r) => r.localId == row.key && r.queued)) {
        _cover(row.kind, "another creator's record had the same key");
      }
    }
  }

  static HouseholdMember _member(String householdId, String userId) =>
      HouseholdMember(
        id: 'm-$householdId-$userId',
        userId: userId,
        householdId: householdId,
        role: HouseholdRole.householdMember,
        createdAt: DateTime.utc(2026, 10),
        updatedAt: DateTime.utc(2026, 10),
      );

  /// [row], called [name], as `GET /events` lists it: no roster, and the
  /// user's own answer.
  static EventSnapshot _listRow(_Row row, String name) {
    final snapshot = serverEvent(id: row.id, title: name);
    return snapshot.copyWith(
      event: snapshot.event.copyWith(createdById: row.createdBy),
      attendees: null,
      attendance: EventAttendance(
        attendeeId: '${row.id}-host',
        status: EventParticipationStatus.attending,
        role: EventRole.host,
      ),
      clientRequestId: row.key,
    );
  }

  /// Retries a stuck create, or gives it up.
  Future<void> _settleStuck() async {
    final record = _pick(records.where((r) => r.stuck));
    if (record == null) return;
    if (random.nextBool()) {
      expect(await h.queue.retry(record.opId), isTrue, reason: _describe());
      record.retryCount = 0;
      steps.add('retry stuck $record');
      return;
    }
    // Marked first, since the lists emit while the discard runs.
    record.discarded = true;
    final discarded = await switch (record.kind) {
      _Kind.household => h.households.discardQueuedOp(record.opId),
      _Kind.event => h.events.discardQueuedOp(record.opId),
    };
    steps.add('discard $record');
    expect(discarded, isTrue, reason: _describe());
    record.listed = _Copy.none;
  }

  /// Renames a record whose create has settled, online, as its settings or
  /// its form do: the server takes the name, and its answer is cached. One
  /// whose create is still to be answered is chosen first, since that answer
  /// has the old name.
  Future<void> _rename() async {
    // Only once its move is stored: that is what tells a late answer that the
    // create has settled.
    bool mayRename(_Record r) => r.moved && r.listed == _Copy.server;
    final answers = inFlight.where((it) => it.fault == _Fault.answered);
    final record =
        _pick(answers.map((it) => it.record).where(mayRename)) ??
        _pick(records.where(mayRename));
    if (record == null) return;
    final id = applied[record.localId]!;
    final name = names[id] = 'Renamed ${steps.length}';
    record.renamed = true;
    switch (record.kind) {
      case _Kind.household:
        await h.households.cacheHousehold(serverHousehold(id: id, name: name));
      case _Kind.event:
        expect(
          await h.events.cacheEventRow(serverEvent(id: id, title: name).event),
          isTrue,
          reason: _describe(),
        );
    }
    steps.add('rename $record to $name');
  }

  /// Another user's record turns up with the key of one of this user's.
  Future<void> _twin() async {
    final record = _pick(records.where((r) => r.queued));
    if (record == null) return;
    final id = '${record.kind.name}-other-${server.length}';
    names[id] = 'Theirs';
    server.add((
      kind: record.kind,
      id: id,
      key: record.localId,
      createdBy: _kOtherUserId,
    ));
    steps.add("another user's ${record.kind.name} with the key of $record");
  }

  Future<void> _advance() async {
    final by = _pick(const [
      Duration(minutes: 3),
      Duration(minutes: 15),
      Duration(hours: 2),
      Duration(hours: 7),
    ])!;
    h.advance(by);
    steps.add('$by later');
  }

  /// Answers everything in flight, sends everything queued, and reads both
  /// lists afresh.
  Future<void> _finish() async {
    while (inFlight.isNotEmpty) {
      await _answer();
      await _verify();
    }
    await _landPage();
    await _verify();

    decide = (_) => _Fault.answered;
    for (var round = 0; records.any((r) => r.queued); round++) {
      expect(round, lessThan(10), reason: 'still queued; ${_describe()}');
      for (final record in records.where((r) => r.stuck)) {
        expect(await h.queue.retry(record.opId), isTrue, reason: _describe());
        record.retryCount = 0;
      }
      h.advance(const Duration(hours: 7));
      await drain.drainAfterChange();
      steps.add('the last drain: ${_outcomes()}');
      _recordOutcomes();
      await _verify();
    }

    for (final kind in _Kind.values) {
      while (page?.kind != kind) {
        page = null;
        await _readPage();
      }
      await _landPage();
      await _verify();
      expect(
        await _listed(kind),
        unorderedEquals([
          for (final row in server)
            if (row.kind == kind) (row.id, names[row.id]),
        ]),
        reason: 'the ${kind.name} list is the server’s; ${_describe()}',
      );
    }
    await h.queue.purgeCompleted();
    expect(await h.queue.getAllEntries(), isEmpty, reason: _describe());
  }

  // ── The check ──────────────────────────────────────────────────────────

  /// The id and name of each record this device lists.
  Future<List<(String, String?)>> _listed(_Kind kind) async => switch (kind) {
    _Kind.household => [
      for (final it in await h.households.getHouseholds()) (it.id, it.name),
    ],
    _Kind.event => [
      for (final it in await h.events.watchAttendingEvents().first)
        (it.id, it.title),
    ],
  };

  /// What [record] is listed as, or null where it isn't. Every rename is made
  /// here, so the server's name for it is the last one the user gave it.
  (String, String?)? _expected(_Record record) => switch (record.listed) {
    _Copy.none => null,
    _Copy.local => (record.localId, record.name),
    _Copy.server => (
      applied[record.localId]!,
      names[applied[record.localId]],
    ),
  };

  Future<void> _verify() async {
    await pumpEventQueue();
    final why = _describe();
    expect(violations, isEmpty, reason: why);

    for (final kind in _Kind.values) {
      expect(
        await _listed(kind),
        unorderedEquals([
          for (final record in records)
            if (record.kind == kind) ?_expected(record),
          for (final row in others)
            if (row.kind == kind) (row.id, names[row.id]),
        ]),
        reason: 'the ${kind.name} list; $why',
      );
    }

    expect(
      {
        for (final entry in await h.queue.getOutstandingEntries())
          entry.id: entry.retryCount,
      },
      {
        for (final record in records)
          if (record.queued) record.opId: record.retryCount,
      },
      reason: 'the queue; $why',
    );

    for (final record in records) {
      final answer = switch (record.kind) {
        _Kind.household => h.households.reconciledHouseholdId(record.localId),
        _Kind.event => h.events.reconciledEventId(record.localId),
      };
      expect(
        answer,
        record.moved ? applied[record.localId] : null,
        reason: 'where $record went; $why',
      );
    }
  }

  String _describe() {
    const most = 60;
    final cut = steps.length > most ? ', its last $most steps' : '';
    final shown = steps.skip(max(0, steps.length - most));
    return 'seed $seed; the walk so far$cut:\n  ${shown.join('\n  ')}';
  }
}
