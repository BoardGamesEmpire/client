import 'dart:ui' show CheckedState, PointerDeviceKind;

import 'package:bge_test_support/images.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/src/text/markdown_link.dart';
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
    bool keepsLineBreaks = false,
    String Function(String)? mentionName,
    String Function(String)? imageAltLabel,
    void Function(Uri)? onOpenLink,
    TextDirection textDirection = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      // Two themes in one test would be animated between.
      key: ValueKey((theme, highContrast)),
      theme: theme ?? BgeTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: Directionality(
            textDirection: textDirection,
            child: Scaffold(
              body: BgeMarkdown(
                markdown: markdown,
                onOpenLink: onOpenLink ?? opened.add,
                imageAltLabel: imageAltLabel ?? (alt) => 'Picture: $alt',
                loadsImages: loadsImages,
                headingBaseLevel: headingBaseLevel,
                keepsLineBreaks: keepsLineBreaks,
                mentionName: mentionName,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  group('plainText (#1128)', () {
    String plain(String markdown, {String Function(String)? mentionName}) =>
        BgeMarkdown.plainText(
          markdown,
          imageAltLabel: (alt) => 'Picture: $alt',
          mentionName: mentionName,
        );

    test('drops the marks, and joins lines and blocks with a space', () {
      expect(
        plain(
          '# Hi\n\n**Bring** [snacks](https://e.com)\nand `dice`\n\n'
          '- one\n- ~~two~~\n\n> quoted',
        ),
        'Hi Bring snacks and dice one two quoted',
      );
    });

    test('reads a mention by its name, and an image by its description', () {
      expect(
        plain('<@u1> ![map](https://e.com/a.png)', mentionName: (id) => 'Ada'),
        '@Ada Picture: map',
      );
      expect(plain('<@u1>'), '<@u1>');
    });

    test('leaves out an image with no description, as the drawing does', () {
      expect(plain('before![](https://e.com/a.png)after'), 'beforeafter');
    });
  });

  String rendered(WidgetTester tester) => find
      .byType(RichText)
      .evaluate()
      .map((e) => (e.widget as RichText).text.toPlainText())
      .join('\n');

  /// The link whose text is [text] in the rendered Markdown.
  Finder link(String text) => find.byWidgetPredicate(
    (widget) =>
        widget is MarkdownLink && widget.text.toPlainText().contains(text),
  );

  /// What a screen reader meets under the Markdown, in its order: each
  /// node's label, a link's in brackets.
  List<String> read(WidgetTester tester) {
    final spoken = <String>[];
    void walk(SemanticsNode node) {
      final data = node.getSemanticsData();
      final label = data.label.trim();
      if (label.isNotEmpty) {
        spoken.add(data.flagsCollection.isLink ? '[$label]' : label);
      }
      if (node.mergeAllDescendantsIntoThisNode) return;
      node
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
          .forEach(walk);
    }

    walk(tester.getSemantics(find.byType(Scaffold)));
    return spoken;
  }

  /// Whether the ring of the link whose text is [text] is drawn.
  bool isRinged(WidgetTester tester, String text) => tester
      .widgetList<DecoratedBox>(
        find.descendant(
          of: find.descendant(
            of: link(text),
            matching: find.byType(BgeFocusRing),
          ),
          matching: find.byType(DecoratedBox),
        ),
      )
      .any((box) => (box.decoration as BoxDecoration).border != null);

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
          '> A [quote](https://example.com) and '
          '[`code`](https://example.com)',
          theme: theme,
          highContrast: highContrast,
          headingBaseLevel: 2,
        );

        for (final text in ['body', 'heading', 'quote', 'code']) {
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

      testWidgets("a link in a quote holds its contrast on the quote's "
          'ground', (tester) async {
        await show(
          tester,
          '> - A [link](https://example.com)',
          theme: theme,
          highContrast: highContrast,
        );

        final colour = drawnStyle(tester, 'link').color!;
        expect(colour, scheme.onSurface);
        final ground = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .map((box) => box.decoration)
            .whereType<BoxDecoration>()
            .firstWhere((decoration) => decoration.color != null)
            .color!;
        expect(ground, scheme.surfaceContainerHighest);
        expect(
          Wcag.contrastRatio(colour, ground),
          greaterThanOrEqualTo(highContrast ? 7 : 4.5),
        );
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

      for (final text in ['a', 'b', 'c']) {
        await tester.tap(link(text));
      }
      expect(find.byType(MarkdownLink), findsNWidgets(3));
      expect(rendered(tester), contains(' d e'));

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

    testWidgets('a new imageAltLabel is drawn with the same Markdown', (
      tester,
    ) async {
      // The renderer draws the first, and `BgeMarkdown` the second.
      for (final markdown in [
        '![A board](https://example.com/a.png)',
        '[one](https://example.com/1) ![A board](https://example.com/a.png)',
      ]) {
        await show(tester, markdown, loadsImages: false);
        expect(rendered(tester), contains('Picture: A board'));

        await show(
          tester,
          markdown,
          loadsImages: false,
          imageAltLabel: (alt) => 'Bild: $alt',
        );

        expect(rendered(tester), contains('Bild: A board'), reason: markdown);
        expect(rendered(tester), isNot(contains('Picture')), reason: markdown);
      }
    });

    testWidgets('a rebuild with the same image labels draws nothing again', (
      tester,
    ) async {
      const markdown = '![A board](https://example.com/a.png)\n\nBye.';
      // Two callbacks, as a caller's closure is a new one at each build.
      String Function(String) label(String word) =>
          (alt) => '$word: $alt';
      await show(
        tester,
        markdown,
        loadsImages: false,
        imageAltLabel: label('Picture'),
      );
      final before = tester.element(find.text('Bye.'));

      await show(
        tester,
        markdown,
        loadsImages: false,
        imageAltLabel: label('Picture'),
      );

      expect(tester.element(find.text('Bye.')), same(before));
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

  group('BgeMarkdown links', () {
    testWidgets('Tab reaches each link in order, rings it, and Enter opens '
        'it', (tester) async {
      await show(
        tester,
        'See [one](https://example.com/1) or [two](https://example.com/2).'
        '\n\n- then [three](https://example.com/3)',
      );

      for (final (index, text) in ['one', 'two', 'three'].indexed) {
        expect(isRinged(tester, text), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        for (final other in ['one', 'two', 'three']) {
          expect(isRinged(tester, other), other == text, reason: other);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(opened.last, Uri.parse('https://example.com/${index + 1}'));
        expect(opened, hasLength(index + 1));
      }
    });

    testWidgets('Tab reaches a link in a heading', (tester) async {
      await show(
        tester,
        '# Read [the terms](https://example.com/a)',
        headingBaseLevel: 2,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(isRinged(tester, 'the terms'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, [Uri.parse('https://example.com/a')]);
    });

    testWidgets('a mouse press draws no ring', (tester) async {
      await show(tester, 'See [one](https://example.com/1)');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(isRinged(tester, 'one'), isTrue);

      await tester.tap(link('one'), kind: PointerDeviceKind.mouse);
      await tester.pump();

      expect(opened, hasLength(1));
      expect(isRinged(tester, 'one'), isFalse);
      // Any press hides every ring. The ink's tint is the link's own to hide.
      final ink = tester.widget<InkWell>(
        find.descendant(of: link('one'), matching: find.byType(InkWell)),
      );
      expect(ink.focusColor?.a, 0);
    });

    testWidgets('a screen reader activates a link', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, 'See [one](https://example.com/1) now');

      tester.semantics.tap(find.semantics.byLabel('one'));

      expect(opened, [Uri.parse('https://example.com/1')]);
      handle.dispose();
    });

    testWidgets('an address that may not be opened is plain text, and no '
        'focus stop', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, 'An [alert](javascript:alert(1)) here');

      expect(find.byType(MarkdownLink), findsNothing);
      expect(rendered(tester), 'An alert here');
      expect(read(tester), ['An alert here']);
      final before = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(before));
      handle.dispose();
    });

    testWidgets('a link that shows nothing is no focus stop, and one that '
        'holds an unnamed image is named by its address', (tester) async {
      final handle = tester.ensureSemantics();
      final png = (await tester.runAsync(() => solidPng(40, 20)))!;
      await servingImages(png, () async {
        await show(
          tester,
          'A [](https://example.com/1) '
          '[![](https://example.com/a.png)](https://example.com/2)',
        );
        // Until the image has a size, no node is made for it.
        for (var i = 0; i < 20 && read(tester).length < 2; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      });

      expect(find.byType(MarkdownLink), findsOneWidget);
      expect(read(tester), ['A', '[https://example.com/2]']);
      handle.dispose();
    });

    testWidgets('a link that shows nothing leaves the spaces of the text after '
        'it as they would be without it', (tester) async {
      const nothing = '[](https://example.com/1)';
      for (final (markdown, drawn) in [
        ('$nothing! next', '! next'),
        ('**$nothing**! next', '! next'),
        ('one  \n$nothing! next', 'one\n! next'),
        ('$nothing next', 'next'),
        ('[ ](https://example.com/1) next', 'next'),
      ]) {
        await show(tester, markdown);

        expect(rendered(tester), drawn, reason: markdown);
        expect(find.byType(MarkdownLink), findsNothing, reason: markdown);
      }
    });

    testWidgets('punctuation that closes a link stays beside its last word, '
        'without its look', (tester) async {
      final handle = tester.ensureSemantics();
      tester.view
        ..physicalSize = const Size(200, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, 'See ([the whole rulebook](https://example.com/1)).');

      final words = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(MarkdownLink),
          matching: find.byType(RichText),
        ),
      );
      expect(words.text.toPlainText(), 'the whole rulebook).');
      expect(words.size.height, 2 * 21);
      expect(
        drawnStyle(tester, ').').decoration,
        isNot(TextDecoration.underline),
      );
      expect(read(tester), ['See (', '[the whole rulebook).]']);
      handle.dispose();
    });

    testWidgets('punctuation after a link in bold stays with it', (
      tester,
    ) async {
      await show(tester, 'See ***[one](https://example.com/1)***. Then');

      expect(
        tester
            .widget<MarkdownLink>(find.byType(MarkdownLink))
            .text
            .toPlainText(),
        'one.',
      );
      // In the look of the text it is written in.
      expect(drawnStyle(tester, '.').fontWeight, FontWeight.w400);
    });

    testWidgets('a mark that begins what follows is not taken into the link', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final (rest, expected) in [
        ("'s rules", "'s rules"),
        ('’s rules', '’s rules'),
        ('.5', '.5'),
        (').x', ').x'),
        ('.**b**', '.b'),
      ]) {
        await show(tester, 'A [Catan](https://example.com/1)$rest');

        expect(read(tester), ['A', '[Catan]', expected], reason: rest);
      }
      handle.dispose();
    });

    testWidgets("punctuation after a link is on the side its sentence's "
        'direction puts it', (tester) async {
      const u = '(https://example.com/1)';
      for (final (markdown, direction, dotIsLeft) in [
        ('ראו את [החוקים]$u. ואז עוד', TextDirection.ltr, true),
        ('ראו את [החוקים]$u. ואז עוד', TextDirection.rtl, true),
        ('See [the rules]$u. Then', TextDirection.rtl, false),
        ('See [the rules]$u. Then', TextDirection.ltr, false),
        ('שחקו [Catan]$u. ואז עוד', TextDirection.rtl, true),
      ]) {
        await show(tester, markdown, textDirection: direction);

        final words = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byType(MarkdownLink),
            matching: find.byType(RichText),
          ),
        );
        final end = words.text.toPlainText().length;
        double left(int at) => words
            .getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + 1),
            )
            .single
            .left;
        expect(
          left(end - 1) < left(0),
          dotIsLeft,
          reason: '$markdown $direction',
        );
      }
    });

    testWidgets('a link that wraps in a table cell is aligned as the cell is', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (align, expected) in [
        (':-:', TextAlign.center),
        ('--:', TextAlign.right),
        (':--', TextAlign.left),
      ]) {
        await show(
          tester,
          '| a |\n|$align|\n| [aaaaaaaaaaaaaaa bb](https://example.com/1) |',
        );

        final words = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byType(MarkdownLink),
            matching: find.byType(RichText),
          ),
        );
        expect(words.textAlign, expected);
      }
    });

    testWidgets('the ring is as thick at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, 'See [one](https://example.com/1)');

      // Drawn at the size it is laid out at.
      final box = link('one');
      expect(tester.getRect(box).size, tester.getSize(box));
      // The words are scaled, once.
      expect(tester.getSize(box).width, closeTo(3 * 28, 1));
    });

    testWidgets('a new onOpenLink takes effect with the same Markdown', (
      tester,
    ) async {
      final later = <Uri>[];
      await show(tester, '[one](https://example.com/1)');
      await show(
        tester,
        '[one](https://example.com/1)',
        onOpenLink: later.add,
      );

      await tester.tap(link('one'));

      expect(opened, isEmpty);
      expect(later, [Uri.parse('https://example.com/1')]);
    });

    testWidgets('selecting all copies a paragraph with links in reading '
        'order', (tester) async {
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          home: Scaffold(
            body: SelectionArea(
              onSelectionChanged: (content) => selected = content?.plainText,
              child: BgeMarkdown(
                markdown:
                    'Bring [the complete second edition rulebook with its '
                    'sheets](https://example.com/1), or '
                    '[two](https://example.com/2) of **them** please, all of you.',
                onOpenLink: opened.add,
                imageAltLabel: (alt) => alt,
              ),
            ),
          ),
        ),
      );
      tester
          .state<SelectableRegionState>(find.byType(SelectableRegion))
          .selectAll(SelectionChangedCause.keyboard);
      await tester.pump();

      expect(
        selected,
        'Bring the complete second edition rulebook with its sheets, or two '
        'of them please, all of you.',
      );
    });
  });

  // Each is drawn at 320dp and 200% text, where a long link wraps, and read
  // in the order it is written.
  group('BgeMarkdown lays out and reads', () {
    const long = 'the complete second edition rulebook with its scoring sheets';
    const url = '(https://example.com)';
    final cases = <String, (String markdown, List<String> read)>{
      'a paragraph': (
        'Bring [$long]$url and then more',
        ['Bring', '[$long]', 'and then more'],
      ),
      'two links in one line': (
        'A [b]$url c [d]$url e',
        ['A', '[b]', 'c', '[d]', 'e'],
      ),
      'a nested list': (
        '- a [$long]$url b\n  - c [$long]$url d\n    - e [f]$url g',
        [
          '•',
          'a',
          '[$long]',
          'b',
          '•',
          'c',
          '[$long]',
          'd',
        ].followedBy(['•', 'e', '[f]', 'g']).toList(),
      ),
      'a list item with several blocks': (
        '1. a [$long]$url b\n\n   c [d]$url e\n\n   ```\n   code\n   ```\n\n'
            '   - f [g]$url\n\n2. h',
        [
          '1.',
          'a',
          '[$long]',
          'b',
          'c',
          '[d]',
          'e',
          'code',
          '•',
          'f',
          '[g]',
        ].followedBy(['2.', 'h']).toList(),
      ),
      'task items': (
        '- [x] a [$long]$url b\n- [ ] c [d]$url',
        ['a', '[$long]', 'b', 'c', '[d]'],
      ),
      'a table': (
        '| h [i]$url | j |\n|---|--:|\n| k [$long]$url l | m [n]$url |',
        ['h', '[i]', 'j', 'k', '[$long]', 'l', 'm', '[n]'],
      ),
      'images and code beside a link': (
        'a `b` ![c](ftp://example.com/c.png) [$long]$url `d` '
            '![e](https://example.com/e.png) f',
        // The fetched image, which a test answers with an error, has no size.
        ['a b Picture: c', '[$long]', 'd', 'f'],
      ),
      'emphasis inside a link': (
        'a [b *c* **d** `e`]$url f',
        ['a', '[b c d e]', 'f'],
      ),
      'a link inside emphasis': (
        'a **b [$long]$url c** d',
        ['a b', '[$long]', 'c d'],
      ),
      'a hard line break': (
        'a [b]$url  \nc [d]$url\\\ne',
        ['a', '[b]', 'c', '[d]', 'e'],
      ),
      'a quote holding a list': (
        '> a [$long]$url b\n>\n> - c [$long]$url d',
        ['a', '[$long]', 'b', '•', 'c', '[$long]', 'd'],
      ),
      'links with only a space or a line break between them': (
        'a [$long]$url [$long]$url  \n[b]$url  \n[c]$url[d]$url e',
        ['a', '[$long]', '[$long]', '[b]', '[c]', '[d]', 'e'],
      ),
      'a heading': (
        '## a [$long]$url b',
        ['a', '[$long]', 'b'],
      ),
    };

    for (final MapEntry(key: name, value: (markdown, expected))
        in cases.entries) {
      testWidgets(name, (tester) async {
        final handle = tester.ensureSemantics();
        tester.view
          ..physicalSize = const Size(320, 4000)
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await show(tester, markdown);

        expect(tester.takeException(), isNull);
        expect(read(tester), expected);

        // No link is drawn over the other text of its paragraph or out of it.
        final links = find.byType(MarkdownLink).evaluate();
        expect(links, isNotEmpty);
        for (final element in links) {
          final box = tester.getRect(find.byWidget(element.widget));
          final around = element
              .findAncestorRenderObjectOfType<RenderParagraph>()!;
          final toScreen = around.getTransformTo(null);
          Rect onScreen(Rect rect) =>
              MatrixUtils.transformRect(toScreen, rect).deflate(0.5);
          expect(
            (toScreen.getTranslation().y - 0.5) <= box.top &&
                box.bottom <=
                    toScreen.getTranslation().y + around.size.height + 0.5,
            isTrue,
            reason: 'the link is inside its paragraph',
          );
          final text = around.text.toPlainText();
          for (var i = 0; i < text.length; i++) {
            if (text[i] == '\uFFFC' || text[i].trim().isEmpty) continue;
            final glyph = around.getBoxesForSelection(
              TextSelection(baseOffset: i, extentOffset: i + 1),
            );
            for (final part in glyph) {
              expect(
                onScreen(part.toRect()).overlaps(box),
                isFalse,
                reason: '"${text[i]}" at $i is under a link',
              );
            }
          }
        }
        handle.dispose();
      });
    }

    testWidgets('an image keeps its place among the paragraphs', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final png = (await tester.runAsync(() => solidPng(40, 20)))!;
      const x = '![x](https://example.com/x.png)';
      const y = '![y](https://example.com/y.png)';
      for (final (markdown, level, expected) in [
        (
          '## One $x\n\n## $y Two\n\n## Three',
          2,
          ['One', 'x', 'Two', 'y', 'Three'],
        ),
        (
          'Hi <@u1> $x\n\n$y bye <@u1>\n\nplain',
          null,
          ['Hi @Ada', 'x', 'bye @Ada', 'y', 'plain'],
        ),
        (
          '## One $x [no](javascript:alert(1))\n\n## $y [](https://e.com) Two',
          2,
          ['One no', 'x', 'Two', 'y'],
        ),
        (
          'One [l]$url $x\n\n$y Two [m]$url\n\nplain',
          null,
          ['One', '[l]', 'x', 'y', 'Two', '[m]', 'plain'],
        ),
      ]) {
        await servingImages(png, () async {
          await show(
            tester,
            markdown,
            headingBaseLevel: level,
            mentionName: (_) => 'Ada',
          );
          for (
            var i = 0;
            i < 20 &&
                !(read(tester).contains('x') && read(tester).contains('y'));
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
        });

        expect(
          read(tester).map((s) => s.replaceAll(RegExp(r'\s+'), ' ')),
          expected,
          reason: markdown,
        );
      }
      handle.dispose();
    });

    testWidgets('a task box in a list with blank lines between its items', (
      tester,
    ) async {
      await show(tester, '- [x] a\n\n- [ ] b');

      expect(find.byIcon(Icons.check_box), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
      expect(find.text('•'), findsNothing);
      expect(rendered(tester), contains('a'));
    });

    testWidgets('a paragraph with a link keeps the height of its lines and '
        'the space around it', (tester) async {
      Future<List<Rect>> rects(String markdown) async {
        await show(tester, markdown);
        return [
          for (final text in ['before', 'after'])
            tester.getRect(find.text(text)),
          tester.getRect(find.byType(BgeMarkdown)),
        ];
      }

      const code = 'and **bold** `code`';
      for (final (linked, plain) in [
        ('mid [link]$url $code', 'mid link $code'),
        ('[link]$url', 'link'),
        ('# [link]$url', '# link'),
        (
          '| [a]$url b | c |\n|--|--|\n| [d]$url | e |',
          '| a b | c |\n|--|--|\n| d | e |',
        ),
      ]) {
        expect(
          await rects('before\n\n$linked\n\nafter'),
          await rects('before\n\n$plain\n\nafter'),
          reason: linked,
        );
      }
    });
  });

  group('BgeMarkdown line breaks and mentions', () {
    int lines(WidgetTester tester) => rendered(tester).split('\n').length;

    testWidgets('keepsLineBreaks shows a single line break as one', (
      tester,
    ) async {
      for (final markdown in ['a\nb', '[a](https://example.com)\nb']) {
        await show(tester, markdown);
        final joined = tester.getSize(find.byType(BgeMarkdown)).height;
        await show(tester, markdown, keepsLineBreaks: true);
        expect(
          tester.getSize(find.byType(BgeMarkdown)).height,
          joined * 2,
          reason: markdown,
        );
      }

      await show(tester, 'a\nb');
      expect(lines(tester), 1);
      expect(rendered(tester), 'a b');
    });

    testWidgets('a mention shows as @ and the name, and in code stays as '
        'typed', (tester) async {
      await show(tester, '<@u1> `<@u1>`', mentionName: (_) => 'Ada');

      expect(rendered(tester), '@Ada <@u1>');
      final style = drawnStyle(tester, '@Ada');
      expect(style.fontWeight, FontWeight.w600);
      expect(style.color, BgeTheme.light().textTheme.bodyMedium!.color);
    });

    testWidgets('a mention with no mentionName stays as typed', (
      tester,
    ) async {
      await show(tester, 'Hi <@u1>');

      expect(rendered(tester), 'Hi <@u1>');
    });

    testWidgets("a mention in an image's description stays as typed", (
      tester,
    ) async {
      for (final markdown in [
        '![of <@u1>](https://example.com/a.png)',
        '![of <@u1>](https://example.com/a.png) <@u1>',
      ]) {
        await show(
          tester,
          markdown,
          loadsImages: false,
          mentionName: (_) => 'Ada',
        );

        expect(rendered(tester), startsWith('Picture: of <@u1>'));
      }
    });

    testWidgets("a mention's name is never read as Markdown", (tester) async {
      await show(tester, 'Hi <@u1>', mentionName: (_) => '*Star* [x](y)');

      expect(rendered(tester), 'Hi @*Star* [x](y)');
    });

    testWidgets('a name that arrives late is drawn, and focus stays on the '
        'link beside it', (tester) async {
      const markdown = 'Hi <@u1>, see [one](https://example.com/1)\n\nBye.';
      await show(tester, markdown, mentionName: (id) => id);
      expect(rendered(tester), contains('@u1'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      await show(tester, markdown, mentionName: (_) => 'Ada');

      expect(rendered(tester), contains('@Ada'));
      expect(rendered(tester), isNot(contains('@u1')));
      expect(isRinged(tester, 'one'), isTrue);
    });

    testWidgets('a rebuild with the same names draws nothing again', (
      tester,
    ) async {
      await show(tester, 'Hi <@u1>\n\nBye.', mentionName: (_) => 'Ada');
      final before = tester.element(find.text('Bye.'));

      await show(tester, 'Hi <@u1>\n\nBye.', mentionName: (_) => 'Ada');

      expect(tester.element(find.text('Bye.')), same(before));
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

    for (final (name, markdown) in [
      ('a link', '## Read [the terms](https://example.com/terms) first'),
      ('a link that is all of it', '## [the terms](https://example.com/terms)'),
    ]) {
      testWidgets('keep $name tappable, on a node of its own', (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester, markdown, headingBaseLevel: 2);

        await tester.tap(link('the terms'));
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
        expect(links.single.hasAction(SemanticsAction.tap), isTrue);
        handle.dispose();
      });
    }

    testWidgets('never open a link that is not http, https or mailto', (
      tester,
    ) async {
      await show(tester, '## [bad](javascript:alert(1))', headingBaseLevel: 2);

      expect(find.byType(MarkdownLink), findsNothing);
      expect(rendered(tester), 'bad');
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

      // The image's own description, shown if the fetch fails, scales by
      // itself, so the line must not scale what it holds as well.
      expect(
        MediaQuery.textScalerOf(tester.element(find.byType(Image))).scale(10),
        20,
      );
      final line = tester.widget<RichText>(
        find
            .ancestor(of: find.byType(Image), matching: find.byType(RichText))
            .first,
      );
      expect(line.textScaler, TextScaler.noScaling);
    });

    testWidgets('open the link an image is in', (tester) async {
      await show(
        tester,
        '## [![Logo](https://example.com/logo.png)](https://example.com/a)',
        headingBaseLevel: 2,
      );
      // An image not yet drawn has no size to tap, so its handler is called.
      tester
          .widget<InkWell>(
            find.ancestor(
              of: find.byType(Image),
              matching: find.byType(InkWell),
            ),
          )
          .onTap!();

      await show(
        tester,
        '## [![Logo](https://example.com/logo.png)](https://example.com/b)',
        headingBaseLevel: 2,
        loadsImages: false,
      );
      await tester.tap(link('Picture: Logo'));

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
