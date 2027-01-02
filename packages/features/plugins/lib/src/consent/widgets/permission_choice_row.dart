import 'package:flutter/material.dart';
import 'package:plugins/src/consent/widgets/permission_row.dart';
import 'package:ui/ui.dart';

/// A permission with a switch that is a choice and no write: something else on
/// the page sends it.
class PermissionChoiceRow extends StatelessWidget {
  const PermissionChoiceRow({
    required this.switchKey,
    required this.reason,
    required this.facts,
    required this.allowed,
    required this.held,
    required this.onChosen,
    super.key,
  });

  /// On the switch's tile.
  final Key switchKey;

  /// The plugin's own words for why it asks.
  final String reason;

  final PermissionFacts facts;
  final bool allowed;

  /// Whether the choice stands still, as what was chosen is being sent.
  final bool held;

  final ValueChanged<bool> onChosen;

  @override
  Widget build(BuildContext context) => BgeRowFocusRing(
    outsideSides: true,
    builder: (context, row) => SwitchListTile(
      key: switchKey,
      focusNode: row.focusNode,
      onFocusChange: row.onFocusChange,
      contentPadding: EdgeInsets.zero,
      title: Text(reason),
      subtitle: facts,
      value: allowed,
      // Held and not disabled, which would drop the focus on it.
      onChanged: (allowed) {
        if (!held) onChosen(allowed);
      },
    ),
  );
}
