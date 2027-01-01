import 'package:app_shell/src/router/app_router.dart';
import 'package:flutter/foundation.dart';

/// An event or a game that a shared link opens (#525, #1577).
///
/// It names the page by its id alone. A shared link carries no tab, no date
/// and no title, so neither does this.
@immutable
sealed class SharedPage {
  const SharedPage(this.id);

  /// The event's or the game's id on its server, decoded.
  final String id;

  /// Where the page opens in the app.
  String get location;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SharedPage && other.runtimeType == runtimeType && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

/// An event, opened at its detail.
final class SharedEvent extends SharedPage {
  const SharedEvent(super.id);

  @override
  String get location => AppRoutes.eventDetailOf(id);

  /// The kind alone. The id says which event someone shared, and `toString`
  /// ends up in logs and test output.
  @override
  String toString() => 'SharedEvent';
}

/// A game, opened at its page.
final class SharedGame extends SharedPage {
  const SharedGame(super.id);

  @override
  String get location => AppRoutes.gameDetailOf(id);

  /// The kind alone, as [SharedEvent.toString] is.
  @override
  String toString() => 'SharedGame';
}

/// The event or game [location] links to, or null for anything else, an
/// invite or an RSVP link included.
///
/// [location] is a router location in the reserved form,
/// `/server/{serverId}/event/{id}` or `/server/{serverId}/game/{id}`. Its
/// query is ignored. Never throws: a part that can't be decoded gives null.
SharedPage? sharedPageOf(Uri location) {
  // The raw path, split by hand. `Uri.pathSegments` decodes as it splits, and
  // throws on an escape that isn't valid UTF-8.
  final parts = location.path.split('/');
  if (parts.length != 5 || parts[0].isNotEmpty || parts[1] != 'server') {
    return null;
  }
  final String serverId;
  final String id;
  try {
    serverId = Uri.decodeComponent(parts[2]);
    id = Uri.decodeComponent(parts[4]);
  } on FormatException {
    return null;
  }
  if (serverId.isEmpty || id.isEmpty) return null;
  return switch (parts[3]) {
    'event' => SharedEvent(id),
    'game' => SharedGame(id),
    _ => null,
  };
}
