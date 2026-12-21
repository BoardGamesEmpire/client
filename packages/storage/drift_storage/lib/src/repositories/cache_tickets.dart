/// Hands out the request tickets that order server copies of cached rows
/// within one user session (#577).
///
/// A ticket is taken when a request goes out, for a read, or when its answer
/// arrives, for a write. A copy carrying an older ticket than the newest
/// one that touched its row is the older copy, whatever order the writes
/// reach the cache in. See [CacheTicketLedger].
///
/// In memory and per instance: tickets only order requests in flight, and
/// none outlives the session that took it.
final class CacheTicketCounter {
  int _last = 0;

  /// The next ticket: 1, 2, 3, … for this instance.
  int take() => ++_last;
}

/// The newest ticket that wrote or removed each key, and whether that was a
/// removal (#577, #1308).
///
/// A copy taken at a ticket is **admitted** when its key has no entry, or its
/// ticket is not older than the entry's. Equal tickets are admitted, so the
/// same copy cached twice is unchanged. A removal is not forever: a copy
/// taken after it is admitted, and clears it.
///
/// A refused copy records nothing.
final class CacheTicketLedger<K> {
  final Map<K, ({int ticket, bool removed})> _entries = {};

  /// Whether a copy taken at [ticket] may write or remove [key].
  bool admits(K key, int ticket) {
    final entry = _entries[key];
    return entry == null || ticket >= entry.ticket;
  }

  /// Records a write of [key] at [ticket] if [admits]; returns whether it did.
  bool wrote(K key, int ticket) => _record(key, ticket, removed: false);

  /// Records a removal of [key] at [ticket] if [admits]; returns whether it
  /// did.
  bool removed(K key, int ticket) => _record(key, ticket, removed: true);

  /// Whether the newest entry for [key] is a removal.
  bool isRemoved(K key) => _entries[key]?.removed ?? false;

  /// A copy of the current entries, for [restore] if the surrounding
  /// transaction rolls back.
  Map<K, ({int ticket, bool removed})> snapshot() => Map.of(_entries);

  /// Undoes what a rolled-back transaction recorded at [ticket], putting back
  /// what [snapshot], taken as it began, held.
  ///
  /// Entries at other tickets stay. They were recorded while the transaction
  /// ran but not by it, as a member's removal is, which is recorded before
  /// its own transaction starts (#1308).
  void restore(
    Map<K, ({int ticket, bool removed})> snapshot, {
    required int ticket,
  }) {
    _entries.updateAll(
      (key, entry) => entry.ticket == ticket ? snapshot[key] ?? entry : entry,
    );
    _entries.removeWhere(
      (key, entry) => entry.ticket == ticket && !snapshot.containsKey(key),
    );
  }

  bool _record(K key, int ticket, {required bool removed}) {
    if (!admits(key, ticket)) return false;
    _entries[key] = (ticket: ticket, removed: removed);
    return true;
  }
}
