import 'package:bge_test_support/widgets.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _linkKey = Key('text_link_test.link');
const _hint = 'Opens in a maps app';

/// Words that are a link and not a heading (#526), as an event's venue is.
void main() {
  late int opens;

  setUp(() => opens = 0);

  /// The link in a box [width] wide, tight where [tight], as an `Expanded`
  /// makes it.
  Future<void> show(
    WidgetTester tester, {
    String text = 'The Mill',
    double width = 300,
    bool tight = false,
    bool highContrast = false,
    TextStyle? style,
  }) => tester.pumpWidget(
    hostAtSize(
      tester,
      size: const Size(800, 800),
      Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(highContrast: highContrast),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: tight ? width : 0,
                  maxWidth: width,
                ),
                child: BgeTextLink(
                  text: text,
                  onOpen: () => opens++,
                  semanticsHint: _hint,
                  style: style,
                  linkKey: _linkKey,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Text words(WidgetTester tester) => tester.widget<Text>(
    find.descendant(of: find.byKey(_linkKey), matching: find.byType(Text)),
  );

  testWidgets('opens on a tap and on Enter', (tester) async {
    await show(tester);

    await tester.tap(find.byKey(_linkKey));
    await tester.pump();
    expect(opens, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opens, 2);
  });

  testWidgets('reads as a link with its hint, and not as a heading', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester);

    final node = tester.getSemantics(find.byKey(_linkKey));
    expect(
      node,
      isSemantics(
        isLink: true,
        isHeader: false,
        label: 'The Mill',
        hint: _hint,
        hasTapAction: true,
      ),
    );
    expect(node.getSemanticsData().headingLevel, 0);
    handle.dispose();
  });

  testWidgets('is at least 48dp each way, and wraps inside its width', (
    tester,
  ) async {
    await show(tester, text: 'Q');
    final min = BgeTokens.standard.minTapTarget;
    final small = tester.getSize(find.byKey(_linkKey));
    expect(small.width, greaterThanOrEqualTo(min));
    expect(small.height, greaterThanOrEqualTo(min));

    await show(tester, text: 'x' * 300, width: 200);
    expect(tester.takeException(), isNull);
    final wrapped = tester.getSize(find.byKey(_linkKey));
    expect(wrapped.width, lessThanOrEqualTo(200));
    expect(wrapped.height, greaterThan(min));
  });

  testWidgets('takes only the width its words need', (tester) async {
    await show(tester, text: 'Home', width: 600, tight: true);

    final link = tester.getRect(find.byKey(_linkKey));
    expect(link.width, greaterThanOrEqualTo(BgeTokens.standard.minTapTarget));
    expect(link.width, lessThan(300));

    await tester.tapAt(Offset(590, link.center.dy));
    await tester.pump();
    expect(opens, 0);

    // Words that wrap take the width of their longest line, not the row's:
    // the second is too long to share the first's (#526).
    await show(tester, text: 'Home ${'x' * 24}', width: 400, tight: true);
    final wrapped = tester.getRect(find.byKey(_linkKey));
    expect(wrapped.width, lessThan(390));

    await tester.tapAt(Offset(395, wrapped.center.dy));
    await tester.pump();
    expect(opens, 0);
  });

  testWidgets('is onSurface in high contrast, underlined in both', (
    tester,
  ) async {
    final scheme = BgeTheme.light().colorScheme;
    const style = TextStyle(fontSize: 31);
    await show(tester, style: style);
    expect(words(tester).style?.color, scheme.primary);
    expect(words(tester).style?.decoration, TextDecoration.underline);
    expect(words(tester).style?.fontSize, 31);

    await show(tester, style: style, highContrast: true);
    expect(words(tester).style?.color, scheme.onSurface);
    expect(words(tester).style?.decoration, TextDecoration.underline);
  });

  testWidgets('a mouse press draws no ring, Tab does', (tester) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await show(tester);
    final ring = find.ancestor(
      of: find.byKey(_linkKey),
      matching: find.byType(BgeFocusRing),
    );
    bool drawn() => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: ring, matching: find.byType(DecoratedBox)),
        )
        .any((box) => (box.decoration as BoxDecoration).border != null);

    await tester.tap(find.byKey(_linkKey), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(drawn(), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(drawn(), isTrue);
  });
}
