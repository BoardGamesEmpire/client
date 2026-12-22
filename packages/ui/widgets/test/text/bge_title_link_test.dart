import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _linkKey = Key('title_link_test.link');
const _hint = "Opens the game's page";

/// A pop-up's title as the link to the game's page (#798, #1279): the shared
/// link both quick looks use. The catalog's quick look tests cover how it
/// sits beside a cover; these cover the link itself.
void main() {
  late int opens;

  setUp(() => opens = 0);

  Future<void> show(
    WidgetTester tester, {
    String title = 'Wingspan',
    bool highContrast = false,
    bool enabled = true,
  }) async {
    await tester.pumpWidget(
      hostAtSize(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(highContrast: highContrast),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: BgeTitleLink(
                    title: title,
                    style: Theme.of(context).textTheme.titleLarge,
                    onOpen: enabled ? () => opens++ : null,
                    semanticsHint: _hint,
                    linkKey: _linkKey,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Text words(WidgetTester tester) => tester.widget<Text>(
    find.descendant(of: find.byKey(_linkKey), matching: find.byType(Text)),
  );

  testWidgets('a tap and Enter each open the page once', (tester) async {
    await show(tester);

    await tester.tap(find.byKey(_linkKey));
    await tester.pump();
    expect(opens, 1);

    tester.widget<InkWell>(find.byKey(_linkKey)).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opens, 2);
  });

  testWidgets('a screen reader activation opens the page', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);

    tester.semantics.tap(find.semantics.byLabel('Wingspan'));
    await tester.pump();
    expect(opens, 1);
    handle.dispose();
  });

  testWidgets('its words are underlined in primary, and in onSurface in high '
      'contrast', (tester) async {
    final scheme = BgeTheme.light().colorScheme;
    await show(tester);
    expect(words(tester).style?.decoration, TextDecoration.underline);
    expect(words(tester).style?.color, scheme.primary);

    await show(tester, highContrast: true);
    expect(words(tester).style?.decoration, TextDecoration.underline);
    expect(words(tester).style?.color, scheme.onSurface);
  });

  testWidgets('given no style, its words are still underlined and coloured, '
      "at the surrounding text's size", (tester) async {
    await tester.pumpWidget(
      hostAtSize(
        tester,
        Scaffold(
          body: DefaultTextStyle(
            style: const TextStyle(fontSize: 31),
            child: BgeTitleLink(
              title: 'Azul',
              onOpen: () => opens++,
              linkKey: _linkKey,
            ),
          ),
        ),
      ),
    );

    final drawn = tester
        .widget<RichText>(
          find.descendant(
            of: find.byKey(_linkKey),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style;
    expect(drawn?.decoration, TextDecoration.underline);
    expect(drawn?.color, BgeTheme.light().colorScheme.primary);
    expect(drawn?.fontSize, 31);
  });

  testWidgets('a one-letter title is a target at least minTapTarget each '
      'way', (tester) async {
    await show(tester, title: 'Q');
    final size = tester.getSize(find.byKey(_linkKey));
    final min = BgeTokens.standard.minTapTarget;
    expect(size.width, greaterThanOrEqualTo(min));
    expect(size.height, greaterThanOrEqualTo(min));
  });

  testWidgets('given the whole width beside a cover, it hugs the words, and '
      'neither the rest of the row nor the strip before them takes a '
      'press', (tester) async {
    const row = Key('title_link_test.row');
    await tester.pumpWidget(
      hostAtSize(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => Row(
              key: row,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(width: 56, height: 56),
                const SizedBox(width: 16),
                Expanded(
                  child: BgeTitleLink(
                    title: 'Azul',
                    style: Theme.of(context).textTheme.titleLarge,
                    onOpen: () => opens++,
                    linkKey: _linkKey,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final link = tester.getRect(find.byKey(_linkKey));
    final text = tester.getRect(
      find.descendant(of: find.byKey(_linkKey), matching: find.byType(Text)),
    );
    final inset = BgeTitleLink.insetOf(BgeTokens.standard);
    expect(link.right, lessThanOrEqualTo(text.right + inset.right + 0.5));

    await tester.tapAt(
      Offset(tester.getRect(find.byKey(row)).right - 8, link.center.dy),
    );
    await tester.tapAt(Offset(link.left + 2, link.center.dy));
    await tester.pump();
    expect(opens, 0);

    await tester.tapAt(text.center);
    await tester.pump();
    expect(opens, 1);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('on ${platform.name} it is one node: a level-1 heading and a '
        'link, with its hint', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final handle = tester.ensureSemantics();
      await show(tester);

      final heard = tester.getSemantics(find.byKey(_linkKey));
      expect(heard.getSemanticsData().headingLevel, 1);
      expect(
        heard,
        isSemantics(
          label: 'Wingspan',
          hint: _hint,
          isLink: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('on a desktop a level-1 heading holds the link, which keeps '
      'its hint', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final handle = tester.ensureSemantics();
    await show(tester);

    final link = tester.getSemantics(find.byKey(_linkKey));
    expect(
      link,
      isSemantics(
        label: 'Wingspan',
        hint: _hint,
        isLink: true,
        hasTapAction: true,
      ),
    );
    expect(link.getSemanticsData().headingLevel, 0);
    var heading = link.parent;
    while (heading != null && heading.getSemanticsData().headingLevel == 0) {
      heading = heading.parent;
    }
    expect(heading?.getSemanticsData().headingLevel, 1);
    handle.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a mouse press draws no focus ring', (tester) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await show(tester);

    await tester.tap(find.byKey(_linkKey), kind: PointerDeviceKind.mouse);
    await tester.pump();
    // The nearest: the park round it draws one of its own while parked.
    final ring = tester.widget<BgeFocusRing>(
      find
          .ancestor(
            of: find.byKey(_linkKey),
            matching: find.byType(BgeFocusRing),
          )
          .first,
    );
    expect(ring.suppressed, isTrue);
  });

  group('with no page to open for now (#1207)', () {
    testWidgets('it is a disabled link: no tap, no focus stop, and still '
        'underlined', (tester) async {
      final handle = tester.ensureSemantics();
      for (final highContrast in [false, true]) {
        await show(tester, enabled: false, highContrast: highContrast);

        expect(words(tester).style?.color, BgeTheme.light().disabledColor);
        expect(words(tester).style?.decoration, TextDecoration.underline);
      }
      expect(
        tester.getSemantics(find.byKey(_linkKey)),
        isSemantics(
          label: 'Wingspan',
          hint: _hint,
          isLink: true,
          hasEnabledState: true,
          isEnabled: false,
          isFocusable: false,
          hasTapAction: false,
        ),
      );
      await tester.tap(find.byKey(_linkKey), warnIfMissed: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opens, 0);
      handle.dispose();
    });

    testWidgets('disabled under focus, it keeps its place, and works again '
        'after', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final node = tester.widget<InkWell>(find.byKey(_linkKey)).focusNode!;
      expect(node.hasPrimaryFocus, isTrue);

      await show(tester, enabled: false);
      await tester.pump();
      expect(node.hasPrimaryFocus, isFalse);
      expect(
        tester.getSemantics(find.byKey(_linkKey)),
        isSemantics(isFocused: true, isEnabled: false, hasTapAction: false),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opens, 0);

      await show(tester);
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opens, 1);
      handle.dispose();
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
      testWidgets('it is still in a level-1 heading on ${platform.name}', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final handle = tester.ensureSemantics();
        await show(tester, enabled: false);

        SemanticsNode? node = tester.getSemantics(find.byKey(_linkKey));
        while (node != null && node.getSemanticsData().headingLevel == 0) {
          node = node.parent;
        }
        expect(node?.getSemanticsData().headingLevel, 1);
        handle.dispose();
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
