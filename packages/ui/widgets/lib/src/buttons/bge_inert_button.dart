import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Builds the button a [BgeInertButton] wraps, from the focus node and the
/// press handler it must use. The handler is null while the button is
/// disabled.
typedef BgeInertButtonBuilder = Widget Function(
  BuildContext context,
  FocusNode focusNode,
  VoidCallback? onPressed,
);

/// A button that stays enabled while it can do nothing, so it keeps focus,
/// and says to a screen reader that it is not available (#607).
///
/// A disabled Material button cannot hold focus: `ButtonStyleButton` passes
/// `canRequestFocus: enabled`, so a button that disables itself under a
/// keyboard or screen-reader user drops their place. This one stays enabled
/// while [inert]. A press then does nothing, and the button builds its own
/// semantics node in place of the Material one: not enabled, with no tap
/// action, but still focusable and reporting its focus. It is the same node
/// inert or not, so a screen reader's cursor stays put when the state
/// flips; at rest it reads as the plain button would.
///
/// Use it for a control whose own press makes it inert for a while: a retry
/// while the pass it started runs, a menu while the write it chose runs, a
/// row's arrow at the end it moves towards. A control that is unavailable
/// for a reason no press of its own causes, such as being offline (#49), is
/// disabled instead, and `BgeOnlineOnly`, or a `BgeFocusPark`, holds its focus
/// in its place until it is available again (#741). Two groups are the
/// exception. While a provider sign-in is open, its sibling provider buttons
/// are inert with the pressed one, so the group reads the same whichever a
/// user lands on (#583). In the game search's picks bar, Import is inert with
/// Clear: a screen reader's tap on Clear moves no input focus, so it can empty
/// the picks while Import has it (#595).
///
/// A null [onPressed] disables it in place, as it would a Material button: it
/// takes no focus, and the same node reads as not enabled, with no tap and no
/// focus action. A park round it holds the focus it had, as for any disabled
/// control (#741). For a control that is inert after its own press and disabled
/// after another's, as each of a group of choices is (#508): one tree in all
/// three states, so its focus node and its semantics node stay its own.
///
/// [builder] gets the focus node and the press handler to give the button.
/// The handler ignores a press while [inert], so the button can always be
/// enabled. Its look while inert is the caller's: a spinner, or
/// [heldStyle], which every inert button shares (#695).
class BgeInertButton extends StatefulWidget {
  const BgeInertButton({
    required this.inert,
    required this.label,
    required this.onPressed,
    required this.builder,
    this.expanded,
    this.selected,
    this.ignoreKeyRepeats = true,
    this.focusNode,
    this.hint,
    @visibleForTesting this.reportSelectedAsChecked,
    super.key,
  });

  /// The look of a button that does nothing now, as the inert buttons share
  /// it (#695): with no answer to a press or a hover, and, when [muted],
  /// drawn as a disabled button is. The focus overlay stays, since it is how
  /// a keyboard user sees where they are.
  ///
  /// [muted] is false for a button busy with its own press, whose label says
  /// why a press does nothing. [filled] and [outlined] say what a muted
  /// button's disabled look is made of: a filled button's background, or an
  /// outlined one's border.
  static ButtonStyle heldStyle(
    BuildContext context, {
    bool muted = true,
    bool filled = false,
    bool outlined = false,
  }) {
    final theme = Theme.of(context);
    final color = theme.disabledColor;
    return ButtonStyle(
      foregroundColor: muted ? WidgetStatePropertyAll(color) : null,
      iconColor: muted ? WidgetStatePropertyAll(color) : null,
      // A disabled filled button's, as Material has it.
      backgroundColor: muted && filled
          ? WidgetStatePropertyAll(
              theme.colorScheme.onSurface.withValues(alpha: 0.12),
            )
          : null,
      side: muted && outlined
          ? WidgetStatePropertyAll(BorderSide(color: color))
          : null,
      // Null, for the button's own focus overlay, only while focus is the
      // one highlightable state. An ink well fixes a highlight's opacity
      // from every state the button is in when the highlight first shows,
      // so a hover over a focused button would take Material's hover
      // opacity from the focused branch. A focus that arrives under a
      // resting pointer then gets no overlay; the theme's focus ring still
      // shows it.
      overlayColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) &&
                !states.contains(WidgetState.hovered) &&
                !states.contains(WidgetState.pressed)
            ? null
            : color.withValues(alpha: 0),
      ),
      mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.basic),
      splashFactory: NoSplash.splashFactory,
      enableFeedback: false,
    );
  }

  static final Set<LogicalKeyboardKey> _activationKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  /// A `Focus.onKeyEvent` that takes the repeats of a held Enter or Space, so
  /// that a press is one key-down, as [ignoreKeyRepeats] has it. For a control
  /// that is held as this button is but can't be built from it, such as a row
  /// with an ink of its own: on a `Focus` round the control that takes no
  /// focus itself.
  static KeyEventResult takeActivationRepeat(FocusNode _, KeyEvent event) =>
      event is KeyRepeatEvent && _activationKeys.contains(event.logicalKey)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  /// Whether a press does nothing now.
  final bool inert;

  /// The node's name. A caller whose button is busy passes the in-progress
  /// string, so the name says why it is not available.
  final String label;

  /// What a press does while not [inert]. Null disables the button.
  final VoidCallback? onPressed;

  /// For a button that opens a menu: whether the menu is open.
  final bool? expanded;

  /// For a button that is one of a set of choices, as a chip is: whether it
  /// is the one chosen. Its node keeps it while inert, as a chip's would.
  ///
  /// On the web it is reported as checked, as `RawChip` reports a chip's:
  /// a button's role takes no `aria-selected`.
  final bool? selected;

  /// Whether a held Enter or Space activates the button once, not once per
  /// key repeat.
  ///
  /// True for a button whose press starts work that makes it inert: the
  /// repeats still arriving when that work ends would start it again, or
  /// open and close a menu with each one. A press is one key-down. False
  /// where holding the key down to repeat the press is the point, as on a
  /// row's arrows.
  final bool ignoreKeyRepeats;

  /// The button's focus node, where a caller moves focus to it, or null for
  /// one of its own. The caller that gives one disposes of it.
  final FocusNode? focusNode;

  /// What the node says besides its label, in every state: why the button is
  /// not available, say. Null for none.
  final String? hint;

  /// Whether [selected] is reported as checked, as it is on the web (#749).
  /// Null means whether this is the web, so a VM test can run both branches.
  @visibleForTesting
  final bool? reportSelectedAsChecked;

  final BgeInertButtonBuilder builder;

  @override
  State<BgeInertButton> createState() => _BgeInertButtonState();
}

class _BgeInertButtonState extends State<BgeInertButton> {
  FocusNode? _own;
  FocusNode get _focusNode =>
      widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'BgeInertButton'));

  // On a node of its own above the button's, not on the button's: a caller's
  // node carries no handler of ours, and a key event bubbles from the
  // button's node through here before it reaches the app's activation
  // shortcuts.
  KeyEventResult _ignoreActivationRepeat(FocusNode node, KeyEvent event) =>
      widget.ignoreKeyRepeats
      ? BgeInertButton.takeActivationRepeat(node, event)
      : KeyEventResult.ignored;

  void _press() {
    if (!widget.inert) widget.onPressed?.call();
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inert = widget.inert;
    final onPressed = widget.onPressed;
    final focusNode = _focusNode;
    // Disabled, the button can't take focus, and its node says so, as
    // `Focus` has it for a node that can't.
    final focusable = onPressed != null;
    final selected = widget.selected;
    final asChecked = widget.reportSelectedAsChecked ?? kIsWeb;

    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, button) => Semantics(
        container: true,
        button: true,
        enabled: focusable && !inert,
        expanded: widget.expanded,
        selected: asChecked ? null : selected,
        checked: asChecked ? selected : null,
        focused: focusable ? focusNode.hasPrimaryFocus : null,
        label: widget.label,
        hint: widget.hint,
        onTap: inert ? null : onPressed,
        // As `Focus` has it: withheld on iOS (flutter/flutter#150030).
        onFocus: !focusable || defaultTargetPlatform == TargetPlatform.iOS
            ? null
            : focusNode.requestFocus,
        excludeSemantics: true,
        child: button,
      ),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _ignoreActivationRepeat,
        child: widget.builder(context, focusNode, focusable ? _press : null),
      ),
    );
  }
}
