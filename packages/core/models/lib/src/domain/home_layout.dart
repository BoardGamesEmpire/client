import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart'
    show DeepCollectionEquality;
import 'package:meta/meta.dart';

/// One section in a user's saved Home layout (#1369): which section, and
/// whether it is hidden.
///
/// [id] names a section (`core.stats`, or `plugin.<pluginId>.<key>` later).
/// An id this client doesn't know is kept, not drawn, so a layout saved by a
/// newer build or a since-removed plugin survives a round trip.
///
/// Equal by what [settings] holds, not by its text. The server gives the same
/// object back with its keys in an order of its own, and 1.0 as 1 (#1371).
@immutable
class HomeLayoutEntry {
  const HomeLayoutEntry(this.id, {this.hidden = false, this.settings});

  /// The section this entry places.
  final String id;

  /// Whether the user switched the section off. A hidden entry keeps its
  /// place in the order.
  final bool hidden;

  /// The entry's settings as JSON text (`jsonEncode` of the value), opaque
  /// here. It must be exactly that text, for a value other than null:
  /// `encodeHomeLayout` refuses a layout whose settings aren't, so what is
  /// stored reads back as it was. Storage and the server keep the value
  /// nested, not as an escaped string. The app's own shelves read theirs as
  /// `HomeShelfSettings` (#1480).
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
      _sameValue(other.settings, settings);

  // Whether there are settings, and not what they are: their text may differ
  // between equal entries, and working out the value costs a decode.
  @override
  int get hashCode => Object.hash(id, hidden, settings != null);

  /// Whether [a] and [b] are JSON for the same value, however each is written.
  ///
  /// The text is compared first, and nearly always settles it. Text that isn't
  /// JSON is equal only to itself.
  static bool _sameValue(String? a, String? b) {
    if (a == b) return true;
    if (a == null || b == null) return false;
    try {
      return const DeepCollectionEquality().equals(
        jsonDecode(a),
        jsonDecode(b),
      );
    } on FormatException {
      return false;
    }
  }

  @override
  String toString() =>
      'HomeLayoutEntry($id, hidden: $hidden, settings: $settings)';
}

/// The sections a user chose for Home, in order (#1369).
///
/// Per user, kept on the server with a copy on each of their devices (#1371).
/// No saved layout (null, not an empty one) means Home follows the default.
///
/// Equal by the entries' order, which is what lets a stream of layouts drop a
/// repeat of the one already shown.
@immutable
class HomeLayout {
  HomeLayout(Iterable<HomeLayoutEntry> entries)
    : entries = List.unmodifiable(entries);

  /// The most entries the server keeps in one layout (#1371).
  static const int maxEntries = 100;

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
