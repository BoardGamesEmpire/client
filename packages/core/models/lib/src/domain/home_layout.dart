import 'package:meta/meta.dart';

/// One section in a user's saved Home layout (#1369): which section, and
/// whether it is hidden.
///
/// [id] names a section (`core.stats`, or `plugin.<pluginId>.<key>` later).
/// An id this client doesn't know is kept, not drawn, so a layout saved by a
/// newer build or a since-removed plugin survives a round trip.
@immutable
class HomeLayoutEntry {
  const HomeLayoutEntry(this.id, {this.hidden = false, this.settings});

  /// The section this entry places.
  final String id;

  /// Whether the user switched the section off. A hidden entry keeps its
  /// place in the order.
  final bool hidden;

  /// The entry's settings as JSON text (`jsonEncode` of the value), opaque
  /// here. It must be exactly that text, for a value other than null: a
  /// repository refuses to write a layout whose settings aren't, so what it
  /// reads back is equal. Storage keeps the value nested, not as an escaped
  /// string, so the wire format of #1371 needs no data migration. The app's
  /// own shelves read theirs as `HomeShelfSettings` (#1480).
  final String? settings;

  /// This entry with [hidden] or [settings] changed. The id carries over, and
  /// so does whichever isn't given.
  HomeLayoutEntry copyWith({bool? hidden, String? settings}) => HomeLayoutEntry(
    id,
    hidden: hidden ?? this.hidden,
    settings: settings ?? this.settings,
  );

  @override
  bool operator ==(Object other) =>
      other is HomeLayoutEntry &&
      other.id == id &&
      other.hidden == hidden &&
      other.settings == settings;

  @override
  int get hashCode => Object.hash(id, hidden, settings);

  @override
  String toString() =>
      'HomeLayoutEntry($id, hidden: $hidden, settings: $settings)';
}

/// The sections a user chose for Home, in order (#1369).
///
/// Per user, on the device for now; sync is #1371. No saved layout (null, not
/// an empty one) means Home follows the default.
///
/// Equal by the entries' order, which is what lets a stream of layouts drop a
/// repeat of the one already shown.
@immutable
class HomeLayout {
  HomeLayout(Iterable<HomeLayoutEntry> entries)
    : entries = List.unmodifiable(entries);

  /// The sections, in the order Home draws them. Unmodifiable.
  final List<HomeLayoutEntry> entries;

  @override
  bool operator ==(Object other) {
    if (other is! HomeLayout || other.entries.length != entries.length) {
      return false;
    }
    for (var i = 0; i < entries.length; i++) {
      if (other.entries[i] != entries[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(entries);

  @override
  String toString() => 'HomeLayout($entries)';
}
