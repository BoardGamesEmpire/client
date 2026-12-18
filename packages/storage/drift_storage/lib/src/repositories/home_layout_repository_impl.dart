import 'dart:convert';

import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/watch_disposal.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// [HomeLayoutRepository] over the per-server database, for one user (#1369).
///
/// Every read and write is keyed to [_userId], so a scope built for one user
/// cannot see or change another's layout. It vends a stream, so it takes
/// [WatchDisposal]: the user-session scope closes the stream with the rest,
/// and after `onDispose()` [write] and [clear] throw [StateError].
///
/// What is stored may be foreign or garbled, since another build or a bad
/// write could have put it there. Reading never throws: see [_decode].
class HomeLayoutRepositoryImpl
    with WatchDisposal
    implements HomeLayoutRepository {
  HomeLayoutRepositoryImpl(this._db, {required this._userId});

  final ServerDatabase _db;
  final String _userId;

  @override
  String get disposedRepositoryName => 'HomeLayoutRepository';

  @override
  Stream<HomeLayout?> watch() => untilDisposed(
    () =>
        (_db.select(_db.homeLayoutsTable)
              ..where((t) => t.userId.equals(_userId)))
            .watch()
            .map(
              (rows) => rows.isEmpty ? null : _decode(rows.single.entries),
            )
            // Drift emits on every write to the table, to another user's row
            // or to this one with the same layout, equal or not.
            .distinct(),
  );

  @override
  Future<void> write(HomeLayout layout) async {
    checkNotDisposed();
    if (layout.entries.isEmpty) return clear();
    await _db
        .into(_db.homeLayoutsTable)
        .insertOnConflictUpdate(
          HomeLayoutsTableCompanion.insert(
            userId: _userId,
            entries: _encode(layout),
          ),
        );
  }

  @override
  Future<void> clear() async {
    checkNotDisposed();
    await (_db.delete(
      _db.homeLayoutsTable,
    )..where((t) => t.userId.equals(_userId))).go();
  }

  /// [layout]'s entries as the stored JSON array. `settings` goes in as the
  /// value its text encodes, so it stays nested. Throws [ArgumentError],
  /// naming the entry, for an entry that wouldn't read back as written,
  /// before anything is written: a blank id or one already used, which
  /// [_decode] drops, or settings [_settingsValue] refuses.
  static String _encode(HomeLayout layout) {
    final seen = <String>{};
    for (final entry in layout.entries) {
      if (entry.id.trim().isEmpty) {
        throw ArgumentError.value(
          entry.id,
          'id',
          'A home layout entry has a blank id',
        );
      }
      if (!seen.add(entry.id)) {
        throw ArgumentError.value(
          entry.id,
          'id',
          'The home layout has more than one entry "${entry.id}"',
        );
      }
    }
    return jsonEncode([
      for (final entry in layout.entries)
        {
          'id': entry.id,
          'hidden': entry.hidden,
          if (entry.settings case final settings?)
            'settings': _settingsValue(entry.id, settings),
        },
    ]);
  }

  /// The value [settings] encodes. Reading gives back `jsonEncode` of what
  /// is stored, and none for a stored null, so only that text reads back
  /// equal: anything else, such as `null`, spaces, or a number spelled
  /// another way, is refused rather than changed, so a layout read back
  /// always equals the one written.
  static Object? _settingsValue(String id, String settings) {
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
  static String? _encodable(Object? value) =>
      _finite(value) ? jsonEncode(value) : null;

  /// Whether [value], as `jsonDecode` gives it, holds no infinite number.
  /// `jsonDecode` reads a number too large for a double, such as `1e401`, as
  /// infinity, which `jsonEncode` refuses; nothing else it gives is refused.
  static bool _finite(Object? value) => switch (value) {
    final double number => number.isFinite,
    final List<Object?> list => list.every(_finite),
    final Map<String, Object?> map => map.values.every(_finite),
    _ => true,
  };

  /// The layout [stored] holds, or null when it holds none that make sense.
  ///
  /// Text that isn't JSON, JSON that isn't an array, and an array with no
  /// valid entry all read as no layout, so Home follows the default. Within an
  /// array, an entry is dropped when it isn't a map, its `id` isn't a
  /// non-blank string, its `hidden` is present but not a bool, or its
  /// `settings` can't be encoded again (see [_encodable]), and a later entry
  /// with the id of one already kept is dropped for the first. An absent
  /// `hidden` reads as false, and `settings` may be any other JSON value:
  /// absent or null means none. Each field is tested with `is`, never cast,
  /// so nothing stored can throw.
  static HomeLayout? _decode(String stored) {
    final Object? decoded;
    try {
      decoded = jsonDecode(stored);
    } on FormatException {
      return null;
    }
    if (decoded is! List<Object?>) return null;
    final seen = <String>{};
    final entries = <HomeLayoutEntry>[];
    for (final raw in decoded) {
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
      entries.add(HomeLayoutEntry(id, hidden: hidden, settings: text));
    }
    return entries.isEmpty ? null : HomeLayout(entries);
  }
}
