import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

/// A list of two rows, each with an action, under an outcome banner: the
/// shape of the lists that use [BgeOutcomeFocus].
class _List extends StatefulWidget {
  const _List({super.key});

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> with BgeOutcomeFocus {
  /// The rows that still offer their action.
  Set<String> actions = {'a', 'b'};
  String? outcome;

  @override
  String get focusLabel => 'TestList';

  /// An action's answer is heard, before the frame that builds it.
  void land(String said, {required Set<String> actions}) {
    handRowFocusOn<_Row>();
    setState(() {
      outcome = said;
      this.actions = actions;
    });
  }

  /// The list is read again, with no outcome.
  void readAgain({required Set<String> actions}) {
    handRowFocusOn<_Row>(orHeading: true);
    setState(() => this.actions = actions);
  }

  /// Another state takes the outcome away, with no press.
  void forget() => setState(() => outcome = null);

  void dismiss() {
    handDismissFocusOn(shows: () => outcome != null);
    setState(() => outcome = null);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Focus(focusNode: headingFocus, child: const Text('heading')),
        TextButton(onPressed: () {}, child: const Text('before')),
        if (outcome case final said?) ...[
          Text(said),
          TextButton(
            focusNode: dismissFocus,
            onPressed: dismiss,
            child: const Text('dismiss'),
          ),
        ],
        for (final id in const ['a', 'b'])
          _Row(id: id, offers: actions.contains(id), key: ValueKey(id)),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.id, required this.offers, super.key});

  final String id;
  final bool offers;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text('row $id'),
      if (offers) TextButton(onPressed: () {}, child: Text('withdraw $id')),
    ],
  );
}

void main() {
  late GlobalKey<_ListState> list;

  Future<void> pump(WidgetTester tester) async {
    list = GlobalKey<_ListState>();
    await tester.pumpWidget(MaterialApp(home: _List(key: list)));
  }

  /// Presses Tab until the control that says [label] has focus.
  Future<void> tabTo(WidgetTester tester, String label) async {
    for (var presses = 0; presses < 8; presses++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (_hasFocus(tester, label)) return;
    }
    fail('Tab never reached "$label"');
  }

  testWidgets('names its nodes by the screen, the heading no Tab stop', (
    tester,
  ) async {
    await pump(tester);

    final state = list.currentState!;
    expect(state.dismissFocus.debugLabel, 'TestList.dismiss');
    expect(state.headingFocus.debugLabel, 'TestList.heading');
    expect(state.headingFocus.skipTraversal, isTrue);
  });

  testWidgets('focus in a row whose action goes is handed to Dismiss', (
    tester,
  ) async {
    await pump(tester);
    await tabTo(tester, 'withdraw a');

    list.currentState!.land('withdrawn', actions: {'b'});
    await tester.pump();

    expect(list.currentState!.dismissFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('a row whose action stays keeps its focus', (tester) async {
    await pump(tester);
    await tabTo(tester, 'withdraw b');

    list.currentState!.land('withdrawn', actions: {'b'});
    await tester.pump();

    expect(_hasFocus(tester, 'withdraw b'), isTrue);
  });

  testWidgets('with the outcome gone again by the frame, nothing is handed '
      'to it', (tester) async {
    await pump(tester);
    await tabTo(tester, 'withdraw a');

    list.currentState!
      ..land('withdrawn', actions: {'b'})
      // As another state may take it away before the frame.
      ..forget();
    await tester.pump();

    expect(list.currentState!.dismissFocus.hasFocus, isFalse);
  });

  testWidgets('with no outcome, a row whose action goes hands focus to the '
      'heading where asked to, and one that stays keeps it', (tester) async {
    await pump(tester);
    await tabTo(tester, 'withdraw a');

    list.currentState!.readAgain(actions: {'a'});
    await tester.pump();
    expect(_hasFocus(tester, 'withdraw a'), isTrue);

    list.currentState!.readAgain(actions: {'b'});
    await tester.pump();
    expect(list.currentState!.headingFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('with an outcome up, the Dismiss comes before the heading', (
    tester,
  ) async {
    await pump(tester);
    list.currentState!.land('withdrawn', actions: {'a', 'b'});
    await tester.pump();
    await tabTo(tester, 'withdraw a');

    list.currentState!.readAgain(actions: {'b'});
    await tester.pump();

    expect(list.currentState!.dismissFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('pressing Dismiss with focus on it hands focus to the heading', (
    tester,
  ) async {
    await pump(tester);
    list.currentState!.land('withdrawn', actions: {'a', 'b'});
    await tester.pump();
    await tabTo(tester, 'dismiss');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text('dismiss'), findsNothing);
    expect(list.currentState!.headingFocus.hasPrimaryFocus, isTrue);

    // No Tab stop, and the next Tab goes on from it.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_hasFocus(tester, 'before'), isTrue);
  });

  testWidgets('a Dismiss pressed while another outcome lands keeps its '
      'focus', (tester) async {
    await pump(tester);
    list.currentState!.land('withdrawn', actions: {'a', 'b'});
    await tester.pump();
    await tabTo(tester, 'dismiss');

    list.currentState!
      ..dismiss()
      ..land('another', actions: {'a'});
    await tester.pump();

    expect(find.text('another'), findsOneWidget);
    expect(list.currentState!.dismissFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets('a press with focus elsewhere moves nothing', (tester) async {
    await pump(tester);
    list.currentState!.land('withdrawn', actions: {'a', 'b'});
    await tester.pump();
    await tabTo(tester, 'withdraw a');

    await tester.tap(find.text('dismiss'));
    await tester.pump();

    expect(find.text('dismiss'), findsNothing);
    expect(_hasFocus(tester, 'withdraw a'), isTrue);
  });
}

/// Whether the button that says [label] has focus.
bool _hasFocus(WidgetTester tester, String label) {
  final text = find.text(label);
  return text.evaluate().isNotEmpty &&
      Focus.of(tester.element(text)).hasPrimaryFocus;
}
