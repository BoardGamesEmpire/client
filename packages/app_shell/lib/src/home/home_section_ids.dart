import 'package:network_interface/network_interface.dart';

/// The ids of the sections the app itself offers on Home (#1369).
///
/// A saved layout names sections by these, and each shelf the user added by
/// an id of its own ([newShelfId], #1481). A plugin's sections will be named
/// `plugin.<pluginId>.<key>` (#19); none exist yet.
abstract final class HomeSectionIds {
  /// The upcoming events section.
  static const upcomingEvents = 'core.upcoming_events';

  /// The caller's stats section.
  static const stats = 'core.stats';

  /// The shelf of newly added games.
  static const newestGames = 'core.newest_games';

  /// The "something to play" shelf.
  static const somethingToPlay = 'core.something_to_play';

  /// The order a user with no saved layout sees, and every built-in id.
  static const defaultOrder = <String>[
    upcomingEvents,
    stats,
    newestGames,
    somethingToPlay,
  ];

  /// What the id of a shelf the user added starts with (#1481). The server
  /// takes `core.<name>` for the app's own, so there is no second dot.
  static const String addedShelfPrefix = 'core.shelf_';

  /// The most shelves a user can add, hidden ones included. A layout holding
  /// more, as from a later version, is kept and drawn whole.
  static const int maxAddedShelves = 10;

  /// Whether [id] names a shelf the user added.
  static bool isAddedShelf(String id) => id.startsWith(addedShelfPrefix);

  /// An id for a shelf being added, minted once: it keeps the id, and its
  /// place, however it is edited.
  static String newShelfId() =>
      '$addedShelfPrefix${uuidV4().replaceAll('-', '')}';
}
