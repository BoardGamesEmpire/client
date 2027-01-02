import 'package:app_shell/src/home/home_section_access.dart';
import 'package:app_shell/src/home/home_section_ids.dart';
import 'package:models/domain.dart';

// How a Home layout becomes the page and the Customize screen's rows (#1369):
// the one the user saved, or the server's default, which a user without one
// follows by the same rules (#1371).
//
// [known] is every built-in section id this app can build, in the default
// order. [access] says which entries this session may draw: a section the user
// may not read, or one whose plugin is off, is known but not drawable. A saved
// layout also names the shelves the user added (#1481), which are never known
// and draw by what they show. It may name ids from a newer build or a removed
// plugin. Those are kept and not drawn, so they survive a round trip.

/// The entries Home draws, in order, each with its settings.
///
/// With no saved layout, [known] in its order, less what [access] doesn't
/// draw. Otherwise the saved entries that are shown and drawable, the first
/// entry per id deciding, then each drawable [known] id the layout never
/// listed, shown or hidden, at the end in [known]'s order. That last rule is
/// what lets a section new to the app reach a user who customized before it
/// came. An entry the layout doesn't hold has no settings.
List<HomeLayoutEntry> homePageEntries({
  required HomeLayout? saved,
  required List<String> known,
  required HomeSectionAccess access,
}) => [
  for (final entry in homeEditorEntries(
    saved: saved,
    known: known,
    access: access,
  ))
    if (!entry.hidden && access.draws(entry)) entry,
];

/// Whose layout hides every section the user could see (#1369, #1371).
enum HomeEmptied {
  /// The user's own.
  byUser,

  /// The server's default, which the user follows.
  byDefault,
}

/// Whose layout leaves Home with nothing on it by hiding every section, or
/// null when none does.
///
/// Null with no layout at all, and null when nothing [access] draws was
/// hidden, where Home's welcome line says more than "every section is hidden"
/// would.
HomeEmptied? homeEmptied({
  required HomeLayouts layouts,
  required List<String> known,
  required HomeSectionAccess access,
}) {
  final drawable = homeEditorEntries(
    saved: layouts.effective,
    known: known,
    access: access,
  ).where(access.draws);
  if (drawable.isEmpty || drawable.any((entry) => !entry.hidden)) return null;
  return layouts.own == null ? HomeEmptied.byDefault : HomeEmptied.byUser;
}

/// The entries the Customize screen starts from.
///
/// With no saved layout, the ids of [known] that [access] draws, shown.
/// Otherwise the saved entries, the first per id kept, then each [known] id
/// they don't list that [access] draws, shown. A section the user may not
/// read therefore never joins a layout it wasn't already in, and one the user
/// removed stays removed.
List<HomeLayoutEntry> homeEditorEntries({
  required HomeLayout? saved,
  required List<String> known,
  required HomeSectionAccess access,
}) {
  assert(
    known.toSet().containsAll(access.ids),
    'Every section the session may draw must be a known one.',
  );
  if (saved == null) {
    return [
      for (final id in known)
        if (access.ids.contains(id)) HomeLayoutEntry(id),
    ];
  }
  final listed = <String>{};
  final entries = [
    for (final entry in saved.entries)
      if (listed.add(entry.id)) entry,
  ];
  for (final id in known) {
    if (access.ids.contains(id) && listed.add(id)) {
      entries.add(HomeLayoutEntry(id));
    }
  }
  return entries;
}

/// Which way [moveHomeEntry] moves an entry.
enum HomeEntryMove { up, down }

/// [entries] with [id] swapped with the nearest entry before it
/// ([HomeEntryMove.up]) or after it ([HomeEntryMove.down]) that is shown and
/// that [access] draws, which is the row next to it on the page.
///
/// Hidden and unavailable entries between the two keep their places. At an
/// edge, with no such entry that way, returns [entries] itself.
List<HomeLayoutEntry> moveHomeEntry(
  List<HomeLayoutEntry> entries,
  String id,
  HomeEntryMove move, {
  required HomeSectionAccess access,
}) {
  final from = entries.indexWhere((entry) => entry.id == id);
  if (from < 0) return entries;
  final step = move == HomeEntryMove.up ? -1 : 1;
  for (var to = from + step; to >= 0 && to < entries.length; to += step) {
    final other = entries[to];
    if (other.hidden || !access.draws(other)) continue;
    final moved = [...entries];
    moved[to] = entries[from];
    moved[from] = other;
    return moved;
  }
  return entries;
}

/// [entries] with [id]'s entry [hidden] or shown, in the same place.
List<HomeLayoutEntry> setHomeEntryHidden(
  List<HomeLayoutEntry> entries,
  String id, {
  required bool hidden,
}) => [
  for (final entry in entries)
    if (entry.id == id) entry.copyWith(hidden: hidden) else entry,
];

/// [entries] with [id]'s entry holding [settings], in the same place.
List<HomeLayoutEntry> setHomeEntrySettings(
  List<HomeLayoutEntry> entries,
  String id,
  String settings,
) => [
  for (final entry in entries)
    if (entry.id == id) entry.copyWith(settings: settings) else entry,
];

/// [entries] without [id]'s entry, the rest in order.
List<HomeLayoutEntry> removeHomeEntry(
  List<HomeLayoutEntry> entries,
  String id,
) => [
  for (final entry in entries)
    if (entry.id != id) entry,
];

/// How many shelves [entries] hold that the user added, hidden ones included
/// (#1481).
int homeAddedShelfCount(List<HomeLayoutEntry> entries) =>
    entries.where((entry) => HomeSectionIds.isAddedShelf(entry.id)).length;

/// How many of the shelves [entries] hold that the user added would be gone
/// with the server's default in their place (#1371): those [serverDefault]
/// doesn't hold, hidden ones included.
int homeShelvesLost(
  List<HomeLayoutEntry> entries, {
  required HomeLayout? serverDefault,
}) {
  final kept = {
    for (final entry in serverDefault?.entries ?? const <HomeLayoutEntry>[])
      entry.id,
  };
  return homeAddedShelfCount([
    for (final entry in entries)
      if (!kept.contains(entry.id)) entry,
  ]);
}

/// [entries] with [shelf] at the end.
List<HomeLayoutEntry> addHomeShelf(
  List<HomeLayoutEntry> entries,
  HomeLayoutEntry shelf,
) => [...entries, shelf];

/// What to save of [entries], the rows as the user left them (#1371): all of
/// them, or [HomeLayout.maxEntries] when there are more, which is as many as
/// the server keeps.
///
/// Built-in sections that [basis], the layout the rows came from, doesn't
/// list are left out to get there, the last first. They are new to the app
/// since it was saved, and [homeEditorEntries] puts them at the end again, so
/// they are drawn all the same.
///
/// Nothing else is ever left out, since it would be lost. So more than that
/// many come back when the rest alone are too many: see [homeHasRoom].
List<HomeLayoutEntry> homeEntriesToSave(
  List<HomeLayoutEntry> entries, {
  required HomeLayout? basis,
  required List<String> known,
}) {
  var over = entries.length - HomeLayout.maxEntries;
  if (over <= 0) return entries;
  final spare = _unlisted(known, basis);
  final kept = <HomeLayoutEntry>[];
  for (final entry in entries.reversed) {
    if (over > 0 && spare.contains(entry.id)) {
      over--;
    } else {
      kept.add(entry);
    }
  }
  return kept.reversed.toList();
}

/// Whether what [homeEntriesToSave] saves of [entries] has room for one more.
bool homeHasRoom(
  List<HomeLayoutEntry> entries, {
  required HomeLayout? basis,
  required List<String> known,
}) {
  final spare = _unlisted(known, basis);
  return entries.where((entry) => !spare.contains(entry.id)).length <
      HomeLayout.maxEntries;
}

/// The ids of [known] that [basis] doesn't list.
Set<String> _unlisted(List<String> known, HomeLayout? basis) =>
    known.toSet().difference({
      for (final entry in basis?.entries ?? const <HomeLayoutEntry>[]) entry.id,
    });
