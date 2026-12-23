/// Whether one date of an event has gone live, and whether it has ended since
/// (#1302).
///
/// Mirrors the backend's `OccurrenceLiveState`
/// (`libs/api/event/src/lib/occurrence/live-state` in
/// `board-games-empire-backend`), which works it out on every read and never
/// stores it.
enum OccurrenceLiveState {
  /// Nobody has opened the date.
  notOpen,

  /// The date is going on now.
  live,

  /// It was live, and isn't any more.
  ended,

  /// A name this client does not know, or a date whose answer carried none,
  /// such as one cached before the state was.
  unknown;

  /// Resolves the backend's enum name. Anything else, a missing one included,
  /// is [unknown] rather than a failure of the whole row.
  static OccurrenceLiveState fromWire(Object? name) => switch (name) {
    'NotOpen' => OccurrenceLiveState.notOpen,
    'Live' => OccurrenceLiveState.live,
    'Ended' => OccurrenceLiveState.ended,
    _ => OccurrenceLiveState.unknown,
  };

  /// The name the cache stores: the backend's, and `Unknown` for [unknown],
  /// which [fromWire] reads back as [unknown].
  String get cacheName => switch (this) {
    OccurrenceLiveState.notOpen => 'NotOpen',
    OccurrenceLiveState.live => 'Live',
    OccurrenceLiveState.ended => 'Ended',
    OccurrenceLiveState.unknown => 'Unknown',
  };
}
