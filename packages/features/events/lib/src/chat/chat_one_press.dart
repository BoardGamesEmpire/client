import 'package:flutter/widgets.dart';
import 'package:ui/ui.dart';

/// Has a held Enter or Space press what is focused in [child] once, and not
/// once for each repeat of the key (#1437).
///
/// For what is focused by a press, as a menu's first item is: the key that
/// opened the menu is often still down. And for a button whose next press
/// undoes the last.
class ChatOnePress extends StatelessWidget {
  const ChatOnePress({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: BgeInertButton.takeActivationRepeat,
    child: child,
  );
}
