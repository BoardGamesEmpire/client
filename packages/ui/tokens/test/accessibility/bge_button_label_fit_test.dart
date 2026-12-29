import 'package:bge_test_support/platform_fonts.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A button label that wraps keeps every glyph (#764).
///
/// The focus ring's builder makes Flutter clip these buttons to their shape,
/// label and all. Each is drawn beside its twin with `Clip.none`, which
/// draws the label whole.
///
/// A file of its own because it loads Roboto, which then draws every label
/// in the file. The test font's glyphs are solid blocks that fill their line
/// to its corners, as no letter does.
void main() {
  setUpAll(loadPlatformLabelFont);

  const buttonKey = Key('button');

  // Long enough to reach a stadium's curves past an icon too.
  const longest =
      "Linking Acme Corporate Single Sign-On isn't available in this app yet. "
      'Link it from the web app.';

  // The clip changes the outline's own anti-aliasing, by about 100 pixels
  // whatever the label. That isn't a glyph, so the outline is off.
  const noOutline = ButtonStyle(
    side: WidgetStatePropertyAll(BorderSide.none),
  );

  final buttons = <String, Widget Function(Clip? clip, String label)>{
    'TextButton()': (clip, label) => TextButton(
      key: buttonKey,
      clipBehavior: clip,
      onPressed: () {},
      child: Text(label),
    ),
    'ElevatedButton()': (clip, label) => ElevatedButton(
      key: buttonKey,
      clipBehavior: clip,
      onPressed: () {},
      child: Text(label),
    ),
    'OutlinedButton()': (clip, label) => OutlinedButton(
      key: buttonKey,
      clipBehavior: clip,
      style: noOutline,
      onPressed: () {},
      child: Text(label),
    ),
    'OutlinedButton.icon()': (clip, label) => OutlinedButton.icon(
      key: buttonKey,
      clipBehavior: clip,
      style: noOutline,
      onPressed: () {},
      icon: const Icon(Icons.login),
      label: Text(label),
    ),
  };

  for (final MapEntry(key: name, value: build) in buttons.entries) {
    testWidgets('$name keeps every glyph pixel of a label that wraps at 320dp '
        'and 2.0 text', (tester) async {
      useViewSize(tester, const Size(320, 800));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final boundary = GlobalKey();

      Future<Pixels> draw(Clip? clip, String label) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: BgeTheme.light(),
            home: RepaintBoundary(
              key: boundary,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(children: [build(clip, label)]),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return capturePixels(tester, boundary);
      }

      for (final label in [
        'Loading more games…',
        'Continue with Acme Corporate Single Sign-On',
        longest,
      ]) {
        final themed = await draw(null, label);
        final rect = tester.getRect(find.byKey(buttonKey));
        final lineTops = tester
            .renderObject<RenderParagraph>(find.text(label))
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length),
            )
            .map((box) => box.top.round())
            .toSet();
        expect(
          lineTops,
          hasLength(greaterThan(1)),
          reason: '"$label" wraps',
        );
        final whole = await draw(Clip.none, label);

        expect(
          pixelCentres(rect).where((p) => themed(p) != whole(p)),
          isEmpty,
          reason: 'glyph pixels the clip cut from "$label"',
        );
      }
    });
  }
}
