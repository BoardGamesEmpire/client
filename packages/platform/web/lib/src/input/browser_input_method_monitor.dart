import 'dart:js_interop';

import 'package:interfaces/orchestration.dart';
import 'package:interfaces/services.dart';
import 'package:web/web.dart' as web;

/// An [InputMethodMonitor] over the page's own composition events (#1128).
class BrowserInputMethodMonitor implements InputMethodMonitor, Disposable {
  BrowserInputMethodMonitor() {
    // Captured at the window, so they are heard whatever a field does with
    // them, and from inside the engine's shadow root.
    web.window
      ..addEventListener('compositionstart', _onStart, _capture)
      ..addEventListener('compositionend', _onEnd, _capture)
      ..addEventListener('focusin', _onFocus, _capture);
  }

  static final JSBoolean _capture = true.toJS;

  /// How long after a composition ends its Enter may still arrive.
  static const double _tailMs = 100;

  late final JSFunction _onStart = ((web.Event _) {
    _composing = true;
  }).toJS;

  late final JSFunction _onEnd = ((web.Event _) {
    _composing = false;
    _endedAt = web.window.performance.now();
  }).toJS;

  // A field taken off the page may never report its end. The next one to
  // take focus isn't composing yet.
  late final JSFunction _onFocus = ((web.Event _) {
    _composing = false;
  }).toJS;

  bool _composing = false;
  double? _endedAt;

  @override
  bool get composing {
    if (_composing) return true;
    final endedAt = _endedAt;
    return endedAt != null && web.window.performance.now() - endedAt < _tailMs;
  }

  @override
  Future<void> onDispose() async {
    web.window
      ..removeEventListener('compositionstart', _onStart, _capture)
      ..removeEventListener('compositionend', _onEnd, _capture)
      ..removeEventListener('focusin', _onFocus, _capture);
  }
}
