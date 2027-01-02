import 'dart:convert';

import 'package:models/src/domain/home_layout.dart';

/// [layout]'s entries as JSON values, as both storage and the server take
/// them: `{id, hidden, settings?}` each, with the settings nested as the value
/// their text encodes (#1369).
///
/// Throws [ArgumentError], naming the entry, for one that wouldn't read back
/// as it was: a blank id or one already used, which [decodeHomeLayout] drops,
/// or settings [_settingsValue] refuses.
List<Object?> encodeHomeLayout(HomeLayout layout) {
  final seen = <String>{};
  final encoded = <Object?>[];
  for (final HomeLayoutEntry(:id, :hidden, :settings) in layout.entries) {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(
        id,
        'id',
        'A home layout entry has a blank id',
      );
    }
    if (!seen.add(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'The home layout has more than one entry "$id"',
      );
    }
    encoded.add(<String, Object?>{
      'id': id,
      'hidden': hidden,
      if (settings != null) 'settings': _settingsValue(id, settings),
    });
  }
  return encoded;
}

/// The layout [entries] holds, or null when it holds none that make sense.
///
/// [entries] is decoded JSON from anywhere: this device's storage, where
/// another build or a bad write may have left it, or a server. Nothing in it
/// can make this throw.
///
/// Anything that isn't a list, and a list with no valid entry, is no layout,
/// so Home follows the default. Within a list, an entry is dropped when it
/// isn't a map, its `id` isn't a non-blank string, its `hidden` is present but
/// not a bool, or its `settings` can't be encoded again (see [_encodable]),
/// and a later entry with the id of one already kept is dropped for the first.
/// An absent `hidden` reads as false, and `settings` may be any other JSON
/// value: absent or null means none. Each field is tested with `is`, never
/// cast.
HomeLayout? decodeHomeLayout(Object? entries) {
  if (entries is! List<Object?>) return null;
  final seen = <String>{};
  final kept = <HomeLayoutEntry>[];
  for (final raw in entries) {
    if (raw is! Map<String, Object?>) continue;
    final id = raw['id'];
    if (id is! String || id.trim().isEmpty || seen.contains(id)) continue;
    // A `hidden` of null is present but not a bool, so it drops the entry
    // like any other non-bool; only an absent key reads as false.
    final hidden = raw.containsKey('hidden') ? raw['hidden'] : false;
    if (hidden is! bool) continue;
    final settings = raw['settings'];
    final String? text;
    if (settings == null) {
      text = null;
    } else {
      text = _encodable(settings);
      if (text == null) continue;
    }
    // Only an entry kept claims its id, so a dropped one can't shadow a
    // valid entry of the same id after it.
    seen.add(id);
    kept.add(HomeLayoutEntry(id, hidden: hidden, settings: text));
  }
  return kept.isEmpty ? null : HomeLayout(kept);
}

/// The value [settings] encodes, for the entry [id]. Reading gives back
/// `jsonEncode` of what is stored, and none for a stored null, so only that
/// text reads back as it was: anything else, such as `null`, spaces, or a
/// number spelled another way, is refused rather than changed.
Object _settingsValue(String id, String settings) {
  final Object? value;
  try {
    value = jsonDecode(settings);
  } on FormatException catch (error) {
    throw ArgumentError.value(
      settings,
      'settings',
      'The settings of home layout entry "$id" are not JSON text: '
          '${error.message}',
    );
  }
  if (value == null) {
    throw ArgumentError.value(
      settings,
      'settings',
      'The settings of home layout entry "$id" are JSON null; '
          'an entry with no settings has none',
    );
  }
  if (_encodable(value) != settings) {
    throw ArgumentError.value(
      settings,
      'settings',
      'The settings of home layout entry "$id" are not in the form '
          'jsonEncode gives',
    );
  }
  return value;
}

/// `jsonEncode` of [value], a value `jsonDecode` gave, or null for one it
/// can't encode: see [_finite].
String? _encodable(Object value) => _finite(value) ? jsonEncode(value) : null;

/// Whether [value], as `jsonDecode` gives it, holds no infinite number.
/// `jsonDecode` reads a number too large for a double, such as `1e401`, as
/// infinity, which `jsonEncode` refuses; nothing else it gives is refused.
bool _finite(Object? value) => switch (value) {
  final double number => number.isFinite,
  final List<Object?> list => list.every(_finite),
  final Map<String, Object?> map => map.values.every(_finite),
  _ => true,
};
