import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';

/// A layout store at [adoption], which queues every save made to that.
class _FakeHomeLayouts extends Fake implements HomeLayoutRepository {
  int adoption = 0;
  bool broken = false;
  final List<HomeLayout?> saved = [];
  final _known = StreamController<HomeLayouts>.broadcast();

  void say(HomeLayouts layouts) => _known.add(layouts);

  @override
  Stream<HomeLayouts> watch() => _known.stream;

  @override
  Future<QueuedHomeLayout?> save(
    HomeLayout? layout, {
    required int adoption,
  }) async {
    if (broken) throw StateError('disk full');
    if (adoption != this.adoption) return null;
    saved.add(layout);
    return (
      entryId: 'entry-${saved.length}',
      operation: SaveHomeLayoutOperation(layout),
    );
  }
}

/// A sender whose deliveries never end, or throw when [broken].
class _FakeSender extends Fake implements SyncOperationSender {
  final List<(String, HomeLayout?)> sent = [];
  bool broken = false;

  @override
  Future<SyncDelivery> deliver(String entryId, SyncOperation operation) {
    sent.add((entryId, (operation as SaveHomeLayoutOperation).layout));
    if (broken) throw StateError('the session ended');
    return Completer<SyncDelivery>().future;
  }
}

void main() {
  final layout = HomeLayout(const [HomeLayoutEntry(HomeSectionIds.stats)]);
  late _FakeHomeLayouts layouts;
  late _FakeSender sender;
  late int reads;
  late HomeLayoutSaver saver;
  late HomeLayoutRefresher refresher;
  late UserHomeLayoutEditing editing;

  setUp(() {
    layouts = _FakeHomeLayouts();
    sender = _FakeSender();
    reads = 0;
    saver = HomeLayoutSaver(() => sender);
    refresher = HomeLayoutRefresher(() async => reads++);
    editing = UserHomeLayoutEditing(
      repository: layouts,
      saver: saver,
      refresher: refresher,
    );
  });

  test('says what the device knows, as it changes', () async {
    const layouts1 = HomeLayouts(everRead: true);
    final layouts2 = HomeLayouts(own: layout, everRead: true, adoption: 1);
    final heard = <HomeLayouts>[];
    final sub = editing.watch().listen(heard.add);
    addTearDown(sub.cancel);

    layouts
      ..say(layouts1)
      ..say(layouts2);
    await pumpEventQueue();

    expect(heard, [layouts1, layouts2]);
  });

  for (final (what, wanted) in [
    ('a layout', layout),
    ('the default', null),
  ]) {
    test('saving $what is kept and sent, and answers before the send has '
        'ended', () async {
      expect(await editing.save(wanted, adoption: 0), isTrue);

      expect(layouts.saved, [wanted]);
      expect(sender.sent, [('entry-1', wanted)]);
    });
  }

  test('a save made to a layout since replaced answers false, and nothing is '
      'sent', () async {
    layouts.adoption = 2;

    expect(await editing.save(layout, adoption: 1), isFalse);

    expect(layouts.saved, isEmpty);
    expect(sender.sent, isEmpty);
  });

  test("a save the device can't keep fails, and nothing is sent", () async {
    layouts.broken = true;

    await expectLater(
      editing.save(layout, adoption: 0),
      throwsA(isA<StateError>()),
    );

    expect(sender.sent, isEmpty);
  });

  test("a send that can't be made fails nothing: the change is kept", () async {
    sender.broken = true;

    expect(await editing.save(layout, adoption: 0), isTrue);
    await pumpEventQueue();

    expect(layouts.saved, [layout]);
    expect(sender.sent, hasLength(1));
  });

  test('refreshing reads the server once', () {
    editing.refresh();

    expect(reads, 1);
  });

  test('with no server to ask, a save is still kept', () async {
    final alone = UserHomeLayoutEditing(repository: layouts)..refresh();

    expect(await alone.save(layout, adoption: 0), isTrue);

    expect(layouts.saved, [layout]);
    expect(reads, 0);
  });

  test('says no save was lost: one not sent stays queued', () async {
    expect(await editing.failures.toList(), isEmpty);
  });

  test('is the same over the same parts, made again or not', () {
    final again = UserHomeLayoutEditing(
      repository: layouts,
      saver: saver,
      refresher: refresher,
    );

    expect(again, editing);
    expect(again.hashCode, editing.hashCode);
    for (final other in [
      UserHomeLayoutEditing(
        repository: _FakeHomeLayouts(),
        saver: saver,
        refresher: refresher,
      ),
      UserHomeLayoutEditing(
        repository: layouts,
        saver: HomeLayoutSaver(() => sender),
        refresher: refresher,
      ),
      UserHomeLayoutEditing(repository: layouts, saver: saver),
    ]) {
      expect(other, isNot(editing));
    }
  });
}
