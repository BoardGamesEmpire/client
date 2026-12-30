import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// [child] at its parent's full width on a phone, and at its own width in a
/// wider window (#646).
///
/// A phone is the [BgeWindowClass.compact] window. The tree is the same in
/// both, so a button in it keeps its element, its state and its focus when
/// the window is resized or turned.
///
/// The parent must bound the width it gives. Two of these in a row that wraps
/// (an `OverflowBar`, a `Wrap`) each ask for all of it, so on a phone they
/// take a line each.
///
/// A [TextButton] or [FilledButton] in it centres its label where that wraps,
/// as a button given more width than its label needs centres a short one
/// ([centredButtonLabel]).
class FillOnPhones extends StatelessWidget {
  /// Creates the width rule for [child].
  const FillOnPhones({required this.child, super.key});

  /// One round each of [children], for a list whose buttons come and go.
  ///
  /// Each is matched across a rebuild as its child would be by itself: by the
  /// child's key, or by its place among those with none. Without that they
  /// all match by place alone, and a button that arrives before another
  /// rebuilds it, which drops its focus ring or a press under way. The key
  /// isn't the child's own, so a finder by that one still finds one widget.
  static List<Widget> each(List<Widget> children) => [
    for (final child in children)
      FillOnPhones(
        key: switch (child.key) {
          null => null,
          final key => ValueKey<Key>(key),
        },
        child: child,
      ),
  ];

  /// The control that takes the width.
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      // The parent's own maximum clamps the infinity.
      minWidth: BgeWindowClass.of(context) == BgeWindowClass.compact
          ? double.infinity
          : 0,
    ),
    // Each theme stands in for the one above it, so it starts from that one.
    child: TextButtonTheme(
      data: TextButtonThemeData(
        style: _centred(TextButtonTheme.of(context).style),
      ),
      child: FilledButtonTheme(
        data: FilledButtonThemeData(
          style: _centred(FilledButtonTheme.of(context).style),
        ),
        child: child,
      ),
    ),
  );

  static ButtonStyle _centred(ButtonStyle? style) =>
      (style ?? const ButtonStyle()).copyWith(
        foregroundBuilder: centredButtonLabel,
      );
}

/// A `ButtonStyle.foregroundBuilder` that centres the lines of a label that
/// wraps (#646).
///
/// A button centres its label's box, but a label that wraps fills the box and
/// starts its lines at the start edge. The alignment can't be set round the
/// button, whose own text style replaces the one above it, so it is set
/// inside.
Widget centredButtonLabel(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) => DefaultTextStyle.merge(
  textAlign: TextAlign.center,
  child: child ?? const SizedBox.shrink(),
);
