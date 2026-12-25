import 'dart:convert';

import 'package:meta/meta.dart';

/// What a user set for one of Home's shelves (#1480), as its entry's
/// `HomeLayoutEntry.settings` holds it: a JSON object, such as
/// `{"count":15}`.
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
  const HomeShelfSettings({this.count = defaultCount});

  /// The settings [settings] holds.
  ///
  /// Never throws. No text, text that isn't a JSON object, and a value that
  /// can't be read all give the defaults.
  factory HomeShelfSettings.parse(String? settings) => HomeShelfSettings(
    count: switch (_objectIn(settings)?[_countKey]) {
      // The web reads 15.0 as an int and a device doesn't, so both take it.
      final num count when counts.contains(count) => count.toInt(),
      _ => defaultCount,
    },
  );

  /// The counts a user can choose from.
  static const List<int> counts = [5, 10, 15, 20];

  /// The count of a shelf nobody set.
  static const int defaultCount = 10;

  static const String _countKey = 'count';

  /// How many games the shelf shows: one of [counts].
  final int count;

  /// These settings as text for `HomeLayoutEntry.settings`, laid over [over],
  /// the entry's text until now: its other keys are kept as they were. An
  /// [over] that isn't a JSON object is replaced.
  String writeOver(String? over) =>
      jsonEncode({...?_objectIn(over), _countKey: count});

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
      other is HomeShelfSettings && other.count == count;

  @override
  int get hashCode => count.hashCode;

  @override
  String toString() => 'HomeShelfSettings(count: $count)';
}
