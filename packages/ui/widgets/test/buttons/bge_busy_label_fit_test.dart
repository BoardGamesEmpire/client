import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A button's label beside a spinner or an icon wraps, and is never cut
/// (#1395), on the smallest phone at 2.0 text.
///
/// A file of its own because it loads Roboto, which then draws every label
/// in the file.
void main() {
  setUpAll(loadPlatformLabelFont);

  Future<void> pump(WidgetTester tester, Widget child) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(BgeTokens.spaceMdValue),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  /// Checks that [label] takes more than one line and is not cut.
  void expectWrapped(WidgetTester tester, String label) {
    expect(tester.takeException(), isNull);
    final text = find.text(label);
    expect(text, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.didExceedMaxLines, isFalse);
    final line = paragraph.getFullHeightForCaret(const TextPosition(offset: 0));
    expect(
      paragraph.size.height,
      greaterThan(line * 1.5),
      reason: '"$label" wraps',
    );
  }

  testWidgets('a label in flight wraps and is whole', (tester) async {
    const label = 'Creating account, please wait';
    await pump(
      tester,
      const BgeSubmitButton(
        label: 'Create account',
        progressLabel: label,
        submitting: true,
        onPressed: null,
      ),
    );

    expectWrapped(tester, label);
    expectWholeWords(tester, find.text(label));
  });

  testWidgets('a resting label with an icon wraps and is whole', (
    tester,
  ) async {
    const label = 'Refresh the household and try again';
    await pump(
      tester,
      BgeSubmitButton(label: label, icon: Icons.refresh, onPressed: () {}),
    );

    expectWrapped(tester, label);
    expectWholeWords(tester, find.text(label));
  });

  testWidgets('one long word breaks and does not overflow', (tester) async {
    // Wider than the button, so it has to break inside.
    const label = 'Haushaltsmitgliedschaftsanfrage';
    await pump(
      tester,
      const BgeSubmitButton(
        label: 'Senden',
        progressLabel: label,
        submitting: true,
        onPressed: null,
      ),
    );

    expectWrapped(tester, label);
  });

  testWidgets("Try again's label is whole while it retries", (tester) async {
    const label = 'Creating account, please wait';
    await pump(
      tester,
      BgeErrorState(
        icon: Icons.cloud_off,
        title: 'No connection',
        body: 'Check the network.',
        retryLabel: 'Try again',
        retryProgressLabel: label,
        retrying: true,
        onRetry: () {},
      ),
    );

    expectWrapped(tester, label);
    expectWholeWords(tester, find.text(label));
  });
}
