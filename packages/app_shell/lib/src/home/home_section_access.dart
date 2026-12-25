import 'package:app_shell/src/home/home_section_ids.dart';
import 'package:flutter/foundation.dart';
import 'package:models/domain.dart';

/// Which of Home's sections this session may draw (#1369).
///
/// Home and the Customize screen both ask it, so the screen offers what Home
/// can draw. Equal by value, so that a rebuild that changes nothing is seen
/// as one.
@immutable
class HomeSectionAccess {
  const HomeSectionAccess(this.ids, {this.shelfSources = const {}});

  /// The ids of the built-in sections the session may draw. A section the
  /// user may not read, or one whose plugin is off, is not among them.
  final Set<String> ids;

  /// What a shelf the user added may show in this session (#1481).
  final Set<HomeShelfSource> shelfSources;

  /// Whether there is nothing to draw: no section, and nothing a shelf could
  /// be added to show.
  bool get isEmpty => ids.isEmpty && shelfSources.isEmpty;

  /// Whether [entry]'s section can be drawn, hidden or not. An added shelf
  /// can when the session may read what its settings say it shows.
  bool draws(HomeLayoutEntry entry) =>
      ids.contains(entry.id) ||
      (HomeSectionIds.isAddedShelf(entry.id) &&
          shelfSources.contains(
            HomeShelfSettings.parse(entry.settings).source,
          ));

  @override
  bool operator ==(Object other) =>
      other is HomeSectionAccess &&
      setEquals(other.ids, ids) &&
      setEquals(other.shelfSources, shelfSources);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(ids),
    Object.hashAllUnordered(shelfSources),
  );

  @override
  String toString() => 'HomeSectionAccess($ids, shelves: $shelfSources)';
}
