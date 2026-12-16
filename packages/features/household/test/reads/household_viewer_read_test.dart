import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:household/src/reads/household_viewer_read.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

const _id = 'hh_1';

Household _household() => Household(
  id: _id,
  name: 'Den',
  createdAt: DateTime.utc(2026, 10),
  updatedAt: DateTime.utc(2026, 10),
);

HouseholdMember _me(HouseholdRole? role) => HouseholdMember(
  id: 'm_me',
  userId: 'u_me',
  householdId: _id,
  role: role,
  createdAt: DateTime.utc(2026, 10),
  updatedAt: DateTime.utc(2026, 10),
);

/// The cache as a test writes it, and the two streams that say it changed.
class _FakeRepository implements HouseholdRepository {
  Household? household;
  HouseholdMember? member;

  /// Throws from the next reads when set.
  Object? readError;

  /// Throws from the next role reads when set.
  Object? memberError;

  /// Held reads, answered by hand, oldest first.
  final List<Completer<Household?>> held = [];
  bool holdReads = false;

  int reads = 0;

  final StreamController<List<HouseholdMember>> members =
      StreamController<List<HouseholdMember>>.broadcast();
  final StreamController<List<Household>> households =
      StreamController<List<Household>>.broadcast();

  /// The cache has changed: what a hydrate's write looks like from here.
  void wrote() {
    members.add([?member]);
    households.add([?household]);
  }

  @override
  Future<Household?> getHousehold(String id) {
    reads++;
    if (readError case final error?) return Future.error(error);
    if (holdReads) {
      final read = Completer<Household?>();
      held.add(read);
      return read.future;
    }
    return Future.value(household);
  }

  @override
  Future<HouseholdMember?> getCurrentUserMember(String householdId) {
    if (memberError case final error?) return Future.error(error);
    return Future.value(member);
  }

  @override
  Stream<List<HouseholdMember>> watchMembers(String householdId) =>
      members.stream;

  @override
  Stream<List<Household>> watchHouseholds() => households.stream;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeRepository repository;
  late StreamController<Hydration> hydration;
  late List<HouseholdViewerRead> reads;
  late StreamSubscription<HouseholdViewerRead> subscription;

  setUp(() {
    repository = _FakeRepository();
    hydration = StreamController<Hydration>.broadcast();
    reads = [];
  });

  tearDown(() async {
    await subscription.cancel();
    await hydration.close();
    await repository.members.close();
    await repository.households.close();
  });

  Future<void> watch({Stream<Hydration>? hydrationStream}) async {
    subscription = watchHouseholdViewer(
      repository: repository,
      householdId: _id,
      hydration: hydrationStream,
    ).listen(reads.add);
    await pumpEventQueue();
  }

  const running = Hydration(state: HydrationState.running);

  test('waits on a cold cache while a pass runs, then finds the household it '
      'writes', () async {
    await watch(hydrationStream: hydration.stream);
    hydration.add(running);
    await pumpEventQueue();

    expect(reads, [const HouseholdViewerWaiting()]);

    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner)
      ..wrote();
    await pumpEventQueue();

    expect(reads.last, isA<HouseholdViewerFound>());
    final found = reads.last as HouseholdViewerFound;
    expect(found.household.id, _id);
    expect(found.role, HouseholdRole.householdOwner);
  });

  test('waits for a hydration stream that has not spoken yet', () async {
    await watch(hydrationStream: hydration.stream);
    await pumpEventQueue();

    expect(reads, [const HouseholdViewerWaiting()]);
  });

  test('a pass that failed settles an absent household as not found, may be '
      'stale', () async {
    await watch(hydrationStream: hydration.stream);
    hydration.add(
      const Hydration(lastPassFailed: true),
    );
    await pumpEventQueue();

    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: true));
  });

  test('no hydration stream reads as settled', () async {
    await watch();

    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test('a stream that closes without speaking settles the household as not '
      'found', () async {
    await watch(hydrationStream: hydration.stream);
    expect(reads, [const HouseholdViewerWaiting()]);

    await hydration.close();
    await pumpEventQueue();

    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test('an absence an earlier pass confirmed is not waited out by the next '
      'pass', () async {
    await watch(hydrationStream: hydration.stream);
    hydration.add(
      const Hydration(state: HydrationState.running, everRefreshed: true),
    );
    await pumpEventQueue();

    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test('a household found, then gone while a pass runs, waits, then is not '
      'found once it settles', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner);
    await watch(hydrationStream: hydration.stream);
    hydration.add(const Hydration(state: HydrationState.refreshed));
    await pumpEventQueue();
    expect(reads.last, isA<HouseholdViewerFound>());

    // Removed elsewhere, and a pass is running when this learns of it.
    hydration.add(
      const Hydration(state: HydrationState.running, everRefreshed: true),
    );
    repository
      ..household = null
      ..member = null
      ..wrote();
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerWaiting());

    hydration.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test('a failed re-read keeps the last answer', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner);
    await watch();
    expect(reads.last, isA<HouseholdViewerFound>());
    final before = reads.length;

    repository
      ..readError = StateError('disposed')
      ..wrote();
    await pumpEventQueue();

    expect(reads, hasLength(before));
  });

  test('a failed first read counts as a household that is absent', () async {
    repository.readError = StateError('disposed');
    await watch();

    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test(
    'a failed re-read still lets a pass that settled change the answer',
    () async {
      await watch(hydrationStream: hydration.stream);
      hydration.add(running);
      await pumpEventQueue();
      expect(reads.last, const HouseholdViewerWaiting());

      repository.readError = StateError('disposed');
      hydration.add(
        const Hydration(state: HydrationState.failed, lastPassFailed: true),
      );
      await pumpEventQueue();

      expect(reads.last, const HouseholdViewerAbsent(refreshFailed: true));
    },
  );

  test('a found household with no role yet waits while the cache might still '
      'fill', () async {
    repository.household = _household();
    await watch(hydrationStream: hydration.stream);
    hydration.add(running);
    await pumpEventQueue();

    expect(reads.last, const HouseholdViewerWaiting());

    repository
      ..member = _me(HouseholdRole.householdMember)
      ..wrote();
    await pumpEventQueue();

    final found = reads.last as HouseholdViewerFound;
    expect(found.role, HouseholdRole.householdMember);
  });

  test('a found household with no role, once the pass has settled, is found '
      'with no role', () async {
    repository.household = _household();
    await watch();

    final found = reads.last as HouseholdViewerFound;
    expect(found.role, isNull);
  });

  test('a read that resolves after a newer one is dropped', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner)
      ..holdReads = true;
    await watch();
    // The first read is still out.
    expect(repository.held, hasLength(1));

    repository.members.add([_me(HouseholdRole.householdOwner)]);
    await pumpEventQueue();
    expect(repository.held, hasLength(2));

    final newer = _household().copyWith(name: 'Newer');
    repository.held[1].complete(newer);
    await pumpEventQueue();
    repository.held[0].complete(_household());
    await pumpEventQueue();

    expect((reads.last as HouseholdViewerFound).household.name, 'Newer');
  });

  test('a read that began before the pass settled does not say not found '
      'for rows the pass wrote after it (#572)', () async {
    await watch(hydrationStream: hydration.stream);
    hydration.add(running);
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerWaiting());

    repository.holdReads = true;
    // The running report starts a read, which reads the cache before the
    // pass writes its rows; then the pass settles, and a read starts again.
    hydration.add(running);
    await pumpEventQueue();
    hydration.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await pumpEventQueue();
    expect(repository.held, hasLength(2));

    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner);
    // The early read resolves with the cache as it was, empty.
    repository.held[0].complete(null);
    await pumpEventQueue();
    expect(reads.whereType<HouseholdViewerAbsent>(), isEmpty);

    repository.held[1].complete(_household());
    await pumpEventQueue();

    expect(reads.last, isA<HouseholdViewerFound>());
    expect(reads.whereType<HouseholdViewerAbsent>(), isEmpty);
  });

  test('a failed read does not cost a slower read its answer', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner)
      ..holdReads = true;
    await watch();
    expect(repository.held, hasLength(1));

    // A second read fails at once, before the first has answered.
    repository
      ..readError = StateError('disposed')
      ..members.add([_me(HouseholdRole.householdOwner)]);
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));

    repository.held[0].complete(_household());
    await pumpEventQueue();

    expect(reads.last, isA<HouseholdViewerFound>());
  });

  test('a failed role read shows the household, with the viewer unplaced '
      '(#572)', () async {
    repository
      ..household = _household()
      ..memberError = StateError('disposed');
    await watch(hydrationStream: hydration.stream);
    hydration.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await pumpEventQueue();

    expect(reads.whereType<HouseholdViewerAbsent>(), isEmpty);
    final found = reads.last as HouseholdViewerFound;
    expect(found.household.id, _id);
    expect(found.role, isNull);
  });

  test('a failed role read keeps the last role', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdAdmin);
    await watch();
    expect(
      (reads.last as HouseholdViewerFound).role,
      HouseholdRole.householdAdmin,
    );

    repository
      ..household = _household().copyWith(name: 'Renamed')
      ..memberError = StateError('disposed')
      ..wrote();
    await pumpEventQueue();

    final found = reads.last as HouseholdViewerFound;
    expect(found.household.name, 'Renamed');
    expect(found.role, HouseholdRole.householdAdmin);
  });

  /// A read started before a pass wrote its rows resolves empty after the
  /// pass's report has started a read of its own, so it is kept but not
  /// shown. Then the report's read fails, with the household written.
  Future<void> failTheReportRead({required bool retryFails}) async {
    await watch(hydrationStream: hydration.stream);
    hydration.add(running);
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerWaiting());

    repository
      ..holdReads = true
      ..wrote();
    await pumpEventQueue();
    hydration.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await pumpEventQueue();
    expect(repository.held, hasLength(3));

    repository.held[0].complete(null);
    repository.held[1].complete(null);
    await pumpEventQueue();
    expect(reads.whereType<HouseholdViewerAbsent>(), isEmpty);

    repository
      ..holdReads = false
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner)
      ..readError = retryFails ? StateError('busy') : null;
    repository.held[2].completeError(StateError('busy'));
    await pumpEventQueue();
  }

  test("a failed read for a pass's report reads again, rather than fall back "
      'on an empty read taken before the pass wrote (#572)', () async {
    await failTheReportRead(retryFails: false);

    expect(reads.whereType<HouseholdViewerAbsent>(), isEmpty);
    expect(reads.last, isA<HouseholdViewerFound>());
  });

  test('a failed read for a report is tried once more, not forever', () async {
    await failTheReportRead(retryFails: true);
    final tried = repository.reads;
    await pumpEventQueue();

    expect(repository.reads, tried);
    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));
  });

  test('a read started before a report, which succeeds after the report and '
      'its retry have failed, is shown', () async {
    repository.member = _me(HouseholdRole.householdOwner);
    await watch(hydrationStream: hydration.stream);
    hydration.add(running);
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerWaiting());

    // A read starts before the pass settles, and is still out after.
    repository.holdReads = true;
    repository.members.add([]);
    await pumpEventQueue();
    hydration.add(
      const Hydration(state: HydrationState.refreshed, everRefreshed: true),
    );
    await pumpEventQueue();
    expect(repository.held, hasLength(2));

    // The report's read fails, and so does its retry.
    repository.readError = StateError('busy');
    repository.held[1].completeError(StateError('busy'));
    await pumpEventQueue();
    expect(reads.last, const HouseholdViewerAbsent(refreshFailed: false));

    // The earlier read is newer than the answer fallen back on.
    repository.held[0].complete(_household());
    await pumpEventQueue();

    final found = reads.last as HouseholdViewerFound;
    expect(found.household.id, _id);
    expect(found.role, HouseholdRole.householdOwner);
  });

  test('cancelling waits for the watched streams to let go', () async {
    final released = Completer<void>();
    final held = StreamController<Hydration>(onCancel: () => released.future);
    await watch(hydrationStream: held.stream);

    var cancelled = false;
    final cancelling = subscription.cancel().then((_) => cancelled = true);
    await pumpEventQueue();
    expect(cancelled, isFalse);

    released.complete();
    await cancelling;
    expect(cancelled, isTrue);
  });

  test('cancelling stops the reads', () async {
    await watch(hydrationStream: hydration.stream);
    await subscription.cancel();
    final before = repository.reads;

    repository.wrote();
    hydration.add(running);
    await pumpEventQueue();

    expect(repository.reads, before);
    expect(repository.members.hasListener, isFalse);
    expect(repository.households.hasListener, isFalse);
    expect(hydration.hasListener, isFalse);
  });

  test('errors on a watched stream leave the last answer standing', () async {
    repository
      ..household = _household()
      ..member = _me(HouseholdRole.householdOwner);
    await watch(hydrationStream: hydration.stream);
    hydration.add(const Hydration(state: HydrationState.refreshed));
    await pumpEventQueue();
    final before = reads.length;

    repository.members.addError(StateError('failed'));
    repository.households.addError(StateError('failed'));
    hydration.addError(StateError('failed'));
    await pumpEventQueue();

    expect(reads, hasLength(before));
  });
}
