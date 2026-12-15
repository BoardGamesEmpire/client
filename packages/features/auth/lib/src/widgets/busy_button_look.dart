import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A busy button's icon: a spinner scaled with the label beside it, in the
/// button's icon colour, and mute to a screen reader, since the button's
/// name says it is busy.
class BusyButtonSpinner extends StatelessWidget {
  const BusyButtonSpinner({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: BgeTextScale.clampedOf(
        context,
      ).scale(BgeTokens.of(context).spaceMd),
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: IconTheme.of(context).color,
      ),
    ),
  );
}
