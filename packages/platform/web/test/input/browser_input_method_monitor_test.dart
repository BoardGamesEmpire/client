@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:web_platform/web_storage_composition.dart';

/// What the browser says of a composition (#1128). The events are dispatched
/// by hand, from a field in a shadow root, as the engine's fields are.
void main() {
  late BrowserInputMethodMonitor monitor;
  late web.HTMLElement host;
  late web.HTMLTextAreaElement field;

  setUp(() {
    monitor = BrowserInputMethodMonitor();
    host = web.document.createElement('div') as web.HTMLElement;
    field = web.document.createElement('textarea') as web.HTMLTextAreaElement;
    host.attachShadow(web.ShadowRootInit(mode: 'open')).append(field);
    web.document.body!.append(host);
  });

  tearDown(() async {
    await monitor.onDispose();
    host.remove();
  });

  void compose(String type) => field.dispatchEvent(
    web.CompositionEvent(
      type,
      web.CompositionEventInit(bubbles: true, composed: true),
    ),
  );

  test(
    'holds from the start of a composition until just after its end',
    () async {
      expect(monitor.composing, isFalse);

      compose('compositionstart');
      expect(monitor.composing, isTrue);

      compose('compositionend');
      expect(monitor.composing, isTrue, reason: "Safari's Enter comes next");

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(monitor.composing, isFalse);
    },
  );

  test('a field that takes focus is not composing, though the last one never '
      'said it ended', () {
    compose('compositionstart');

    field.dispatchEvent(
      web.FocusEvent(
        'focusin',
        web.FocusEventInit(bubbles: true, composed: true),
      ),
    );

    expect(monitor.composing, isFalse);
  });

  test('hears nothing once disposed', () async {
    await monitor.onDispose();

    compose('compositionstart');

    expect(monitor.composing, isFalse);
  });
}
