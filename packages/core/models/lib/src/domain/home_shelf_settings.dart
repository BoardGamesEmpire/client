import 'dart:convert';

import 'package:meta/meta.dart';

/// What a shelf the user added to Home shows (#1481).
enum HomeShelfSource {
  /// Random games from the server.
  serverRandom('server_random'),

  /// Random games from the user's households.
  householdsRandom('households_random'),

  /// The games added to the collection most recently.
  collectionRecent('collection_recent'),

  /// Random games from the collection.
  collectionRandom('collection_random'),

  /// The games owned and not rated.
  collectionUnrated('collection_unrated'),

  /// The games the user rates highest.
  collectionTopRated('collection_top_rated');

  const HomeShelfSource(this.wire);

  /// The source as an entry's settings write it.
  final String wire;

  /// Whether the shelf is a draw, which can be made again.
  bool get isRandom =>
      this == serverRandom ||
      this == householdsRandom ||
      this == collectionRandom;

  /// Whether the shelf reads the collection saved on this device.
  bool get readsCollection => switch (this) {
    serverRandom || householdsRandom => false,
    collectionRecent ||
    collectionRandom ||
    collectionUnrated ||
    collectionTopRated => true,
  };
}

/// What a user set for one of Home's shelves (#1480), as its entry's
/// `HomeLayoutEntry.settings` holds it: a JSON object, such as
/// `{"count":15}`.
///
/// A built-in shelf has a count. A shelf the user added (#1481) also says what
/// it shows, and may have a title and, for random games from the collection,
/// a player count and a play time to narrow by.
///
/// The object may hold keys from a newer build, or a value this one can't
/// read. Reading takes the default for those, and [writeOver] leaves every
/// key it doesn't know as it was, so an older build doesn't undo what a newer
/// one saved.
///
/// Compare these, never the settings text: the server may give the same
/// object back with its keys in another order.
@immutable
final class HomeShelfSettings {
  const HomeShelfSettings({
    this.count = defaultCount,
    this.source,
    this.title,
    this.players,
    this.maxMinutes,
  });

  /// The settings [settings] holds.
  ///
  /// Never throws. No text, text that isn't a JSON object, and a value that
  /// can't be read all give the defaults.
  factory HomeShelfSettings.parse(String? settings) {
    final object = _objectIn(settings);
    final shows = object?[_showsKey];
    final title = object?[_titleKey];
    return HomeShelfSettings(
      count: switch (object?[_countKey]) {
        // The web reads 15.0 as an int and a device doesn't, so both take it.
        final num count when counts.contains(count) => count.toInt(),
        _ => defaultCount,
      },
      source: HomeShelfSource.values
          .where((source) => source.wire == shows)
          .firstOrNull,
      title: title is String ? _cleanTitle(title) : null,
      players: _positive(object?[_playersKey]),
      maxMinutes: _positive(object?[_maxMinutesKey]),
    );
  }

  /// The counts a user can choose from.
  static const List<int> counts = [5, 10, 15, 20];

  /// The count of a shelf nobody set.
  static const int defaultCount = 10;

  /// The longest title a user can give a shelf, in code points. Its worst case
  /// in JSON leaves room for every other key within the 1024 bytes the server
  /// takes.
  static const int maxTitleLength = 60;

  static const String _countKey = 'count';
  static const String _showsKey = 'shows';
  static const String _titleKey = 'title';
  static const String _playersKey = 'players';
  static const String _maxMinutesKey = 'maxMinutes';

  /// How many games the shelf shows: one of [counts].
  final int count;

  /// What an added shelf shows. Null for a built-in shelf, and for one whose
  /// source this build doesn't know.
  final HomeShelfSource? source;

  /// The title the user gave the shelf, or null for none.
  final String? title;

  /// The number of players a game must take, 1 or more, or null for any.
  final int? players;

  /// The longest a game may play, in minutes, 1 or more, or null for any.
  final int? maxMinutes;

  /// These settings as text for `HomeLayoutEntry.settings`, laid over [over],
  /// the entry's text until now: its other keys are kept as they were. An
  /// [over] that isn't a JSON object is replaced.
  ///
  /// With no [source], as for a built-in shelf, only the count changes. With
  /// one, every key this build knows is set: one with no value is dropped,
  /// and so are [players] and [maxMinutes] for a source that doesn't narrow
  /// by them.
  String writeOver(String? over) {
    final object = <String, Object?>{...?_objectIn(over), _countKey: count};
    if (source case final source?) {
      final narrows = source == HomeShelfSource.collectionRandom;
      final values = {
        _showsKey: source.wire,
        _titleKey: _cleanTitle(title),
        _playersKey: narrows ? players : null,
        _maxMinutesKey: narrows ? maxMinutes : null,
      };
      for (final MapEntry(:key, :value) in values.entries) {
        if (value == null) {
          object.remove(key);
        } else {
          object[key] = value;
        }
      }
    }
    return jsonEncode(object);
  }

  /// [title] as it is stored and shown: trimmed, without what the server's
  /// database refuses, which is NUL and a surrogate with no partner. Null when
  /// nothing is left.
  static String? _cleanTitle(String? title) {
    if (title == null) return null;
    final cleaned = String.fromCharCodes(
      // A pair reads as one rune above this range, so only a lone one is in it.
      title.runes.where(
        (rune) => rune != 0 && (rune < 0xD800 || rune > 0xDFFF),
      ),
    ).trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// [value] as a whole number of 1 or more, or null when it is none.
  static int? _positive(Object? value) => switch (value) {
    final num number when number.isFinite && number >= 1 && number % 1 == 0 =>
      number.toInt(),
    _ => null,
  };

  /// The JSON object [settings] holds, or null when it holds none.
  static Map<String, Object?>? _objectIn(String? settings) {
    if (settings == null) return null;
    try {
      final value = jsonDecode(settings);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HomeShelfSettings &&
      other.count == count &&
      other.source == source &&
      other.title == title &&
      other.players == players &&
      other.maxMinutes == maxMinutes;

  @override
  int get hashCode => Object.hash(count, source, title, players, maxMinutes);

  @override
  String toString() =>
      'HomeShelfSettings(count: $count, source: $source, title: $title, '
      'players: $players, maxMinutes: $maxMinutes)';
}
