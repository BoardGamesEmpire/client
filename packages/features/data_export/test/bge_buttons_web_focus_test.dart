@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

import 'support/web_focus_cases.dart';

const _label = 'Send';
const _progressLabel = 'Sending…';

JSObject get _document => globalContext['document']! as JSObject;

/// The name of the element that has the browser's focus, its label or else
/// its text, when it is a semantics button, or null.
String? _focusedDomButton() {
  final active = _document['activeElement'] as JSObject?;
  final role = active?.callMethod('getAttribute'.toJS, 'role'.toJS);
  if (role == null || (role as JSString).toDart != 'button') return null;
  final label = active!.callMethod('getAttribute'.toJS, 'aria-label'.toJS);
  if (label != null) return (label as JSString).toDart;
  return (active['textContent'] as JSString?)?.toDart.trim();
}

/// A turn of the browser's event loop, with a frame either side: what the
/// engine sends the framework from a browser focus event runs outside the
/// test's fake clock.
Future<void> _turn(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
}

/// What [button] builds, busy or not, after a button to tab past, under the
/// app's selection region as on a desktop browser. A press makes it busy.
Widget _page(
  ValueNotifier<bool> busy,
  Widget Function({required bool busy, required VoidCallback onPressed}) button,
) => MaterialApp(
  theme: pointerPlatformTheme(),
  builder: underSelectionRegion,
  home: Scaffold(
    body: ValueListenableBuilder<bool>(
      valueListenable: busy,
      builder: (context, isBusy, _) => Column(
        children: [
          TextButton(onPressed: () {}, child: const Text('Before')),
          button(busy: isBusy, onPressed: () => busy.value = true),
        ],
      ),
    ),
  ),
);

/// The shared buttons on the real web engine with its semantics tree on,
/// the state a screen-reader user is in: a busy state must not replace the
/// button's element, or the browser's focus leaves it and a request for it
/// afterwards lands on the selection region (#964). Here, not in `ui`, whose
/// test configuration doesn't compile for a browser.
void main() {
  late ValueNotifier<bool> busy;

  // Before any test: the engine keeps the tree on for the rest of the page.
  setUpAll(enableEngineSemantics);

  setUp(() => busy = ValueNotifier(false));
  tearDown(() => busy.dispose());

  /// Pumps [page] with the browser's focus in it, tabs past Before to the
  /// button named [_label], and returns its focus node, read before a press.
  Future<FocusNode> tabToButton(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    (_document.callMethod('querySelector'.toJS, 'flutter-view'.toJS)!
            as JSObject)
        .callMethod('focus'.toJS);
    await _turn(tester);
    expect(semanticsElementCount(), greaterThan(0));
    final node = Focus.of(tester.element(find.text(_label)));
    final before = Focus.of(tester.element(find.text('Before')));
    final stops = <FocusNode>[];
    for (var i = 0; i < 10 && !node.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      stops.add(FocusManager.instance.primaryFocus!);
    }
    expect(stops, contains(before));
    expect(node.hasPrimaryFocus, isTrue);
    await _turn(tester);
    expect(_focusedDomButton(), _label);
    return node;
  }

  /// A test with the semantics tree held on for its body.
  void focusTest(String description, WidgetTesterCallback body) =>
      testWidgets(description, (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await body(tester);
        } finally {
          handle.dispose();
        }
        // The engine clears what it announced on timers the fake clock owns.
        await tester.pump(const Duration(milliseconds: 300));
      });

  focusTest('focus handed back to a submit button that was in flight lands '
      'on it', (tester) async {
    final node = await tabToButton(
      tester,
      _page(
        busy,
        ({required busy, required onPressed}) => BgeSubmitButton(
          label: _label,
          progressLabel: _progressLabel,
          submitting: busy,
          onPressed: onPressed,
          expand: false,
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _turn(tester);
    expect(busy.value, isTrue);
    expect(find.text(_progressLabel), findsOneWidget);

    busy.value = false;
    await tester.pump();
    // As a screen hands focus back after the frame that enables it.
    node.requestFocus();
    await _turn(tester);

    expect(FocusManager.instance.primaryFocus, same(node));
    expect(_focusedDomButton(), _label);
  });
}
