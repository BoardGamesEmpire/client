import 'dart:async';
import 'dart:convert';

import 'package:cuid2/cuid2.dart';
import 'package:drift/drift.dart';
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/cache_tickets.dart';
import 'package:drift_storage/src/repositories/event_cache_access.dart';
import 'package:drift_storage/src/repositories/outstanding_creates.dart';
import 'package:drift_storage/src/repositories/queued_discard.dart';
import 'package:drift_storage/src/repositories/stored_enum_name.dart';
import 'package:drift_storage/src/repositories/string_list_codec.dart';
import 'package:drift_storage/src/repositories/watch_disposal.dart';
import 'package:drift_storage/src/tables/event_access_table.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';

/// The three parts of a cached event that carry their own request ticket
/// (#589). A copy of an event that reaches the cache writes only the parts it
/// carries, and only those no newer copy has written.
enum _EventCachePart {
  /// The event row, its occurrences and its policy, less the policy's three
  /// rule lists.
  details,

  /// What only a detail read or a rules edit carries: the policy's three rule
  /// lists, the dates' own rules, and whether those are known. A list page
  /// carries the rest of the policy and none of these, so one that overtakes
  /// a detail read leaves them to it (#1359).
  rules,

  /// The roster rows, other users' answers copied from them, and the
  /// viewer's own row when a roster the server refuses them removes it.
  roster,

  /// The viewer's own answer, wherever it is copied: their roster row, the
  /// `attending` access row and the `read` and `household` access answers,
  /// and the `attending` row a null answer deletes, which an older page's
  /// does not put back.
  answer,
}

/// An event's part, as the ticket ledger keys it.
typedef _PartKey = ({String eventId, _EventCachePart part});

/// [EventRepository] over the per-server [ServerDatabase], for one user
/// (#496).
///
/// ## One copy of each event, read per user
///
/// `events` and the five tables beside it hold each row once per server,
/// whichever users it was cached for. Every write also records the event for
/// this repository's user in `event_access`, under the source of the read
/// that brought it, and every read returns only events recorded for that
/// user. So a user signed in to the same server on this device after another
/// can't list or look up what the server sent only to the other. The roster
/// is narrower still: [getEvent] serves it only to a user it names, or one
/// whose own detail read the server showed it to (#567).
///
/// The user is fixed at construction, as `GameRepositoryImpl`'s is. A page
/// the hydrate writes after its session has ended, before the scope finishes
/// popping, still records its events for the user they came from. No method
/// takes a user id.
///
/// ## The queued create (#499)
///
/// [create] is the one local write. In one transaction it writes the event
/// with `isLocalOnly` and `isDirty` set, its dates, the creator's row on its
/// roster and their `attending` access, and enqueues the op. The flags hand
/// the event to the sync queue: a read writes nothing of it, and no purge,
/// [forgetEvent] or [removeDeletedEvent] removes it. [reconcileCreatedEvent]
/// deletes it, writes the server's copy in its place by a read's rules, and
/// records in `event_moves` where it went, for [reconciledEventId]. Where the
/// create's answer was lost, the [cacheEvents] page that brings the server's
/// copy does the same (#599).
///
/// [replaceQueuedCreate] deletes a refused create's event and writes the
/// changed one in its place, and records that in `event_moves` too (#590).
///
/// ## Request tickets (#589)
///
/// A server copy of an event arrives out of order: a detail read that
/// outlives its screen, a hydrate page written after a read of the same
/// event, an RSVP's answer landing beside either. Each read takes a ticket
/// when its request goes out ([readTicket]), and each write answer takes one
/// when it arrives. An event has four parts, each with its own ticket (see
/// [_EventCachePart]), and a copy writes only the parts it carries and no
/// newer copy has written. So where a list page overtakes a detail read, the
/// page's fields stay, and the detail still writes its roster and its rules,
/// which the page carries none of.
///
/// A forget or a delete is a removal kept for the session: a copy read before
/// it writes nothing of that event, and the first copy read after it brings
/// the event back. The write answers of an edit, an RSVP or a date never
/// bring back an event held as removed. The tickets are in memory and per
/// repository, so they end with the user session. The `event_generation`
/// counter and the purge's checks stay beside them.
///
/// ## Disposal
///
/// Registered in the user-session scope, which pops on sign-out, a server
/// switch, suspend and context dispose. Its Drift stream is tied to the
/// per-server database, which outlives that scope, so it takes the shared
/// [WatchDisposal] contract (#138): after `onDispose()` the `Future` methods
/// throw [StateError], and [watchAttendingEvents] and [watchEvent] close.
/// [reconciledEventId] still answers.
class EventRepositoryImpl with WatchDisposal implements EventRepository {
  /// [_syncQueue] must be over this same [_db], as `HouseholdRepositoryImpl`'s
  /// is, for [create]'s one transaction to hold: the enqueue joins the
  /// transaction only when it writes to the same database. Over another, it
  /// would commit apart from the event, which a failure could then leave
  /// without its op, and no test would catch it. `UserSessionScopeInstaller`
  /// wires the session's queue, over this scope's database.
  EventRepositoryImpl(
    this._db, {
    required this._userId,
    required this._syncQueue,
    required this._clock,
  });

  final ServerDatabase _db;
  final String _userId;
  final SyncQueueRepository _syncQueue;

  /// Server-corrected time (#12), for the timestamps [create] writes, as the
  /// queue's own are.
  final ClockService _clock;

  /// Local id to the server's, for every move this repository has recorded
  /// or read from `event_moves` ([reconciledEventId]). A move to the server's
  /// id is never undone. One to the event that replaced a stuck create goes
  /// with that event ([_endMovesTo]).
  final Map<String, String> _moves = {};

  /// Orders the server copies this repository writes (#589). In memory and
  /// per instance: this repository is the user session's, so the tickets end
  /// with it, and none is stored.
  final CacheTicketCounter _tickets = CacheTicketCounter();
  final CacheTicketLedger<_PartKey> _partTickets =
      CacheTicketLedger<_PartKey>();

  /// The events a forget or a delete removed, by the removal's ticket.
  final CacheTicketLedger<String> _removals = CacheTicketLedger<String>();

  /// The newest removal of each event, which a copy read after it does not
  /// clear, as it does [_removals]: a copy read before it writes nothing of
  /// the event, its access row included, even once the event is back.
  final CacheTicketLedger<String> _removalFloors = CacheTicketLedger<String>();

  /// The newest read of each event that showed the user its roster: news
  /// that they may read it, newer than a refusal read before it. A write's
  /// answer that touches the roster says nothing of that, so it is kept apart
  /// from the roster's own ticket.
  ///
  /// A refusal isn't recorded: two refusals agree, so the older one applying
  /// after the newer costs nothing.
  final CacheTicketLedger<String> _rosterReads = CacheTicketLedger<String>();

  /// The generation each event's newest write from this repository left on
  /// it, with that write's ticket (#589). One the event no longer carries
  /// was written over since, by this repository's local writes or by another
  /// over the same database, as another browser tab's.
  ///
  /// `foreign` is the newest generation one of this repository's writes
  /// replaced that none of them stamped: a write it can't order, which a
  /// later write of its own hides from the generation check.
  final Map<String, ({int generation, int ticket, int? foreign})> _ownStamps =
      {};

  /// The ticket each event's newest [cacheChatStanding] took as it arrived. A
  /// read at an older one was out meanwhile, so nothing says which of the two
  /// standings was made first.
  final Map<String, int> _standingTickets = {};

  /// [watchChatStandings]' events: this repository's own, so no other
  /// session hears them.
  final StreamController<({String eventId, ChatStanding standing})>
  _chatStandings = StreamController.broadcast();

  static _PartKey _part(String eventId, _EventCachePart part) =>
      (eventId: eventId, part: part);

  /// The access sources whose rows keep the user's own answer: the two lists
  /// that carry one (#667, #503). Every write of an answer goes on both, where
  /// the rows exist, so a list item reads the same answer from either.
  static const List<String> _answerSources = [
    eventAccessSourceAttending,
    eventAccessSourceHousehold,
  ];

  @override
  String get disposedRepositoryName => 'EventRepository';

  @override
  Future<void> onDispose() async {
    await super.onDispose();
    // Not awaited: a paused listener would hold the future open.
    unawaited(_chatStandings.close());
  }

  @override
  int readTicket() => _tickets.take();

  // ── Writes ─────────────────────────────────────────────────────────────

  @override
  Future<bool> cacheEvent(
    EventSnapshot snapshot, {
    required EventAccessSource source,
    required int ticket,
  }) async {
    checkNotDisposed();
    final written = await _writeSnapshots([snapshot], source, ticket);
    return written.isNotEmpty;
  }

  @override
  Future<void> cacheEvents(
    List<EventSnapshot> snapshots, {
    required EventAccessSource source,
    required int ticket,
  }) async {
    checkNotDisposed();
    // The server ids of the rows this user's creates made, by the key each
    // went out with: the local event's id, where this device made it (#599).
    // Keys are unique per creator only, so another user's row can carry the
    // same one.
    final keyed = {
      for (final s in snapshots)
        if (s.clientRequestId case final key?
            when s.event.createdById == _userId && s.event.id != key)
          key: s.event.id,
    };
    if (keyed.isEmpty) {
      await _writeSnapshots(snapshots, source, ticket);
      return;
    }

    final settled = await _ticketedTransaction(ticket, () async {
      final creates = await _outstandingCreatesOf(keyed.keys);
      await _writeSnapshots(snapshots, source, ticket);
      if (creates.isEmpty) return const <String, String>{};

      // A removal newer than the page keeps its copy out, and the create is
      // then left to its retry, which says what became of the event.
      final readable = await _readableIds([
        for (final localId in creates.keys) keyed[localId]!,
      ]);
      final closed = {
        for (final localId in creates.keys)
          if (readable.contains(keyed[localId])) localId: keyed[localId]!,
      };
      for (final MapEntry(key: localId, value: serverId) in closed.entries) {
        await _closeCreate(
          localId: localId,
          serverId: serverId,
          completedSyncQueueId: creates[localId],
        );
      }
      return closed;
    });
    _moves.addAll(settled);
  }

  /// Runs [body] in a transaction, and undoes what it recorded at [ticket] if
  /// it throws. The ledgers and [_ownStamps] are in memory, so the rollback
  /// doesn't reach them, and a copy the cache never took would keep older ones
  /// out.
  ///
  /// Every write that records a ticket runs in one, but for [forgetEvent] and
  /// [removeDeletedEvent], which record as their last step.
  Future<T> _ticketedTransaction<T>(int ticket, Future<T> Function() body) =>
      _db.transaction(() async {
        final partTickets = _partTickets.snapshot();
        final removals = _removals.snapshot();
        final removalFloors = _removalFloors.snapshot();
        final rosterReads = _rosterReads.snapshot();
        final ownStamps = Map.of(_ownStamps);
        try {
          return await body();
        } on Object {
          _partTickets.restore(partTickets, ticket: ticket);
          _removals.restore(removals, ticket: ticket);
          _removalFloors.restore(removalFloors, ticket: ticket);
          _rosterReads.restore(rosterReads, ticket: ticket);
          // Whole, unlike the ledgers: only transactions note stamps, and no
          // other one runs during this.
          _ownStamps
            ..clear()
            ..addAll(ownStamps);
          rethrow;
        }
      });

  /// The queue entry id of each outstanding create whose local event is one
  /// of [localIds] and still local-only (#599). The queue is read only where
  /// there is such an event. Run inside the transaction that settles them.
  Future<Map<String, String>> _outstandingCreatesOf(
    Iterable<String> localIds,
  ) async {
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.id.isIn(localIds) & t.isLocalOnly.equals(true));
    final local = {for (final row in await query.get()) row.read(t.id)!};
    if (local.isEmpty) return const {};
    final creates = await outstandingCreates(
      _syncQueue,
      localIdOf: CreateEventOperation.localIdOf,
    );
    return {
      for (final MapEntry(key: localId, value: id) in creates.entries)
        if (local.contains(localId)) localId: id,
    };
  }

  /// Which of [eventIds] are cached for this user, under any source.
  Future<Set<String>> _readableIds(List<String> eventIds) async {
    final t = _db.eventAccessTable;
    final query = _db.selectOnly(t, distinct: true)
      ..addColumns([t.eventId])
      ..where(t.userId.equals(_userId) & t.eventId.isIn(eventIds));
    return {for (final row in await query.get()) row.read(t.eventId)!};
  }

  /// Writes [snapshots] for this user under [source]: the steps
  /// [EventRepository.cacheEvent] lists, for every snapshot at once, except
  /// for an event that is `isDirty` or `isLocalOnly`.
  ///
  /// That event belongs to the sync queue until the server acknowledges it,
  /// as #298 has it for households: a server copy written over it would undo
  /// what the queue is about to send, or replace an event the server has not
  /// seen. It gets no upsert, no generation, no children and no access row,
  /// and the events beside it in the page are written as usual.
  ///
  /// One transaction, so the flags are read in the state the write sees. It
  /// also joins the caller's, where there is one, as Drift nests it in a
  /// savepoint.
  ///
  /// Returns the ids whose details it wrote: [snapshots]' less the
  /// queue-owned ones, those held as removed, those a newer copy has
  /// written the details of (#589), and, from a household's list, those of a
  /// household the user has left (#779).
  Future<Set<String>> _writeSnapshots(
    List<EventSnapshot> snapshots,
    EventAccessSource source,
    int ticket, {
    bool allParts = false,
  }) async {
    // An event named twice is written from its later snapshot alone, so its
    // occurrences and roster aren't inserted twice.
    final named = {for (final s in snapshots) s.event.id: s};
    if (named.isEmpty) return const {};

    return _ticketedTransaction(ticket, () async {
      final owned = await _queueOwnedIds(named.keys);
      // A household's page, in flight while the user left it, writes nothing:
      // leaving took these events (#779). Checked here, in the transaction
      // that writes, against the row that leaving deletes, so it holds
      // whichever repository or browser tab the user left in.
      final joined = source == EventAccessSource.household
          ? await _joinedHouseholds()
          : null;
      final byId = {
        for (final entry in named.entries)
          if (!owned.contains(entry.key) &&
              (joined == null ||
                  joined.contains(entry.value.event.householdId)))
            entry.key: entry.value,
      };
      if (byId.isEmpty) return const <String>{};

      // Each event's parts this copy may write (#589).
      final replaced = await _generations(byId.keys);
      final admitted = <String, Set<_EventCachePart>>{};
      for (final MapEntry(key: id, value: snapshot) in byId.entries) {
        final parts = _admittedParts(
          id,
          snapshot,
          ticket,
          source: source,
          cached: replaced.containsKey(id),
          allParts: allParts,
        );
        if (parts != null) admitted[id] = parts;
      }
      if (admitted.isEmpty) return const <String>{};

      await _writeBatch(
        {for (final id in admitted.keys) id: byId[id]!},
        source,
        admitted,
        ticket,
      );
      await _noteOwnStamps(admitted.keys, ticket, replaced);
      return {
        for (final MapEntry(key: id, value: parts) in admitted.entries)
          if (parts.contains(_EventCachePart.details)) id,
      };
    });
  }

  @override
  Future<void> cacheChatStanding(String eventId, ChatStanding standing) async {
    checkNotDisposed();
    _standingTickets[eventId] = readTicket();
    await (_db.update(_db.eventAccessTable)..where(
          (t) =>
              t.userId.equals(_userId) &
              t.eventId.equals(eventId) &
              _noHigherThan(t, standing),
        ))
        .write(_standingToCompanion(standing));
    // The session may have ended during the write.
    if (!_chatStandings.isClosed) {
      _chatStandings.add((eventId: eventId, standing: standing));
    }
  }

  @override
  Stream<({String eventId, ChatStanding standing})> watchChatStandings() =>
      _chatStandings.stream;

  /// Whether [next] may replace the standing on the row [t], as
  /// [ChatStanding.replaces] says, in SQL.
  static Expression<bool> _noHigherThan(
    $EventAccessTableTable t,
    ChatStanding next,
  ) =>
      t.chatLastReadSequence.isNull() |
      t.chatLastReadSequence.isSmallerOrEqualValue(next.lastReadSequence);

  /// The answer the cache holds for the user on [eventId], or null when it
  /// holds none: the newest of the answers on their `attending` and
  /// `household` access rows where they have either, else their own row on
  /// the cached roster (#589).
  ///
  /// The access rows first: every answer goes on them where they exist, but
  /// a list row's answer of none, or one under another attendee id, leaves
  /// the roster row as it was (#667). That row would then answer with what an
  /// older copy said.
  ///
  /// Where a newer copy than the one being written has written the answer,
  /// null is that answer: none, as the server sends for a user who left or
  /// was removed, or none left since, as after a purge.
  Future<EventAttendance?> _cachedOwnAnswer(String eventId) async {
    final answers =
        await (_db.select(_db.eventAccessTable)..where(
              (t) =>
                  t.eventId.equals(eventId) &
                  t.userId.equals(_userId) &
                  t.source.isIn(_answerSources),
            ))
            .get();
    if (answers.isNotEmpty) {
      // Both copies are written together, so they agree but for a write that
      // reached one first: the later RSVP date is the newer answer.
      answers.sort(
        (a, b) => (b.rsvpDate ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.rsvpDate ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
      return answers.map(_mapAnswer).nonNulls.firstOrNull;
    }
    final row =
        await (_db.select(_db.eventAttendeesTable)..where(
              (t) => t.eventId.equals(eventId) & t.userId.equals(_userId),
            ))
            .getSingleOrNull();
    return row == null ? null : EventAttendance.fromAttendee(_mapAttendee(row));
  }

  /// The generation of each of [eventIds] that has an `events` row.
  Future<Map<String, int>> _generations(Iterable<String> eventIds) async {
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id, t.generation])
      ..where(t.id.isIn(eventIds));
    return {
      for (final row in await query.get())
        row.read(t.id)!: row.read(t.generation)!,
    };
  }

  /// The parts of event [id] that [snapshot], read at [ticket], may write, or
  /// null when it may write nothing of it, not even the user's access to it
  /// (#589). Records each part it admits at [ticket]. Run inside the
  /// transaction that writes, after the queue-owned events are left out.
  ///
  /// - An event removed, by a forget or a delete read after [ticket], takes
  ///   no copy, even once a newer copy has brought it back: the copy is older
  ///   news than the removal, its access row included. A copy read after the
  ///   removal clears it.
  /// - A copy carries the parts it has: the details always, the rules only
  ///   when [_carriesRules], the roster only when [snapshot] has one (null is
  ///   not asked), and the answer always.
  ///   [allParts] has it carry the roster too, for an answer that says what
  ///   the roster is even where it holds none.
  /// - A part a newer copy has written stays as it is. The access row and the
  ///   generation still go on, so a page that lost its details to a detail
  ///   read still records the event for the user.
  /// - An empty roster is the exception: the server refuses this user the
  ///   roster, so it applies whatever the roster's ticket, unless a read
  ///   after [ticket] showed them the roster, which is the newer news of
  ///   whether they may read it. A newer roster ticket may be only a write's
  ///   answer, which says nothing of that, and keeping the cached roster would
  ///   show other people's names and notes. In a rare overlap this drops the
  ///   user's own newer row until the next detail read.
  /// - Where the event is not cached and a newer copy has written its
  ///   details, nothing is there to attach a roster, an answer or an access
  ///   row to, so the copy writes nothing: the event was purged since, and
  ///   the purge is newer news than this copy.
  /// - So too an attending page's copy of an event not cached, where a newer
  ///   copy has written the answer. With nothing cached the newer answer is
  ///   none, as a purge leaves it, and the page adds its `attending` row only
  ///   with the answer the cache holds, so the copy would add an `events` row
  ///   no read can reach. Refused before it records any ticket, it leaves
  ///   the details open to a detail read sent before the purge.
  Set<_EventCachePart>? _admittedParts(
    String id,
    EventSnapshot snapshot,
    int ticket, {
    required EventAccessSource source,
    required bool cached,
    required bool allParts,
  }) {
    if (!_removalFloors.admits(id, ticket)) return null;
    if (!cached &&
        (!_partTickets.admits(_part(id, _EventCachePart.details), ticket) ||
            (source == EventAccessSource.attending &&
                !_partTickets.admits(
                  _part(id, _EventCachePart.answer),
                  ticket,
                )))) {
      return null;
    }
    if (_removals.isRemoved(id)) _removals.wrote(id, ticket);
    final refusesRoster =
        (snapshot.attendees?.isEmpty ?? false) &&
        _rosterReads.admits(id, ticket);
    if (snapshot.attendees?.isNotEmpty ?? false) {
      _rosterReads.wrote(id, ticket);
    }
    return {
      if (_partTickets.wrote(_part(id, _EventCachePart.details), ticket))
        _EventCachePart.details,
      if (_carriesRules(snapshot) &&
          _partTickets.wrote(_part(id, _EventCachePart.rules), ticket))
        _EventCachePart.rules,
      if ((allParts || snapshot.attendees != null) &&
          (_partTickets.wrote(_part(id, _EventCachePart.roster), ticket) ||
              refusesRoster))
        _EventCachePart.roster,
      if (_partTickets.wrote(_part(id, _EventCachePart.answer), ticket))
        _EventCachePart.answer,
    };
  }

  /// Whether [snapshot] carries any of the rules a list page doesn't: a rule
  /// list of its policy, or its dates' own rules beside one. The dates' rules
  /// without a policy are a refusal's empty list, not news (#1009).
  static bool _carriesRules(EventSnapshot snapshot) =>
      switch (snapshot.policy) {
        null => false,
        final policy =>
          snapshot.occurrencePolicies != null || _hasRuleLists(policy),
      };

  static bool _hasRuleLists(EventPolicy policy) =>
      policy.allowedPlatformTypes != null ||
      policy.allowedPlatformIds != null ||
      policy.allowedCategoryIds != null;

  /// Whether every write event [id] has had since a read at [ticket] went
  /// out was a copy read before it: the newest write, at [generation], was
  /// this repository's at an older ticket, and no copy taken after [ticket]
  /// has written or removed any of its parts. A write this repository didn't
  /// stamp, as another browser tab's, is one it can't order, and isn't: the
  /// newest write, or one a write of this repository's has replaced since
  /// [lastWrite], the generation the event had when the read went out.
  bool _onlyOlderCopiesSince(
    String id,
    int generation,
    int ticket, {
    required int? lastWrite,
  }) {
    final stamp = _ownStamps[id];
    if (stamp == null || stamp.generation != generation) return false;
    if (stamp.ticket > ticket) return false;
    if (stamp.foreign case final foreign?
        when lastWrite == null || foreign > lastWrite) {
      return false;
    }
    return [
      for (final part in _EventCachePart.values) _part(id, part),
    ].every((key) => _partTickets.admits(key, ticket));
  }

  /// Records that event [id] was removed by a read's 404 or a delete, at
  /// [ticket], and that no copy read before it may write any of its parts.
  /// Returns whether it did: a removal older than one already recorded is
  /// not recorded.
  bool _recordRemoval(String id, int ticket) {
    if (!_removals.removed(id, ticket)) return false;
    _removalFloors.removed(id, ticket);
    // Kept apart from the removal, which a newer copy clears: a copy read
    // before this removal stays older than it whatever came since.
    for (final part in _EventCachePart.values) {
      _partTickets.removed(_part(id, part), ticket);
    }
    return true;
  }

  /// Gives each of [eventIds] the next generation, in [b], after the batch
  /// has written them.
  ///
  /// Every write takes one, so a purge that read the events before it can
  /// tell it happened. From the shared counter, not the event's own row,
  /// which a purge may have deleted since: a row counted afresh would repeat
  /// the deleted one's.
  void _stampGeneration(Batch b, Iterable<String> eventIds) {
    final counter = _db.eventGenerationTable;
    b
      ..insert(
        counter,
        const EventGenerationTableCompanion(
          id: Value(0),
          lastGeneration: Value(1),
        ),
        onConflict:
            DoUpdate<$EventGenerationTableTable, EventGenerationTableData>(
              (old) => EventGenerationTableCompanion.custom(
                lastGeneration: old.lastGeneration + const Constant(1),
              ),
            ),
      )
      ..update(
        _db.eventsTable,
        EventsTableCompanion.custom(
          generation: subqueryExpression<int>(
            _db.selectOnly(counter)..addColumns([counter.lastGeneration]),
          ),
        ),
        where: (t) => t.id.isIn(eventIds),
      );
  }

  /// Stamps [eventIds] as [_stampGeneration] does, for a write at [ticket],
  /// and notes the generation in [_ownStamps]. Run inside the transaction
  /// that writes.
  Future<void> _stampOwn(List<String> eventIds, int ticket) async {
    final replaced = await _generations(eventIds);
    await _db.batch((b) => _stampGeneration(b, eventIds));
    await _noteOwnStamps(eventIds, ticket, replaced);
  }

  /// Notes in [_ownStamps] the generation a write at [ticket] just stamped on
  /// [eventIds]: the shared counter's, which the stamp took, read inside the
  /// same transaction. [replaced] holds the generation each carried before
  /// it: one this repository didn't stamp is kept as the stamp's `foreign`,
  /// so a later write of its own doesn't hide it.
  Future<void> _noteOwnStamps(
    Iterable<String> eventIds,
    int ticket,
    Map<String, int> replaced,
  ) async {
    final counter = _db.eventGenerationTable;
    final row = await (_db.selectOnly(
      counter,
    )..addColumns([counter.lastGeneration])).getSingle();
    final generation = row.read(counter.lastGeneration)!;
    for (final id in eventIds) {
      final previous = _ownStamps[id];
      var foreign = previous?.foreign;
      if (replaced[id] case final before?
          when before != previous?.generation &&
              (foreign == null || before > foreign)) {
        foreign = before;
      }
      _ownStamps[id] = (
        generation: generation,
        ticket: ticket,
        foreign: foreign,
      );
    }
  }

  /// Which of [byEvent]'s events have their dates' rules read, and would gain
  /// a date the cache doesn't hold from these [EventOccurrence]s (#1009).
  ///
  /// The rules a detail read caches cover the dates it served, and every date
  /// cached beside them while the flag holds is one of those. A date that
  /// arrives any other way has rules no read has carried.
  Future<Set<String>> _gainingUncoveredDates(
    Map<String, List<EventOccurrence>> byEvent,
  ) async {
    if (byEvent.isEmpty) return const {};
    final policies = _db.eventPoliciesTable;
    final read = {
      for (final row
          in await (_db.selectOnly(policies)
                ..addColumns([policies.eventId])
                ..where(
                  policies.eventId.isIn(byEvent.keys) &
                      policies.occurrencePoliciesRead,
                ))
              .get())
        row.read(policies.eventId)!,
    };
    if (read.isEmpty) return const {};

    final cached = await _cachedDateIds(read);
    return {
      for (final eventId in read)
        if (byEvent[eventId]!.any(
          (date) => !(cached[eventId]?.contains(date.id) ?? false),
        ))
          eventId,
    };
  }

  /// Which of [byEvent]'s events the cache holds a date of that isn't among
  /// these [EventOccurrence]s (#1359): one whose rules a read that served
  /// only these can't have carried.
  Future<Set<String>> _holdingUncoveredDates(
    Map<String, List<EventOccurrence>> byEvent,
  ) async {
    if (byEvent.isEmpty) return const {};
    final cached = await _cachedDateIds(byEvent.keys);
    return {
      for (final MapEntry(key: eventId, value: served) in byEvent.entries)
        if ((cached[eventId] ?? const <String>{}).difference({
          for (final date in served) date.id,
        }).isNotEmpty)
          eventId,
    };
  }

  /// The ids of the dates cached for each of [eventIds] that has any.
  Future<Map<String, Set<String>>> _cachedDateIds(
    Iterable<String> eventIds,
  ) async {
    final dates = _db.eventOccurrencesTable;
    final query = _db.selectOnly(dates)
      ..addColumns([dates.eventId, dates.id])
      ..where(dates.eventId.isIn(eventIds));
    final cached = <String, Set<String>>{};
    for (final row in await query.get()) {
      cached
          .putIfAbsent(row.read(dates.eventId)!, () => <String>{})
          .add(row.read(dates.id)!);
    }
    return cached;
  }

  /// The households this user has a cached membership of.
  Future<Set<String>> _joinedHouseholds() async {
    final members = _db.householdMembersTable;
    final query = _db.selectOnly(members)
      ..addColumns([members.householdId])
      ..where(members.userId.equals(_userId));
    return {
      for (final row in await query.get()) row.read(members.householdId)!,
    };
  }

  /// Which of [eventIds] are cached with local changes the server has not
  /// acknowledged: `isDirty` or `isLocalOnly`.
  Future<Set<String>> _queueOwnedIds(Iterable<String> eventIds) async {
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.id.isIn(eventIds) & (t.isDirty | t.isLocalOnly));
    return {for (final row in await query.get()) row.read(t.id)!};
  }

  /// Writes [byId], none of them queue-owned, as one batch, so it is one round
  /// trip, which on web is one message to the database worker rather than
  /// several per event. Drift tells a live query about the page once because
  /// [_writeSnapshots] holds the transaction open around it.
  ///
  /// [admitted] says which parts of each event may be written (#589). The
  /// event's access row and its generation go on whichever they are. [ticket]
  /// is the one the copy was read at.
  Future<void> _writeBatch(
    Map<String, EventSnapshot> byId,
    EventAccessSource source,
    Map<String, Set<_EventCachePart>> admitted,
    int ticket,
  ) async {
    final written = byId.values;
    Iterable<EventSnapshot> withPart(_EventCachePart part) => [
      for (final s in written)
        if (admitted[s.event.id]!.contains(part)) s,
    ];
    final detailed = withPart(_EventCachePart.details);
    final detailedIds = [for (final s in detailed) s.event.id];
    final ruled = withPart(_EventCachePart.rules);
    // The rules of a detail read whose details a newer copy has written: they
    // go on beside that copy's policy (#1359).
    final rulesOnly = [
      for (final s in ruled)
        if (!admitted[s.event.id]!.contains(_EventCachePart.details)) s,
    ];
    final rostered = withPart(_EventCachePart.roster);
    final answered = withPart(_EventCachePart.answer);

    // The list carries no roster, and an empty one is a roster the caller
    // may not read, so only a roster with someone on it replaces the cached
    // one.
    final rosters = {
      for (final s in rostered)
        if (s.attendees case final attendees? when attendees.isNotEmpty)
          s.event.id: attendees,
    };
    // But an empty one does say the caller isn't on it, since an attendee
    // always sees themselves. Kept, their own row would go on passing the
    // roster rule, and showing them everyone else on it.
    final refused = {
      for (final s in rostered)
        if (s.attendees case final attendees? when attendees.isEmpty)
          s.event.id,
    };
    // A roster is written whole, the user's own row with it. Where a newer
    // copy has written their answer, that row must not take this roster's
    // older one back: it keeps the answer the cache holds, under the
    // attendee id that answer names, which is the user's place on the event
    // now. Where the cache holds none, the newer answer was none, and the
    // row goes (#589).
    for (final id in [...rosters.keys]) {
      if (admitted[id]!.contains(_EventCachePart.answer)) continue;
      final own = await _cachedOwnAnswer(id);
      rosters[id] = [
        for (final a in rosters[id]!)
          if (a.userId != _userId)
            a
          else if (own != null)
            a.copyWith(
              id: own.attendeeId,
              status: own.status,
              role: own.role,
              rsvpDate: own.rsvpDate,
            ),
      ];
    }
    // The list's events whose answer a newer copy has written, by the answer
    // the cache holds, for the `attending` or `household` row below.
    final newerAnswers = <String, EventAttendance?>{
      if (source
          case EventAccessSource.attending || EventAccessSource.household)
        for (final s in written)
          if (!admitted[s.event.id]!.contains(_EventCachePart.answer))
            s.event.id: await _cachedOwnAnswer(s.event.id),
    };
    // Before the rows below are added, which know none yet (#1439).
    final heldStandings = await _heldStandings(byId.keys);
    // Only the detail read carries the dates' rules, and it carries the rules
    // of every date it serves that has any, so they're replaced wholesale, as
    // the occurrences are, and an empty list beside a policy clears them. A
    // snapshot without them, as from the lists or a create, leaves the cached
    // ones. So does one without a policy: the server serves a caller refused
    // the policy `occurrencePolicies: []` beside `policy: null`, and that
    // empty list says no more about the dates' rules than the null does
    // about the policy (#1009).
    final dateRules = {
      for (final s in ruled)
        if (s.policy != null) s.event.id: ?s.occurrencePolicies,
    };
    // A snapshot without them may still bring a date the cache doesn't hold,
    // whose rules no read has carried. The cached rules then no longer cover
    // every date, so they read as not known until the next detail read. One
    // that only keeps or drops dates leaves them known.
    final unreadDates = {
      ...await _gainingUncoveredDates({
        for (final s in detailed)
          if (!dateRules.containsKey(s.event.id)) s.event.id: s.occurrences,
      }),
      // A newer copy's dates stay beside rules older than it, which cover
      // only the dates their own read served (#1359).
      ...await _holdingUncoveredDates({
        for (final s in rulesOnly)
          if (dateRules.containsKey(s.event.id)) s.event.id: s.occurrences,
      }),
    };

    await _db.batch((b) {
      // The events first, since the other tables reference them and foreign
      // keys are enforced. An upsert, not a REPLACE, which would delete the
      // rows their keys name before writing them again.
      b.insertAllOnConflictUpdate(_db.eventsTable, [
        for (final s in detailed) _eventToCompanion(s.event),
      ]);
      _stampGeneration(b, byId.keys);

      // A snapshot without a policy says nothing about the cached one: a
      // read serves none to a caller its own check refuses, and the server
      // has no policy delete. One with a policy is an upsert, never a delete
      // and insert, and its update writes only the columns the companion
      // holds. A list read's policy carries none of the three rule lists, so
      // it leaves the lists a detail read cached (#1009).
      b
        ..insertAllOnConflictUpdate(_db.eventPoliciesTable, [
          for (final s in detailed)
            if (s.policy case final policy?)
              // Rule lists a newer copy has written stay as they are (#1359).
              _policyToCompanion(
                admitted[s.event.id]!.contains(_EventCachePart.rules)
                    ? policy
                    : policy.copyWith(
                        allowedPlatformTypes: null,
                        allowedPlatformIds: null,
                        allowedCategoryIds: null,
                      ),
              ),
        ])
        // Every read, list, detail or household, carries all of an event's
        // occurrences, and the server hard-deletes one, so an empty list
        // clears them.
        ..deleteWhere(
          _db.eventOccurrencesTable,
          (t) => t.eventId.isIn(detailedIds),
        )
        ..insertAll(_db.eventOccurrencesTable, [
          for (final s in detailed)
            ...s.occurrences.map(_occurrenceToCompanion),
        ]);

      // Rules whose details a newer copy has written: that copy's policy stays
      // where it carried one, and takes these lists; where it carried none,
      // this one's goes in. Two statements, not an upsert of the lists: with
      // none to write its update would be empty, which isn't SQL (#1359).
      for (final s in rulesOnly) {
        final policy = s.policy!;
        final companion = _policyToCompanion(policy);
        b.insert(
          _db.eventPoliciesTable,
          companion,
          mode: InsertMode.insertOrIgnore,
        );
        if (_hasRuleLists(policy)) {
          b.update(
            _db.eventPoliciesTable,
            EventPoliciesTableCompanion(
              allowedPlatformTypesJson: companion.allowedPlatformTypesJson,
              allowedPlatformIdsJson: companion.allowedPlatformIdsJson,
              allowedCategoryIdsJson: companion.allowedCategoryIdsJson,
            ),
            where: (t) => t.eventId.equals(s.event.id),
          );
        }
      }

      if (dateRules.isNotEmpty) {
        b
          ..deleteWhere(
            _db.eventOccurrencePoliciesTable,
            (t) => t.eventId.isIn(dateRules.keys),
          )
          ..insertAll(_db.eventOccurrencePoliciesTable, [
            for (final MapEntry(key: eventId, value: rules)
                in dateRules.entries)
              for (final rule in rules)
                _occurrencePolicyToCompanion(rule, eventId: eventId),
          ])
          // Each of these events' policy rows was written above. A policy
          // written any other way leaves the flag as it is, so it holds
          // false until a read like this one.
          ..update(
            _db.eventPoliciesTable,
            const EventPoliciesTableCompanion(
              occurrencePoliciesRead: Value(true),
            ),
            where: (t) => t.eventId.isIn(dateRules.keys),
          );
      }
      if (unreadDates.isNotEmpty) {
        // After the policy writes above, which leave the flag alone, and
        // over the dates' rules' own true.
        b.update(
          _db.eventPoliciesTable,
          const EventPoliciesTableCompanion(
            occurrencePoliciesRead: Value(false),
          ),
          where: (t) => t.eventId.isIn(unreadDates),
        );
      }

      if (rosters.isNotEmpty) {
        b
          ..deleteWhere(
            _db.eventAttendeesTable,
            (t) => t.eventId.isIn(rosters.keys),
          )
          ..insertAll(_db.eventAttendeesTable, [
            for (final roster in rosters.values)
              ...roster.map(_attendeeToCompanion),
          ]);
        // The roster is shared by every user on this device, so it replaces
        // other users' rows too, and is the newer news for their answers. Each
        // goes on that user's `attending` and `household` rows, where they
        // have them, so their lists don't show what they said before. This
        // user's comes from the read's own answer, below. A user the roster
        // leaves off keeps theirs: a roster is read under the reader's
        // ceiling, so it doesn't say they left.
        for (final MapEntry(key: eventId, value: roster) in rosters.entries) {
          for (final attendee in roster) {
            final userId = attendee.userId;
            if (userId == null || userId == _userId) continue;
            b.update(
              _db.eventAccessTable,
              _answerToCompanion(EventAttendance.fromAttendee(attendee)),
              where: (t) =>
                  t.userId.equals(userId) &
                  t.eventId.equals(eventId) &
                  t.source.isIn(_answerSources),
            );
          }
        }
      }
      if (refused.isNotEmpty) {
        b.deleteWhere(
          _db.eventAttendeesTable,
          (t) => t.eventId.isIn(refused) & t.userId.equals(_userId),
        );
      }
      // A list row carries no roster, only the user's own answer, which is
      // newer than a cached roster's copy of it. So it updates their row in
      // place, matched by attendee id and by user, and adds none: one row on
      // an event with no roster cached would read as a roster of one (#667).
      for (final s in answered) {
        // Wherever the roster itself wasn't written: a list row carries none,
        // and a roster a newer copy has written is left as it is, but the
        // answer is newer than its copy of it (#589).
        final rosterWritten =
            s.attendees != null &&
            admitted[s.event.id]!.contains(_EventCachePart.roster);
        if (rosterWritten) continue;
        if (s.attendance case final attendance?) {
          b.update(
            _db.eventAttendeesTable,
            EventAttendeesTableCompanion(
              status: Value(_statusName(attendance.status)),
              roleName: Value(_roleName(attendance.role)),
              rsvpDate: Value(attendance.rsvpDate),
            ),
            where: (t) =>
                t.id.equals(attendance.attendeeId) &
                t.eventId.equals(s.event.id) &
                t.userId.equals(_userId),
          );
        }
      }

      switch (source) {
        // The list speaks for the user's own attendance, so its answer goes
        // on their `attending` row, null included, over whatever an earlier
        // read left there (#667). The newer copy wins, by ticket (#589): an
        // answer a newer copy has written is left as it is, and the row that
        // records the event on the list goes on with that answer. Where the
        // newer answer was none, the user no longer attends, and the row
        // stays off.
        case EventAccessSource.attending:
          b
            ..insertAll(
              _db.eventAccessTable,
              [
                for (final MapEntry(key: eventId, value: answer)
                    in newerAnswers.entries)
                  if (answer != null)
                    _answerToCompanion(answer).copyWith(
                      userId: Value(_userId),
                      eventId: Value(eventId),
                      source: const Value(eventAccessSourceAttending),
                    ),
              ],
              mode: InsertMode.insertOrIgnore,
            )
            ..insertAll(
              _db.eventAccessTable,
              [
                for (final s in answered)
                  _answerToCompanion(s.attendance).copyWith(
                    userId: Value(_userId),
                    eventId: Value(s.event.id),
                    source: const Value(eventAccessSourceAttending),
                  ),
              ],
              onConflict:
                  DoUpdate<
                    $EventAccessTableTable,
                    EventAccessTableData
                  >.withExcluded(
                    (_, excluded) => EventAccessTableCompanion.custom(
                      attendeeId: excluded.attendeeId,
                      attendanceStatus: excluded.attendanceStatus,
                      attendanceRole: excluded.attendanceRole,
                      rsvpDate: excluded.rsvpDate,
                    ),
                  ),
            );
          // And onto the user's `household` row, where there is one, so the
          // household's list doesn't show an answer this list replaced.
          for (final s in answered) {
            b.update(
              _db.eventAccessTable,
              _answerToCompanion(s.attendance),
              where: (t) =>
                  t.userId.equals(_userId) &
                  t.eventId.equals(s.event.id) &
                  t.source.equals(eventAccessSourceHousehold),
            );
          }
        // A detail read speaks for what the user may read, not for their
        // list, so it adds no `attending` row. But its answer is as new as a
        // list row's, and goes on the rows the lists wrote, where there are
        // any, null included: the server sends none for a user who left or
        // was removed, and a list item reading an answer kept from before
        // would go on showing it. Cleared, the item falls back to the roster
        // this same read wrote.
        //
        // A household's list is the same kind of read for this: it adds its
        // own `household` row, and no `attending` one (#503). Its answer goes
        // on both, so the household's item has one where the attending list
        // has yet to write the event, as after a failed hydrate.
        case EventAccessSource.read || EventAccessSource.household:
          final name = switch (source) {
            EventAccessSource.household => eventAccessSourceHousehold,
            _ => eventAccessSourceRead,
          };
          // A household row added where a newer copy has written the answer
          // takes the answer the cache holds, as the `attending` row does
          // above. Blank, it would read as a newer answer of none, and hide
          // the newer RSVP on the roster row (#589).
          b.insertAll(_db.eventAccessTable, [
            for (final eventId in byId.keys)
              switch (newerAnswers[eventId]) {
                final answer? => _answerToCompanion(answer).copyWith(
                  userId: Value(_userId),
                  eventId: Value(eventId),
                  source: Value(name),
                ),
                null => EventAccessTableCompanion.insert(
                  userId: _userId,
                  eventId: eventId,
                  source: name,
                ),
              },
          ], mode: InsertMode.insertOrIgnore);
          for (final s in answered) {
            b.update(
              _db.eventAccessTable,
              _answerToCompanion(s.attendance),
              where: (t) =>
                  t.userId.equals(_userId) &
                  t.eventId.equals(s.event.id) &
                  t.source.isIn(_answerSources),
            );
          }
          // `GET /events/:id` reads the caller's own row apart from the
          // roster, so a null `attendance` is the server saying this user
          // isn't attending, whatever the roster says: a roster is read under
          // the reader's ceiling and can't say it. The event leaves their
          // attending list, as the next hydrate's purge would take it; the
          // `read` and `household` rows stay (#752).
          if (source == EventAccessSource.read) {
            final notAttending = [
              for (final s in answered)
                if (s.attendance == null) s.event.id,
            ];
            if (notAttending.isNotEmpty) {
              b.deleteWhere(
                _db.eventAccessTable,
                (t) =>
                    t.userId.equals(_userId) &
                    t.source.equals(eventAccessSourceAttending) &
                    t.eventId.isIn(notAttending),
              );
            }
          }
          // Whether the server showed this user the roster is a fact about
          // their detail read alone. A household's list row carries
          // `attendees: null`, which says nothing either way, so it leaves
          // the flag as it was (#567).
          if (source == EventAccessSource.read) {
            if (rosters.isNotEmpty) {
              b.update(
                _db.eventAccessTable,
                const EventAccessTableCompanion(rosterShown: Value(true)),
                where: (t) =>
                    t.userId.equals(_userId) &
                    t.source.equals(eventAccessSourceRead) &
                    t.eventId.isIn(rosters.keys),
              );
            }
            if (refused.isNotEmpty) {
              b.update(
                _db.eventAccessTable,
                const EventAccessTableCompanion(rosterShown: Value(false)),
                where: (t) =>
                    t.userId.equals(_userId) &
                    t.source.equals(eventAccessSourceRead) &
                    t.eventId.isIn(refused),
              );
            }
          }
      }

      // Where the user stands in each chat (#1439) comes with their answer:
      // none clears it, and one gives way to a higher read position held, or
      // to a higher count at the same one, saved while the copy was read.
      // Without the answer, what is held stays. Last, and on every row, so
      // that one just added says what the rows beside it do: a list doesn't
      // look at a `read` row, which may be the only one that knew.
      for (final MapEntry(key: eventId, value: s) in byId.entries) {
        final held = heldStandings[eventId];
        final hasAnswer = admitted[eventId]!.contains(_EventCachePart.answer);
        if (!hasAnswer && held == null) continue;
        final savedSince = (_standingTickets[eventId] ?? 0) > ticket;
        final chat = hasAnswer ? s.attendance?.chat : held;
        b.update(
          _db.eventAccessTable,
          _standingToCompanion(
            savedSince
                ? chat?.mergedWith(held)
                : chat == null || chat.replaces(held)
                ? chat
                : held,
          ),
          where: (t) => t.userId.equals(_userId) & t.eventId.equals(eventId),
        );
      }
    });
  }

  // ── The queued create (#499) ───────────────────────────────────────────

  @override
  Future<QueuedEventCreate> create(EventDraft draft) async {
    checkNotDisposed();
    // Before the transaction, so a draft the server would refuse leaves the
    // cache and the queue untouched.
    final title = draft.title.trim();
    _checkDraft(draft, title);

    return _writeCreate(draft, title, counted: false);
  }

  @override
  Future<EventCreateReplacement> replaceQueuedCreate({
    required String syncQueueId,
    required String localId,
    required EventDraft draft,
    required bool counted,
  }) async {
    checkNotDisposed();
    final title = draft.title.trim();
    _checkDraft(draft, title);

    final replacement = await _db.transaction(() async {
      if (await _discardStuckCreate(syncQueueId, refusedOnly: true) == null) {
        final stands = await _standingCreate(localId);
        if (stands != null) return stands;
      }
      final created = await _writeCreate(draft, title, counted: counted);
      await _recordReplacement(localId, by: created.event.id);
      return EventCreateReplaced(created);
    });
    if (replacement case EventCreateReplaced(:final created)) {
      final newId = created.event.id;
      _moves
        ..updateAll((_, to) => to == localId ? newId : to)
        ..[localId] = newId;
    }
    return replacement;
  }

  /// What became of the create of the local event [localId], where it stands,
  /// or null where it was discarded. Run inside the caller's transaction.
  ///
  /// Reads the moves from their table, as [_hasMoved] does. The last id they
  /// lead to is the server's where nothing is cached under it, as after a
  /// purge: [_movedTo] doesn't follow one to a create discarded since.
  Future<EventCreateStands?> _standingCreate(String localId) async {
    var id = localId;
    while (true) {
      if (await _readSnapshot(id) case final snapshot?) {
        return EventCreateStands(
          eventId: id,
          synced: !snapshot.event.isLocalOnly,
        );
      }
      final to = await _movedTo(id);
      if (to == null) break;
      id = to;
    }
    return id == localId ? null : EventCreateStands(eventId: id, synced: true);
  }

  /// Records that the event [by] took the place of the local event [localId],
  /// and of any that [localId] had itself taken the place of. Run inside the
  /// transaction that writes [by].
  ///
  /// Where [localId]'s own replacement is gone ([_endMovesTo]), [by] takes the
  /// place of that one too, and of every other event it stood for. A form
  /// still open on any of them then finds [by], whichever is sent first.
  Future<void> _recordReplacement(String localId, {required String by}) async {
    final moves = _db.eventMovesTable;
    final to = (await _moveOf(localId))?.serverId;
    final last = to != null && await _isEnded(to) ? to : localId;
    await (_db.update(moves)..where((t) => t.serverId.equals(last))).write(
      EventMovesTableCompanion(serverId: Value(by)),
    );
    await _db
        .into(moves)
        .insertOnConflictUpdate(
          EventMovesTableCompanion.insert(localId: localId, serverId: by),
        );
  }

  /// Records that the local event [localId], which others moved to, is gone
  /// with nothing in its place: a move to itself. Run inside the transaction
  /// that deletes it.
  ///
  /// The moves that led to it stay, though nothing follows them now
  /// ([_movedTo]), so [_recordReplacement] still finds which events were
  /// versions of one another. Where nothing led to it, there is nothing to
  /// keep, and nothing is written.
  Future<void> _endMovesTo(String localId) async {
    final moves = _db.eventMovesTable;
    final led =
        await (_db.select(moves)
              ..where((t) => t.serverId.equals(localId))
              ..limit(1))
            .getSingleOrNull();
    if (led == null) return;

    await _db
        .into(moves)
        .insertOnConflictUpdate(
          EventMovesTableCompanion.insert(localId: localId, serverId: localId),
        );
  }

  /// Whether [_endMovesTo] recorded that the event [localId] is gone.
  Future<bool> _isEnded(String localId) async =>
      (await _moveOf(localId))?.serverId == localId;

  /// Where `event_moves` says the event [localId] went, or null where it
  /// hasn't moved, or where what took its place is gone. Run inside the
  /// caller's transaction.
  Future<String?> _movedTo(String localId) async {
    final to = (await _moveOf(localId))?.serverId;
    return to == null || await _isEnded(to) ? null : to;
  }

  /// Writes the event [draft] describes, titled [title], and queues its op:
  /// what [create] does with a draft it has checked.
  Future<QueuedEventCreate> _writeCreate(
    EventDraft draft,
    String title, {
    required bool counted,
  }) {
    return _db.transaction(() async {
      // Inside, so the household's move and its local row are read in one
      // state: a reconcile committed between the two reads would leave
      // neither, and the obsolete local id would be sent.
      final householdId = switch (draft.householdId) {
        final id? => await _sendableHousehold(id),
        null => null,
      };
      final now = _clock.nowUtc();
      // The event's id until the reconcile replaces it with the server's,
      // and the create's idempotency key, so minted once, here.
      final localId = cuid();
      // The server's own rules for a new event's status and dates.
      final poll = draft.schedulingMode == EventSchedulingMode.poll;

      await _db.batch((b) {
        // The type and reach the server defaults to where the draft leaves
        // them out.
        b
          ..insert(
            _db.eventsTable,
            EventsTableCompanion.insert(
              id: localId,
              title: title,
              createdById: _userId,
              householdId: Value(householdId),
              description: Value(draft.description),
              location: Value(draft.location),
              url: Value(draft.url),
              type: (draft.type ?? EventType.casualGathering).toWire(),
              reach: (draft.reach ?? Reach.friends).toWire(),
              status: (poll ? EventStatus.planning : EventStatus.scheduled)
                  .toWire(),
              schedulingMode: draft.schedulingMode.toWire(),
              isDirty: const Value(true),
              isLocalOnly: const Value(true),
              createdAt: now,
              updatedAt: now,
            ),
          )
          ..insertAll(_db.eventOccurrencesTable, [
            for (final (index, occurrence) in draft.occurrences.indexed)
              EventOccurrencesTableCompanion.insert(
                id: cuid(),
                eventId: localId,
                label: Value(occurrence.label),
                startDate: Value(occurrence.startDate?.toUtc()),
                endDate: Value(occurrence.endDate?.toUtc()),
                location: Value(occurrence.location),
                status:
                    (poll
                            ? OccurrenceStatus.proposed
                            : OccurrenceStatus.confirmed)
                        .toWire(),
                sortOrder: index,
                confirmedAt: Value(poll ? null : now),
                createdAt: now,
                updatedAt: now,
              ),
          ])
          // The server makes the creator its host, and this row makes the
          // event read as theirs at once, on the overview and in its detail.
          ..insert(
            _db.eventAttendeesTable,
            EventAttendeesTableCompanion.insert(
              id: cuid(),
              eventId: localId,
              userId: Value(_userId),
              status: EventParticipationStatus.attending.toWire(),
              roleName: Value(EventRole.host.toWire()),
              createdAt: now,
              updatedAt: now,
            ),
          )
          ..insert(
            _db.eventAccessTable,
            EventAccessTableCompanion.insert(
              userId: _userId,
              eventId: localId,
              source: eventAccessSourceAttending,
            ),
          );
        _stampGeneration(b, [localId]);
      });

      // If this throws, the writes above roll back.
      final operation = CreateEventOperation(
        localId: localId,
        draft: draft.copyWith(title: title, householdId: householdId),
        counted: counted,
      );
      final entry = await _syncQueue.enqueue(operation);

      final row = await (_db.select(
        _db.eventsTable,
      )..where((t) => t.id.equals(localId))).getSingle();
      return (
        event: _mapEvent(row),
        syncQueueId: entry.id,
        operation: operation,
      );
    });
  }

  /// Throws [ArgumentError] for a draft the server is sure to refuse with a
  /// 400, given [title], its title trimmed. A queued create the server
  /// refuses is parked on its first attempt, so the caller hears of it here
  /// instead.
  static void _checkDraft(EventDraft draft, String title) {
    if (title.isEmpty) {
      throw ArgumentError.value(
        draft.title,
        'draft.title',
        'must not be blank',
      );
    }
    if (draft.schedulingMode == EventSchedulingMode.fixed &&
        draft.occurrences.length > 1) {
      throw ArgumentError.value(
        draft.occurrences.length,
        'draft.occurrences',
        'a Fixed event takes at most one date',
      );
    }
    draft.checkSendable();
  }

  /// The id to send for [householdId]: the server's, where the household was
  /// created on this device and its create has landed since, as when it
  /// lands while the form is open. Either way an id the server has never
  /// heard of would be refused with a 404.
  ///
  /// Throws [ArgumentError] when [householdId] names a household created on
  /// this device that the server has yet to confirm. Run inside the create's
  /// transaction, before its writes.
  Future<String> _sendableHousehold(String householdId) async {
    final moves = _db.householdMovesTable;
    final moved =
        await (_db.selectOnly(moves)
              ..addColumns([moves.serverId])
              ..where(moves.localId.equals(householdId)))
            .getSingleOrNull();
    if (moved != null) return moved.read(moves.serverId)!;

    final t = _db.householdsTable;
    final localOnly = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.id.equals(householdId) & t.isLocalOnly.equals(true));
    if (await localOnly.getSingleOrNull() != null) {
      throw ArgumentError.value(
        householdId,
        'draft.householdId',
        'names a household the server has yet to confirm',
      );
    }
    return householdId;
  }

  @override
  Future<void> reconcileCreatedEvent(
    EventSnapshot server, {
    required String localId,
    required bool deleted,
    String? completedSyncQueueId,
  }) async {
    checkNotDisposed();
    // The answer to the create has arrived: ticketed now (#589).
    final ticket = _tickets.take();
    final serverId = server.event.id;
    // Not where the server kept the local id: a move to itself would have a
    // screen that follows moves follow it forever.
    final moved = !deleted && serverId != localId;

    await _ticketedTransaction(ticket, () async {
      // Settled already, by a hydrate or an earlier answer, in this tab or
      // another: what is cached now may be newer than this answer, such as an
      // edit or a delete made since (#599). A deletion is news whenever it
      // comes.
      if (moved && await _hasMoved(localId, to: serverId)) {
        if (completedSyncQueueId != null) {
          await _syncQueue.markCompleted(completedSyncQueueId);
        }
        return;
      }

      // 1. The create closes first, even where the server kept the local
      //    event's id: a read writes nothing of an event the queue owns, so
      //    the server's copy could not be written over it.
      await _closeCreate(
        localId: localId,
        serverId: deleted ? null : serverId,
        completedSyncQueueId: completedSyncQueueId,
      );

      // 2. The server's copy, by a read's rules: a copy a hydrate cached
      //    first is written over, and a replay's empty roster or missing
      //    policy says what it says there. A deleted event's copy goes
      //    instead.
      if (deleted) {
        await _deleteServerCopy(serverId);
        // Deleted for everyone, so a page or a detail read sent before this
        // answer must not bring it back (#589). Not one the queue still owns.
        if ((await _queueOwnedIds([serverId])).isEmpty) {
          _recordRemoval(serverId, ticket);
        }
      } else {
        final roster = server.attendees;
        // Attended, unless the roster leaves the creator off: a repeat
        // answers as they may read the event now, which may be after they
        // left it, or lost read on it. Kept apart from the attended events,
        // as a read's, it still answers a screen following the move.
        final attends =
            roster == null || roster.any((a) => a.userId == _userId);
        await _writeSnapshots(
          [
            if (roster == null)
              server
            else
              server.copyWith(attendees: await _keepCachedNames(roster)),
          ],
          attends ? EventAccessSource.attending : EventAccessSource.read,
          ticket,
          allParts: true,
        );
        // A hydrate may have cached it as attended before they left. The
        // repeat is the newer news, and takes that attendance back as the
        // next purge would.
        if (!attends) {
          await (_db.delete(_db.eventAccessTable)..where(
                (t) =>
                    t.userId.equals(_userId) &
                    t.eventId.equals(serverId) &
                    t.source.equals(eventAccessSourceAttending),
              ))
              .go();
        }
      }
    });
    // So a caller here can ask at once, without waiting on an emission to
    // read the move back.
    if (moved) _moves[localId] = serverId;
    if (deleted) _moves.removeWhere((_, to) => to == localId);
  }

  /// Whether `event_moves` records that the event [localId] went to [to].
  /// The table and not [_moves], which may not have read another tab's move
  /// yet.
  Future<bool> _hasMoved(String localId, {required String to}) async =>
      await (_db.select(_db.eventMovesTable)..where(
            (t) => t.localId.equals(localId) & t.serverId.equals(to),
          ))
          .getSingleOrNull() !=
      null;

  /// Ends the create of the local event [localId], which the server holds as
  /// [serverId], or deleted since where that is null: the steps
  /// [reconcileCreatedEvent] and a hydrate share (#599).
  ///
  /// The local event goes, where it went is recorded, and the queued op
  /// closes, when the caller knows which it was. Run inside the transaction
  /// that writes the server's copy, so no reader finds one without the other,
  /// in this tab or another. The caller records the move in [_moves] once it
  /// has committed. A later close onto another server id replaces the move.
  /// Where the server deleted the event, the moves that led to it end too.
  Future<void> _closeCreate({
    required String localId,
    required String? serverId,
    String? completedSyncQueueId,
  }) async {
    await _deleteLocalOnly(localId);
    if (serverId == null) await _endMovesTo(localId);
    if (serverId != null && serverId != localId) {
      await _db
          .into(_db.eventMovesTable)
          .insertOnConflictUpdate(
            EventMovesTableCompanion.insert(
              localId: localId,
              serverId: serverId,
            ),
          );
    }
    if (completedSyncQueueId != null) {
      await _syncQueue.markCompleted(completedSyncQueueId);
    }
  }

  @override
  String? reconciledEventId(String localId) => _moves[localId];

  @override
  Future<bool> discardQueuedOp(String syncQueueId) async {
    checkNotDisposed();
    final discarded = await _db.transaction(() async {
      final discarded = await _discardStuckCreate(syncQueueId);
      if (discarded?.localId case final localId?) {
        await _endMovesTo(localId);
      }
      return discarded;
    });
    if (discarded?.localId case final localId?) {
      _moves.removeWhere((_, to) => to == localId);
    }
    return discarded != null;
  }

  /// Deletes the stuck create [syncQueueId] names, with its local event, and
  /// answers that event's id, or a null one where the payload names none.
  /// Null, with nothing written, for an entry that isn't there or isn't
  /// stuck, or that is stuck for no refusal where [refusedOnly]. Run inside
  /// the caller's transaction.
  Future<({String? localId})?> _discardStuckCreate(
    String syncQueueId, {
    bool refusedOnly = false,
  }) async {
    final read = await readQueuedDiscard(
      _syncQueue,
      syncQueueId,
      owns: (op) => op is CreateEventOperation,
      refusal:
          'names a collection or household op; their own repositories '
          'discard those',
    );
    if (read == null) return null;
    final (:entry, operation: op) = read;

    final localId = switch (op) {
      CreateEventOperation(:final localId) => localId,
      // A create a newer build queued, with a name this one can't read,
      // still names its local event, which nothing else would remove: no
      // read, purge or reconcile touches a local-only event. Anything else
      // that won't decode left nothing here to undo.
      _ => CreateEventOperation.localIdOf(entry.payload),
    };
    // Checked in the statement that deletes it: a create another tab
    // retried since may be on its way to the server, or there already.
    final discarded = refusedOnly
        ? await _syncQueue.discardRefused(entry.id)
        : await _syncQueue.discardStuck(entry.id);
    if (!discarded) return null;

    if (localId != null) await _deleteLocalOnly(localId);
    return (localId: localId);
  }

  /// Deletes the event [localId] with its occurrences, roster, policy, its
  /// dates' rules and every user's access to it, while it is `isLocalOnly`:
  /// an event [create] wrote that the server has not confirmed. Anything
  /// else cached under that id stays. Run inside the caller's transaction.
  Future<void> _deleteLocalOnly(String localId) async {
    final t = _db.eventsTable;
    final localOnly = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.id.equals(localId) & t.isLocalOnly.equals(true));
    await (_db.delete(
      _db.eventAccessTable,
    )..where((a) => a.eventId.isInQuery(localOnly))).go();
    await deleteUnreachableEvents(_db, {localId});
  }

  /// Deletes the cached event [id] with its occurrences, roster, policy, its
  /// dates' rules and every user's access to it, unless the sync queue owns
  /// it: an event the server says it deleted, which no user's read survives.
  /// Run inside the caller's transaction.
  Future<void> _deleteServerCopy(String id) async {
    if ((await _queueOwnedIds([id])).isNotEmpty) return;
    await (_db.delete(
      _db.eventAccessTable,
    )..where((a) => a.eventId.equals(id))).go();
    await deleteUnreachableEvents(_db, {id});
  }

  /// [roster], a create's answer, with each account's name and avatar taken
  /// from the row cached for the same attendee, where one is. Run inside the
  /// reconcile's transaction.
  ///
  /// The answer embeds each attendee's role and not their user, so every
  /// name in it is null. Written as it is, it would blank a named roster a
  /// hydrate or detail read cached under the server's id first, as one does
  /// while a create's lost answer waits on its retry. A name belongs to the
  /// account, which the create doesn't change.
  Future<List<EventAttendee>> _keepCachedNames(
    List<EventAttendee> roster,
  ) async {
    final ids = [
      for (final a in roster)
        if (a.userId != null && a.username == null) a.id,
    ];
    if (ids.isEmpty) return roster;
    final cached = {
      for (final row in await (_db.select(
        _db.eventAttendeesTable,
      )..where((t) => t.id.isIn(ids))).get())
        row.id: row,
    };
    return [
      for (final a in roster)
        switch (cached[a.id]) {
          final row? when row.userId == a.userId && a.username == null =>
            a.copyWith(
              username: row.username,
              displayName: row.displayName,
              avatarUrl: row.avatarUrl,
            ),
          _ => a,
        },
    ];
  }

  // ── Purge ──────────────────────────────────────────────────────────────

  @override
  Future<Map<String, int>> purgeableAttendance() async {
    checkNotDisposed();
    return _purgeableAttendance();
  }

  @override
  Future<Set<String>> purgeAttendanceAbsentFrom(
    Set<String> snapshotIds, {
    required Map<String, int> purgeable,
    required int ticket,
    DateTime? newerThan,
  }) async {
    checkNotDisposed();
    return _ticketedTransaction(ticket, () async {
      // Read again here: [purgeable] predates the snapshot, and an event in
      // it may have been edited since, which hands it to the queue, or
      // written again from a newer read than the snapshot.
      final current = await _purgeableAttendance(newerThan: newerThan);
      final purged = {
        for (final MapEntry(key: id, value: generation) in current.entries)
          if (purgeable[id] == generation && !snapshotIds.contains(id)) id,
      };
      if (purged.isEmpty) return const <String>{};

      // The page's answer for the user's attendance, at its ticket (#589). A
      // copy read before the page writes neither the answer nor the roster
      // of these events: the purge takes the user's row off the roster and
      // hides the rest, and an older roster would put back both. The details
      // stay open to it, as the page says nothing of them.
      for (final id in purged) {
        _partTickets
          ..wrote(_part(id, _EventCachePart.answer), ticket)
          ..wrote(_part(id, _EventCachePart.roster), ticket);
      }

      // This user's attendance only. The list speaks for nobody else's, nor
      // for what this user may read by id.
      await (_db.delete(_db.eventAccessTable)..where(
            (t) =>
                t.userId.equals(_userId) &
                t.source.equals(eventAccessSourceAttending) &
                t.eventId.isIn(purged),
          ))
          .go();

      // And their own place on those rosters. The list holds every event
      // they have an attendee row in that no host has removed, so one it
      // leaves out is one they no longer attend. Kept, where a `read` row
      // still lets them read the event, their old row would answer with
      // their role and RSVP, and pass the roster rule. Everyone else's rows
      // stay.
      //
      // And the flag on their `read` row (#567). It can't tell whether the
      // server showed them the roster because they attended, and this purge
      // is the server saying they no longer do, so the cache fails closed on
      // other people's names. The detail screen reads on open, so a user the
      // server still shows it, such as a household member, gets it back from
      // that read. The household purge leaves the flag: a household's list
      // says nothing of the roster.
      await (_db.update(_db.eventAccessTable)..where(
            (t) =>
                t.userId.equals(_userId) &
                t.source.equals(eventAccessSourceRead) &
                t.eventId.isIn(purged),
          ))
          .write(const EventAccessTableCompanion(rosterShown: Value(false)));
      // And the answer on their `household` rows, which the household's
      // list goes on showing them: the list holds every event they answered,
      // so they have no answer on these now. The row stays, as the household
      // still lists the event (#503).
      await (_db.update(_db.eventAccessTable)..where(
            (t) =>
                t.userId.equals(_userId) &
                t.source.equals(eventAccessSourceHousehold) &
                t.eventId.isIn(purged),
          ))
          .write(_answerToCompanion(null));
      // No longer an attendee, they have no standing in the chat on the rows
      // left, `read` ones included (#1439).
      await (_db.update(_db.eventAccessTable)..where(
            (t) => t.userId.equals(_userId) & t.eventId.isIn(purged),
          ))
          .write(_standingToCompanion(null));
      await (_db.delete(
        _db.eventAttendeesTable,
      )..where((t) => t.userId.equals(_userId) & t.eventId.isIn(purged))).go();

      await deleteUnreachableEvents(_db, purged);
      return purged;
    });
  }

  @override
  Future<Map<String, int>> purgeableHouseholdEvents(String householdId) async {
    checkNotDisposed();
    return _purgeableHousehold(householdId);
  }

  @override
  Future<Set<String>> purgeHouseholdEventsAbsentFrom(
    String householdId,
    Set<String> snapshotIds, {
    required Map<String, int> purgeable,
  }) async {
    checkNotDisposed();
    return _db.transaction(() async {
      // Read again, as the attendance purge does: an event in [purgeable] may
      // have been edited or written again since.
      final current = await _purgeableHousehold(householdId);
      final purged = {
        for (final MapEntry(key: id, value: generation) in current.entries)
          if (purgeable[id] == generation && !snapshotIds.contains(id)) id,
      };
      if (purged.isEmpty) return const <String>{};

      // This user's `household` row alone. The household list says nothing
      // of their attendance, so their roster row, and their `attending` and
      // `read` access, stay.
      await (_db.delete(_db.eventAccessTable)..where(
            (t) =>
                t.userId.equals(_userId) &
                t.source.equals(eventAccessSourceHousehold) &
                t.eventId.isIn(purged),
          ))
          .go();

      // Their answer went with that row where they have no `attending` one,
      // and their standing in the chat goes too. Where they have one, they
      // attend still, and it stays (#1439).
      await (_db.update(_db.eventAccessTable)..where(
            (t) =>
                t.userId.equals(_userId) &
                t.eventId.isIn(purged) &
                t.eventId.isNotInQuery(
                  _accessedEventIds(eventAccessSourceAttending),
                ),
          ))
          .write(_standingToCompanion(null));

      await deleteUnreachableEvents(_db, purged);
      return purged;
    });
  }

  @override
  Future<int?> lastWrite(String id) async {
    checkNotDisposed();
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.generation])
      ..where(t.id.equals(id) & _readableEvent(t));
    return (await query.getSingleOrNull())?.read(t.generation);
  }

  @override
  Future<bool> forgetEvent(
    String id, {
    required int? lastWrite,
    required int ticket,
  }) async {
    checkNotDisposed();
    return _db.transaction(() async {
      // Only an event this user can read, and not one the sync queue owns.
      // A local-only event is one the server has never heard of, so a 404
      // for its id says nothing about it, and a dirty one carries an edit
      // the queue has yet to send (#298's rule for households).
      final event = await (_db.select(
        _db.eventsTable,
      )..where((t) => t.id.equals(id) & _readableEvent(t))).getSingleOrNull();
      if (event == null) {
        // Nothing to remove: nothing was cached for this user when the read
        // went out, or something removed it since, as another read's 404 or
        // a purge. The 404 is kept all the same, so a 200 read before it
        // can't cache the event, nor one read between an earlier 404 and
        // this one bring it back (#589).
        _recordRemoval(id, ticket);
        return false;
      }
      if (event.isDirty || event.isLocalOnly) return false;
      // Written since the read went out: cached since, with no mark, or with
      // a new generation. That may be newer news than the 404, and the event
      // is left alone, unless the write was a copy read before the 404's
      // request that landed while it was out, which is older news (#589).
      final writtenSince = lastWrite == null || event.generation != lastWrite;
      if (writtenSince &&
          !_onlyOlderCopiesSince(
            id,
            event.generation,
            ticket,
            lastWrite: lastWrite,
          )) {
        return false;
      }

      // Every source, where the purge removes `attending` alone. The list
      // speaks for a user's attendance and nothing else, but an event the
      // server refuses this user by id is closed to them by any of the three
      // routes.
      // Theirs only: another user's access stays, and the event with it.
      await (_db.delete(
        _db.eventAccessTable,
      )..where((t) => t.userId.equals(_userId) & t.eventId.equals(id))).go();

      // And their own place on the roster, for the reason the purge gives:
      // kept, it would still answer with their old role and RSVP and pass
      // the roster rule for whoever reads the event next. Everyone else's
      // rows stay.
      await (_db.delete(
        _db.eventAttendeesTable,
      )..where((t) => t.userId.equals(_userId) & t.eventId.equals(id))).go();

      await deleteUnreachableEvents(_db, {id});
      // Kept for the session, at the ticket of the read that was refused: a
      // copy read before it, landing later, does not bring the event back
      // (#589). Only now that it forgot: one the generation check refused
      // leaves the cache as it is, and so leaves later copies alone.
      _recordRemoval(id, ticket);
      return true;
    });
  }

  @override
  Future<bool> removeDeletedEvent(String id) async {
    checkNotDisposed();
    // The delete's answer has arrived: ticketed now (#589).
    final ticket = _tickets.take();
    return _db.transaction(() async {
      // Any user's copy, and with no mark: the server deleted the event for
      // everyone, so it needn't be one this user can read, and nothing
      // written since can say otherwise. The queue still keeps what it
      // owns: a delete never reaches a local-only event, and a dirty one
      // carries an edit the queue has yet to send.
      final cached = await (_db.select(
        _db.eventsTable,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (cached == null) {
        // Nothing to delete, but a read sent before the delete may still be
        // out, as on a first open from a link. The delete is kept all the
        // same, so its 200 can't cache the event (#589).
        _recordRemoval(id, ticket);
        return false;
      }
      if (cached.isDirty || cached.isLocalOnly) return false;

      await _deleteServerCopy(id);
      // Kept for the session, so a page or a detail read sent before the
      // delete does not bring the event back (#589).
      _recordRemoval(id, ticket);
      return true;
    });
  }

  @override
  Future<bool> cacheOccurrence(EventOccurrence occurrence) async {
    checkNotDisposed();
    final eventId = occurrence.eventId;
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      // The event row and the queue's mark are checked inside the
      // transaction, which starts after the lock, so they hold for the write.
      if (!await _isCachedAndServerOwned(eventId)) return false;
      if (!_admitsWriteAnswer(eventId, ticket, [_EventCachePart.details])) {
        return false;
      }

      // A date new to the cache arrives without its rules, which the answer
      // carries and this client doesn't read, so the cached rules no longer
      // cover every date (#1009).
      final uncovered = await _gainingUncoveredDates({
        eventId: [occurrence],
      });
      await _db
          .into(_db.eventOccurrencesTable)
          .insertOnConflictUpdate(_occurrenceToCompanion(occurrence));
      if (uncovered.isNotEmpty) {
        await (_db.update(
          _db.eventPoliciesTable,
        )..where((t) => t.eventId.equals(eventId))).write(
          const EventPoliciesTableCompanion(
            occurrencePoliciesRead: Value(false),
          ),
        );
      }
      await _stampOwn([eventId], ticket);
      return true;
    });
  }

  @override
  Future<bool> cacheAttendee(EventAttendee attendee) async {
    checkNotDisposed();
    final eventId = attendee.eventId;
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    final own = attendee.userId == _userId;
    return _ticketedTransaction(ticket, () async {
      if (!await _isCachedAndServerOwned(eventId)) return false;
      // The roster, and the user's answer when the row is theirs. Each is
      // left as it is where a copy read after this answer got there first,
      // and ticketed only once it has written a row (#589).
      final writes = _admitsWrite(eventId, ticket, [
        _EventCachePart.roster,
        if (own) _EventCachePart.answer,
      ]);

      // The roster row with this id, where one is cached. An RSVP answers
      // for a row the server has, but a roster this client never read has no
      // row to replace, and one row alone would read as a roster of one.
      final rosterRows = !writes.contains(_EventCachePart.roster)
          ? 0
          : await (_db.update(_db.eventAttendeesTable)..where(
                  (t) => t.id.equals(attendee.id) & t.eventId.equals(eventId),
                ))
                .write(
                  _attendeeToCompanion(attendee).copyWith(
                    id: const Value.absent(),
                    eventId: const Value.absent(),
                  ),
                );

      final answerRows = !writes.contains(_EventCachePart.answer)
          ? 0
          : await _writeOwnAnswer(attendee);
      if (rosterRows > 0) {
        _partTickets.wrote(_part(eventId, _EventCachePart.roster), ticket);
      }
      // The user's own roster row is a copy of their answer too, so it
      // tickets the answer where no access row took it, as for an event they
      // read from a link and have no list row for.
      if (answerRows > 0 || (own && rosterRows > 0)) {
        _partTickets.wrote(_part(eventId, _EventCachePart.answer), ticket);
      }

      if (rosterRows == 0 && answerRows == 0) return false;
      await _stampOwn([eventId], ticket);
      return true;
    });
  }

  @override
  Future<bool> removeCachedAttendee({
    required String eventId,
    required String attendeeId,
  }) async {
    checkNotDisposed();
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      if (!await _isCachedAndServerOwned(eventId)) return false;
      if (_removals.isRemoved(eventId)) return false;

      // The row's user, to know whether it is the user's own answer that
      // goes with it. A roster this client never read has no row to find.
      final attendees = _db.eventAttendeesTable;
      final user =
          await (_db.selectOnly(attendees)
                ..addColumns([attendees.userId])
                ..where(
                  attendees.id.equals(attendeeId) &
                      attendees.eventId.equals(eventId),
                ))
              .getSingleOrNull();
      final own = user?.read(attendees.userId) == _userId;
      final writes = _admitsWrite(eventId, ticket, [
        _EventCachePart.roster,
        if (own) _EventCachePart.answer,
      ]);
      if (!writes.contains(_EventCachePart.roster)) return false;

      final removed =
          await (_db.delete(_db.eventAttendeesTable)..where(
                (t) => t.id.equals(attendeeId) & t.eventId.equals(eventId),
              ))
              .go();
      if (removed == 0) {
        // The row is gone already, as a purge takes the user's own, but the
        // server's answer still says it went. Where a roster is cached, a
        // detail read sent before this answer is older than it, and would
        // put the row back, so the roster is ticketed all the same. Where
        // none is, there is nothing to keep, and an older roster is better
        // than none (#589).
        if (await _hasCachedRoster(eventId)) {
          _partTickets.wrote(_part(eventId, _EventCachePart.roster), ticket);
        }
        return false;
      }
      // Ticketed once it removed a row (#589).
      _partTickets.wrote(_part(eventId, _EventCachePart.roster), ticket);
      if (writes.contains(_EventCachePart.answer)) {
        _partTickets.wrote(_part(eventId, _EventCachePart.answer), ticket);
      }

      await _stampOwn([eventId], ticket);
      return true;
    });
  }

  @override
  Future<bool> cacheEventRow(Event event) async {
    checkNotDisposed();
    final id = event.id;
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      // Checked inside the transaction, which starts after the lock, so the
      // guards hold for the write.
      if (!await _isCachedAndServerOwned(id)) return false;
      if (!_admitsWriteAnswer(id, ticket, [_EventCachePart.details])) {
        return false;
      }

      // The companion leaves the two sync flags absent, so they stay as they
      // are, and it touches no child table.
      await (_db.update(
        _db.eventsTable,
      )..where((t) => t.id.equals(id))).write(_eventToCompanion(event));
      await _cancelDates(event);
      await _stampOwn([id], ticket);
      return true;
    });
  }

  /// Applies a cancelled [event] to its cached dates, as the server's cancel
  /// does (#724): a Confirmed date is cancelled with the event's reason and
  /// time, and ended if it was live, and a Proposed one is declined. Any other
  /// date stays as it is.
  ///
  /// Safe for any row with a `cancelledAt`, whichever write it answers: the
  /// server holds no Confirmed or Proposed date under a cancelled event. The
  /// dates belong to the part `cacheEventRow` tickets,
  /// [_EventCachePart.details]. Their `updatedAt` stays, since the row doesn't
  /// carry the server's.
  Future<void> _cancelDates(Event event) async {
    final cancelledAt = event.cancelledAt;
    if (cancelledAt == null) return;
    final dates = _db.eventOccurrencesTable;

    await (_db.update(dates)..where(
          (t) =>
              t.eventId.equals(event.id) &
              t.status.equals(OccurrenceStatus.proposed.toWire()),
        ))
        .write(
          EventOccurrencesTableCompanion(
            status: Value(OccurrenceStatus.declined.toWire()),
            declinedAt: Value(cancelledAt),
          ),
        );

    final confirmed =
        await (_db.select(dates)..where(
              (t) =>
                  t.eventId.equals(event.id) &
                  t.status.equals(OccurrenceStatus.confirmed.toWire()),
            ))
            .get();
    for (final row in confirmed) {
      final live =
          OccurrenceLiveState.fromWire(row.liveState) ==
          OccurrenceLiveState.live;
      final endsAt = row.endsAt;
      // One that ended on its own before the cancel keeps that end.
      final endedAt = endsAt != null && endsAt.isBefore(cancelledAt)
          ? endsAt
          : cancelledAt;
      await (_db.update(dates)..where((t) => t.id.equals(row.id))).write(
        EventOccurrencesTableCompanion(
          status: Value(OccurrenceStatus.cancelled.toWire()),
          cancelledAt: Value(cancelledAt),
          cancelReason: Value(event.cancelReason),
          liveState: live
              ? Value(OccurrenceLiveState.ended.cacheName)
              : const Value.absent(),
          endsAt: live ? Value(endedAt) : const Value.absent(),
        ),
      );
    }
  }

  @override
  Future<bool> cacheEventPolicy(EventPolicy policy) async {
    checkNotDisposed();
    final id = policy.eventId;
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      // Checked inside the transaction, which starts after the lock, so the
      // guards hold for the write.
      if (!await _isCachedAndServerOwned(id)) return false;
      // The answer carries the whole policy, its rule lists too, so it is
      // written only where both parts admit it, and recorded only then
      // (#1359).
      const parts = [_EventCachePart.details, _EventCachePart.rules];
      if (_admitsWrite(id, ticket, parts).length < parts.length) return false;

      await _db
          .into(_db.eventPoliciesTable)
          .insertOnConflictUpdate(_policyToCompanion(policy));
      for (final part in parts) {
        _partTickets.wrote(_part(id, part), ticket);
      }
      await _stampOwn([id], ticket);
      return true;
    });
  }

  @override
  Future<bool> cacheOccurrencePolicy({
    required String eventId,
    required EventOccurrencePolicy policy,
  }) async {
    checkNotDisposed();
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      // Checked inside the transaction, which starts after the lock, so the
      // guards hold for the write.
      if (!await _isCachedAndServerOwned(eventId)) return false;

      final dates = _db.selectOnly(_db.eventOccurrencesTable)
        ..addColumns([_db.eventOccurrencesTable.id])
        ..where(
          _db.eventOccurrencesTable.id.equals(policy.occurrenceId) &
              _db.eventOccurrencesTable.eventId.equals(eventId),
        );
      if (await dates.getSingleOrNull() == null) return false;
      if (!_admitsWriteAnswer(eventId, ticket, [_EventCachePart.rules])) {
        return false;
      }

      // The date's row alone: the policy row's `occurrence_policies_read`
      // stays as it is, since this answer says nothing of the other dates.
      await _db
          .into(_db.eventOccurrencePoliciesTable)
          .insertOnConflictUpdate(
            _occurrencePolicyToCompanion(policy, eventId: eventId),
          );
      await _stampOwn([eventId], ticket);
      return true;
    });
  }

  @override
  Future<bool> removeCachedOccurrence({
    required String eventId,
    required String occurrenceId,
  }) async {
    checkNotDisposed();
    // A write's answer: ticketed now, when it has arrived (#589).
    final ticket = _tickets.take();
    return _ticketedTransaction(ticket, () async {
      if (!await _isCachedAndServerOwned(eventId)) return false;
      if (!_admitsWriteAnswer(eventId, ticket, [_EventCachePart.details])) {
        return false;
      }

      final removed =
          await (_db.delete(_db.eventOccurrencesTable)..where(
                (t) => t.id.equals(occurrenceId) & t.eventId.equals(eventId),
              ))
              .go();
      if (removed == 0) return false;
      // And the date's own rules, which the server deletes with it (#1009).
      await (_db.delete(_db.eventOccurrencePoliciesTable)..where(
            (t) =>
                t.occurrenceId.equals(occurrenceId) & t.eventId.equals(eventId),
          ))
          .go();

      await _stampOwn([eventId], ticket);
      return true;
    });
  }

  /// The [parts] of [eventId] that a write's answer taken at [ticket] may
  /// write, and records them at it (#589): none while the event is held as
  /// removed, and not a part a copy read after [ticket] has written. A write
  /// answer never clears a removal, whose ticket it would otherwise pass: only
  /// a read taken after it, or the answer that settles its create, brings the
  /// event back. Run inside the transaction that writes, after the queue-owned
  /// check.
  Set<_EventCachePart> _admittedWriteParts(
    String eventId,
    int ticket,
    Iterable<_EventCachePart> parts,
  ) {
    if (_removals.isRemoved(eventId)) return const {};
    return {
      for (final part in parts)
        if (_partTickets.wrote(_part(eventId, part), ticket)) part,
    };
  }

  /// The [parts] of [eventId] that a write's answer taken at [ticket] may
  /// write, as [_admittedWriteParts] says, without recording them. The writer
  /// records each at [ticket] once it has written a row of it (#589).
  Set<_EventCachePart> _admitsWrite(
    String eventId,
    int ticket,
    Iterable<_EventCachePart> parts,
  ) {
    if (_removals.isRemoved(eventId)) return const {};
    return {
      for (final part in parts)
        if (_partTickets.admits(_part(eventId, part), ticket)) part,
    };
  }

  /// Whether a write's answer taken at [ticket] may write every one of
  /// [parts] of [eventId]. See [_admittedWriteParts].
  bool _admitsWriteAnswer(
    String eventId,
    int ticket,
    List<_EventCachePart> parts,
  ) => _admittedWriteParts(eventId, ticket, parts).length == parts.length;

  /// Whether any roster row of [eventId] is cached. Run inside the
  /// transaction that writes.
  Future<bool> _hasCachedRoster(String eventId) async {
    final t = _db.eventAttendeesTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.eventId.equals(eventId))
      ..limit(1);
    return await query.getSingleOrNull() != null;
  }

  /// Whether [eventId] is cached, by any user's read, and the server's to
  /// write: neither `isDirty` nor `isLocalOnly`. Run inside the transaction
  /// that writes. One query, which on web is one message to the worker.
  Future<bool> _isCachedAndServerOwned(String eventId) async {
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.id.equals(eventId) & t.isDirty.not() & t.isLocalOnly.not());
    return await query.getSingleOrNull() != null;
  }

  /// Writes [attendee]'s answer onto the user's `attending` and `household`
  /// rows for its event, which the lists read first (#667, #503): only where
  /// [attendee] is the user's own row, and only where the rows exist.
  /// Answers how many rows it wrote. Run inside the transaction that writes
  /// the roster row.
  Future<int> _writeOwnAnswer(EventAttendee attendee) async {
    if (attendee.userId != _userId) return 0;
    return (_db.update(_db.eventAccessTable)..where(
          (t) =>
              t.eventId.equals(attendee.eventId) &
              t.userId.equals(_userId) &
              t.source.isIn(_answerSources),
        ))
        .write(_answerToCompanion(EventAttendance.fromAttendee(attendee)));
  }

  /// The events the cache says this user attends, less any carrying local
  /// changes, and only those created strictly after [newerThan] when it is
  /// given, each with its `generation`.
  ///
  /// It says so by any copy of their attendance: their `attending` access, an
  /// answer on their `household` row, or their own row on the roster of an
  /// event they can read. The last two can be there alone, on an event the
  /// attending list has yet to write, as after a failed hydrate, and would
  /// outlast an attendance the list no longer holds (#780).
  ///
  /// An event that is `isDirty` or `isLocalOnly` belongs to the sync queue
  /// until the server acknowledges it, so no purge takes it, as #298 has it
  /// for households.
  ///
  /// [newerThan] is compared as an instant, through `JULIANDAY`, since as
  /// ISO-8601 text `…00.345Z` sorts after `…00.345001Z` (#441). An event at
  /// the same millisecond is left out on purpose: the server breaks that tie
  /// by id, in a collation SQLite's text order doesn't match, so this device
  /// can't tell which side of a page boundary it fell on.
  Future<Map<String, int>> _purgeableAttendance({DateTime? newerThan}) async {
    final t = _db.eventsTable;
    final access = _db.eventAccessTable;
    final answeredOnHousehold = _db.selectOnly(access)
      ..addColumns([access.eventId])
      ..where(
        access.userId.equals(_userId) &
            access.source.equals(eventAccessSourceHousehold) &
            access.attendanceStatus.isNotNull(),
      );
    final roster = _db.eventAttendeesTable;
    final onRoster = _db.selectOnly(roster)
      ..addColumns([roster.eventId])
      ..where(roster.userId.equals(_userId));
    var purgeable =
        (t.id.isInQuery(_accessedEventIds(eventAccessSourceAttending)) |
            t.id.isInQuery(answeredOnHousehold) |
            (t.id.isInQuery(onRoster) & _readableEvent(t))) &
        t.isDirty.equals(false) &
        t.isLocalOnly.equals(false);
    if (newerThan != null) {
      purgeable =
          purgeable &
          t.createdAt.julianday.isBiggerThan(
            Variable<DateTime>(newerThan).julianday,
          );
    }
    final query = _db.selectOnly(t)
      ..addColumns([t.id, t.generation])
      ..where(purgeable);
    return {
      for (final row in await query.get())
        row.read(t.id)!: row.read(t.generation)!,
    };
  }

  /// The events this user has `household` access to whose household is
  /// [householdId], less any carrying local changes, each with its
  /// `generation`. There is no window: the household purge runs only when
  /// page 1 is the whole list (#503).
  Future<Map<String, int>> _purgeableHousehold(String householdId) async {
    final t = _db.eventsTable;
    final query = _db.selectOnly(t)
      ..addColumns([t.id, t.generation])
      ..where(
        t.id.isInQuery(_accessedEventIds(eventAccessSourceHousehold)) &
            t.householdId.equals(householdId) &
            t.isDirty.equals(false) &
            t.isLocalOnly.equals(false),
      );
    return {
      for (final row in await query.get())
        row.read(t.id)!: row.read(t.generation)!,
    };
  }

  // ── Reads ──────────────────────────────────────────────────────────────

  /// The ids of the events this user has an access row for, from [source]
  /// alone when one is given.
  JoinedSelectStatement<$EventAccessTableTable, EventAccessTableData>
  _accessedEventIds([String? source]) {
    final access = _db.eventAccessTable;
    var mine = access.userId.equals(_userId);
    if (source != null) mine = mine & access.source.equals(source);
    return _db.selectOnly(access)
      ..addColumns([access.eventId])
      ..where(mine);
  }

  /// Whether every event read may return the `events` row [t]: one the
  /// server sent this user, through the list, a detail read or a household's
  /// list. Rows cached only for other users are hidden, because the server
  /// never sent them to this one.
  Expression<bool> _readableEvent($EventsTableTable t) =>
      t.id.isInQuery(_accessedEventIds());

  /// Whether a roster read may return the `event_attendees` row [t]: one on
  /// a roster that names this user, or on one this user's own detail read was
  /// shown (#567).
  ///
  /// The rows are shared by every user signed in to this server on this
  /// device, and they hold other people's names and notes. The server shows
  /// a roster to the event's attendees, to its household's members and to
  /// staff, and an empty one to anyone else who may read the event
  /// (backend#560). So the gate answers from what the server sent this user,
  /// not from a copy of its role table: the user's row on the roster, or the
  /// `roster_shown` flag on their `read` row, which their detail read sets
  /// when it carried a roster and clears when it carried none. Everyone else
  /// reads it empty, as the server's empty roster reads. The flag follows a
  /// role change the next time the detail is read.
  Expression<bool> _readableAttendee($EventAttendeesTableTable t) {
    final me = _db.alias(_db.eventAttendeesTable, 'me');
    final shown = _db.alias(_db.eventAccessTable, 'shown');
    return t.eventId.isInQuery(
          _db.selectOnly(me)
            ..addColumns([me.eventId])
            ..where(me.userId.equals(_userId)),
        ) |
        t.eventId.isInQuery(
          _db.selectOnly(shown)
            ..addColumns([shown.eventId])
            ..where(
              shown.userId.equals(_userId) &
                  shown.source.equals(eventAccessSourceRead) &
                  shown.rosterShown,
            ),
        );
  }

  @override
  Future<EventSnapshot?> getEvent(String id) async {
    checkNotDisposed();
    // One transaction, so a write landing between these reads can't pair an
    // event from one snapshot with occurrences or a roster from another.
    return _db.transaction(() => _readSnapshot(id));
  }

  /// [getEvent]'s reads, for the caller's transaction: they are several
  /// queries, and only one transaction keeps them to one state of the cache.
  Future<EventSnapshot?> _readSnapshot(String id) async {
    final event = await (_db.select(
      _db.eventsTable,
    )..where((t) => t.id.equals(id) & _readableEvent(t))).getSingleOrNull();
    if (event == null) return null;

    // The detail read's order. `createdAt` is compared as an instant, as
    // [_purgeableAttendance] explains.
    final occurrences =
        await (_db.select(_db.eventOccurrencesTable)
              ..where((t) => t.eventId.equals(id))
              ..orderBy([
                (t) => OrderingTerm.asc(t.sortOrder),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    final attendees =
        await (_db.select(_db.eventAttendeesTable)
              ..where((t) => t.eventId.equals(id) & _readableAttendee(t))
              ..orderBy([
                (t) => OrderingTerm.asc(t.createdAt.julianday),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    final policy = await (_db.select(
      _db.eventPoliciesTable,
    )..where((t) => t.eventId.equals(id))).getSingleOrNull();
    // Null, not none, until a read has carried the dates' rules (#1009). The
    // policy row says whether one has: its lists can't, since a create's
    // answer and a policy edit's carry them without the rules.
    final dateRules = policy?.occurrencePoliciesRead ?? false
        ? await _readDateRules(id)
        : null;

    // The snapshot's three states: the roster for a user it names or one
    // whose own detail read was shown it (#567), empty for anyone else and
    // for one whose own detail read withheld it (#585), and null where no
    // read has said, or where what one said is older than the user's place
    // on the event.
    final List<EventAttendee>? roster;
    if (attendees.isNotEmpty) {
      roster = attendees.map(_mapAttendee).toList();
    } else {
      final hidden = await _hasRoster(id) || await _rosterWithheld(id);
      roster = hidden && !await _attends(id) ? const [] : null;
    }

    return EventSnapshot(
      event: _mapEvent(event),
      occurrences: occurrences.map(_mapOccurrence).toList(),
      policy: policy == null ? null : _mapPolicy(policy),
      attendees: roster,
      occurrencePolicies: dateRules,
    );
  }

  /// The cached rules of [eventId]'s dates, in the dates' order, `sortOrder`
  /// then id, as the detail read serves them (#1009).
  ///
  /// Joined to the dates, so a rules row whose date is no longer cached is
  /// left out: the table has no key to `event_occurrences`, and a list read
  /// that drops a date the server deleted leaves its rules row until the
  /// next detail read replaces them.
  Future<List<EventOccurrencePolicy>> _readDateRules(String eventId) async {
    final rules = _db.eventOccurrencePoliciesTable;
    final dates = _db.eventOccurrencesTable;
    final query =
        _db.select(rules).join([
            innerJoin(
              dates,
              dates.id.equalsExp(rules.occurrenceId) &
                  dates.eventId.equalsExp(rules.eventId),
              useColumns: false,
            ),
          ])
          ..where(rules.eventId.equals(eventId))
          ..orderBy([
            OrderingTerm.asc(dates.sortOrder),
            OrderingTerm.asc(dates.id),
          ]);
    return [
      for (final row in await query.get())
        _mapOccurrencePolicy(row.readTable(rules)),
    ];
  }

  /// Whether this user has read [eventId]'s detail and isn't recorded as shown
  /// its roster (#585). [EventAccessTable.rosterShown] has what that covers.
  Future<bool> _rosterWithheld(String eventId) async {
    final t = _db.eventAccessTable;
    final read = _db.select(t)
      ..where(
        (t) =>
            t.userId.equals(_userId) &
            t.eventId.equals(eventId) &
            t.source.equals(eventAccessSourceRead) &
            t.rosterShown.equals(false),
      );
    return await read.getSingleOrNull() != null;
  }

  /// Whether a list says this user has a place on [eventId], whatever their
  /// answer. The server shows an attendee the roster, so one the cache can't
  /// show them is from before they joined, as by an invite accepted since,
  /// and isn't withheld (#585). A purge or a detail read that finds they no
  /// longer attend clears the answer.
  Future<bool> _attends(String eventId) async {
    final t = _db.eventAccessTable;
    final answered = _db.selectOnly(t)
      ..addColumns([t.eventId])
      ..where(
        t.userId.equals(_userId) &
            t.eventId.equals(eventId) &
            t.source.isIn(_answerSources) &
            t.attendanceStatus.isNotNull(),
      )
      ..limit(1);
    return await answered.getSingleOrNull() != null;
  }

  /// Whether a roster is cached for [eventId], whoever is on it.
  Future<bool> _hasRoster(String eventId) async {
    final t = _db.eventAttendeesTable;
    final anyRow = _db.selectOnly(t)
      ..addColumns([t.id])
      ..where(t.eventId.equals(eventId))
      ..limit(1);
    return await anyRow.getSingleOrNull() != null;
  }

  @override
  Future<EventAttendee?> getCurrentUserAttendance(String eventId) async {
    checkNotDisposed();
    final row =
        await (_db.select(_db.eventAttendeesTable)..where(
              (t) =>
                  t.eventId.equals(eventId) &
                  t.userId.equals(_userId) &
                  t.eventId.isInQuery(_accessedEventIds()),
            ))
            .getSingleOrNull();
    return row == null ? null : _mapAttendee(row);
  }

  /// Re-reads the event whenever a table [getEvent] reads from changes, or
  /// the access that makes it readable does (#498).
  ///
  /// The event is several queries over six tables, so the stream is a
  /// trigger and a read, not one query for Drift to follow: a constant select
  /// that declares the tables it stands for, so Drift emits on listen and
  /// after any write to them, and each emission re-reads the detail in one
  /// transaction. [awaitedOnDispose] holds disposal back for a read under
  /// way, whose database would otherwise close beneath it. A write to those
  /// tables re-reads whichever event it was for, and `distinct` drops the
  /// reads that found nothing changed here. Drift tells a stream which tables
  /// a write touched, not which rows, so a single joined query would re-run
  /// as often; this costs a few indexed lookups per committed write.
  ///
  /// Each read takes in [id]'s move too, for [reconciledEventId] (#499). It
  /// is no part of the emission, so `distinct` drops a read as before.
  @override
  Stream<EventDetail?> watchEvent(String id) => untilDisposed(
    () => _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.eventsTable,
            _db.eventOccurrencesTable,
            _db.eventAttendeesTable,
            _db.eventPoliciesTable,
            _db.eventOccurrencePoliciesTable,
            _db.eventAccessTable,
          },
        )
        .watch()
        .asyncMap((_) => awaitedOnDispose(_readDetail(id)))
        .distinct(),
  );

  /// The event and the user's own row on its roster, as [getEvent] and
  /// [getCurrentUserAttendance] answer them.
  ///
  /// The row is the snapshot's own: a roster is read by a user it names or
  /// one it was shown to (#567), and the user's own row is on it only where
  /// they attend, so it is found there when it is, and one state of the cache
  /// gives both.
  Future<EventDetail?> _readDetail(String id) async {
    final (snapshot, chat) = await _db.transaction(() async {
      final snapshot = await _readSnapshot(id);
      final chat = (await _heldStandings([id]))[id];
      await _readMove(id);
      return (snapshot, chat);
    });
    if (snapshot == null) return null;
    return EventDetail(
      snapshot: snapshot,
      attendance: snapshot.attendees
          ?.where((attendee) => attendee.userId == _userId)
          .firstOrNull,
      chat: chat,
    );
  }

  /// Where the user stands in the chat of each of [eventIds] that the cache
  /// knows it for, by any of their access rows (#1439).
  Future<Map<String, ChatStanding>> _heldStandings(
    Iterable<String> eventIds,
  ) async {
    final rows =
        await (_db.select(_db.eventAccessTable)..where(
              (t) => t.userId.equals(_userId) & t.eventId.isIn(eventIds),
            ))
            .get();
    return {for (final row in rows) row.eventId: ?_standingOf(row)};
  }

  /// Refreshes [_moves] with the move of the event [localId], or with its
  /// having none, after the detail read of an emission for it and in its
  /// transaction (#499).
  ///
  /// A subscriber that asks [reconciledEventId] for the event it watches on
  /// an emission then finds its move if the detail reflects one, whichever
  /// repository or tab made it: a move commits with the deletion of its
  /// local event, and this read sees the cache as the
  /// detail read saw it. Read before the detail, outside its transaction, a
  /// reconcile committing between the two would deliver the local event gone
  /// with no move known, and the detail would show it not found.
  ///
  /// The one row, by its key, and the row of the id it leads to, not the
  /// table, which gains a row for every event created on this device and is
  /// read on every emission of every open detail.
  ///
  /// The move ends when the event that replaced [localId] is discarded, which
  /// may be another repository's doing, so its having none is taken in too.
  Future<void> _readMove(String localId) async {
    final to = await _movedTo(localId);
    if (to == null) {
      _moves.remove(localId);
    } else {
      _moves[localId] = to;
    }
  }

  /// The row of the event [localId] as it stands, an ended one included. To
  /// follow it, ask [_movedTo].
  Future<EventMovesTableData?> _moveOf(String localId) => (_db.select(
    _db.eventMovesTable,
  )..where((t) => t.localId.equals(localId))).getSingleOrNull();

  @override
  Stream<List<Event>> watchAttendingEvents() => untilDisposed(
    () =>
        (_db.select(_db.eventsTable)
              ..where(
                (t) => t.id.isInQuery(
                  _accessedEventIds(eventAccessSourceAttending),
                ),
              )
              // The list's order, `createdAt` compared as an instant, as
              // [_purgeableAttendance] explains.
              ..orderBy([
                (t) => OrderingTerm.desc(t.createdAt.julianday),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .watch()
            .map((rows) => rows.map(_mapEvent).toList()),
  );

  /// One query joining each attending event to its occurrences, this user's
  /// `attending` and `household` rows and their own attendee row, so Drift
  /// re-runs it when any of them changes (#497), as `watchCollectionListItems`
  /// does for the collection.
  ///
  /// The attendance is the answer the `attending` row keeps, else the one the
  /// `household` row keeps (#503), else the user's row on the cached roster
  /// (#667). [_writeBatch] writes an answer onto both access rows wherever
  /// both exist, so they agree, and keeps the roster in step where it can.
  /// Where the roster still differs, as when the list answered for an
  /// attendee id the roster doesn't hold, the list is the newer news.
  ///
  /// Left outer joins: an event can have no occurrences, most have no cached
  /// roster, and most have only one of the two access rows. None of the other
  /// joins can repeat the occurrences. Each access join matches the row's
  /// whole key, user, event and source, so it joins one row, and never another
  /// user's or a `read` row.
  /// The attendee join matches on this user, so another user's row on a shared
  /// roster never joins. The server holds one row per user per event, a roster
  /// is replaced wholesale, and a list row only updates the user's row in
  /// place, so it joins at most one row.
  @override
  Stream<List<EventListItem>> watchAttendingEventListItems() => _watchListItems(
    (events) =>
        events.id.isInQuery(_accessedEventIds(eventAccessSourceAttending)),
  );

  @override
  Stream<List<EventListItem>> watchHouseholdEventListItems(
    String householdId,
  ) => _watchListItems(
    (events) =>
        events.id.isInQuery(_accessedEventIds(eventAccessSourceHousehold)) &
        events.householdId.equals(householdId),
  );

  /// The list-item query for the events [where] selects, which the attending
  /// and household lists share.
  Stream<List<EventListItem>> _watchListItems(
    Expression<bool> Function($EventsTableTable events) where,
  ) => untilDisposed(() {
    final events = _db.eventsTable;
    final occurrences = _db.eventOccurrencesTable;
    final attending = _db.alias(_db.eventAccessTable, 'own_access');
    final household = _db.alias(_db.eventAccessTable, 'own_household');
    final mine = _db.alias(_db.eventAttendeesTable, 'own_attendance');

    final query =
        _db.select(events).join([
            leftOuterJoin(
              occurrences,
              occurrences.eventId.equalsExp(events.id),
            ),
            leftOuterJoin(
              attending,
              attending.userId.equals(_userId) &
                  attending.eventId.equalsExp(events.id) &
                  attending.source.equals(eventAccessSourceAttending),
            ),
            leftOuterJoin(
              household,
              household.userId.equals(_userId) &
                  household.eventId.equalsExp(events.id) &
                  household.source.equals(eventAccessSourceHousehold),
            ),
            leftOuterJoin(
              mine,
              mine.eventId.equalsExp(events.id) & mine.userId.equals(_userId),
            ),
          ])
          ..where(where(events))
          // [watchAttendingEvents]'s order, then the detail read's order
          // within each event.
          ..orderBy([
            OrderingTerm.desc(events.createdAt.julianday),
            OrderingTerm.desc(events.id),
            OrderingTerm.asc(occurrences.sortOrder),
            OrderingTerm.asc(occurrences.id),
          ]);

    return query.watch().map((rows) {
      // One row per occurrence, so each event's rows fold into one item.
      // A map keeps the events in the order they came.
      final rowsByEvent = <String, List<TypedResult>>{};
      for (final row in rows) {
        rowsByEvent.putIfAbsent(row.readTable(events).id, () => []).add(row);
      }
      return [
        for (final eventRows in rowsByEvent.values)
          EventListItem(
            event: _mapEvent(eventRows.first.readTable(events)),
            occurrences: [
              for (final row in eventRows)
                if (row.readTableOrNull(occurrences) case final o?)
                  _mapOccurrence(o),
            ],
            // The same on every row of the event.
            attendance:
                _listAttendance(
                  eventRows.first.readTableOrNull(attending),
                  eventRows.first.readTableOrNull(household),
                  eventRows.first.readTableOrNull(mine),
                )?.copyWith(
                  chat:
                      _standingOf(eventRows.first.readTableOrNull(attending)) ??
                      _standingOf(eventRows.first.readTableOrNull(household)),
                ),
          ),
      ];
    });
  });

  /// A list item's attendance (#667): the answer the user's [attending] row
  /// keeps, else the one their [household] row keeps (#503), else their [own]
  /// row on the cached roster, else null.
  EventAttendance? _listAttendance(
    EventAccessTableData? attending,
    EventAccessTableData? household,
    EventAttendeesTableData? own,
  ) =>
      _mapAnswer(attending) ??
      _mapAnswer(household) ??
      (own == null ? null : EventAttendance.fromAttendee(_mapAttendee(own)));

  // ── Mappers ────────────────────────────────────────────────────────────

  /// The answer the `attending` or `household` access [row] keeps, or null
  /// where there is no row or it keeps none (#667, #503). Its names read back
  /// as a roster row's do, so one this client can't read is `unknown`.
  static EventAttendance? _mapAnswer(EventAccessTableData? row) {
    if (row == null) return null;
    final (attendeeId, status) = (row.attendeeId, row.attendanceStatus);
    if (attendeeId == null || status == null) return null;
    final role = row.attendanceRole;
    return EventAttendance(
      attendeeId: attendeeId,
      status: EventParticipationStatus.fromWire(status),
      role: role == null ? null : EventRole.fromWire(role),
      rsvpDate: row.rsvpDate,
    );
  }

  /// The standing the access [row] keeps, or null where there is no row or it
  /// keeps none (#1439). The user's rows for one event agree.
  static ChatStanding? _standingOf(EventAccessTableData? row) {
    final (read, unread) = (row?.chatLastReadSequence, row?.chatUnreadCount);
    if (read == null || unread == null) return null;
    return ChatStanding(lastReadSequence: read, unreadCount: unread);
  }

  /// The two columns of an access row that keep [standing], or clear it where
  /// it is null (#1439). Apart from [_answerToCompanion], which also writes
  /// answers built from roster rows and local RSVPs: neither knows a
  /// standing, and both would clear it.
  static EventAccessTableCompanion _standingToCompanion(
    ChatStanding? standing,
  ) => EventAccessTableCompanion(
    chatLastReadSequence: Value(standing?.lastReadSequence),
    chatUnreadCount: Value(standing?.unreadCount),
  );

  /// The four columns of an `attending` or `household` access row that keep
  /// [a], the user's own answer, or clear it where [a] is null (#667, #503).
  /// Stored as a roster row stores them.
  static EventAccessTableCompanion _answerToCompanion(EventAttendance? a) =>
      EventAccessTableCompanion(
        attendeeId: Value(a?.attendeeId),
        attendanceStatus: Value(a == null ? null : _statusName(a.status)),
        attendanceRole: Value(_roleName(a?.role)),
        rsvpDate: Value(a?.rsvpDate),
      );

  /// What a status column stores for [status].
  static String _statusName(EventParticipationStatus status) => storedEnumName(
    status,
    EventParticipationStatus.unknown,
    (v) => v.toWire(),
  );

  /// What a role column stores for [role]: null for no role.
  static String? _roleName(EventRole? role) => role == null
      ? null
      : storedEnumName(role, EventRole.unknown, (v) => v.toWire());

  Event _mapEvent(EventsTableData row) => Event(
    id: row.id,
    title: row.title,
    createdById: row.createdById,
    householdId: row.householdId,
    description: row.description,
    image: row.image,
    location: row.location,
    url: row.url,
    type: EventType.fromWire(row.type),
    reach: Reach.fromWire(row.reach),
    status: EventStatus.fromWire(row.status),
    schedulingMode: EventSchedulingMode.fromWire(row.schedulingMode),
    cancelReason: row.cancelReason,
    cancelledAt: row.cancelledAt,
    isDirty: row.isDirty,
    isLocalOnly: row.isLocalOnly,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  /// The server's copy of [e]: every column but the two sync flags. Left
  /// absent, an insert takes their defaults, since a server copy carries no
  /// local sync state (#298's rule for households). The model's own flags are
  /// never written, and the upsert never reaches a row whose flags are set,
  /// because [_writeSnapshots] leaves that event alone.
  EventsTableCompanion _eventToCompanion(Event e) =>
      EventsTableCompanion.insert(
        id: e.id,
        title: e.title,
        createdById: e.createdById,
        householdId: Value(e.householdId),
        description: Value(e.description),
        image: Value(e.image),
        location: Value(e.location),
        url: Value(e.url),
        type: storedEnumName(e.type, EventType.unknown, (v) => v.toWire()),
        reach: storedEnumName(e.reach, Reach.unknown, (v) => v.toWire()),
        status: storedEnumName(
          e.status,
          EventStatus.unknown,
          (v) => v.toWire(),
        ),
        schedulingMode: storedEnumName(
          e.schedulingMode,
          EventSchedulingMode.unknown,
          (v) => v.toWire(),
        ),
        cancelReason: Value(e.cancelReason),
        cancelledAt: Value(e.cancelledAt),
        createdAt: e.createdAt,
        updatedAt: e.updatedAt,
      );

  EventOccurrence _mapOccurrence(EventOccurrencesTableData row) =>
      EventOccurrence(
        id: row.id,
        eventId: row.eventId,
        label: row.label,
        startDate: row.startDate,
        endDate: row.endDate,
        location: row.location,
        status: OccurrenceStatus.fromWire(row.status),
        sortOrder: row.sortOrder,
        confirmedAt: row.confirmedAt,
        declinedAt: row.declinedAt,
        cancelledAt: row.cancelledAt,
        cancelReason: row.cancelReason,
        liveState: OccurrenceLiveState.fromWire(row.liveState),
        endsAt: row.endsAt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
      );

  EventOccurrencesTableCompanion _occurrenceToCompanion(EventOccurrence o) =>
      EventOccurrencesTableCompanion.insert(
        id: o.id,
        eventId: o.eventId,
        label: Value(o.label),
        startDate: Value(o.startDate),
        endDate: Value(o.endDate),
        location: Value(o.location),
        status: storedEnumName(
          o.status,
          OccurrenceStatus.unknown,
          (v) => v.toWire(),
        ),
        sortOrder: o.sortOrder,
        confirmedAt: Value(o.confirmedAt),
        declinedAt: Value(o.declinedAt),
        cancelledAt: Value(o.cancelledAt),
        cancelReason: Value(o.cancelReason),
        liveState: Value(o.liveState.cacheName),
        endsAt: Value(o.endsAt),
        createdAt: o.createdAt,
        updatedAt: o.updatedAt,
      );

  EventAttendee _mapAttendee(EventAttendeesTableData row) => EventAttendee(
    id: row.id,
    eventId: row.eventId,
    userId: row.userId,
    guestName: row.guestName,
    username: row.username,
    displayName: row.displayName,
    avatarUrl: row.avatarUrl,
    notes: row.notes,
    status: EventParticipationStatus.fromWire(row.status),
    role: row.roleName == null ? null : EventRole.fromWire(row.roleName!),
    rsvpDate: row.rsvpDate,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  EventAttendeesTableCompanion _attendeeToCompanion(EventAttendee a) =>
      EventAttendeesTableCompanion.insert(
        id: a.id,
        eventId: a.eventId,
        userId: Value(a.userId),
        guestName: Value(a.guestName),
        username: Value(a.username),
        displayName: Value(a.displayName),
        avatarUrl: Value(a.avatarUrl),
        notes: Value(a.notes),
        status: _statusName(a.status),
        roleName: Value(_roleName(a.role)),
        rsvpDate: Value(a.rsvpDate),
        createdAt: a.createdAt,
        updatedAt: a.updatedAt,
      );

  EventPolicy _mapPolicy(EventPoliciesTableData row) => EventPolicy(
    id: row.id,
    eventId: row.eventId,
    allowMemberInvites: row.allowMemberInvites,
    allowGuestInvites: row.allowGuestInvites,
    maxAttendees: row.maxAttendees,
    restrictToGameCategories: row.restrictToGameCategories,
    requireHostApprovalToJoin: row.requireHostApprovalToJoin,
    allowSpectators: row.allowSpectators,
    maxTotalParticipants: row.maxTotalParticipants,
    strictCapacity: row.strictCapacity,
    gameAdditionMode: GameAdditionMode.fromWire(row.gameAdditionMode),
    restrictToAttendeePool: row.restrictToAttendeePool,
    fillerMaxPlayTime: row.fillerMaxPlayTime,
    voteThresholdType: VoteThresholdType.fromWire(row.voteThresholdType),
    voteThresholdValue: row.voteThresholdValue,
    voteQuorumType: VoteQuorumType.fromWire(row.voteQuorumType),
    voteQuorumValue: row.voteQuorumValue,
    voteEligibility: VoteEligibility.fromWire(row.voteEligibility),
    interestedWeight: InterestedWeight.fromWire(row.interestedWeight),
    votingWindowHours: row.votingWindowHours,
    occurrenceOverrideScope: OccurrenceOverrideScope.fromWire(
      row.occurrenceOverrideScope,
    ),
    chatEnabled: row.chatEnabled,
    chatReadAccess: _fromStoredName(
      row.chatReadAccess,
      EventChatAccess.fromWire,
    ),
    chatPostAccess: _fromStoredName(
      row.chatPostAccess,
      EventChatAccess.fromWire,
    ),
    chatSpectatorsMayPost: row.chatSpectatorsMayPost,
    allowedPlatformTypes: _decodeRuleList(
      row.allowedPlatformTypesJson,
    )?.map(PlatformType.fromWire).toList(),
    allowedPlatformIds: _decodeRuleList(row.allowedPlatformIdsJson),
    allowedCategoryIds: _decodeRuleList(row.allowedCategoryIdsJson),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  /// [p]'s columns. A rule list [p] doesn't carry is left absent, so the
  /// upsert keeps the cached one: null is a read that didn't carry it, not
  /// an empty list (#1009). The scope is always written: every read that
  /// carries a policy carries it, as a column of the row. So are the chat
  /// settings, null included: a server that sends none has no event chat
  /// (#1179).
  EventPoliciesTableCompanion _policyToCompanion(EventPolicy p) =>
      EventPoliciesTableCompanion.insert(
        id: p.id,
        eventId: p.eventId,
        allowMemberInvites: p.allowMemberInvites,
        allowGuestInvites: p.allowGuestInvites,
        maxAttendees: Value(p.maxAttendees),
        restrictToGameCategories: p.restrictToGameCategories,
        requireHostApprovalToJoin: p.requireHostApprovalToJoin,
        allowSpectators: p.allowSpectators,
        maxTotalParticipants: Value(p.maxTotalParticipants),
        strictCapacity: p.strictCapacity,
        gameAdditionMode: storedEnumName(
          p.gameAdditionMode,
          GameAdditionMode.unknown,
          (v) => v.toWire(),
        ),
        restrictToAttendeePool: p.restrictToAttendeePool,
        fillerMaxPlayTime: Value(p.fillerMaxPlayTime),
        voteThresholdType: storedEnumName(
          p.voteThresholdType,
          VoteThresholdType.unknown,
          (v) => v.toWire(),
        ),
        voteThresholdValue: Value(p.voteThresholdValue),
        voteQuorumType: storedEnumName(
          p.voteQuorumType,
          VoteQuorumType.unknown,
          (v) => v.toWire(),
        ),
        voteQuorumValue: Value(p.voteQuorumValue),
        voteEligibility: storedEnumName(
          p.voteEligibility,
          VoteEligibility.unknown,
          (v) => v.toWire(),
        ),
        interestedWeight: storedEnumName(
          p.interestedWeight,
          InterestedWeight.unknown,
          (v) => v.toWire(),
        ),
        votingWindowHours: Value(p.votingWindowHours),
        occurrenceOverrideScope: Value(
          storedEnumName(
            p.occurrenceOverrideScope,
            OccurrenceOverrideScope.unknown,
            (v) => v.toWire(),
          ),
        ),
        chatEnabled: Value(p.chatEnabled),
        chatReadAccess: Value(
          _storedNameOrNull(
            p.chatReadAccess,
            EventChatAccess.unknown,
            (v) => v.toWire(),
          ),
        ),
        chatPostAccess: Value(
          _storedNameOrNull(
            p.chatPostAccess,
            EventChatAccess.unknown,
            (v) => v.toWire(),
          ),
        ),
        chatSpectatorsMayPost: Value(p.chatSpectatorsMayPost),
        allowedPlatformTypesJson: switch (p.allowedPlatformTypes) {
          final types? => Value(
            jsonEncode(types.map(_platformTypeName).toList()),
          ),
          null => const Value.absent(),
        },
        allowedPlatformIdsJson: switch (p.allowedPlatformIds) {
          final ids? => Value(jsonEncode(ids)),
          null => const Value.absent(),
        },
        allowedCategoryIdsJson: switch (p.allowedCategoryIds) {
          final ids? => Value(jsonEncode(ids)),
          null => const Value.absent(),
        },
        createdAt: p.createdAt,
        updatedAt: p.updatedAt,
      );

  EventOccurrencePolicy _mapOccurrencePolicy(
    EventOccurrencePoliciesTableData row,
  ) => EventOccurrencePolicy(
    id: row.id,
    occurrenceId: row.occurrenceId,
    allowedCategoryIds: decodeStringList(row.allowedCategoryIdsJson),
    allowedPlatformIds: decodeStringList(row.allowedPlatformIdsJson),
    allowedPlatformTypes: decodeStringList(
      row.allowedPlatformTypesJson,
    ).map(PlatformType.fromWire).toList(),
    platformTypesUnrestricted: row.platformTypesUnrestricted,
    platformsUnrestricted: row.platformsUnrestricted,
    capacityUnrestricted: row.capacityUnrestricted,
    restrictToGameCategories: row.restrictToGameCategories,
    strictCapacity: row.strictCapacity,
    requireHostApprovalToJoin: row.requireHostApprovalToJoin,
    allowSpectators: row.allowSpectators,
    restrictToAttendeePool: row.restrictToAttendeePool,
    maxAttendees: row.maxAttendees,
    maxTotalParticipants: row.maxTotalParticipants,
    fillerMaxPlayTime: row.fillerMaxPlayTime,
    voteThresholdValue: row.voteThresholdValue,
    voteQuorumValue: row.voteQuorumValue,
    votingWindowHours: row.votingWindowHours,
    gameAdditionMode: _fromStoredName(
      row.gameAdditionMode,
      GameAdditionMode.fromWire,
    ),
    voteThresholdType: _fromStoredName(
      row.voteThresholdType,
      VoteThresholdType.fromWire,
    ),
    voteQuorumType: _fromStoredName(
      row.voteQuorumType,
      VoteQuorumType.fromWire,
    ),
    voteEligibility: _fromStoredName(
      row.voteEligibility,
      VoteEligibility.fromWire,
    ),
    interestedWeight: _fromStoredName(
      row.interestedWeight,
      InterestedWeight.fromWire,
    ),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  /// [r]'s columns, under [eventId], which the model doesn't carry: the
  /// snapshot it came in names it (#1009). A null override stays null, the
  /// event's value.
  EventOccurrencePoliciesTableCompanion _occurrencePolicyToCompanion(
    EventOccurrencePolicy r, {
    required String eventId,
  }) => EventOccurrencePoliciesTableCompanion.insert(
    id: r.id,
    occurrenceId: r.occurrenceId,
    eventId: eventId,
    allowedCategoryIdsJson: Value(jsonEncode(r.allowedCategoryIds)),
    allowedPlatformIdsJson: Value(jsonEncode(r.allowedPlatformIds)),
    allowedPlatformTypesJson: Value(
      jsonEncode(r.allowedPlatformTypes.map(_platformTypeName).toList()),
    ),
    platformTypesUnrestricted: r.platformTypesUnrestricted,
    platformsUnrestricted: r.platformsUnrestricted,
    capacityUnrestricted: r.capacityUnrestricted,
    restrictToGameCategories: Value(r.restrictToGameCategories),
    strictCapacity: Value(r.strictCapacity),
    requireHostApprovalToJoin: Value(r.requireHostApprovalToJoin),
    allowSpectators: Value(r.allowSpectators),
    restrictToAttendeePool: Value(r.restrictToAttendeePool),
    maxAttendees: Value(r.maxAttendees),
    maxTotalParticipants: Value(r.maxTotalParticipants),
    fillerMaxPlayTime: Value(r.fillerMaxPlayTime),
    voteThresholdValue: Value(r.voteThresholdValue),
    voteQuorumValue: Value(r.voteQuorumValue),
    votingWindowHours: Value(r.votingWindowHours),
    gameAdditionMode: Value(
      _storedNameOrNull(
        r.gameAdditionMode,
        GameAdditionMode.unknown,
        (v) => v.toWire(),
      ),
    ),
    voteThresholdType: Value(
      _storedNameOrNull(
        r.voteThresholdType,
        VoteThresholdType.unknown,
        (v) => v.toWire(),
      ),
    ),
    voteQuorumType: Value(
      _storedNameOrNull(
        r.voteQuorumType,
        VoteQuorumType.unknown,
        (v) => v.toWire(),
      ),
    ),
    voteEligibility: Value(
      _storedNameOrNull(
        r.voteEligibility,
        VoteEligibility.unknown,
        (v) => v.toWire(),
      ),
    ),
    interestedWeight: Value(
      _storedNameOrNull(
        r.interestedWeight,
        InterestedWeight.unknown,
        (v) => v.toWire(),
      ),
    ),
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
  );

  /// What a rule list stores for [type]: its wire name, as
  /// `platform_games.platform_type` stores one (#1009).
  static String _platformTypeName(PlatformType type) =>
      storedEnumName(type, PlatformType.unknown, (v) => v.toWire());

  /// What a nullable enum column stores for [value]: null for null, else
  /// as [storedEnumName] has it.
  static String? _storedNameOrNull<T extends Enum>(
    T? value,
    T unknown,
    String Function(T) toWire,
  ) => value == null ? null : storedEnumName(value, unknown, toWire);

  /// The value a nullable enum column [name] holds, null for null.
  static T? _fromStoredName<T>(String? name, T Function(String) fromWire) =>
      name == null ? null : fromWire(name);

  /// A policy's rule-list column read back: null where no read has carried
  /// the list, else as [decodeStringList] reads it (#1009).
  static List<String>? _decodeRuleList(String? json) =>
      json == null ? null : decodeStringList(json);
}
