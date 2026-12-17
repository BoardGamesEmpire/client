import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Which colour a [BgeSpinner] draws in.
enum BgeSpinnerTint {
  /// The colour of the ambient [IconTheme]: a button's icon colour, which a
  /// banner sets for its tone and a held button keeps as its own.
  control,

  /// The colour of the ambient text style, a button's foreground, for a
  /// spinner that stands in a row of the button's words.
  label,

  /// The theme's progress colour, for a spinner on a plain surface, or on a
  /// disabled button whose grey fill shows it.
  theme,
}

/// The spinner of a control that is busy, or of a line that is working:
/// mute to a screen reader, since the control's name says it is busy, and
/// scaled with the label beside it (#750).
///
/// It is always inside an [ExcludeSemantics]. A spinner's role on a button's
/// node makes the web engine replace the button's element, and the browser's
/// focus leaves it (#964).
///
/// For a spinner with words of its own in a row's trailing slot, which says
/// what it is doing to a screen reader, this is not the widget.
class BgeSpinner extends StatelessWidget {
  /// Beside a text label: a `spaceMd` square scaled by the ambient text
  /// scaler, up to the largest scale the app supports. It sits inline with
  /// the label and reads as part of it, so a fixed size shrinks to a speck
  /// beside doubled text at the 200% scale the app guarantees (#32).
  const BgeSpinner({this.tint = BgeSpinnerTint.control, super.key})
    : _inIconSlot = false;

  /// In place of an icon: the size of the ambient [IconTheme], so the
  /// spinner fills the slot the icon left and the control keeps its look
  /// while it is busy.
  const BgeSpinner.icon({this.tint = BgeSpinnerTint.control, super.key})
    : _inIconSlot = true;

  /// The colour it draws in.
  final BgeSpinnerTint tint;

  final bool _inIconSlot;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: _inIconSlot
          ? IconTheme.of(context).size!
          : BgeTextScale.clampedOf(
              context,
            ).scale(BgeTokens.of(context).spaceMd),
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: switch (tint) {
          BgeSpinnerTint.control => IconTheme.of(context).color,
          BgeSpinnerTint.label => DefaultTextStyle.of(context).style.color,
          BgeSpinnerTint.theme => null,
        },
      ),
    ),
  );
}
