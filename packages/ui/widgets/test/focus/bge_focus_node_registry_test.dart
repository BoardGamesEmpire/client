import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

/// Rows by id, each a button on its node from [nodes], after one on none.
class _Rows extends StatelessWidget {
  const _Rows({required this.ids, required this.nodes, this.around = false});

  final List<String> ids;
  final BgeFocusNodeRegistry<String> nodes;

  /// Whether a row's node goes around its button rather than on it.
  final bool around;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Column(
        children: [
          TextButton(onPressed: () {}, child: const Text('before')),
          for (final id in ids)
            if (around)
              Focus(
                key: ValueKey(id),
                focusNode: nodes.of(id),
                child: TextButton(onPressed: () {}, child: Text(id)),
              )
            else
              TextButton(
                key: ValueKey(id),
                focusNode: nodes.of(id),
                onPressed: () {},
                child: Text(id),
              ),
        ],
      ),
    ),
  );
}

Matcher get _isDisposed => throwsA(
  isA<FlutterError>().having((e) => '$e', 'message', contains('disposed')),
);

bool _live(FocusNode node) => ChangeNotifier.debugAssertNotDisposed(node);

Future<void> _tab(WidgetTester tester, {int times = 1}) async {
  for (var press = 0; press < times; press++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
}

void main() {
  late BgeFocusNodeRegistry<String> nodes;

  setUp(() => nodes = BgeFocusNodeRegistry(debugLabel: 'row'));
  tearDown(() => nodes.dispose());

  test('gives one node per id, and asking by index makes none', () {
    expect(nodes['a'], isNull);
    expect(nodes.nodes, isEmpty);

    final a = nodes.of('a');
    expect(nodes.of('a'), same(a));
    expect(nodes['a'], same(a));
    expect(nodes.of('b'), isNot(same(a)));
    expect(nodes.nodes, hasLength(2));
  });

  test('gives its nodes their label and flags', () {
    final node = nodes.of('a');
    expect(node.debugLabel, 'row a');
    expect(node.canRequestFocus, isTrue);
    expect(node.skipTraversal, isFalse);

    final around = BgeFocusNodeRegistry<int>(
      debugLabel: 'around row',
      canRequestFocus: false,
      skipTraversal: true,
    );
    addTearDown(around.dispose);
    expect(around.of(7).debugLabel, 'around row 7');
    expect(around.of(7).canRequestFocus, isFalse);
    expect(around.of(7).skipTraversal, isTrue);
  });

  testWidgets('a row gone after the frame has its node disposed, after the '
      'frame and not during it', (tester) async {
    await tester.pumpWidget(_Rows(ids: const ['a', 'b'], nodes: nodes));
    final a = nodes['a']!;
    final b = nodes['b']!;

    nodes.keepOnly(() => {'b'});
    expect(_live(a), isTrue, reason: 'before the frame');
    // Runs once the frame is built, before any post-frame callback. It can't
    // be taken off again, so it looks once.
    bool? liveInFrame;
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      liveInFrame ??= _live(a);
    });
    await tester.pumpWidget(_Rows(ids: const ['b'], nodes: nodes));

    expect(liveInFrame, isTrue, reason: 'during the frame');
    expect(() => _live(a), _isDisposed);
    expect(nodes['a'], isNull);
    expect(nodes['b'], same(b));
    expect(_live(b), isTrue);
  });

  testWidgets('a row gone and back within the frame keeps its node and its '
      'focus', (tester) async {
    await tester.pumpWidget(_Rows(ids: const ['a', 'b'], nodes: nodes));
    await _tab(tester, times: 2);
    final a = nodes['a']!;
    expect(a.hasPrimaryFocus, isTrue);

    var listed = {'b'};
    nodes.keepOnly(() => listed);
    listed = {'a', 'b'};
    nodes.keepOnly(() => listed);
    await tester.pumpWidget(_Rows(ids: const ['a', 'b'], nodes: nodes));

    expect(nodes['a'], same(a));
    expect(_live(a), isTrue);
    expect(a.hasPrimaryFocus, isTrue);
  });

  testWidgets('asks for the frame it waits on', (tester) async {
    await tester.pumpWidget(_Rows(ids: const ['a'], nodes: nodes));
    await tester.pumpAndSettle();
    expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);

    nodes.keepOnly(() => {'a'});

    expect(SchedulerBinding.instance.hasScheduledFrame, isTrue);
    await tester.pump();
  });

  testWidgets('disposed before the frame, the callback does nothing', (
    tester,
  ) async {
    final gone = BgeFocusNodeRegistry<String>(debugLabel: 'gone')..of('a');
    var asked = false;
    gone
      ..keepOnly(() {
        asked = true;
        return {};
      })
      ..dispose();
    await tester.pump();

    expect(asked, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('names the id that has focus, through a control inside its '
      'node', (tester) async {
    final around = BgeFocusNodeRegistry<String>(
      debugLabel: 'around',
      canRequestFocus: false,
    );
    addTearDown(around.dispose);
    await tester.pumpWidget(
      _Rows(ids: const ['a', 'b'], nodes: around, around: true),
    );
    expect(around.focused, isNull);

    await _tab(tester);
    expect(around.focused, isNull, reason: 'focus is on no row');
    await _tab(tester, times: 2);

    expect(around['b']!.hasPrimaryFocus, isFalse);
    expect(around.focused, 'b');
  });
}
