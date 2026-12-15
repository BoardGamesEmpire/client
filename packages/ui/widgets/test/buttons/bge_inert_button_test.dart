import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const ValueKey<String> _key = ValueKey('button');

Widget _host({
  required bool inert,
  required VoidCallback? onPressed,
  bool? expanded,
  bool? selected,
  bool ignoreKeyRepeats = true,
  FocusNode? focusNode,
  String? hint,
  bool liveRegion = false,
  bool? reportSelectedAsChecked,
}) => MaterialApp(
  theme: BgeTheme.light(),
  home: Scaffold(
    body: Center(
      child: BgeInertButton(
        inert: inert,
        label: inert ? 'Working' : 'Go',
        expanded: expanded,
        selected: selected,
        ignoreKeyRepeats: ignoreKeyRepeats,
        focusNode: focusNode,
        hint: hint,
        liveRegion: liveRegion,
        reportSelectedAsChecked: reportSelectedAsChecked,
        onPressed: onPressed,
        builder: (context, focusNode, onPressed) => TextButton(
          key: _key,
          focusNode: focusNode,
          onPressed: onPressed,
          child: Text(inert ? 'Working' : 'Go'),
        ),
      ),
    ),
  ),
);

FocusNode _focus(WidgetTester tester) =>
    tester.widget<TextButton>(find.byKey(_key)).focusNode!;

void main() {
  testWidgets('enabled while inert, keeping focus, and a press does nothing', (
    tester,
  ) async {
    var presses = 0;
    await tester.pumpWidget(_host(inert: false, onPressed: () => presses++));
    _focus(tester).requestFocus();
    await tester.pump();

    await tester.pumpWidget(_host(inert: true, onPressed: () => presses++));
    expect(tester.widget<TextButton>(find.byKey(_key)).enabled, isTrue);
    expect(_focus(tester).hasPrimaryFocus, isTrue);

    await tester.tap(find.byKey(_key));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(presses, 0);

    await tester.pumpWidget(_host(inert: false, onPressed: () => presses++));
    await tester.tap(find.byKey(_key));
    expect(presses, 1);
  });

  testWidgets('one semantics node, inert or not; inert, it reads as not '
      'enabled with no tap', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(inert: false, onPressed: () {}));
    final rest = tester.getSemantics(find.byKey(_key));
    expect(
      rest,
      matchesSemantics(
        label: 'Go',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.pumpWidget(_host(inert: true, onPressed: () {}));
    final inert = tester.getSemantics(find.byKey(_key));
    expect(inert.id, rest.id);
    expect(
      inert,
      matchesSemantics(
        label: 'Working',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('says whether the menu it opens is open', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(inert: false, expanded: true, onPressed: () {}),
    );

    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'Go',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasExpandedState: true,
        isExpanded: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('says whether it is selected, inert or not', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(inert: false, selected: true, onPressed: () {}),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'Go',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.pumpWidget(
      _host(inert: true, selected: false, onPressed: () {}),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'Working',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        hasSelectedState: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('with no onPressed it is disabled in place: the button gets no '
      'handler and drops focus, and the same node reads as not enabled, with '
      'no tap and no focus', (tester) async {
    final handle = tester.ensureSemantics();
    var presses = 0;
    await tester.pumpWidget(_host(inert: false, onPressed: () => presses++));
    _focus(tester).requestFocus();
    await tester.pump();
    final rest = tester.getSemantics(find.byKey(_key));

    for (final inert in [false, true]) {
      await tester.pumpWidget(_host(inert: inert, onPressed: null));
      expect(tester.widget<TextButton>(find.byKey(_key)).onPressed, isNull);
      expect(_focus(tester).hasFocus, isFalse);
      final disabled = tester.getSemantics(find.byKey(_key));
      expect(disabled.id, rest.id);
      expect(
        disabled,
        matchesSemantics(
          label: inert ? 'Working' : 'Go',
          isButton: true,
          hasEnabledState: true,
        ),
      );
    }

    await tester.pumpWidget(_host(inert: false, onPressed: () => presses++));
    _focus(tester).requestFocus();
    await tester.pump();
    expect(_focus(tester).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, 1);
    handle.dispose();
  });

  testWidgets('a held Enter presses once, even when it outlasts the inert '
      'spell its press began', (tester) async {
    var presses = 0;
    Widget at({required bool inert}) =>
        _host(inert: inert, onPressed: () => presses++);
    await tester.pumpWidget(at(inert: false));
    _focus(tester).requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpWidget(at(inert: true));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.pumpWidget(at(inert: false));
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(presses, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 2);
  });

  testWidgets('with ignoreKeyRepeats false, each repeat presses again', (
    tester,
  ) async {
    var presses = 0;
    await tester.pumpWidget(
      _host(inert: false, ignoreKeyRepeats: false, onPressed: () => presses++),
    );
    _focus(tester).requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);

    expect(presses, 3);
  });

  group('heldStyle', () {
    Future<ButtonStyle> style(
      WidgetTester tester, {
      required bool muted,
      required bool filled,
      required bool outlined,
    }) async {
      late ButtonStyle result;
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          home: Builder(
            builder: (context) {
              result = BgeInertButton.heldStyle(
                context,
                muted: muted,
                filled: filled,
                outlined: outlined,
              );
              return const SizedBox();
            },
          ),
        ),
      );
      return result;
    }

    testWidgets('muted draws disabled colours, keeps the focus overlay and '
        'drops splash, cursor and feedback', (tester) async {
      for (final filled in [false, true]) {
        for (final outlined in [false, true]) {
          final s = await style(
            tester,
            muted: true,
            filled: filled,
            outlined: outlined,
          );
          final theme = Theme.of(tester.element(find.byType(SizedBox)));
          final disabled = theme.disabledColor;
          expect(s.foregroundColor!.resolve({}), disabled);
          expect(s.iconColor!.resolve({}), disabled);
          expect(
            s.backgroundColor?.resolve({}),
            filled
                ? theme.colorScheme.onSurface.withValues(alpha: 0.12)
                : isNull,
          );
          expect(
            s.side?.resolve({}),
            outlined ? BorderSide(color: disabled) : isNull,
          );
          expect(s.overlayColor!.resolve({}), disabled.withValues(alpha: 0));
          expect(s.overlayColor!.resolve({WidgetState.focused}), isNull);
          for (final other in [WidgetState.hovered, WidgetState.pressed]) {
            expect(
              s.overlayColor!.resolve({WidgetState.focused, other}),
              disabled.withValues(alpha: 0),
            );
          }
          expect(
            s.mouseCursor!.resolve({}),
            SystemMouseCursors.basic,
          );
          expect(s.splashFactory, NoSplash.splashFactory);
          expect(s.enableFeedback, isFalse);
        }
      }
    });

    testWidgets("unmuted keeps the button's colours and border and still "
        'drops splash, cursor and feedback', (tester) async {
      final s = await style(
        tester,
        muted: false,
        filled: true,
        outlined: true,
      );
      expect(s.foregroundColor, isNull);
      expect(s.iconColor, isNull);
      expect(s.backgroundColor, isNull);
      expect(s.side, isNull);
      expect(s.overlayColor!.resolve({WidgetState.focused}), isNull);
      expect(s.overlayColor!.resolve({}), isNotNull);
      expect(s.mouseCursor!.resolve({}), SystemMouseCursors.basic);
      expect(s.splashFactory, NoSplash.splashFactory);
      expect(s.enableFeedback, isFalse);
    });

    // An ink well fixes a highlight's opacity from every state the button
    // is in when the highlight first shows: a hover over a focused button
    // is created from {focused, hovered}.
    for (final muted in [true, false]) {
      testWidgets('a focused held button (muted: $muted) shows its focus '
          'overlay only, under a hover and a press', (tester) async {
        // A keyboard user's highlight mode, where a focus overlay is drawn.
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(
          () => FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.automatic,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: BgeTheme.light(),
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => FilledButton(
                    autofocus: true,
                    style: BgeInertButton.heldStyle(context, muted: muted),
                    onPressed: () {},
                    child: const Text('Held'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = tester.widget<FilledButton>(find.byType(FilledButton));
        final defaults = button
            .defaultStyleOf(tester.element(find.byType(FilledButton)))
            .overlayColor!;
        final focus = defaults.resolve({WidgetState.focused})!.toARGB32();
        // The button's own ink layer: the last one, under the Scaffold's.
        final ink = tester.allRenderObjects.lastWhere(
          (r) => r.runtimeType.toString() == '_RenderInkFeatures',
        );

        // As 32-bit ARGB: a paint keeps 8 bits a channel.
        List<int> painted() {
          final colors = <int>[];
          expect(
            ink,
            paints..everything((method, args) {
              final paint = args.whereType<Paint>().firstOrNull;
              if (paint != null && paint.color.a > 0) {
                colors.add(paint.color.toARGB32());
              }
              return true;
            }),
          );
          return colors;
        }

        // The focus overlay, and the app's focus ring with it.
        final atRest = painted();
        expect(atRest, contains(focus));

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: tester.getCenter(find.text('Held')));
        await tester.pumpAndSettle();
        expect(painted(), atRest, reason: 'hovered');

        await gesture.down(tester.getCenter(find.text('Held')));
        await tester.pumpAndSettle();
        // Nothing beyond what it painted at rest: the ring may hide.
        expect(painted(), everyElement(isIn(atRest)), reason: 'pressed');

        await gesture.up();
        await gesture.removePointer();
      });
    }
  });

  testWidgets('a caller focus node is used and not disposed', (tester) async {
    final node = FocusNode(debugLabel: 'caller');
    var presses = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: _tabHost(node, () => presses++),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, 1);

    // The widget leaves; the node is the caller's, so disposing it is too.
    await tester.pumpWidget(const SizedBox());
    expect(node.dispose, returnsNormally);
  });

  testWidgets('a held Enter activates once with a caller focus node', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    var presses = 0;
    await tester.pumpWidget(
      _host(inert: false, focusNode: node, onPressed: () => presses++),
    );
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(presses, 1);

    presses = 0;
    await tester.pumpWidget(
      _host(
        inert: false,
        focusNode: node,
        ignoreKeyRepeats: false,
        onPressed: () => presses++,
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(presses, 4);
  });

  testWidgets('hint and liveRegion are on the node in every state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    SemanticsNode node() => tester.getSemantics(find.byKey(_key));

    Future<void> pumpIn({required bool inert, required bool enabled}) =>
        tester.pumpWidget(
          _host(
            inert: inert,
            hint: 'Because',
            liveRegion: true,
            onPressed: enabled ? () {} : null,
          ),
        );

    await pumpIn(inert: false, enabled: true);
    final id = node().id;
    for (final (inert, enabled) in [
      (false, true),
      (true, true),
      (false, false),
      (true, false),
    ]) {
      await pumpIn(inert: inert, enabled: enabled);
      final n = node();
      expect(n.id, id);
      expect(n.hint, 'Because');
      expect(n.flagsCollection.isLiveRegion, isTrue);
    }
    handle.dispose();
  });

  testWidgets('selected reports as checked when reportSelectedAsChecked', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(
        inert: false,
        selected: true,
        reportSelectedAsChecked: true,
        onPressed: () {},
      ),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'Go',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasCheckedState: true,
        isChecked: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.pumpWidget(
      _host(
        inert: false,
        selected: true,
        reportSelectedAsChecked: false,
        onPressed: () {},
      ),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'Go',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });
}

/// A focusable control before the button, so Tab reaches the button.
Widget _tabHost(FocusNode node, VoidCallback onPressed) => MaterialApp(
  theme: BgeTheme.light(),
  home: Scaffold(
    body: Column(
      children: [
        TextButton(onPressed: () {}, child: const Text('Before')),
        BgeInertButton(
          inert: false,
          label: 'Go',
          focusNode: node,
          onPressed: onPressed,
          builder: (context, focusNode, onPressed) => TextButton(
            key: _key,
            focusNode: focusNode,
            onPressed: onPressed,
            child: const Text('Go'),
          ),
        ),
      ],
    ),
  ),
);
