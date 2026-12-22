/// Whether an input method is composing text (#1128): the Enter that picks a
/// word must not also send a message.
///
/// A text field usually knows this from its own composing range. On the web
/// with semantics on, Flutter's engine leaves that range empty, so the
/// browser is asked. Registered in the root container on the web only.
abstract interface class InputMethodMonitor {
  /// True while composing, and for a moment after. Safari reports the end of
  /// a composition before the Enter that ended it.
  bool get composing;
}
