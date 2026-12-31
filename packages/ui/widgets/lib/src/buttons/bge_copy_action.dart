import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ui/src/banners/bge_snack_bars.dart';

/// Copies text to the clipboard, exactly as it is, and says how it went.
///
/// It draws nothing of its own: [builder] makes the button, given the
/// callback that copies. For text a user may need elsewhere, since the app
/// leaves text unselectable on touch platforms (#322).
///
/// The clipboard is a round trip to the platform, so the button can look idle
/// and be pressed again: each press copies, and only the newest answer is
/// said, in a SnackBar that replaces the last. The SnackBar is the whole
/// confirmation, since it is a live region already. Never disable the button
/// while a copy runs, so that it keeps focus through its own press.
///
/// A copy the platform refuses says [failedMessage]. It isn't logged, since
/// the text may be a secret and the platform's error isn't this widget's to
/// vouch for; neither message may hold the text, for the same reason.
///
/// Text that takes work to make, such as a list of a thousand records, goes
/// through [BgeCopyAction.lazy], which makes it at the press and not at every
/// build (#1527).
class BgeCopyAction extends StatefulWidget {
  /// Creates the copying of [text] behind what [builder] builds.
  const BgeCopyAction({
    required String this.text,
    required this.copiedMessage,
    required this.failedMessage,
    required this.builder,
    super.key,
  }) : textOf = null;

  /// Creates the copying of what [textOf] gives at each press. One that
  /// throws is a copy that failed.
  const BgeCopyAction.lazy({
    required String Function() this.textOf,
    required this.copiedMessage,
    required this.failedMessage,
    required this.builder,
    super.key,
  }) : text = null;

  /// What is copied. Null for one that is made at the press.
  final String? text;

  /// Makes what is copied. Null for one given its [text].
  final String Function()? textOf;

  /// Said once the text is on the clipboard.
  final String copiedMessage;

  /// Said when it couldn't be put there.
  final String failedMessage;

  /// Builds the button, given what its press calls.
  final Widget Function(BuildContext context, VoidCallback copy) builder;

  @override
  State<BgeCopyAction> createState() => _BgeCopyActionState();
}

class _BgeCopyActionState extends State<BgeCopyAction> {
  /// Counts copies, so an answer that a later press has overtaken says
  /// nothing.
  int _copyToken = 0;

  Future<void> _copy() async {
    // Claimed before the await: presses are not serialised, and the platform
    // need not answer them in order.
    final token = ++_copyToken;
    var copied = false;
    try {
      final text = widget.text ?? widget.textOf!();
      await Clipboard.setData(ClipboardData(text: text));
      copied = true;
    } on Object {
      // Not rethrown: the press discards this future, so an error escaping
      // it would raise the app's crash prompt over a failed copy.
    }
    if (!mounted || token != _copyToken) return;
    // A new bar replaces the last, so presses don't stack confirmations.
    ScaffoldMessenger.of(
      context,
    ).replaceSnackBar(copied ? widget.copiedMessage : widget.failedMessage);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, () => unawaited(_copy()));
}
