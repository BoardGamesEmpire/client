/// The ids of the sections the app itself offers on Home (#1369).
///
/// A saved layout names sections by these. A plugin's sections will be named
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

  /// The order a user with no saved layout sees, and every id the app knows.
  static const defaultOrder = <String>[
    upcomingEvents,
    stats,
    newestGames,
    somethingToPlay,
  ];
}
