import 'package:flutter/material.dart';
import 'package:ui/ui.dart';

/// One copy as an outlined row (#647) that opens its page (#1134): the shell
/// that a copy the user owns and a copy they no longer have are both drawn in.
///
/// A screen reader hears one node, [label], which the caller writes so that
/// every row's name is its own; [title] and [subtitle] are what is drawn.
///
/// While [held] the row is disabled, as something other than its own press
/// holds it (STYLE_GUIDE §5): it stays in place, takes no press and no focus,
/// and a [BgeFocusPark] keeps the focus it had until it is available again
/// (#1354). Its focus node is the caller's, as is where it keeps it.
///
/// A row that opens nothing is content, not a control, and says nothing of
/// being enabled or not.
class CopyRowShell extends StatelessWidget {
  const CopyRowShell({
    required this.focusNode,
    required this.label,
    required this.title,
    required this.held,
    required this.onOpen,
    this.subtitle,
    super.key,
  });

  /// The row's focus node.
  final FocusNode focusNode;

  /// What a screen reader hears for the whole row.
  final String label;

  final Widget title;
  final Widget? subtitle;

  /// Whether the row is disabled for now. Only a row that opens something is
  /// ever held.
  final bool held;

  /// Null for a row that opens nothing, and is no control.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final open = onOpen;
    final subtitle = this.subtitle;
    if (open == null) {
      return BgeOutlinedRow(
        child: Semantics(
          container: true,
          label: label,
          // The tile's own node would say it is enabled, which only a control
          // is.
          excludeSemantics: true,
          child: ListTile(
            focusNode: focusNode,
            title: title,
            subtitle: subtitle,
          ),
        ),
      );
    }

    return BgeOutlinedRow(
      child: MergeSemantics(
        child: Semantics(
          // The tile says both itself until it is disabled. Then the merged
          // node says so, for the text-contrast check (#1123).
          button: held ? true : null,
          enabled: held ? false : null,
          label: label,
          child: BgeFocusPark(
            child: BgeRowFocusRing(
              focusNode: focusNode,
              builder: (_, row) => ListTile(
                focusNode: row.focusNode,
                onFocusChange: row.onFocusChange,
                focusColor: row.focusColor,
                enabled: !held,
                onTap: row.onTap(held ? null : open),
                // The label says it all.
                title: ExcludeSemantics(child: title),
                subtitle: subtitle == null
                    ? null
                    : ExcludeSemantics(child: subtitle),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
