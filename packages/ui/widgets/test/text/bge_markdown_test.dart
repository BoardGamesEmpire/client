import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

void main() {
  late List<Uri> opened;

  setUp(() => opened = []);

  Future<void> show(
    WidgetTester tester,
    String markdown, {
    bool loadsImages = true,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: BgeTheme.light(),
      home: Scaffold(
        body: BgeMarkdown(
          markdown: markdown,
          onOpenLink: opened.add,
          imageAltLabel: (alt) => 'Picture: $alt',
          loadsImages: loadsImages,
        ),
      ),
    ),
  );

  String rendered(WidgetTester tester) => find
      .byType(RichText)
      .evaluate()
      .map((e) => (e.widget as RichText).text.toPlainText())
      .join('\n');

  /// Taps the link whose text is [text] in the rendered Markdown.
  void tapLink(WidgetTester tester, String text) {
    for (final element in find.byType(RichText).evaluate()) {
      (element.widget as RichText).text.visitChildren((span) {
        if (span is TextSpan && span.text == text) {
          (span.recognizer! as TapGestureRecognizer).onTap!();
          return false;
        }
        return true;
      });
    }
  }

  group('BgeMarkdown', () {
    testWidgets('never renders raw HTML', (tester) async {
      await show(
        tester,
        'Before <b>bold</b> <script>alert(1)</script> after.\n\n'
        '<div onclick="x">a block</div>\n\n'
        'Tail.',
      );

      // Inline tags are text; a block of HTML is not drawn at all.
      expect(
        rendered(tester),
        'Before <b>bold</b> <script>alert(1)</script> after.\nTail.',
      );
    });

    testWidgets('passes on http, https and mailto links, and no others', (
      tester,
    ) async {
      await show(
        tester,
        '[a](http://example.com) [b](https://example.com) '
        '[c](mailto:a@example.com) [d](javascript:alert(1)) '
        '[e](file:///etc/passwd)',
      );

      for (final text in ['a', 'b', 'c', 'd', 'e']) {
        tapLink(tester, text);
      }

      expect(opened, [
        Uri.parse('http://example.com'),
        Uri.parse('https://example.com'),
        Uri.parse('mailto:a@example.com'),
      ]);
    });

    testWidgets('shows an image it may not fetch as its description', (
      tester,
    ) async {
      await show(tester, '![The box](ftp://example.com/box.png)');

      expect(find.text('Picture: The box'), findsOneWidget);
    });

    testWidgets('fetches an https image', (tester) async {
      await show(tester, '![The box](https://example.com/box.png)');

      final image = tester.widget<Image>(find.byType(Image));
      final resized = image.image as ResizeImage;
      expect(
        (resized.imageProvider as NetworkImage).url,
        'https://example.com/box.png',
      );
      expect(find.text('Picture: The box'), findsNothing);
    });

    testWidgets('with loadsImages off fetches no image, and shows each as '
        'its description', (tester) async {
      await show(
        tester,
        '![The box](https://example.com/box.png)\n\n'
        '![The board](http://example.com/board.png)',
        loadsImages: false,
      );

      expect(find.byType(Image), findsNothing);
      expect(find.text('Picture: The box'), findsOneWidget);
      expect(find.text('Picture: The board'), findsOneWidget);
    });

    testWidgets("renders a bio's emphasis and list as text a screen reader "
        'reads', (tester) async {
      await show(tester, '**Hi**\n\n- one');

      expect(find.text('Hi'), findsOneWidget);
      expect(find.textContaining('one'), findsOneWidget);
    });
  });
}
