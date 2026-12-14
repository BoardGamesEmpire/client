import 'dart:async';

import 'package:app_shell/src/widgets/late_caller_access.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/session.dart';
import 'package:di/di.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// The session's access, looked up when asked (#1290).
void main() {
  final allowed = FakeCallerAccessRepository.of({
    ResourceType.game: AccessExtent.all,
  });

  late DependencyContainerImpl container;
  late FakeSessionLease lease;
  late FakeCallerAccessRepository reader;
  late ValueNotifier<int> sessionLive;
  late LateCallerAccess access;

  setUp(() {
    container = DependencyContainerImpl();
    lease = FakeSessionLease();
    reader = FakeCallerAccessRepository();
    sessionLive = ValueNotifier(0);
    access = LateCallerAccess(container, lease, sessionLive);
  });

  tearDown(() {
    reader.dispose();
    sessionLive.dispose();
  });

  void install() => container.registerSingleton<CallerAccessRepository>(reader);

  test('is unknown until the reader is registered', () async {
    expect(access.current, const CallerAccess.unknown());

    install();
    reader.current = allowed;

    expect(access.current, allowed);
    await access.refresh();
    expect(reader.refreshCount, 1);
  });

  test(
    'a refresh before the reader is registered waits for it, then asks it',
    () async {
      var done = false;
      unawaited(access.refresh().then((_) => done = true));
      await pumpEventQueue();
      expect(done, isFalse);

      install();
      sessionLive.value++;
      await pumpEventQueue();

      expect(done, isTrue);
      expect(reader.refreshCount, 1);
    },
  );

  test(
    'a refresh waiting for the reader ends, asking nothing, when the '
    'session ends without one',
    () async {
      var done = false;
      unawaited(access.refresh().then((_) => done = true));
      await pumpEventQueue();

      lease.isLive = false;
      install();
      sessionLive.value++;
      await pumpEventQueue();

      expect(done, isTrue);
      expect(reader.refreshCount, 0);
    },
  );

  test(
    'a session going live finds the reader, and a listener hears its answer',
    () async {
      final heard = <CallerAccess>[];
      final subscription = access.changes.listen(heard.add);
      addTearDown(subscription.cancel);

      install();
      reader.current = allowed;
      await pumpEventQueue();
      expect(heard, isEmpty);

      sessionLive.value++;
      await pumpEventQueue();
      expect(heard, [allowed]);

      // And its answers from then on.
      reader.current = const CallerAccess.known({});
      await pumpEventQueue();
      expect(heard, [allowed, const CallerAccess.known({})]);
    },
  );

  test(
    'a session going live passes on no answer while the reader has none',
    () async {
      final heard = <CallerAccess>[];
      final subscription = access.changes.listen(heard.add);
      addTearDown(subscription.cancel);

      install();
      sessionLive.value++;
      await pumpEventQueue();
      expect(heard, isEmpty);

      reader.current = allowed;
      await pumpEventQueue();
      expect(heard, [allowed]);
    },
  );

  test('stops looking once the reader is found', () {
    install();
    expect(access.current, const CallerAccess.unknown());
    // Protected on ChangeNotifier, and the only way to see the page has
    // stopped listening to a signal that outlives it.
    // ignore: invalid_use_of_protected_member
    expect(sessionLive.hasListeners, isFalse);
  });

  test('stops looking once the session ends', () {
    lease.isLive = false;
    // As above.
    // ignore: invalid_use_of_protected_member
    expect(sessionLive.hasListeners, isFalse);
  });

  test(
    "a listener hears the reader's answer when a read finds it, then its "
    'answers from there on',
    () async {
      final heard = <CallerAccess>[];
      final subscription = access.changes.listen(heard.add);
      addTearDown(subscription.cancel);

      install();
      // Nothing has read the container yet.
      const none = CallerAccess.known({});
      reader.current = none;
      await pumpEventQueue();
      expect(heard, isEmpty);

      // A read the listener didn't make finds it, already answered: the
      // reader asked again would say nothing of an answer it holds.
      expect(access.current, none);
      await pumpEventQueue();
      expect(heard, [none]);

      reader.current = allowed;
      await pumpEventQueue();
      expect(heard, [none, allowed]);
    },
  );

  test('a listener that finds an answered reader hears its answer', () async {
    install();
    reader.current = allowed;

    final heard = <CallerAccess>[];
    final subscription = access.changes.listen(heard.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();

    expect(heard, [allowed]);
  });

  test('a listener after the reader was found hears it at once', () async {
    install();
    expect(access.current, const CallerAccess.unknown());

    final heard = <CallerAccess>[];
    final subscription = access.changes.listen(heard.add);
    addTearDown(subscription.cancel);
    reader.current = allowed;
    await pumpEventQueue();

    expect(heard, [allowed]);
  });

  test('every read of changes is the one stream', () {
    expect(identical(access.changes, access.changes), isTrue);
  });

  test("once the route's session has ended, a reader is never taken", () async {
    lease.isLive = false;
    install();
    reader.current = allowed;

    expect(access.current, const CallerAccess.unknown());
    await access.refresh();
    expect(reader.refreshCount, 0);
  });

  test(
    'built under a session already ended, a refresh asks nothing and does '
    'not wait',
    () async {
      lease.isLive = false;
      final ended = LateCallerAccess(container, lease, sessionLive);
      install();
      sessionLive.value++;

      await ended.refresh();
      expect(ended.current, const CallerAccess.unknown());
      expect(reader.refreshCount, 0);
    },
  );

  test('a reader found is kept after the session ends', () {
    install();
    reader.current = allowed;
    expect(access.current, allowed);

    lease.isLive = false;
    expect(access.current, allowed);
  });

  test('a cancelled listener stops the forwarding', () async {
    install();
    final heard = <CallerAccess>[];
    final subscription = access.changes.listen(heard.add);
    await pumpEventQueue();
    await subscription.cancel();

    reader.current = allowed;
    await pumpEventQueue();

    expect(heard, isEmpty);
  });
}
