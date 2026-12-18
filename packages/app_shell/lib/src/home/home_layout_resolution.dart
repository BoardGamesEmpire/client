import 'package:models/domain.dart';

// How a user's saved Home layout becomes the page and the Customize screen's
// rows (#1369).
//
// [known] is every section id this app can build, in the default order.
// [available] is the ones this session may draw: a section the user may not
// read, or one whose plugin is off, is known but not available. A saved
// layout may also name ids that aren't known at all, from a newer build or a
// removed plugin. Those are kept and not drawn, so they survive a round trip.

/// The ids Home draws, in order.
///
/// With no saved layout, [known] in its order, less what isn't [available].
/// Otherwise the saved entries that are shown and available, the first entry
/// per id deciding, then each available [known] id the layout never listed,
/// shown or hidden, at the end in [known]'s order. That last rule is what
/// lets a section new to the app reach a user who customized before it came.
List<String> homePageOrder({
  required HomeLayout? saved,
  required List<String> known,
  required Set<String> available,
}) {
  assert(
    known.toSet().containsAll(available),
    'Every available section must be a known one.',
  );
  if (saved == null) {
    return [
      for (final id in known)
        if (available.contains(id)) id,
    ];
  }
  final listed = <String>{};
  final order = <String>[];
  for (final entry in saved.entries) {
    if (!listed.add(entry.id)) continue;
    if (!entry.hidden && available.contains(entry.id)) order.add(entry.id);
  }
  for (final id in known) {
    if (listed.add(id) && available.contains(id)) order.add(id);
  }
  return order;
}

/// Whether the user has hidden every section they could see.
///
/// False with no saved layout, and false when nothing is [available], where
/// Home's welcome line says more than "you hid everything" would.
bool homeEverySectionHidden({
  required HomeLayout? saved,
  required List<String> known,
  required Set<String> available,
}) =>
    saved != null &&
    available.isNotEmpty &&
    homePageOrder(saved: saved, known: known, available: available).isEmpty;

/// The entries the Customize screen starts from.
///
/// With no saved layout, the [available] ids of [known], shown. Otherwise the
/// saved entries, the first per id kept, then each [known] id they don't list
/// that is [available], shown. A section the user may not read therefore
/// never joins a layout it wasn't already in, and one the user removed stays
/// removed.
List<HomeLayoutEntry> homeEditorEntries({
  required HomeLayout? saved,
  required List<String> known,
  required Set<String> available,
}) {
  assert(
    known.toSet().containsAll(available),
    'Every available section must be a known one.',
  );
  if (saved == null) {
    return [
      for (final id in known)
        if (available.contains(id)) HomeLayoutEntry(id),
    ];
  }
  final listed = <String>{};
  final entries = [
    for (final entry in saved.entries)
      if (listed.add(entry.id)) entry,
  ];
  for (final id in known) {
    if (available.contains(id) && listed.add(id)) {
      entries.add(HomeLayoutEntry(id));
    }
  }
  return entries;
}

/// Which way [moveHomeEntry] moves an entry.
enum HomeEntryMove { up, down }

/// [entries] with [id] swapped with the nearest entry before it
/// ([HomeEntryMove.up]) or after it ([HomeEntryMove.down]) that is shown and
/// [available], which is the row next to it on the page.
///
/// Hidden and unavailable entries between the two keep their places. At an
/// edge, with no such entry that way, returns [entries] itself.
List<HomeLayoutEntry> moveHomeEntry(
  List<HomeLayoutEntry> entries,
  String id,
  HomeEntryMove move, {
  required Set<String> available,
}) {
  final from = entries.indexWhere((entry) => entry.id == id);
  if (from < 0) return entries;
  final step = move == HomeEntryMove.up ? -1 : 1;
  for (var to = from + step; to >= 0 && to < entries.length; to += step) {
    final other = entries[to];
    if (other.hidden || !available.contains(other.id)) continue;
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

/// [entries] without [id]'s entry, the rest in order.
List<HomeLayoutEntry> removeHomeEntry(
  List<HomeLayoutEntry> entries,
  String id,
) => [
  for (final entry in entries)
    if (entry.id != id) entry,
];
