import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The busy cue over a control that writes as it changes, such as a switch,
/// while its write is on its way: a bar, read out as [label]. Also over rows
/// that stay on screen while a refresh reads them again (#1418).
///
/// Its slot keeps its height whether the bar shows or not, so the control
/// doesn't move under the pointer that just pressed it.
class BgeSavingBar extends StatelessWidget {
  const BgeSavingBar({required this.saving, required this.label, super.key});

  /// Whether the write, or the read, is on its way.
  final bool saving;

  /// What a screen reader says as the bar appears, such as "Saving…". Already
  /// localized.
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: BgeTokens.of(context).spaceXs,
    child: saving
        ? Semantics(
            liveRegion: true,
            label: label,
            child: const ExcludeSemantics(child: LinearProgressIndicator()),
          )
        : null,
  );
}
