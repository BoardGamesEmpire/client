import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

/// A row that counts the taps it has taken, which only its [State] holds.
class _Row extends StatefulWidget {
  const _Row(this.name, {this.focusNode});

  final String name;
  final FocusNode? focusNode;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 100,
    child: TextButton(
      focusNode: widget.focusNode,
      onPressed: () => setState(() => taps++),
      child: Text('${widget.name} $taps'),
    ),
  );
}

Widget _list(
  List<String> names, {
  int firstIndex = 0,
  Map<String, FocusNode> nodes = const {},
}) => Scaffold(
  body: CustomScrollView(
    slivers: [
      BgeShortSliverList(
        firstIndex: firstIndex,
        rows: [
          for (final name in names)
            (ValueKey(name), _Row(name, focusNode: nodes[name])),
        ],
      ),
    ],
  ),
);

void main() {
  group('BgeShortSliverList (#1381)', () {
    testWidgets('a row far below the view is built and takes focus', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final names = [for (var n = 0; n < 30; n++) 'row $n'];
      await tester.pumpWidget(
        hostAtSize(tester, _list(names, nodes: {names.last: node})),
      );
      final last = find.byKey(ValueKey(names.last), skipOffstage: false);
      expect(last, findsOneWidget);
      expect(
        tester.getRect(last).top,
        greaterThan(tester.view.physicalSize.height * 2),
      );

      node.requestFocus();
      await tester.pump();

      expect(node.hasPrimaryFocus, isTrue);
    });

    testWidgets('a row keeps its state and its focus when one above it '
        'leaves', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final nodes = {'c': node};
      await tester.pumpWidget(
        hostAtSize(tester, _list(['a', 'b', 'c'], nodes: nodes)),
      );
      await tester.tap(find.text('c 0'));
      node.requestFocus();
      await tester.pump();
      State<StatefulWidget> stateOfC() => tester.state(
        find.descendant(
          of: find.byKey(const ValueKey('c')),
          matching: find.byType(_Row),
        ),
      );
      final before = stateOfC();
      expect(find.text('c 1'), findsOneWidget);

      await tester.pumpWidget(
        hostAtSize(tester, _list(['b', 'c'], nodes: nodes)),
      );
      await tester.pump();

      expect(stateOfC(), same(before));
      expect(find.text('c 1'), findsOneWidget);
      expect(node.hasPrimaryFocus, isTrue);
    });

    testWidgets("the rows' semantic indexes count on from firstIndex", (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      int? indexOf(String name) =>
          tester.getSemantics(find.byKey(ValueKey(name))).indexInParent;

      await tester.pumpWidget(
        hostAtSize(tester, _list(['a', 'b'], firstIndex: 3)),
      );

      expect(indexOf('a'), 3);
      expect(indexOf('b'), 4);

      await tester.pumpWidget(hostAtSize(tester, _list(['a', 'b'])));
      expect(indexOf('a'), 0);
      expect(indexOf('b'), 1);
      handle.dispose();
    });
  });
}
