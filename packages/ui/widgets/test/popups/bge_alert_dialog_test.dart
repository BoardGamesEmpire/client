import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _title = 'Delete event?';
const _cancelKey = Key('cancel');
const _deleteKey = Key('delete');

/// Long enough to want more than any width these tests give it.
final String _body = 'Everyone who was invited is told. ' * 10;

Widget _button(Key key, String label, {FocusNode? focusNode}) => TextButton(
  key: key,
  focusNode: focusNode,
  onPressed: () {},
  child: Text(label),
);

List<Widget> _twoActions() => [
  _button(_cancelKey, 'Cancel'),
  _button(_deleteKey, 'Delete'),
];

/// Pumps a dialog under the app's theme in a window of [size], as a route's
/// page would hold it. The window's own media query is left in charge, so a
/// test can resize it.
Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  List<Widget>? actions,
  Widget? content,
  double textScale = 1,
  DialogThemeData? dialogTheme,
}) async {
  useViewSize(tester, size);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final dialog = BgeAlertDialog(
    title: _title,
    content: content ?? Text(_body),
    actions: actions ?? _twoActions(),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: BgeTheme.light(),
      home: dialogTheme == null
          ? dialog
          : DialogTheme(data: dialogTheme, child: dialog),
    ),
  );
}

/// The dialog's painted surface.
Rect _surface(WidgetTester tester) => tester.getRect(
  find
      .descendant(of: find.byType(Dialog), matching: find.byType(Material))
      .first,
);

void main() {
  group('BgeAlertDialog', () {
    testWidgets('on a phone the actions stack at full width, in order', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 700));

      final cancel = tester.getRect(find.byKey(_cancelKey));
      final delete = tester.getRect(find.byKey(_deleteKey));
      expect(cancel.left, delete.left);
      expect(cancel.right, delete.right);
      expect(cancel.bottom, lessThanOrEqualTo(delete.top));
      // The actions' own padding, 24 on each side.
      expect(cancel.width, _surface(tester).width - 48);
    });

    testWidgets('one action alone takes the full width on a phone', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(390, 700),
        actions: [_button(_cancelKey, 'OK')],
      );

      expect(
        tester.getSize(find.byKey(_cancelKey)).width,
        _surface(tester).width - 48,
      );
    });

    testWidgets('at 600dp the actions are a row at the end edge', (
      tester,
    ) async {
      await _pump(tester, size: const Size(600, 700));

      final cancel = tester.getRect(find.byKey(_cancelKey));
      final delete = tester.getRect(find.byKey(_deleteKey));
      expect(cancel.top, delete.top);
      expect(cancel.right, lessThanOrEqualTo(delete.left));
      expect(delete.width, lessThan(200));
      expect(delete.right, _surface(tester).right - 24);
    });

    testWidgets('at 599dp they still stack', (tester) async {
      await _pump(tester, size: const Size(599, 700));

      expect(
        tester.getRect(find.byKey(_cancelKey)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(_deleteKey)).top),
      );
    });

    testWidgets('the inset is 16dp on a phone and 40dp above', (tester) async {
      await _pump(tester, size: const Size(320, 700));
      expect(_surface(tester).width, 288);

      await _pump(tester, size: const Size(600, 700));
      expect(_surface(tester).left, greaterThanOrEqualTo(40));
    });

    testWidgets("the title is a level-1 heading in the dialog's title style", (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, size: const Size(390, 700));

      final data = tester.getSemantics(find.text(_title)).getSemanticsData();
      expect(data.headingLevel, 1);
      expect(data.flagsCollection.isHeader, isTrue);
      final headline = Theme.of(
        tester.element(find.byType(BgeAlertDialog)),
      ).textTheme.headlineSmall;
      expect(tester.widget<Text>(find.text(_title)).style, headline);
      semantics.dispose();
    });

    testWidgets('the route is named once, by the title', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          home: const Scaffold(body: Text('page')),
        ),
      );

      unawaited(
        showBgeDialog<void>(
          tester.element(find.text('page')),
          semanticLabel: _title,
          builder: (context) => BgeAlertDialog(
            title: _title,
            content: Text(_body),
            actions: _twoActions(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // showBgeDialog's debug check reports a name that differs.
      expect(tester.takeException(), isNull);
      routeNameNode(tester, _title);
      semantics.dispose();
    });

    testWidgets("a DialogTheme's own title style is kept", (tester) async {
      const style = TextStyle(fontSize: 19);
      await _pump(
        tester,
        size: const Size(390, 700),
        dialogTheme: const DialogThemeData(titleTextStyle: style),
      );

      expect(tester.widget<Text>(find.text(_title)).style, style);
    });

    for (final (kind, button) in <(String, Widget Function(FocusNode))>[
      (
        'a TextButton',
        (node) => _button(_deleteKey, 'Delete', focusNode: node),
      ),
      (
        'an inert BgeInertButton',
        (node) => BgeInertButton(
          inert: true,
          label: 'Deleting…',
          focusNode: node,
          onPressed: () {},
          builder: (context, focusNode, onPressed) => TextButton(
            key: _deleteKey,
            focusNode: focusNode,
            onPressed: onPressed,
            child: const Text('Deleting…'),
          ),
        ),
      ),
    ]) {
      testWidgets('a resize keeps the element and focus of $kind', (
        tester,
      ) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        await _pump(
          tester,
          size: const Size(390, 700),
          actions: [_button(_cancelKey, 'Cancel'), button(node)],
        );
        node.requestFocus();
        await tester.pump();
        final element = tester.element(find.byKey(_deleteKey));
        final focused = FocusManager.instance.primaryFocus;
        expect(focused, same(node));

        tester.view.physicalSize = const Size(900, 700);
        await tester.pumpAndSettle();

        // The form did change.
        expect(
          tester.getRect(find.byKey(_cancelKey)).top,
          tester.getRect(find.byKey(_deleteKey)).top,
        );
        expect(tester.element(find.byKey(_deleteKey)), same(element));
        expect(FocusManager.instance.primaryFocus, same(focused));
      });
    }

    for (final (kind, build) in <(String, Widget Function(String))>[
      (
        'a TextButton',
        (label) => TextButton(onPressed: () {}, child: Text(label)),
      ),
      (
        'a FilledButton',
        (label) => FilledButton(onPressed: () {}, child: Text(label)),
      ),
    ]) {
      testWidgets('a label that wraps is centred, as the short ones are, on '
          '$kind', (tester) async {
        const long = 'Cancel this event instead of deleting it';
        await _pump(
          tester,
          size: const Size(320, 640),
          textScale: BgeTextScale.maxScaleFactor,
          actions: [build(long)],
        );

        final label = tester.renderObject<RenderParagraph>(find.text(long));
        expect(
          label.size.height,
          greaterThan(label.getMaxIntrinsicHeight(double.infinity)),
          reason: 'sanity: it wraps',
        );
        expect(label.textAlign, TextAlign.center);
      });
    }

    testWidgets('an action keeps its state as one before it comes and goes', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      Widget last() => TextButton(
        focusNode: node,
        onPressed: () {},
        child: const Text('Close'),
      );
      await _pump(tester, size: const Size(412, 800), actions: [last()]);
      node.requestFocus();
      await tester.pump();
      final close = find.widgetWithText(TextButton, 'Close');
      final state = tester.state(close);

      for (final actions in [
        [_button(_deleteKey, 'Delete'), last()],
        [last()],
      ]) {
        await _pump(tester, size: const Size(412, 800), actions: actions);
        expect(find.byType(TextButton), findsNWidgets(actions.length));
        expect(tester.state(close), same(state));
        expect(node.hasPrimaryFocus, isTrue);
      }
    });

    testWidgets('at 568×320 and 2.0 three actions stay on screen and the body '
        'scrolls', (tester) async {
      const window = Size(568, 320);
      const labels = ['Keep event', 'Cancel event instead', 'Delete'];
      await _pump(
        tester,
        size: window,
        textScale: BgeTextScale.maxScaleFactor,
        actions: [for (final label in labels) _button(Key(label), label)],
      );

      expect(tester.takeException(), isNull);
      for (final label in labels) {
        final rect = tester.getRect(find.byKey(Key(label)));
        expect((Offset.zero & window).contains(rect.topLeft), isTrue);
        expect(rect.right, lessThanOrEqualTo(window.width));
        expect(rect.bottom, lessThanOrEqualTo(window.height));
      }

      final scrollView = find.byType(SingleChildScrollView);
      await tester.drag(scrollView, const Offset(0, -5000));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, position.maxScrollExtent);
      expect(
        tester.getRect(find.text(_body)).bottom,
        lessThanOrEqualTo(tester.getRect(scrollView).bottom),
      );
    });

    testWidgets('on a phone on its side a keyboard leaves a form with two '
        'actions the room a row of them would', (tester) async {
      const window = Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      addTearDown(tester.view.resetViewInsets);
      await _pump(
        tester,
        size: window,
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [TextField(), TextField()],
        ),
      );

      expect(tester.takeException(), isNull);
      // 320, less the keyboard and 120 for the actions. The 24dp the dialog
      // stands from the top and the bottom otherwise would take it all.
      expect(tester.getSize(find.byType(SingleChildScrollView)).height, 20);
      expect(_surface(tester).top, 0);
      expect(_surface(tester).bottom, window.height - 180);
    });

    testWidgets('on a phone with no keyboard it stands 24dp from the top and '
        'the bottom', (tester) async {
      await _pump(
        tester,
        size: const Size(568, 320),
        textScale: BgeTextScale.maxScaleFactor,
      );

      final surface = _surface(tester);
      expect(surface.top, 24);
      expect(surface.bottom, 320 - 24);
    });
  });
}
