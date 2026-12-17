import 'package:flutter/widgets.dart';
import 'package:interfaces/repositories.dart';

/// Builds [child] afresh for another household, and keeps it for the id the
/// server gave this one (#466, #642).
///
/// go_router keeps a page when only the id in its location changes. Another
/// household's id needs new blocs, not the old household under them. The id
/// a household created on this device moved to as its create synced is the
/// same household, which the detail's bloc follows there by itself: new
/// blocs would drop what the screen shows for a spinner.
class HouseholdKeyed extends StatefulWidget {
  const HouseholdKeyed({
    required this.householdId,
    required this.repository,
    required this.child,
    super.key,
  });

  final String householdId;

  /// Says where a household moved.
  final HouseholdRepository repository;

  final Widget child;

  @override
  State<HouseholdKeyed> createState() => _HouseholdKeyedState();
}

class _HouseholdKeyedState extends State<HouseholdKeyed> {
  /// The id [HouseholdKeyed.child] was built on.
  late String _builtOn = widget.householdId;

  @override
  void didUpdateWidget(HouseholdKeyed oldWidget) {
    super.didUpdateWidget(oldWidget);
    final id = widget.householdId;
    final before = oldWidget.householdId;
    if (id != before && widget.repository.reconciledHouseholdId(before) != id) {
      _builtOn = id;
    }
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey<String>(_builtOn), child: widget.child);
}
