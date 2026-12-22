import 'dart:ui' show CheckedState;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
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
    int? headingBaseLevel,
    ThemeData? theme,
    bool highContrast = false,
  }) => tester.pumpWidget(
    MaterialApp(
      // Two themes in one test would be animated between.
      key: ValueKey((theme, highContrast)),
      theme: theme ?? BgeTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: Scaffold(
            body: BgeMarkdown(
              markdown: markdown,
              onOpenLink: opened.add,
              imageAltLabel: (alt) => 'Picture: $alt',
              loadsImages: loadsImages,
              headingBaseLevel: headingBaseLevel,
            ),
          ),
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

  /// The style the text [text] is drawn in, as the paragraph resolves it.
  TextStyle drawnStyle(WidgetTester tester, String text) {
    TextStyle? found;
    void walk(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is! TextSpan) return;
      if (span.text == text) found = style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, style);
      }
    }

    for (final element in find.byType(RichText).evaluate()) {
      walk((element.widget as RichText).text, const TextStyle());
    }
    return found!;
  }

  final themes = <String, ({ThemeData theme, bool highContrast})>{
    'light': (theme: BgeTheme.light(), highContrast: false),
    'dark': (theme: BgeTheme.dark(), highContrast: false),
    'high-contrast light': (
      theme: BgeTheme.highContrastLight(),
      highContrast: true,
    ),
    'high-contrast dark': (
      theme: BgeTheme.highContrastDark(),
      highContrast: true,
    ),
  };

  for (final MapEntry(key: name, value: (:theme, :highContrast))
      in themes.entries) {
    group('BgeMarkdown in $name', () {
      final scheme = theme.colorScheme;

      testWidgets('a link holds its contrast on every surface it sits on', (
        tester,
      ) async {
        await show(
          tester,
          '[a](https://example.com)',
          theme: theme,
          highContrast: highContrast,
        );

        final colour = drawnStyle(tester, 'a').color!;
        for (final surface in [
          scheme.surface,
          scheme.surfaceContainerLow,
          scheme.surfaceContainerHigh,
        ]) {
          expect(
            Wcag.contrastRatio(colour, surface),
            greaterThanOrEqualTo(highContrast ? 7 : 4.5),
          );
        }
      });

      testWidgets('a link is underlined in its own colour', (tester) async {
        await show(
          tester,
          'A [body](https://example.com)\n\n'
          '# A [heading](https://example.com)\n\n'
          '> A [quote](https://example.com)',
          theme: theme,
          highContrast: highContrast,
          headingBaseLevel: 2,
        );

        for (final text in ['body', 'heading', 'quote']) {
          final style = drawnStyle(tester, text);
          expect(style.decoration, TextDecoration.underline, reason: text);
          expect(style.decorationColor, style.color, reason: text);
        }
        for (final text in ['body', 'heading']) {
          expect(
            drawnStyle(tester, text).color,
            highContrast ? scheme.onSurface : scheme.primary,
            reason: text,
          );
        }
      });

      testWidgets('a task box holds 3:1 and says its state', (tester) async {
        final handle = tester.ensureSemantics();
        await show(
          tester,
          '- [x] a\n- [ ] b',
          theme: theme,
          highContrast: highContrast,
        );

        for (final (icon, checked) in [
          (Icons.check_box, CheckedState.isTrue),
          (Icons.check_box_outline_blank, CheckedState.isFalse),
        ]) {
          final colour = tester.widget<Icon>(find.byIcon(icon)).color!;
          for (final surface in [
            scheme.surface,
            scheme.surfaceContainerLow,
            scheme.surfaceContainerHigh,
            scheme.surfaceContainerHighest,
          ]) {
            expect(
              Wcag.contrastRatio(colour, surface),
              greaterThanOrEqualTo(3),
            );
          }
          final data = tester
              .getSemantics(find.byIcon(icon))
              .getSemanticsData();
          expect(data.flagsCollection.isChecked, checked);
          expect(data.label, isEmpty);
        }
        handle.dispose();
      });
    });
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

  group('BgeMarkdown headings', () {
    const outline =
        '# One\n\n## Two\n\n### Three\n\n#### Four\n\n##### Five\n\n'
        '###### Six\n\nBody.';

    /// The heading level of the node that says [label], or null when it is
    /// no heading.
    int? levelOf(WidgetTester tester, String label) {
      final data = tester.getSemantics(find.text(label)).getSemanticsData();
      return data.flagsCollection.isHeader ? data.headingLevel : null;
    }

    testWidgets('are plain text when no base level is given', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, outline);

      for (final label in ['One', 'Two', 'Three', 'Four', 'Five', 'Six']) {
        expect(levelOf(tester, label), isNull, reason: label);
      }
      expect(find.text('One'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('read at the base level counted up, to level 6 at most', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester, outline, headingBaseLevel: 2);

      expect(
        [
          for (final label in ['One', 'Two', 'Three', 'Four', 'Five', 'Six'])
            levelOf(tester, label),
        ],
        [2, 3, 4, 5, 6, 6],
      );
      expect(levelOf(tester, 'Body.'), isNull);
      handle.dispose();
    });

    testWidgets('keep the style they have with no base level', (tester) async {
      await show(tester, outline);
      final plain = [
        for (final label in ['One', 'Three', 'Six'])
          tester.widget<Text>(find.text(label)).textSpan!.style,
      ];

      await show(tester, outline, headingBaseLevel: 2);

      expect([
        for (final label in ['One', 'Three', 'Six'])
          tester.widget<Text>(find.text(label)).textSpan!.style,
      ], plain);
    });

    testWidgets('keep their emphasis and code', (tester) async {
      await show(
        tester,
        '## A *soft* **loud** `mono` end',
        headingBaseLevel: 2,
      );

      expect(rendered(tester), 'A soft loud mono end');
    });

    testWidgets('keep a link tappable, on a node of its own', (tester) async {
      final handle = tester.ensureSemantics();
      await show(
        tester,
        '## Read [the terms](https://example.com/terms) first',
        headingBaseLevel: 2,
      );

      tapLink(tester, 'the terms');
      expect(opened, [Uri.parse('https://example.com/terms')]);

      // The heading and the link are two nodes: a web page cannot give one
      // node both roles.
      final heading = tester.getSemantics(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.header == true,
        ),
      );
      final data = heading.getSemanticsData();
      expect(data.flagsCollection.isHeader, isTrue);
      expect(data.headingLevel, 3);
      expect(data.flagsCollection.isLink, isFalse);
      final links = <SemanticsData>[];
      void walk(SemanticsNode node) {
        node.visitChildren((child) {
          final childData = child.getSemanticsData();
          if (childData.flagsCollection.isLink) links.add(childData);
          walk(child);
          return true;
        });
      }

      walk(heading);
      expect(links, hasLength(1));
      expect(links.single.label, 'the terms');
      expect(links.single.flagsCollection.isHeader, isFalse);
      handle.dispose();
    });

    testWidgets('never open a link that is not http, https or mailto', (
      tester,
    ) async {
      await show(tester, '## [bad](javascript:alert(1))', headingBaseLevel: 2);

      tapLink(tester, 'bad');

      expect(opened, isEmpty);
    });

    testWidgets('show an image they may not fetch as its description', (
      tester,
    ) async {
      await show(
        tester,
        '## ![Logo](https://example.com/logo.png) Terms\n\n'
        '## ![Mark](ftp://example.com/mark.png) Rules',
        headingBaseLevel: 2,
        loadsImages: false,
      );

      expect(find.byType(Image), findsNothing);
      expect(rendered(tester), 'Picture: Logo Terms\nPicture: Mark Rules');
    });

    testWidgets('fetch an https image when images load', (tester) async {
      final handle = tester.ensureSemantics();
      await show(
        tester,
        '## ![Logo](https://example.com/logo.png#40x20) Terms',
        headingBaseLevel: 2,
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(
        ((image.image as ResizeImage).imageProvider as NetworkImage).url,
        'https://example.com/logo.png',
      );
      expect(find.text('Picture: Logo', findRichText: true), findsNothing);
      final data = tester
          .getSemantics(find.textContaining('Terms', findRichText: true))
          .getSemanticsData();
      expect(data.flagsCollection.isHeader, isTrue);
      expect(data.headingLevel, 3);
      handle.dispose();
    });

    testWidgets('scale an image with the text once, not twice', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(
        tester,
        '## ![Logo](https://example.com/logo.png)',
        headingBaseLevel: 2,
      );

      // The line scales what it holds; the image's own description, shown if
      // the fetch fails, must not scale again inside it.
      expect(
        MediaQuery.textScalerOf(tester.element(find.byType(Image))),
        TextScaler.noScaling,
      );
    });

    testWidgets('open the link an image is in', (tester) async {
      await show(
        tester,
        '## [![Logo](https://example.com/logo.png)](https://example.com/a)',
        headingBaseLevel: 2,
      );
      // An image not yet drawn has no size to tap, so its handler is called.
      tester
          .widget<GestureDetector>(
            find.ancestor(
              of: find.byType(Image),
              matching: find.byType(GestureDetector),
            ),
          )
          .onTap!();

      await show(
        tester,
        '## [![Logo](https://example.com/logo.png)](https://example.com/b)',
        headingBaseLevel: 2,
        loadsImages: false,
      );
      tapLink(tester, 'Picture: Logo');

      expect(opened, [
        Uri.parse('https://example.com/a'),
        Uri.parse('https://example.com/b'),
      ]);
    });

    testWidgets('rejects a base level outside 1 to 6', (tester) async {
      expect(
        () => BgeMarkdown(
          markdown: '#',
          onOpenLink: (_) {},
          imageAltLabel: (alt) => alt,
          headingBaseLevel: 0,
        ),
        throwsAssertionError,
      );
    });
  });
}
