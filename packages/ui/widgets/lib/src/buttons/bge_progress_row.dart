import 'package:flutter/material.dart';
import 'package:ui/src/states/bge_spinner.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A busy button's content: a spinner, then the label that says what it is
/// doing. `BgeSubmitButton` in flight and `BgeErrorState`'s Try again while
/// it retries draw it, so the two can't drift apart.
///
/// The spinner is mute: the label says the button is busy. A spinner's
/// `loadingSpinner` role on the button's node makes the web engine replace
/// the button's element, and the browser's focus leaves it (#964).
class BgeProgressRow extends StatelessWidget {
  const BgeProgressRow({
    required this.label,
    this.spinnerInLabelColor = false,
    super.key,
  });

  /// What the button is doing. Already localized.
  final String label;

  /// Whether the spinner draws in the label's colour, the button's
  /// foreground. True on an enabled filled button, whose fill is the primary
  /// a spinner draws in by default, as `BgeErrorState`'s Try again is while
  /// it retries (#854). False keeps the default: `BgeSubmitButton` in flight
  /// is disabled, and its grey fill shows a primary spinner.
  final bool spinnerInLabelColor;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    mainAxisSize: MainAxisSize.min,
    children: [
      // Scaled by the ambient text scaler, not a fixed 16, and clamped so it
      // cannot outgrow the button on its own: it sits inline with the label
      // and reads as part of it (#750).
      BgeSpinner(
        tint: spinnerInLabelColor ? BgeSpinnerTint.label : BgeSpinnerTint.theme,
      ),
      // 8dp: an intra-control gap, deliberately tighter than the 16dp
      // inter-control rhythm. Resolves the "there is no 12 in the scale"
      // question from #165 in exactly one place, so the call sites can no
      // longer disagree about it.
      const BgeGap.sm(axis: Axis.horizontal),
      // Flexible, or the row overflows its button: 56px over at 320dp, 298px
      // at 2.0 text scale (#163). The label wraps where it doesn't fit, and
      // is never cut (#1395).
      Flexible(child: Text(label)),
    ],
  );
}
