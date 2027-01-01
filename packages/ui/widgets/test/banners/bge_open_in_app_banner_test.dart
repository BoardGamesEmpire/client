import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The banner that offers the installed app to someone who opened a shared
/// link in a browser (#525).
void main() {
  const message =
      "You can open this in the Board Games Empire app, if it's installed.";
  const open = 'Open in app';
  const dismiss = 'Dismiss';

  final themes = {
    'light': BgeTheme.light(),
    'dark': BgeTheme.dark(),
    'highContrastLight': BgeTheme.highContrastLight(),
    'highContrastDark': BgeTheme.highContrastDark(),
  };

  Widget host({
    bool visible = true,
    VoidCallback? onOpen,
    VoidCallback? onDismiss,
    ThemeData? theme,
  }) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    home: Column(
      children: [
        BgeOpenInAppBanner(
          visible: visible,
          message: message,
          openLabel: open,
          onOpen: onOpen ?? () {},
          dismissLabel: dismiss,
          onDismiss: onDismiss ?? () {},
        ),
        const Expanded(child: SizedBox()),
      ],
    ),
  );

  final openButton = find.byKey(BgeOpenInAppBanner.openKey);
  final dismissButton = find.byKey(BgeOpenInAppBanner.dismissKey);

  bool focused(WidgetTester tester, Finder button) => Focus.of(
    tester.element(
      find
          .descendant(
            of: button,
            matching: find.byWidgetPredicate((w) => w is Text || w is Icon),
          )
          .first,
    ),
  ).hasPrimaryFocus;

  testWidgets('hidden, it draws nothing and takes no room', (tester) async {
    await tester.pumpWidget(host(visible: false));

    expect(find.text(message), findsNothing);
    expect(openButton, findsNothing);
    expect(dismissButton, findsNothing);
    expect(tester.getSize(find.byType(BgeOpenInAppBanner)), Size.zero);
  });

  testWidgets('shows the message, Open in app and Dismiss', (tester) async {
    await tester.pumpWidget(host());

    expect(find.text(message), findsOneWidget);
    expect(
      find.descendant(of: openButton, matching: find.text(open)),
      findsOneWidget,
    );
    expect(find.byTooltip(dismiss), findsOneWidget);
  });

  testWidgets('the icon and the message are one live-region node, and the '
      'buttons are nodes of their own', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host());

      expect(
        tester.getSemantics(find.text(message)),
        matchesSemantics(label: message, isLiveRegion: true),
      );
      expect(
        tester.getSemantics(openButton),
        isSemantics(
          label: open,
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      // Named once, by its tooltip: a label beside it would be read too.
      expect(
        tester.getSemantics(dismissButton),
        isSemantics(
          label: '',
          tooltip: dismiss,
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
    } finally {
      handle.dispose();
    }
  });

  testWidgets('a screen reader meets the message, then Open, then Dismiss', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host());

      String nameOf(SemanticsNode node) =>
          node.label.isNotEmpty ? node.label : node.tooltip;
      final order = tester.semantics
          .simulatedAccessibilityTraversal()
          .map(nameOf)
          .toList();
      expect(order, [message, open, dismiss]);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('hidden leaves no live region behind', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host());
      expect(find.bySemanticsLabel(message), findsOneWidget);

      await tester.pumpWidget(host(visible: false));

      expect(find.bySemanticsLabel(message), findsNothing);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('each button reports its press, and the banner stays', (
    tester,
  ) async {
    var opened = 0;
    var dismissed = 0;
    await tester.pumpWidget(
      host(onOpen: () => opened++, onDismiss: () => dismissed++),
    );

    await tester.tap(openButton);
    await tester.pump();
    expect((opened, dismissed), (1, 0));
    // Hiding is the host's, through `visible`.
    expect(find.text(message), findsOneWidget);

    await tester.tap(dismissButton);
    await tester.pump();
    expect((opened, dismissed), (1, 1));
    expect(find.text(message), findsOneWidget);
  });

  testWidgets('it takes no focus as it appears', (tester) async {
    final field = FocusNode(debugLabel: 'field');
    addTearDown(field.dispose);
    Widget page({required bool visible}) => MaterialApp(
      theme: BgeTheme.light(),
      home: Scaffold(
        body: Column(
          children: [
            BgeOpenInAppBanner(
              visible: visible,
              message: message,
              openLabel: open,
              onOpen: () {},
              dismissLabel: dismiss,
              onDismiss: () {},
            ),
            TextField(focusNode: field, autofocus: true),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page(visible: false));
    await tester.pump();
    expect(field.hasFocus, isTrue);

    await tester.pumpWidget(page(visible: true));
    await tester.pump();

    expect(field.hasFocus, isTrue);
  });

  testWidgets('Tab reaches Open and then Dismiss, and each is at least 48dp', (
    tester,
  ) async {
    var opened = 0;
    var dismissed = 0;
    await tester.pumpWidget(
      host(onOpen: () => opened++, onDismiss: () => dismissed++),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused(tester, openButton), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused(tester, dismissButton), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(dismissed, 1);

    for (final button in [openButton, dismissButton]) {
      final size = tester.getSize(button);
      expect(size.width, greaterThanOrEqualTo(48), reason: '$button');
      expect(size.height, greaterThanOrEqualTo(48), reason: '$button');
    }
  });

  group('the focus rings (#644)', () {
    BgeButtonFocusRingPainter ring(WidgetTester tester, Finder button) => tester
        .widgetList<CustomPaint>(
          find.descendant(of: button, matching: find.byType(CustomPaint)),
        )
        .map((paint) => paint.foregroundPainter)
        .whereType<BgeButtonFocusRingPainter>()
        .single;

    for (final MapEntry(key: name, value: theme) in themes.entries) {
      final scheme = theme.colorScheme;

      testWidgets("$name: each button's ring is the banner's foreground, on "
          "the app's shape, and holds 3:1 against the banner", (tester) async {
        await tester.pumpWidget(host(theme: theme));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final openRing = ring(tester, openButton);
        expect(openRing.color, scheme.onTertiaryContainer);
        expect(openRing.placement, BgeButtonFocusRingPlacement.inside);
        expect(
          openRing.shape,
          theme.textButtonTheme.style!.shape!.resolve(const <WidgetState>{}),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final dismissRing = ring(tester, dismissButton);
        expect(dismissRing.color, scheme.onTertiaryContainer);
        expect(dismissRing.placement, BgeButtonFocusRingPlacement.outside);
        expect(
          dismissRing.shape,
          theme.iconButtonTheme.style!.shape!.resolve(const <WidgetState>{}),
        );

        expect(
          Wcag.contrastRatio(
            scheme.onTertiaryContainer,
            scheme.tertiaryContainer,
          ),
          greaterThanOrEqualTo(3.0),
        );
        // The inside ring is drawn over the button's focus overlay too.
        final overlay = tester
            .widget<InkWell>(
              find.descendant(of: openButton, matching: find.byType(InkWell)),
            )
            .overlayColor!
            .resolve(const {WidgetState.focused})!;
        expect(
          Wcag.contrastRatio(
            scheme.onTertiaryContainer,
            Color.alphaBlend(overlay, scheme.tertiaryContainer),
          ),
          greaterThanOrEqualTo(3.0),
        );
      });
    }
  });

  group('contrast', () {
    for (final MapEntry(key: name, value: theme) in themes.entries) {
      testWidgets('$name: the message and Open pass', (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(host(theme: theme));
          await tester.pumpAndSettle();

          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          final scheme = theme.colorScheme;
          // The guideline reads single-Text nodes; the pair is checked
          // outright as well, at the text's 4.5:1.
          expect(
            Wcag.contrastRatio(
              scheme.onTertiaryContainer,
              scheme.tertiaryContainer,
            ),
            greaterThanOrEqualTo(4.5),
          );
        } finally {
          handle.dispose();
        }
      });
    }
  });

  group('layout', () {
    Widget sized(Size size, {double textScale = 1}) => MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: host(),
    );

    testWidgets('in a wide window Open sits beside the message, before '
        'Dismiss', (tester) async {
      useViewSize(tester, const Size(1000, 600));
      await tester.pumpWidget(sized(const Size(1000, 600)));

      final text = tester.getRect(find.text(message));
      final openRect = tester.getRect(openButton);
      final dismissRect = tester.getRect(dismissButton);
      expect(openRect.left, greaterThanOrEqualTo(text.right));
      expect(dismissRect.left, greaterThanOrEqualTo(openRect.right));
      expect(openRect.top, lessThan(text.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('at 320dp and 2.0 text nothing overflows, and Open goes '
        'under the message', (tester) async {
      const view = Size(320, 640);
      useViewSize(tester, view);
      await tester.pumpWidget(sized(view, textScale: 2));

      expect(tester.takeException(), isNull);
      final window = Offset.zero & view;
      final text = tester.getRect(find.text(message));
      final openRect = tester.getRect(openButton);
      final dismissRect = tester.getRect(dismissButton);
      for (final rect in [text, openRect, dismissRect]) {
        expect(window.intersect(rect), rect);
      }
      expect(openRect.top, greaterThanOrEqualTo(text.bottom));
      // Dismiss stays on the first line, beside the message.
      expect(dismissRect.top, lessThan(text.bottom));
      expect(dismissRect.left, greaterThanOrEqualTo(text.right));
      // The whole message is drawn: the banner grows to hold it.
      final banner = tester.getRect(find.byType(BgeOpenInAppBanner));
      expect(banner.bottom, greaterThanOrEqualTo(openRect.bottom));
    });

    testWidgets('Open keeps its focus as the window crosses from one '
        'arrangement to the other', (tester) async {
      const wide = Size(1000, 600);
      const narrow = Size(320, 640);
      useViewSize(tester, wide);
      await tester.pumpWidget(sized(wide));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused(tester, openButton), isTrue);
      final element = tester.element(openButton);
      final beside = tester.getRect(openButton).top;

      tester.view.physicalSize = narrow;
      await tester.pumpWidget(sized(narrow));
      await tester.pump();

      expect(tester.element(openButton), same(element));
      expect(focused(tester, openButton), isTrue);
      expect(tester.getRect(openButton).top, greaterThan(beside));

      tester.view.physicalSize = wide;
      await tester.pumpWidget(sized(wide));
      await tester.pump();

      expect(tester.element(openButton), same(element));
      expect(focused(tester, openButton), isTrue);
      expect(tester.getRect(openButton).top, beside);
    });
  });
}
