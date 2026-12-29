import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

typedef _Build = Widget Function({
  required bool busy,
  required VoidCallback onPressed,
});

/// A focused button that grows as it goes busy stays in view (#1395), on the
/// smallest phone at 2.0 text, where a progress label takes more lines than
/// the label it replaces.
void main() {
  const size = Size(320, 640);
  const progress = 'Creating account, please wait';

  /// Presses Enter on the button [build] makes, at the foot of the view, and
  /// answers how far the page is scrolled before and after.
  Future<(double, double)> press(
    WidgetTester tester,
    _Build build, {
    bool focusElsewhere = false,
    bool handOn = false,
    bool touch = false,
  }) async {
    // Set, not left to the last input: a press no key made would read as a
    // touch, and scroll nothing whatever had focus.
    FocusManager.instance.highlightStrategy = touch
        ? FocusHighlightStrategy.alwaysTouch
        : FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    final busy = ValueNotifier(false);
    final scroll = ScrollController();
    addTearDown(busy.dispose);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      hostAtSize(
        tester,
        size: size,
        textScale: 2,
        SingleChildScrollView(
          controller: scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextButton(onPressed: () {}, child: const Text('Top')),
              const SizedBox(height: 1200),
              ValueListenableBuilder(
                valueListenable: busy,
                builder: (context, value, _) => build(
                  busy: value,
                  onPressed: () {
                    if (handOn) {
                      // Set off before the frame that turns the button busy.
                      handFocusOnAfterFrame(
                        context,
                        untouched: FocusManager.instance.primaryFocus,
                        to: () => Focus.of(tester.element(find.text('Top'))),
                      );
                    }
                    busy.value = true;
                  },
                ),
              ),
              // Room below, so the page can be scrolled past the button.
              const SizedBox(height: 1200),
            ],
          ),
        ),
      ),
    );
    final button = find.byType(FilledButton);
    Focus.of(
      tester.element(
        find.descendant(of: button, matching: find.byType(Text)).first,
      ),
    ).requestFocus();
    await tester.pump();
    // Flush with the foot of the view, as Tab leaves it.
    scroll.jumpTo(
      scroll.offset + tester.getRect(button).bottom - size.height,
    );
    await tester.pump();
    final resting = tester.getRect(button);
    expect(resting.bottom, size.height, reason: 'precondition');
    final before = scroll.offset;

    if (focusElsewhere) {
      Focus.of(tester.element(find.text('Top'))).requestFocus();
      await tester.pump();
      busy.value = true;
    } else {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    }
    // Not to a settle: the spinner never does.
    await tester.pump();
    await tester.pump();
    expect(busy.value, isTrue);
    expect(
      tester.getRect(button).height,
      greaterThan(resting.height),
      reason: 'precondition: it grew',
    );
    return (before, scroll.offset);
  }

  Widget submit({required bool busy, required VoidCallback onPressed}) =>
      BgeSubmitButton(
        label: 'Create',
        progressLabel: progress,
        submitting: busy,
        onPressed: onPressed,
      );

  final buttons = <String, _Build>{
    // Its focus goes to whatever the page focused before it, or to nothing.
    'a submit': submit,
    'a submit in a park': ({required busy, required onPressed}) => BgeFocusPark(
      child: submit(busy: busy, onPressed: onPressed),
    ),
    // The scope still has the park as its focus once focus is outside it.
    'a submit in a park in a scope of its own':
        ({required busy, required onPressed}) => FocusScope(
          child: BgeFocusPark(
            child: submit(busy: busy, onPressed: onPressed),
          ),
        ),
    'a form action': ({required busy, required onPressed}) => BgeFormActions(
      action: BgeOnlineOnly(
        enabled: !busy,
        child: submit(busy: busy, onPressed: onPressed),
      ),
    ),
    'Try again': ({required busy, required onPressed}) => BgeErrorState(
      icon: Icons.cloud_off,
      title: 'No connection',
      body: 'Check the network.',
      retryLabel: 'Retry',
      retryProgressLabel: progress,
      retrying: busy,
      autofocus: false,
      onRetry: onPressed,
    ),
  };

  for (final MapEntry(key: name, value: build) in buttons.entries) {
    testWidgets('$name that has focus is whole in view once it is busy', (
      tester,
    ) async {
      await press(tester, build);

      final rect = tester.getRect(find.byType(FilledButton));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(size.height));
    });

    testWidgets('$name scrolls nothing for a touch', (tester) async {
      final (before, after) = await press(tester, build, touch: true);

      expect(after, before);
    });

    testWidgets('$name scrolls nothing for a user on another control', (
      tester,
    ) async {
      final (before, after) = await press(tester, build, focusElsewhere: true);

      expect(after, before);
    });

    testWidgets('$name leaves the view to a hand-off for the same frame', (
      tester,
    ) async {
      await press(tester, build, handOn: true);

      expect(
        Focus.of(tester.element(find.text('Top'))).hasPrimaryFocus,
        isTrue,
      );
      expect(tester.getRect(find.text('Top')).top, greaterThanOrEqualTo(0));
    });
  }

  testWidgets('a submit whose focus falls back to a field out of view stays '
      'in view', (tester) async {
    final busy = ValueNotifier(false);
    final scroll = ScrollController();
    final field = FocusNode();
    addTearDown(busy.dispose);
    addTearDown(scroll.dispose);
    addTearDown(field.dispose);
    await tester.pumpWidget(
      hostAtSize(
        tester,
        size: size,
        textScale: 2,
        Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(focusNode: field),
                const SizedBox(height: 1200),
                ValueListenableBuilder(
                  valueListenable: busy,
                  builder: (context, value, _) =>
                      submit(busy: value, onPressed: () => busy.value = true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    field.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(FilledButton)).bottom, size.height);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(field.hasPrimaryFocus, isTrue, reason: 'precondition');
    expect(tester.getRect(find.byType(FilledButton)).bottom, size.height);
  });
}
