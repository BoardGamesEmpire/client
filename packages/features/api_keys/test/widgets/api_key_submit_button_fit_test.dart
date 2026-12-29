import 'package:api_keys/src/widgets/api_key_submit_button.dart';
import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The API key forms' button on the smallest phone at 2.0 text: its busy
/// label wraps, is never cut, and stays in view (#1395).
///
/// A file of its own because it loads Roboto, which then draws every label
/// in the file.
void main() {
  setUpAll(loadPlatformLabelFont);

  testWidgets('a busy label wraps and is whole', (tester) async {
    // Longer than either English label, as a translation can be.
    const label = 'Saving your changes, please wait';
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(BgeTokens.spaceMdValue),
            child: Center(
              child: ApiKeySubmitButton(
                label: 'Save changes',
                busyLabel: label,
                busy: true,
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    final line = paragraph.getFullHeightForCaret(const TextPosition(offset: 0));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.size.height, greaterThan(line * 1.5));
    expectWholeWords(tester, find.text(label));
  });

  testWidgets('at the foot of the view, it stays in view as it grows', (
    tester,
  ) async {
    const size = Size(320, 640);
    final busy = ValueNotifier(false);
    addTearDown(busy.dispose);
    await tester.pumpWidget(
      hostAtSize(
        tester,
        size: size,
        textScale: 2,
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(height: 1200),
                ValueListenableBuilder(
                  valueListenable: busy,
                  builder: (context, value, _) => ApiKeySubmitButton(
                    label: 'Save',
                    busyLabel: 'Saving your changes, please wait',
                    busy: value,
                    onPressed: () => busy.value = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final button = find.byType(FilledButton);
    final resting = tester.getRect(button);
    expect(resting.bottom, size.height, reason: 'precondition');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    final grown = tester.getRect(button);
    expect(grown.height, greaterThan(resting.height), reason: 'precondition');
    expect(grown.bottom, size.height);
  });
}
