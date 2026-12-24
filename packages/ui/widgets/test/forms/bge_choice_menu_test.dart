import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsData, SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

enum Pick {
  alpha('Alpha'),
  bravo('Bravo'),
  charlie('Charlie');

  const Pick(this.words);

  final String words;
}

const ValueKey<String> _buttonKey = ValueKey('choice-button');
const ValueKey<String> _beforeKey = ValueKey('before');

Key _itemKey(Pick pick) => ValueKey('item-${pick.name}');
Key _rowKey(int index) => ValueKey('row-$index');

String _wordsOf(Pick pick) => pick.words;

/// How a menu is drawn: the text button and the icon button.
typedef MenuBuilder = Widget Function({
  required List<Pick> choices,
  required Pick chosen,
  required ValueChanged<Pick> onChosen,
  FocusNode? focusNode,
  String Function(Pick pick)? labelOf,
  bool fillsWidth,
});

Widget _textMenu({
  required List<Pick> choices,
  required Pick chosen,
  required ValueChanged<Pick> onChosen,
  FocusNode? focusNode,
  String Function(Pick pick)? labelOf,
  bool fillsWidth = false,
}) => BgeChoiceMenu<Pick>(
  choices: choices,
  chosen: chosen,
  labelOf: labelOf ?? _wordsOf,
  buttonLabel: (chosenLabel) => 'Sort: $chosenLabel',
  onChosen: onChosen,
  fillsWidth: fillsWidth,
  buttonKey: _buttonKey,
  itemKey: _itemKey,
  focusNode: focusNode,
);

Widget _iconMenu({
  required List<Pick> choices,
  required Pick chosen,
  required ValueChanged<Pick> onChosen,
  FocusNode? focusNode,
  String Function(Pick pick)? labelOf,
  bool fillsWidth = false,
}) => BgeChoiceMenu<Pick>.icon(
  choices: choices,
  chosen: chosen,
  labelOf: labelOf ?? _wordsOf,
  onChosen: onChosen,
  icon: Icons.sort,
  tooltip: 'Sort',
  buttonKey: _buttonKey,
  itemKey: _itemKey,
  focusNode: focusNode,
);

/// The menu between a control before it and three rows of a list under it,
/// as a screen has it: the rows are what an arrow key would reach if it
/// skipped the open menu.
Widget _host(Widget menu) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    TextButton(
      key: _beforeKey,
      autofocus: true,
      onPressed: () {},
      child: const Text('Before'),
    ),
    menu,
    Expanded(
      child: ListView(
        children: [
          for (var i = 0; i < 3; i++)
            TextButton(
              key: _rowKey(i),
              onPressed: () {},
              child: Text('Row $i'),
            ),
        ],
      ),
    ),
  ],
);

Future<void> _pump(WidgetTester tester, Widget menu) async {
  await tester.pumpWidget(hostAtSize(tester, Scaffold(body: _host(menu))));
  await tester.pump();
}

/// Whether primary focus is inside [finder]'s widget.
bool _focused(WidgetTester tester, Finder finder) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  return find
      .descendant(
        of: finder,
        matching: find.byElementPredicate((element) => element == focus),
        matchRoot: true,
      )
      .evaluate()
      .isNotEmpty;
}

Finder _item(Pick pick) => find.byKey(_itemKey(pick));

Finder _itemText(Pick pick, {String? words}) =>
    find.descendant(of: _item(pick), matching: find.text(words ?? pick.words));

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump();
}

/// Tab from the control before the menu onto its button.
Future<void> _tabToButton(WidgetTester tester) async {
  expect(_focused(tester, find.byKey(_beforeKey)), isTrue);
  await _key(tester, LogicalKeyboardKey.tab);
  expect(_focused(tester, find.byKey(_buttonKey)), isTrue);
}

void main() {
  final menus = <String, MenuBuilder>{'text': _textMenu, 'icon': _iconMenu};

  for (final MapEntry(key: kind, value: menu) in menus.entries) {
    group('BgeChoiceMenu, as a $kind button,', () {
      testWidgets('opened from the keyboard, focus is on the chosen choice, '
          'and the arrows move within the menu', (tester) async {
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
          ),
        );

        await _tabToButton(tester);
        await _key(tester, LogicalKeyboardKey.enter);

        expect(_focused(tester, _item(Pick.bravo)), isTrue);

        await _key(tester, LogicalKeyboardKey.arrowDown);
        expect(_focused(tester, _item(Pick.charlie)), isTrue);

        await _key(tester, LogicalKeyboardKey.arrowUp);
        await _key(tester, LogicalKeyboardKey.arrowUp);
        expect(_focused(tester, _item(Pick.alpha)), isTrue);

        for (var i = 0; i < 3; i++) {
          expect(_focused(tester, find.byKey(_rowKey(i))), isFalse);
        }
      });

      testWidgets('with the chosen value not offered, focus is on the first '
          'choice', (tester) async {
        await _pump(
          tester,
          menu(
            choices: const [Pick.alpha, Pick.bravo],
            chosen: Pick.charlie,
            onChosen: (_) {},
          ),
        );

        await _tabToButton(tester);
        await _key(tester, LogicalKeyboardKey.enter);

        expect(_focused(tester, _item(Pick.alpha)), isTrue);

        await _key(tester, LogicalKeyboardKey.arrowDown);
        expect(_focused(tester, _item(Pick.bravo)), isTrue);
        for (var i = 0; i < 3; i++) {
          expect(_focused(tester, find.byKey(_rowKey(i))), isFalse);
        }
      });

      testWidgets('a pick and Escape give focus back to the button, opened '
          'by keyboard and by pointer', (tester) async {
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
          ),
        );

        // By keyboard: a pick, then Escape.
        await _tabToButton(tester);
        await _key(tester, LogicalKeyboardKey.enter);
        await _key(tester, LogicalKeyboardKey.arrowDown);
        await _key(tester, LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 300));
        expect(_item(Pick.alpha), findsNothing, reason: 'the menu closed');
        expect(_focused(tester, find.byKey(_buttonKey)), isTrue);

        await _key(tester, LogicalKeyboardKey.enter);
        expect(_item(Pick.bravo), findsOneWidget);
        await _key(tester, LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 300));
        expect(_item(Pick.bravo), findsNothing);
        expect(_focused(tester, find.byKey(_buttonKey)), isTrue);

        // By pointer, from focus elsewhere: a pick, then Escape.
        await tester.tap(find.byKey(_rowKey(1)));
        await tester.pump();
        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        await tester.pump();
        await tester.tap(_item(Pick.charlie));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(_item(Pick.charlie), findsNothing);
        expect(_focused(tester, find.byKey(_buttonKey)), isTrue);

        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        await tester.pump();
        await _key(tester, LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 300));
        expect(_item(Pick.bravo), findsNothing);
        expect(_focused(tester, find.byKey(_buttonKey)), isTrue);
      });

      testWidgets('a pick calls back once with the choice, and the chosen '
          'one calls nothing', (tester) async {
        final picked = <Pick>[];
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: picked.add,
          ),
        );

        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        await tester.tap(_item(Pick.bravo));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(picked, isEmpty);
        expect(_item(Pick.bravo), findsNothing, reason: 'it still closed');

        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        await tester.tap(_item(Pick.charlie));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(picked, [Pick.charlie]);
      });

      testWidgets('a pick that lands after the menu has gone calls nothing', (
        tester,
      ) async {
        final picked = <Pick>[];
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: picked.add,
          ),
        );

        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        // The press arrives after a frame. Remove the menu in between.
        await tester.tap(_item(Pick.charlie));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));

        expect(picked, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('reads as expanded while open, and the chosen item as '
          'selected, on one node each', (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
          ),
        );

        SemanticsData button() =>
            tester.getSemantics(find.byKey(_buttonKey)).getSemanticsData();
        expect(button().flagsCollection.isButton, isTrue);
        expect(button().flagsCollection.isExpanded, Tristate.isFalse);
        expect(
          '${button().label} ${button().tooltip}',
          contains(kind == 'text' ? 'Sort: Bravo' : 'Sort'),
          reason: 'the name is on the button node, merged',
        );

        await tester.tap(find.byKey(_buttonKey));
        await tester.pump();
        await tester.pump();
        expect(button().flagsCollection.isExpanded, Tristate.isTrue);

        SemanticsNode item(Pick pick) => tester.getSemantics(
          find.widgetWithText(MenuItemButton, pick.words).hitTestable(),
        );
        expect(
          item(Pick.bravo),
          isSemantics(
            label: 'Bravo',
            hasSelectedState: true,
            isSelected: true,
          ),
        );
        expect(
          item(Pick.alpha),
          isSemantics(
            label: 'Alpha',
            hasSelectedState: true,
            isSelected: false,
          ),
        );
        handle.dispose();
      });

      testWidgets("a caller's node is used and not disposed", (tester) async {
        final node = FocusNode(debugLabel: 'caller');
        addTearDown(node.dispose);
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
            focusNode: node,
          ),
        );

        await _tabToButton(tester);
        expect(node.hasPrimaryFocus, isTrue);

        await tester.pumpWidget(const SizedBox());
        // A disposed node refuses a listener.
        expect(() => node.addListener(() {}), returnsNormally);
      });

      testWidgets('a node of its own is disposed with it', (tester) async {
        await _pump(
          tester,
          menu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
          ),
        );
        await _tabToButton(tester);
        final node = FocusManager.instance.primaryFocus!;

        await tester.pumpWidget(const SizedBox());
        expect(() => node.addListener(() {}), throwsFlutterError);
      });
    });
  }

  for (final fillsWidth in [false, true]) {
    testWidgets('at 320dp and 2.0 text a long choice wraps on the button and '
        'in the menu (fillsWidth: $fillsWidth)', (tester) async {
      const long =
          'Recently added to the collection by anybody in the household';
      String words(Pick pick) => pick == Pick.bravo ? long : pick.words;

      await tester.pumpWidget(
        hostAtSize(
          tester,
          Scaffold(
            body: _host(
              _textMenu(
                choices: Pick.values,
                chosen: Pick.bravo,
                onChosen: (_) {},
                labelOf: words,
                fillsWidth: fillsWidth,
              ),
            ),
          ),
          size: const Size(320, 640),
          textScale: 2,
        ),
      );
      await tester.pump();

      final lineHeight = tester.getSize(find.text('Row 0')).height;
      final button = find.descendant(
        of: find.byKey(_buttonKey),
        matching: find.text('Sort: $long'),
      );
      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThan(lineHeight * 2));
      expect(
        tester.getRect(find.byKey(_buttonKey)).right,
        lessThanOrEqualTo(320),
      );

      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();
      await tester.pump();

      final entry = _itemText(Pick.bravo, words: long);
      expect(entry, findsOneWidget);
      expect(tester.getSize(entry).height, greaterThan(lineHeight * 2));
      expect(tester.getRect(entry).right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fillsWidth gives the button the width of the pane, and the '
      'menu all the screen leaves it', (tester) async {
    Future<(double, double)> widths({required bool fills}) async {
      await _pump(
        tester,
        // A pane the button is free to be narrower than.
        Align(
          alignment: Alignment.centerLeft,
          child: _textMenu(
            choices: Pick.values,
            chosen: Pick.bravo,
            onChosen: (_) {},
            fillsWidth: fills,
          ),
        ),
      );
      final button = tester.getSize(find.byKey(_buttonKey)).width;
      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();
      await tester.pump();
      final panel = find
          .ancestor(of: _item(Pick.bravo), matching: find.byType(Material))
          .first;
      final menu = tester.getSize(panel).width;
      await tester.pumpWidget(const SizedBox());
      return (button, menu);
    }

    final (fillsButton, fillsMenu) = await widths(fills: true);
    final (hugsButton, hugsMenu) = await widths(fills: false);

    expect(fillsButton, 400);
    expect(hugsButton, lessThan(400));
    // The menu keeps 8dp clear of each edge of the screen.
    expect(fillsMenu, 400 - 16);
    expect(hugsMenu, lessThan(fillsMenu));
  });

  testWidgets('fillsWidth gives a button with a leading icon the width of the '
      'pane too', (tester) async {
    Future<double> width({required bool fills}) async {
      await _pump(
        tester,
        Align(
          alignment: Alignment.centerLeft,
          child: BgeChoiceMenu<Pick>(
            choices: Pick.values,
            chosen: Pick.bravo,
            labelOf: _wordsOf,
            buttonLabel: (chosenLabel) => 'Sort: $chosenLabel',
            onChosen: (_) {},
            icon: Icons.sort,
            fillsWidth: fills,
            buttonKey: _buttonKey,
          ),
        ),
      );
      final button = tester.getSize(find.byKey(_buttonKey)).width;
      await tester.pumpWidget(const SizedBox());
      return button;
    }

    expect(await width(fills: true), 400);
    expect(await width(fills: false), lessThan(400));
  });

  testWidgets('with a null choice chosen, opening lands on it and not on the '
      'first', (tester) async {
    // Null is a choice here, and not "nothing chosen".
    const anyKey = ValueKey('item-any');
    await _pump(
      tester,
      BgeChoiceMenu<String?>(
        choices: const ['Alpha', null],
        chosen: null,
        labelOf: (choice) => choice ?? 'Any',
        buttonLabel: (chosenLabel) => 'Show: $chosenLabel',
        onChosen: (_) {},
        buttonKey: _buttonKey,
        itemKey: (choice) => choice == null ? anyKey : ValueKey('item-$choice'),
      ),
    );

    await _tabToButton(tester);
    await _key(tester, LogicalKeyboardKey.enter);

    expect(_focused(tester, find.byKey(anyKey)), isTrue);
  });

  group('unavailable or held (#1267)', () {
    Widget menu({bool enabled = true, bool? inert, FocusNode? focusNode}) =>
        BgeChoiceMenu<Pick>(
          choices: Pick.values,
          chosen: Pick.bravo,
          labelOf: _wordsOf,
          buttonLabel: (chosen) =>
              (inert ?? false) ? 'Sorting…' : 'Sort: $chosen',
          onChosen: (_) {},
          enabled: enabled,
          inert: inert,
          buttonKey: _buttonKey,
          itemKey: _itemKey,
          focusNode: focusNode,
        );

    ButtonStyleButton button(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(find.byKey(_buttonKey));

    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('disabled, its button takes no press', (tester) async {
      await _pump(tester, menu(enabled: false));

      expect(button(tester).enabled, isFalse);
      await open(tester);
      expect(_item(Pick.alpha), findsNothing);
    });

    for (final (what, after) in [
      ('disabled', menu(enabled: false)),
      ('held', menu(inert: true)),
    ]) {
      testWidgets('a menu open as it is $what closes', (tester) async {
        await _pump(tester, menu(inert: false));
        await open(tester);
        expect(_item(Pick.alpha), findsOneWidget);

        await _pump(tester, after);
        await tester.pump(const Duration(milliseconds: 300));

        expect(_item(Pick.alpha), findsNothing);
      });
    }

    /// Opens the menu from its button by the keyboard, which puts focus on
    /// the chosen item.
    Future<void> openByKey(WidgetTester tester, FocusNode node) async {
      node.requestFocus();
      await tester.pump();
      await _key(tester, LogicalKeyboardKey.enter);
      expect(_focused(tester, _item(Pick.bravo)), isTrue);
    }

    testWidgets('held with focus in its menu, it gives the focus back to its '
        'button', (tester) async {
      final node = FocusNode(debugLabel: 'caller');
      addTearDown(node.dispose);
      await _pump(tester, menu(inert: false, focusNode: node));
      await openByKey(tester, node);

      await _pump(tester, menu(inert: true, focusNode: node));
      await tester.pump(const Duration(milliseconds: 300));

      expect(_item(Pick.alpha), findsNothing);
      expect(node.hasPrimaryFocus, isTrue);
    });

    testWidgets('disabled with focus in its menu, the place is kept until it '
        'can take focus again', (tester) async {
      final node = FocusNode(debugLabel: 'caller');
      addTearDown(node.dispose);
      Widget gated({required bool enabled}) => BgeOnlineOnly(
        enabled: enabled,
        child: menu(enabled: enabled, focusNode: node),
      );
      await _pump(tester, gated(enabled: true));
      await openByKey(tester, node);

      await _pump(tester, gated(enabled: false));
      await tester.pump(const Duration(milliseconds: 300));

      expect(_item(Pick.alpha), findsNothing);
      expect(BgeFocusPark.hasFocusOf(node), isTrue);

      await _pump(tester, gated(enabled: true));
      await tester.pump();

      expect(node.hasPrimaryFocus, isTrue);
    });

    for (final what in ['disabled', 'held']) {
      testWidgets('a pick that arrives once it is $what is dropped', (
        tester,
      ) async {
        final picked = <Pick>[];
        Widget open({bool enabled = true, bool inert = false}) =>
            BgeChoiceMenu<Pick>(
              choices: Pick.values,
              chosen: Pick.bravo,
              labelOf: _wordsOf,
              buttonLabel: (chosen) => 'Sort: $chosen',
              onChosen: picked.add,
              enabled: enabled,
              inert: inert,
              buttonKey: _buttonKey,
              itemKey: _itemKey,
            );
        await _pump(tester, open());
        await tester.tap(find.byKey(_buttonKey));
        await tester.pumpAndSettle();

        await tester.tap(_item(Pick.alpha));
        await _pump(
          tester,
          what == 'held' ? open(inert: true) : open(enabled: false),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(picked, isEmpty);
      });
    }

    testWidgets('held, it keeps its focus, opens nothing, reads as not '
        'enabled and shows that it works', (tester) async {
      final handle = tester.ensureSemantics();
      final node = FocusNode(debugLabel: 'caller');
      addTearDown(node.dispose);
      await _pump(tester, menu(inert: false, focusNode: node));
      node.requestFocus();
      await tester.pump();
      expect(find.byType(BgeSpinner), findsNothing);

      await _pump(tester, menu(inert: true, focusNode: node));

      expect(node.hasPrimaryFocus, isTrue);
      expect(button(tester).enabled, isTrue);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(_item(Pick.alpha), findsNothing);
      expect(find.byType(BgeSpinner), findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(_buttonKey)),
        isSemantics(
          label: 'Sorting…',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          isFocused: true,
        ),
      );

      await _pump(tester, menu(inert: false, focusNode: node));
      expect(node.hasPrimaryFocus, isTrue);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(_focused(tester, _item(Pick.bravo)), isTrue);
      handle.dispose();
    });

    testWidgets('at rest, one that may be held reads as the plain button '
        'does', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, menu(inert: false));

      expect(
        tester.getSemantics(find.byKey(_buttonKey)),
        isSemantics(
          label: 'Sort: Bravo',
          isButton: true,
          isEnabled: true,
          hasExpandedState: true,
          isExpanded: false,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('gated for a connection, its menu keeps a node for each '
        'choice', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, BgeOnlineOnly(child: menu(inert: false)));

      await open(tester);

      for (final pick in Pick.values) {
        expect(
          tester.getSemantics(
            find.widgetWithText(MenuItemButton, pick.words).hitTestable(),
          ),
          isSemantics(label: pick.words, hasTapAction: true),
          reason: pick.name,
        );
      }
      handle.dispose();
    });
  });
}
