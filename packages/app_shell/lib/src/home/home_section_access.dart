import 'package:flutter/foundation.dart';
import 'package:models/domain.dart';

/// Which of Home's sections this session may draw (#1369).
///
/// Home and the Customize screen both ask it, so the screen offers what Home
/// can draw. Equal by value, so that a rebuild that changes nothing is seen
/// as one.
@immutable
class HomeSectionAccess {
  const HomeSectionAccess(this.ids);

  /// The ids of the sections the session may draw. A section the user may not
  /// read, or one whose plugin is off, is not among them.
  final Set<String> ids;

  /// Whether there is nothing to draw.
  bool get isEmpty => ids.isEmpty;

  /// Whether [entry]'s section can be drawn, hidden or not.
  bool draws(HomeLayoutEntry entry) => ids.contains(entry.id);

  @override
  bool operator ==(Object other) =>
      other is HomeSectionAccess && setEquals(other.ids, ids);

  @override
  int get hashCode => Object.hashAllUnordered(ids);

  @override
  String toString() => 'HomeSectionAccess($ids)';
}
