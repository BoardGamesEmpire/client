import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

Widget _host({required Widget child, double scale = 1.0}) => MaterialApp(
  theme: BgeTheme.light(),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  for (final (scale, size) in [(1.0, 16.0), (2.0, 32.0), (3.0, 32.0)]) {
    testWidgets(
      'scales with the text, and stops at the largest scale the app supports '
      '($scale)',
      (tester) async {
        await tester.pumpWidget(_host(scale: scale, child: const BgeSpinner()));

        expect(tester.getSize(find.byType(BgeSpinner)), Size.square(size));
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets("in an icon's place, is the icon's size at any text scale "
        '($scale)', (tester) async {
      await tester.pumpWidget(
        _host(
          scale: scale,
          child: const IconTheme(
            data: IconThemeData(size: 24),
            child: BgeSpinner.icon(),
          ),
        ),
      );

      expect(tester.getSize(find.byType(BgeSpinner)), const Size.square(24));
    });
  }

  testWidgets("draws in the control's, the label's or the theme's colour", (
    tester,
  ) async {
    const control = Color(0xFF112233);
    const label = Color(0xFF445566);

    Future<Color?> drawn(Widget spinner) async {
      await tester.pumpWidget(
        _host(
          child: IconTheme(
            data: const IconThemeData(size: 24, color: control),
            child: DefaultTextStyle(
              style: const TextStyle(color: label),
              child: spinner,
            ),
          ),
        ),
      );
      return tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .color;
    }

    expect(await drawn(const BgeSpinner()), control);
    expect(await drawn(const BgeSpinner.icon()), control);
    expect(await drawn(const BgeSpinner(tint: BgeSpinnerTint.label)), label);
    expect(await drawn(const BgeSpinner(tint: BgeSpinnerTint.theme)), isNull);
  });

  testWidgets('says nothing to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(
        child: Semantics(
          container: true,
          label: 'Saving',
          child: const BgeSpinner(),
        ),
      ),
    );

    final node = tester.getSemantics(find.bySemanticsLabel('Saving'));
    expect(node.getSemanticsData().label, 'Saving');
    expect(node.childrenCount, 0, reason: 'no node under the spinner');
    expect(
      find.descendant(
        of: find.byType(BgeSpinner),
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });
}
