import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

const _gap = 24.0;

/// Pins the gap that goes when its child draws nothing (#1477).
void main() {
  const box = Key('gap');
  const content = Key('content');

  Widget gapped(Widget? child, {double gap = _gap}) =>
      BgeGapAboveUnlessEmpty(key: box, gap: gap, child: child);

  Widget host(Widget child) => Directionality(
    textDirection: TextDirection.ltr,
    child: Align(alignment: Alignment.topLeft, child: child),
  );

  Size size(WidgetTester tester) => tester.getSize(find.byKey(box));

  testWidgets('a child that draws has the gap above it', (tester) async {
    await tester.pumpWidget(
      host(gapped(const SizedBox(key: content, width: 80, height: 40))),
    );

    expect(size(tester), const Size(80, 40 + _gap));
    expect(tester.getTopLeft(find.byKey(content)), const Offset(0, _gap));
  });

  testWidgets('a child with no height takes the gap with it', (tester) async {
    await tester.pumpWidget(host(gapped(const SizedBox(width: 80))));
    expect(size(tester).height, 0);

    await tester.pumpWidget(host(gapped(null)));
    expect(size(tester).height, 0);
  });

  testWidgets('a child that comes to draw, and stops, keeps its state', (
    tester,
  ) async {
    late StateSetter setHeight;
    var height = 0.0;
    await tester.pumpWidget(
      host(
        gapped(
          StatefulBuilder(
            builder: (context, setState) {
              setHeight = setState;
              return SizedBox(width: 80, height: height);
            },
          ),
        ),
      ),
    );
    final state = tester.state(find.byType(StatefulBuilder));
    expect(size(tester).height, 0);

    setHeight(() => height = 40);
    await tester.pump();
    expect(size(tester).height, 40 + _gap);

    setHeight(() => height = 0);
    await tester.pump();
    expect(size(tester).height, 0);
    expect(tester.state(find.byType(StatefulBuilder)), same(state));
  });

  testWidgets('another gap is laid out again', (tester) async {
    const child = SizedBox(width: 80, height: 40);
    await tester.pumpWidget(host(gapped(child)));
    await tester.pumpWidget(host(gapped(child, gap: 8)));

    expect(size(tester).height, 48);
  });

  testWidgets('a child taller than the room is held to what the gap leaves', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 100),
          child: gapped(const SizedBox(key: content, width: 80, height: 500)),
        ),
      ),
    );

    expect(size(tester).height, 100);
    expect(tester.getSize(find.byKey(content)).height, 100 - _gap);
  });

  testWidgets('says its height before layout, gap and all', (tester) async {
    for (final (height, expected) in [(40.0, 40 + _gap), (0.0, 0.0)]) {
      await tester.pumpWidget(
        host(gapped(SizedBox(width: 80, height: height))),
      );
      final render = tester.renderObject<RenderBox>(find.byKey(box));

      expect(render.getMinIntrinsicHeight(80), expected);
      expect(render.getMaxIntrinsicHeight(80), expected);
      expect(
        render.getDryLayout(const BoxConstraints(maxWidth: 80)),
        Size(80, expected),
      );
    }
  });
}
