import 'package:models/domain.dart';

/// Why the current user may read a cached event (#496).
enum EventAccessSource {
  /// It is on their list: the `GET /events` hydrate cached it because they
  /// hold an attendee row on it that no host has removed. The row counts
  /// whatever its RSVP, so an invitation they haven't answered and an event
  /// they declined are here too. It doesn't mean they said yes: their answer
  /// is the one the list carried, kept with this access (#667), else their
  /// row on the roster. The only access
  /// [EventRepository.purgeAttendanceAbsentFrom] removes, and their answer
  /// goes with it.
  attending,

  /// They read it by id, through `GET /events/:id`, whether or not they
  /// attend it. No purge removes it.
  read,

  /// The household list sent it to them: `GET /households/:id/events` (#503).
  /// Only [EventRepository.purgeHouseholdEventsAbsentFrom] removes it, and
  /// their leaving the household (#779), never the `GET /events` purge. It
  /// keeps their answer too, as [attending] does, for an event their list has
  /// yet to cache, but the `GET /events` purge clears it: the list holds every
  /// event they answered.
  household,
}

/// A create as [EventRepository.create] queued it: the local-only event, its
/// entry in the sync queue, and the op that entry holds.
typedef QueuedEventCreate = ({
  Event event,
  String syncQueueId,
  CreateEventOperation operation,
});

/// What [EventRepository.replaceQueuedCreate] did.
sealed class EventCreateReplacement {
  const EventCreateReplacement();
}

/// The draft was created, and is queued to be sent.
final class EventCreateReplaced extends EventCreateReplacement {
  const EventCreateReplaced(this.created);

  final QueuedEventCreate created;
}

/// The create stands, sent, tried again or changed from somewhere else since
/// it was refused, so nothing was written.
final class EventCreateStands extends EventCreateReplacement {
  const EventCreateStands({required this.eventId, required this.synced});

  /// The id the event is under now.
  final String eventId;

  /// Whether the server has it.
  final bool synced;
}

/// Read cache of the events the server sent each user, for a single server,
/// read as one user (#496), and the local half of creating one (#499).
///
/// The repository caches what the three event reads return, the list
/// (`GET /events`), the detail (`GET /events/:id`) and the household list
/// (`GET /households/:householdId/events`), and serves reads from that.
/// [create] is its one local write: it writes a local-only event and
/// queues its create, and the sync queue owns that event until
/// [reconcileCreatedEvent], or the hydrate page that brings the server's copy
/// of it (#599), replaces it with the server's. Answering an invitation or
/// voting is #527, and editing an event #500.
///
/// ## Per user
///
/// An instance belongs to one user's session and is resolved from that
/// session's scope. The cache stores each event once per server, whichever
/// users signed in to it on this device it was cached for, and records each
/// user it was sent to and why, as an [EventAccessSource]. Every read returns
/// only events recorded for this instance's user. An event the server sent
/// only to another user reads as not cached, whatever its reach, because
/// what decides it is what the server sent each user.
///
/// After the session ends the `Future` methods throw [StateError], and
/// [watchAttendingEvents] streams close. [reconciledEventId] still answers.
///
/// ## The roster, to whom the server showed it
///
/// The roster is stored once per event the same way, and it holds other
/// people's names, guests' names and their notes. The server shows an event's
/// attendee list to its attendees, since every event role may read it, to
/// members of the event's household, and to staff, through
/// `read:public_content`. Anyone else who may read the event,
/// such as a friend, a household guest or a public reader, is served an empty
/// list (backend#560).
///
/// [getEvent] serves a cached roster to a user it names, and to one whose own
/// detail read the server showed it to (#567), and an empty list to everyone
/// else, meaning what the server's empty list means: this user may not read
/// it. Where no roster is cached, it answers a user whose own detail read
/// withheld it with the empty list too (#585), and anyone else with null: not
/// known. A user it holds an answer for attends, and the server shows an
/// attendee the roster, so they are never answered empty: where the cached
/// roster, or their last detail read, is from before they joined, they get
/// null.
/// The rule answers from what the server sent this user, not from the
/// household roles cached in the same database, so it covers a household's
/// members and staff alike. A detail read that carries a roster records that
/// it was shown, and one that carries none clears it, so a role change takes
/// effect the next time the detail is read.
///
/// The lists carry no roster, only each user's own answer (#667). That is
/// kept with the user's own `attending` and `household` access, which no
/// other user reads, and never put on the roster as a row: one row on an
/// event with no roster cached would read as a roster of one.
///
/// The occurrences and the policy need no such rule: the server checks their
/// reads apart from the event's, but grants them wherever it grants the
/// event's, so anyone who may read an event may read its dates and its rules.
///
/// ## What each read may change
///
/// [cacheEvent] and [cacheEvents] trust each part of a snapshot as far as the
/// read that carried it can vouch for. An event that is `isDirty` or
/// `isLocalOnly` is the exception: it belongs to the sync queue until the
/// server acknowledges it, so a read writes nothing of it, not the event, its
/// occurrences, its roster, its policy, its generation or its access. The
/// events beside it on the same page are written as usual, and a read after
/// the flags clear writes it again. For the rest:
///
/// - **The event** is written whole on every read. Its `updatedAt` is not
///   bumped by attendee, occurrence or vote writes, so it can't be used to
///   skip one.
/// - **Occurrences** are replaced wholesale on every read, an empty list
///   included. Every read, list, detail or household, serves all of an
///   event's occurrences, and the server hard-deletes one, so a merge would
///   keep dates that no longer exist.
/// - **The roster** is replaced only by a snapshot carrying at least one
///   attendee. The list carries none, and an empty roster is one the caller
///   may not read, so neither says anyone else left. An empty one does say
///   the caller isn't on it, though, since an attendee always sees
///   themselves, so it removes the caller's own row. Kept, it would still
///   show them the roster and their old role. Where theirs was the only row
///   cached, no roster is left, and [getEvent] answers null.
/// - **The policy** is replaced only by a snapshot carrying one. A read serves
///   none to a caller its own check refuses, and the server has no policy
///   delete, so a missing one is never news. Its three rule lists are written
///   only by a policy that carries them, as the detail read's, a create's
///   answer and [cacheEventPolicy]'s do. A list read's policy carries none,
///   so it keeps the lists cached before, and writes the rest (#1009).
/// - **Each date's own rules** are replaced wholesale, an empty list included,
///   by a snapshot carrying them beside a policy, which only the detail read
///   does: it serves the rules of every date it serves that has any. A
///   snapshot without them keeps the cached ones, and so does one without a
///   policy: a caller who may not read the policy is served an empty list
///   beside its null, which says nothing of the dates' rules (#1009). But
///   one that brings a date the cache doesn't hold, as a list read may, or
///   [cacheOccurrence] with a new date, makes them not known again until the
///   next detail read: no read has carried that date's rules.
///   [cacheOccurrencePolicy] writes one date's rules and keeps that flag as it
///   found it (#1010).
/// - **The user's own answer** is kept on their `attending` and `household`
///   access and on their row of a cached roster, and each read writes all
///   three where it can, so a later read of any kind replaces it (#667, #589,
///   #503). A list row writes the answer it carries to its own access, a null
///   one included, and to the other where they already have it, and updates
///   their roster row with the same attendee id in place, adding none. A
///   detail read writes the roster as above, and its answer, a null one
///   included, to whichever of the two they already have, adding neither.
/// - **Where the user stands in the event's chat** (#1439) comes with their
///   answer, and is kept on every access row of theirs for the event. A read
///   that carries the answer without a standing, or says they have none,
///   clears it. One with a standing replaces what is held only where its read
///   position is no lower ([ChatStanding.replaces]), so an answer to a read
///   sent before the chat was read can't bring its count back. A row a read
///   adds takes the standing held, so the rows always agree. Nothing else
///   that writes the answer, such as an RSVP or a roster, touches it.
///
/// ## Removals made elsewhere
///
/// An event the user no longer attends, because they left it, a host removed
/// them or it was deleted, leaves their list on the next hydrate, by
/// [purgeAttendanceAbsentFrom]. The list is ordered by creation and can run
/// to many pages, and only its first page is one consistent read, so a pass
/// purges only within the range that page spans: an event created before it
/// stays cached until the list fits on one page.
///
/// The household list removes a household's rows by
/// [purgeHouseholdEventsAbsentFrom] (#503), and only on one of two licences: a
/// page 1 that is the whole list, or a 404 for the household itself, which the
/// pass purges against an empty set on any page. It removes the user's
/// `household` access alone: their `attending` and `read` access and their
/// roster row stay.
///
/// A user leaving a household takes its events with them (#779): the
/// household cache, as it deletes their membership, removes their `household`
/// access to its events and clears the record that a detail read showed them
/// a roster. A household list page still in flight then writes nothing.
abstract class EventRepository {
  /// A ticket for a read about to be sent (#589). Take it just before the
  /// request goes out, and pass it with that read's answer, to [cacheEvent],
  /// [cacheEvents] or [forgetEvent].
  ///
  /// Tickets are ordered within this repository, which lives as long as the
  /// user session; none outlives it.
  int readTicket();

  /// Writes one read's [snapshot] for the current user, in one transaction:
  ///
  /// - upserts the event, and its policy when the snapshot carries one,
  ///   keeping a cached rule list that policy doesn't carry (#1009);
  /// - replaces its occurrences wholesale;
  /// - replaces its dates' own rules wholesale when the snapshot carries a
  ///   policy and `snapshot.occurrencePolicies` is non-null, and keeps them
  ///   otherwise (#1009);
  /// - replaces its roster only when `snapshot.attendees` is non-empty, and
  ///   removes the current user's own row from it when it is empty;
  /// - records [source] access for the current user, beside any access they
  ///   already have;
  /// - for a detail read ([source] read), records on that access whether the
  ///   server showed the user the roster: shown when `snapshot.attendees` is
  ///   non-empty, not shown when it is empty, and unchanged when it is null
  ///   (#567). A detail read always carries one, empty where the server
  ///   refused it: a null one on a first read would read back as withheld
  ///   (#585);
  /// - writes the current user's own answer, as "What each read may change"
  ///   above says. A list row ([source] attending or household) writes the
  ///   answer it carries onto the access it records, a null one included, and
  ///   onto the other list's access where they already have it. A detail read
  ///   copies its answer, a null one included, onto either list's access they
  ///   already have. Neither adds an `attending` access, and a household row
  ///   leaves the user off the attending list. A detail read whose answer is
  ///   null also removes the user's `attending` access, as the server saying
  ///   they don't attend; their `read` and `household` access stays (#752).
  ///   A non-null answer also updates their own row on a cached roster in
  ///   place, adding none.
  ///
  /// For one read, such as the detail read #498 makes. The hydrate writes a
  /// page at a time, through [cacheEvents].
  ///
  /// The cache holds one copy of each event per server, so any user's write
  /// refreshes the copy every user with access to it reads.
  ///
  /// The write leaves the event's sync state alone: a new row starts with
  /// `isDirty` and `isLocalOnly` false, whatever the snapshot's event says,
  /// and a cached row keeps the flags a local writer set.
  ///
  /// An event that is `isDirty` or `isLocalOnly` is left alone entirely, as
  /// #298 has it for households: it belongs to the sync queue until the
  /// server acknowledges it, and a server copy written over it would undo
  /// what the queue is about to send. Nothing of it is written, whatever the
  /// snapshot says. A read after the flags clear writes it as any other. So
  /// too a household list's row for a household the user has no cached
  /// membership of: they left while its page was in flight (#779).
  ///
  /// [ticket] is the [readTicket] taken before the request that returned
  /// [snapshot] went out (#589). An event has four parts, each ordered by its
  /// own ticket: its details (the row, dates and policy), the rules only a
  /// detail read carries (the policy's three rule lists and the dates' own
  /// rules, #1359), its roster, and the user's own answer, wherever it is
  /// copied. A part is written only if no copy read after [ticket] has written
  /// it, so an earlier answer landing later leaves the later one cached. A
  /// snapshot writes the parts it carries: a list row carries no roster, nor
  /// those rules, so one that overtakes a detail read leaves both to the
  /// detail, which, landing second, still writes them. Where the newer copy
  /// holds a date the detail didn't serve, the dates' rules are then not
  /// known. The access row and the generation go on either way.
  /// An empty roster, the server refusing the user the roster, applies
  /// whatever the roster's ticket, unless a read sent after [ticket] carried
  /// a roster: a write's answer says nothing of who may read it.
  ///
  /// An event [forgetEvent] or [removeDeletedEvent] removed after [ticket] is
  /// not written at all, and a snapshot read after the removal brings it back.
  /// A snapshot read before the removal stays out even then, its access row
  /// included.
  ///
  /// Returns whether it wrote the snapshot's details: false for an event it
  /// left alone as queue-owned, as removed after [ticket], or as a left
  /// household's, and for one whose details a copy read after [ticket] has
  /// written, judged in the write's own transaction. The last may still write
  /// the rules, the roster or the answer, and [watchEvent] answers with them.
  ///
  /// It doesn't say whether the dates' rules the snapshot carried were
  /// written: true may come without them, where one was saved since [ticket],
  /// and false with them. A caller waiting for [watchEvent] to answer with
  /// them reads [getEvent] after this, and waits only where that holds them
  /// (#1063, #1359): otherwise nothing may change, and no answer come.
  Future<bool> cacheEvent(
    EventSnapshot snapshot, {
    required EventAccessSource source,
    required int ticket,
  });

  /// Writes a page of [snapshots] for the current user, each as [cacheEvent]
  /// writes one, all in one transaction. An event that is `isDirty` or
  /// `isLocalOnly` is skipped as there, and the others are written.
  ///
  /// [ticket] is the [readTicket] taken before the page's request went out
  /// (#589), and orders each event of the page as it does [cacheEvent].
  ///
  /// The hydrate writes up to a hundred events a page. A transaction per
  /// event had a live [watchAttendingEvents] rebuild its list once per event
  /// on every pass, and show the page half written in between: a 300-event
  /// list gave a subscriber 300 lists per pass. In one transaction it emits
  /// once a page.
  ///
  /// A row can be the result of a [create] whose answer was lost (#599): its
  /// `clientRequestId` names an event this device wrote for the current user,
  /// who created the row too, still local-only with its create still queued,
  /// stuck ones included. The create then settles in the page's transaction,
  /// at [ticket]: the local event goes, the move is recorded for
  /// [reconciledEventId] and the op is completed. The row is written as any
  /// other, so a list row says nothing of the roster. Nothing is settled
  /// where the row left nothing cached for the user, such as an event
  /// forgotten or deleted after the page was requested: the local event and
  /// its op stay for the create's retry. The key itself isn't stored.
  Future<void> cacheEvents(
    List<EventSnapshot> snapshots, {
    required EventAccessSource source,
    required int ticket,
  });

  /// The events [purgeAttendanceAbsentFrom] could remove the current user's
  /// attendance of right now, as event id to a value naming the last write
  /// of the cached event, which no later write repeats: every event the
  /// cache says they attend, less any that are `isDirty` or `isLocalOnly`.
  ///
  /// Any copy of their attendance says so: `attending` access, an answer on
  /// their `household` access, or their own row on the cached roster of an
  /// event they can read. The attending list may not have written the last
  /// two's event yet, as after a failed pass (#780).
  ///
  /// Read it **before** requesting the first page, and pass it to the purge.
  /// An event written after this read, by any read, is one a newer read of
  /// the server may have sent than the snapshot the purge judges, and the
  /// purge leaves it alone. That covers an event first cached since, and one
  /// already cached that the user left and was invited back to, which
  /// another tab's pass may cache while this one's page is in flight,
  /// whether or not a purge deleted it in between. This reads the database,
  /// so a write from any repository over it counts, another browser tab's
  /// included.
  Future<Map<String, int>> purgeableAttendance();

  /// Removes the current user's attendance of each event in [purgeable] that
  /// [snapshotIds] doesn't name, in one transaction, and returns the ids of
  /// the events it removed it from: their `attending` access, where they have
  /// it, and every other copy of their answer.
  ///
  /// [snapshotIds] must be the events on **one consistent read** of the
  /// user's list: its first page.
  ///
  /// - [newerThan] null: that page was the whole list (`hasMore: false`), so
  ///   an event they attended that it doesn't name is gone.
  /// - [newerThan] set: the list goes on past that page, which vouches only
  ///   for the range it spans. Only events created strictly after
  ///   [newerThan], the page's last `createdAt`, are considered. One created
  ///   at that same instant is kept: the server orders a tie by id, in a
  ///   collation this device can't reproduce, so it may be on the next page.
  ///
  /// [purgeable] is a [purgeableAttendance] read taken before that page was
  /// requested. Nothing outside it is removed, and neither is an event that
  /// has become `isDirty` or `isLocalOnly` since, nor one written since.
  ///
  /// Of their access, only `attending` is removed, because the list speaks
  /// for their attendance and nothing else: their `read` access stays, and so
  /// does every other user's. Their own row on each such event's cached
  /// roster goes with it, in the same transaction. The list holds every event
  /// they have an attendee row in that no host has removed, so one it leaves
  /// out is one they no longer attend. Kept, wherever their `read` access
  /// keeps the event readable, their row would still give
  /// [getCurrentUserAttendance] their old role and RSVP, and let [getEvent]
  /// show them the roster, though the server now serves them none. Every
  /// other row on the roster stays. So does the `read` access, but its record
  /// that the server showed them the roster is cleared (#567): the flag can't
  /// tell whether they were shown it because they attended, so they read it
  /// empty until their next detail read, which gives it back to a user the
  /// server still shows it, such as a household member. That holds for an
  /// event whose `household` access alone kept their answer, too. Their
  /// `household` access stays, since the household still lists the event, but
  /// the answer it keeps is cleared (#503): the list holds every event they
  /// answered, so they have none on these.
  ///
  /// An event left with no access row at all, from any user, is deleted with
  /// its occurrences, roster, policy and its dates' own rules, since no read
  /// can reach it.
  ///
  /// [ticket] is the [readTicket] taken before that page was requested
  /// (#589). The purge is that page's answer for the user's attendance, so a
  /// [cacheEvent] or [cacheEvents] whose ticket is older writes neither the
  /// answer nor the roster of the events it purged: a detail read sent
  /// before the page can't put the user's row back on the roster, their
  /// answer back on their `household` row, or the roster back on show. Its
  /// details are written as usual.
  ///
  /// It also clears where the user stands in each purged event's chat, on the
  /// access rows it leaves (#1439): they are no longer an attendee.
  Future<Set<String>> purgeAttendanceAbsentFrom(
    Set<String> snapshotIds, {
    required Map<String, int> purgeable,
    required int ticket,
    DateTime? newerThan,
  });

  /// The events [purgeHouseholdEventsAbsentFrom] could remove the current
  /// user's `household` access to right now, as event id to a value naming the
  /// last write of the cached event, which no later write repeats: every event
  /// they have `household` access to whose `householdId` is [householdId],
  /// less any that are `isDirty` or `isLocalOnly`.
  ///
  /// Read it **before** requesting the first page, and pass it to the purge,
  /// for the reason [purgeableAttendance] gives.
  Future<Map<String, int>> purgeableHouseholdEvents(String householdId);

  /// Removes the current user's `household` access to each event of
  /// [householdId] in [purgeable] that [snapshotIds] doesn't name, in one
  /// transaction, and returns the ids of the events it removed it from.
  ///
  /// [snapshotIds] must be the events on the household list's first page, and
  /// that page must be the whole list: unlike [purgeAttendanceAbsentFrom] this
  /// has no window, so a caller whose list goes on past page 1 doesn't call
  /// it with that page. The one other licence is the household route answering
  /// 404 with the API's envelope, because the household is missing or deleted:
  /// the caller then passes an empty set, on any page. Either way, the
  /// generation check still keeps any event written since the [purgeable]
  /// read.
  ///
  /// [purgeable] is a [purgeableHouseholdEvents] read taken before that page
  /// was requested. Nothing outside it is removed, and neither is an event
  /// that has become `isDirty` or `isLocalOnly` since, nor one written since.
  ///
  /// Only this user's `household` access is removed. The list speaks for
  /// what the household shows them and nothing else, so their `attending`
  /// and `read` access, their row on each roster and every other user's
  /// access stay. An event left with no access row at all, from any user, is
  /// deleted with its occurrences, roster, policy and its dates' own rules.
  ///
  /// Where they have no `attending` access to a purged event, and so no
  /// answer left on it, where they stand in its chat is cleared too (#1439).
  Future<Set<String>> purgeHouseholdEventsAbsentFrom(
    String householdId,
    Set<String> snapshotIds, {
    required Map<String, int> purgeable,
  });

  /// The cached event [id] as one snapshot, or null when it isn't cached or
  /// the current user has no access to it.
  ///
  /// The occurrences come in the server's order, `sortOrder` then id, and the
  /// roster in its order, `createdAt` then id. The policy is null until a
  /// read carries one.
  ///
  /// The policy's rule lists are null until a read carries them (#1009).
  /// `occurrencePolicies` is null until a read carries the dates' rules,
  /// which only the detail read does: not known, which is not none. A
  /// create's answer and [cacheEventPolicy] carry the lists without them, so
  /// they leave it null. After, it is the rules of each date that has its
  /// own, in the dates' order, and empty where none has, until a write
  /// brings a date the detail read didn't serve, which makes it null again.
  /// A rules row whose
  /// date is no longer cached, as after a list read drops a date the server
  /// deleted, is left out.
  ///
  /// `attendees` keeps "not asked" apart from "may not read", as
  /// [EventSnapshot.attendees] does (see "The roster, to whom the server
  /// showed it" above):
  ///
  /// - null when no roster is cached for the event and the current user has
  ///   not read its detail, as for one cached only from the list: not known,
  ///   so read the detail. Null too for a user whose answer the lists cached
  ///   and whom no cached roster names or was shown to, as one who accepted
  ///   an invite since they were refused it (#585);
  /// - otherwise empty when a roster is cached that neither names the current
  ///   user nor was shown to them by their own detail read, or when none is
  ///   cached and their detail read isn't recorded as showing one (#585),
  ///   meaning what the server's empty roster means: they may not read it. A
  ///   purge of their attendance, or their leaving the household, clears that
  ///   record, so they read it empty until their next detail read;
  /// - the cached roster when it names them or was shown to them.
  Future<EventSnapshot?> getEvent(String id);

  /// The current user's own row on the cached roster of [eventId], or null
  /// when no cached roster names them or they have no access to the event.
  ///
  /// Only a detail read carries a roster, so an event cached only from the
  /// list answers null. The answer the list carries is too small to make a
  /// roster row of: [watchAttendingEventListItems] serves it (#667).
  Future<EventAttendee?> getCurrentUserAttendance(String eventId);

  /// Saves where the current user stands in [eventId]'s chat, as marking it
  /// read answered (#1439), on their access rows for the event, unless they
  /// hold a higher read position. Where the event isn't cached for them,
  /// nothing is written. Either way, [watchChatStandings] emits it.
  Future<void> cacheChatStanding(String eventId, ChatStanding standing);

  /// Each standing [cacheChatStanding] is handed, as it was handed over, for a
  /// reader that holds events the cache doesn't (#1439). It replays nothing,
  /// and says nothing of the standings reads write. After disposal the stream
  /// is already closed.
  Stream<({String eventId, ChatStanding standing})> watchChatStandings();

  /// Watches the cached event [id] as the detail screen shows it (#498): what
  /// [getEvent] answers, paired with what [getCurrentUserAttendance] answers,
  /// and where they stand in its chat (#1439), whatever read last said.
  ///
  /// Emits on listen, null where [getEvent] would answer null, and again
  /// after any write to the event, its occurrences, its roster, its policy,
  /// its dates' own rules or anyone's access to it: each [cacheEvent], each
  /// page [cacheEvents] writes, each purge or [forgetEvent] that removed
  /// something, and each [removeDeletedEvent] that did. So a subscriber sees
  /// the event leave the cache, as null, when the user's access to it goes.
  ///
  /// The two halves of an emission are read in one transaction, so a write
  /// landing between them can't pair one state of the roster with another's
  /// attendance. The attendance is this user's own row alone, as everywhere
  /// else: another user's row on the same roster is never this user's.
  ///
  /// A write that changes nothing here, such as another user's cache of an
  /// event of theirs, may still re-read it, and consecutive equal emissions
  /// are dropped. After disposal the stream is already closed.
  Stream<EventDetail?> watchEvent(String id);

  /// A value naming the last write of the cached event [id], as
  /// [purgeableAttendance] names one, which no later write repeats, or null
  /// when it isn't cached or the current user has no access to it.
  ///
  /// Read it **before** sending the detail read, and pass it to
  /// [forgetEvent] if that read answers 404.
  Future<int?> lastWrite(String id);

  /// Removes the current user's access to the cached event [id], for an
  /// event the server no longer serves them (a 404 on its detail read), and
  /// returns whether it did.
  ///
  /// [lastWrite] is a [EventRepository.lastWrite] read taken before that
  /// read was sent. An event written since by a copy newer than that read,
  /// by its ticket, holds a newer answer from the server than the 404, and
  /// is left alone: a read that outlives its screen can answer after the
  /// event was opened again and cached, or after a hydrate cached it once the
  /// user was invited back. One written since only by copies read before
  /// the 404's request, which landed while it was out, is older news than
  /// the 404, and is forgotten (#589).
  ///
  /// [ticket] is the [readTicket] taken before that read was sent (#589).
  /// When it forgets the event, it is kept for the rest of the session: a
  /// [cacheEvent] or [cacheEvents] whose ticket is older writes nothing of the
  /// event, so a 200 or a hydrate page read before the 404 can't bring it
  /// back, access row and roster included. A read sent after it can. A forget
  /// refused for a newer copy records nothing.
  ///
  /// Where the event isn't readable for the user by then, there is nothing
  /// to remove, but the 404 is still a removal to keep: it is recorded at
  /// [ticket], and this returns false. That covers a first open from a link,
  /// when nothing was cached for the user when the read went out and
  /// [lastWrite] is null, and an event another 404 or a purge removed since
  /// the read went out. If [lastWrite] is null and the event is readable by
  /// then, a write has landed since the read went out, and the rule above
  /// decides by its ticket.
  ///
  /// In one transaction it removes their access rows of every source, then
  /// their own row on the event's roster, and then deletes the event with its
  /// occurrences, roster, policy and its dates' own rules if no user has an
  /// access row left, as [purgeAttendanceAbsentFrom] does. Another user's
  /// access and their row on the roster stay, so the event keeps reading for
  /// them. The roster row goes for the reason [purgeAttendanceAbsentFrom]
  /// gives: kept, it would still answer with the user's old role and RSVP.
  ///
  /// Returns true when it removed access. Returns false, and changes
  /// nothing, when the user had no access to the event, when a copy newer
  /// than the read has written it since [lastWrite], or when the event is
  /// `isDirty` or
  /// `isLocalOnly`: the sync queue owns those until the server acknowledges
  /// them, and an event created offline is one the server has never heard
  /// of, so its 404 says nothing about it (#298's rule for households).
  Future<bool> forgetEvent(
    String id, {
    required int? lastWrite,
    required int ticket,
  });

  /// Removes the cached event [id] for every user on this device, for an
  /// event the server has deleted, and returns whether it did: one it
  /// accepted a delete of, or answered a delete's 404 for, which says no
  /// live event has the id for anyone (#501).
  ///
  /// The server deleted it for everyone, so unlike [forgetEvent] this goes
  /// past the current user: in one transaction it deletes every user's
  /// access rows, and the event with its occurrences, roster, policy and its
  /// dates' own rules. And it takes no [lastWrite] mark. A mark guards a
  /// read's 404 against a newer answer the server may have sent, and nothing
  /// restores a deleted event, so an event written since is removed too
  /// (#501).
  ///
  /// The delete is kept for the rest of the session, at a ticket taken when
  /// this is called (#589): a hydrate page or a detail read sent before it
  /// writes nothing of the event when it lands, and one sent after can. It
  /// is in memory, so a restart forgets it, as it does every ticket.
  ///
  /// It writes the event, its occurrences, its roster, its policy, its dates'
  /// own rules and everyone's access to it, so [watchEvent] emits null and
  /// [watchAttendingEvents] and [watchAttendingEventListItems] emit their
  /// list without it, when it removed something.
  ///
  /// Returns true when it removed the event. Returns false, and changes
  /// nothing, when the event is `isDirty` or `isLocalOnly`: the sync queue
  /// owns those until the server acknowledges them, as [forgetEvent] leaves
  /// them. A delete never reaches a local-only event, since the server has
  /// never heard of it. Returns false too when nothing is cached under [id],
  /// with the delete still kept against a read sent before it.
  Future<bool> removeDeletedEvent(String id);

  /// Writes [occurrence], which a date write returned, over the cached one
  /// with its id, or beside its event's others when none is cached (#506).
  ///
  /// Returns false, writing nothing, when its event isn't cached, or is
  /// `isDirty` or `isLocalOnly`: the sync queue owns those, as
  /// [removeDeletedEvent] leaves them. Stamps the event's generation, as every
  /// event write does, and [watchEvent] emits.
  ///
  /// Like the other writes of a server answer, it takes a ticket when it is
  /// called (#589), for the event's details: a detail read or a hydrate page
  /// sent before it can't write the date's old copy over it, and a read sent
  /// after can. While the event is held as removed by [forgetEvent] or
  /// [removeDeletedEvent] it writes nothing and returns false, and never
  /// brings the event back.
  ///
  /// A date new to the cache arrives without its own rules, so the event's
  /// cached dates' rules read as not known after it, until the next detail
  /// read (#1009).
  Future<bool> cacheOccurrence(EventOccurrence occurrence);

  /// Writes [attendee], which an RSVP answered, over the cached roster row
  /// with its id, and onto the current user's `attending` and `household`
  /// rows when it is theirs (#508, #667, #503). Never adds a row to a roster.
  ///
  /// Returns false, writing nothing, when the event isn't cached or is
  /// `isDirty` or `isLocalOnly`, or when no such row is cached. Stamps the
  /// generation, and [watchEvent] emits.
  ///
  /// It takes a ticket when it is called (#589), for the event's roster, and
  /// for the user's own answer too when the row is theirs: a detail read or a
  /// hydrate page sent before it can't write the old answer back on the
  /// roster row or on either access row, and one sent after can. A detail
  /// read's empty roster still applies, since it says the user may not read
  /// the roster, unless a read sent after that one carried a roster. While
  /// the event is held as removed it writes nothing and returns false.
  Future<bool> cacheAttendee(EventAttendee attendee);

  /// Removes the cached roster row [attendeeId] of [eventId], whom the server
  /// removed (#510). Returns false, changing nothing, when it wasn't cached
  /// or the event is `isDirty` or `isLocalOnly`. Stamps the generation, and
  /// [watchEvent] emits.
  ///
  /// It takes a ticket when it is called (#589), for the event's roster, and
  /// for the user's own answer too when the row is theirs: a detail read sent
  /// before it can't bring the row back. Where the row is gone already, as a
  /// purge takes the user's own, the roster is still ticketed if one is
  /// cached, and this returns false. While the event is held as removed it
  /// writes nothing and returns false.
  Future<bool> removeCachedAttendee({
    required String eventId,
    required String attendeeId,
  });

  /// Writes [event], the row a cancel, reopen, archive, unarchive or event
  /// edit returned, over the cached one with its id (#502).
  ///
  /// It writes the event's own columns, its cancel reason and time among
  /// them, so a reopen's null clears a cached reason.
  ///
  /// Where the row is cancelled, it writes the cached dates too, as the
  /// server's cancel does (#724): a Confirmed date is cancelled with the
  /// event's reason and time, and ended by then if it was live, and a Proposed
  /// one is declined. Every other date stays as it was, and so do they all
  /// under a row that isn't cancelled: a reopen brings no date back. It leaves
  /// the policy, roster and access alone: the answer carries none of them.
  ///
  /// Returns false, writing nothing, when the event isn't cached, or is
  /// `isDirty` or `isLocalOnly`: the sync queue owns those, as
  /// [cacheOccurrence] leaves them. Stamps the event's generation, as every
  /// event write does, and [watchEvent] emits.
  ///
  /// Like the other writes of a server answer, it takes a ticket when it is
  /// called (#589), for the event's details: a detail read or a hydrate page
  /// sent before it can't write the old row over it. While the event is held
  /// as removed by [forgetEvent] or [removeDeletedEvent] it writes nothing and
  /// returns false.
  Future<bool> cacheEventRow(Event event);

  /// Writes [policy], the rules a policy edit returned, over the cached
  /// ones of `policy.eventId` (#500).
  ///
  /// It writes the policy's own columns, its rule lists and override scope
  /// among them (#1009), and leaves the event row, dates, the dates' own
  /// rules, roster and access alone: the answer carries none of them. A rule
  /// list [policy] doesn't carry keeps the cached one.
  ///
  /// Returns false, writing nothing, when the event isn't cached, or is
  /// `isDirty` or `isLocalOnly`: the sync queue owns those, as
  /// [cacheEventRow] leaves them. Stamps the event's generation, and
  /// [watchEvent] emits.
  ///
  /// Like the other writes of a server answer, it takes a ticket when it is
  /// called (#589), for the event's details and its rules: a detail read sent
  /// before it can't write the old policy over it. While the event is held as
  /// removed it writes nothing and returns false.
  Future<bool> cacheEventPolicy(EventPolicy policy);

  /// Writes [policy], the rules a date's own-rules edit returned, over the
  /// cached ones of the date `policy.occurrenceId` of [eventId] (#1010).
  ///
  /// It writes that date's row alone, replacing the earlier one or adding it
  /// when the date had no rules, and leaves the event row, its policy, the
  /// other dates' rules, roster and access alone. It keeps the read flag as
  /// it found it: the edit's answer carries one date's rules, so it can't say
  /// that every date's are known (a list read's cache stays unread), and it
  /// can't make known rules unknown (a detail read's stay read).
  ///
  /// Returns false, writing nothing, when the event isn't cached, is
  /// `isDirty` or `isLocalOnly` (the sync queue owns those, as
  /// [cacheEventPolicy] leaves them), or doesn't hold the date. Stamps the
  /// event's generation, and [watchEvent] emits.
  ///
  /// Like the other writes of a server answer, it takes a ticket when it is
  /// called (#589), for the event's rules (#1359): a detail read sent before
  /// it can't write the old rules over it, and still writes its details. While
  /// the event is held as removed it writes nothing and returns false.
  Future<bool> cacheOccurrencePolicy({
    required String eventId,
    required EventOccurrencePolicy policy,
  });

  /// Removes the cached date [occurrenceId] of [eventId], which the server
  /// removed (#506), with its own rules (#1009).
  ///
  /// Returns false, changing nothing, when it wasn't cached, or the event is
  /// `isDirty` or `isLocalOnly`. Stamps the event's generation when it
  /// removes one, and [watchEvent] emits. It is ticketed as [cacheOccurrence]
  /// is (#589): a detail read sent before it can't bring the date back.
  Future<bool> removeCachedOccurrence({
    required String eventId,
    required String occurrenceId,
  });

  /// Watches the events the current user has `attending` access to, in the
  /// list's order: newest created first, the higher id first on a tie. An
  /// event they only read is left out, and one they declined or haven't
  /// answered is in: see [EventAccessSource.attending].
  ///
  /// Emits a fresh list when a write changes this user's attending events:
  /// each [cacheEvent], each page [cacheEvents] writes, once for the whole
  /// page, each purge that removed something, and each [removeDeletedEvent]
  /// that did. A purge that removes nothing writes nothing and emits nothing.
  /// A write that leaves the list as it was, such as another user's, may
  /// still emit it unchanged.
  Stream<List<Event>> watchAttendingEvents();

  /// Watches the same events as [watchAttendingEvents], in the same order,
  /// each with its occurrences and the current user's own attendance (#497).
  ///
  /// The occurrences come in the server's order, `sortOrder` then id, and an
  /// event with none has an empty list. The attendance is the answer the list
  /// carried, kept with their `attending` access (#667), else the one kept
  /// with their `household` access (#503), else their own row on the cached
  /// roster, as [getCurrentUserAttendance] answers it. Null
  /// where neither names them, which means not known. Each read keeps the two
  /// in step where it can, and where they still differ, as when the list
  /// answered for an attendee id a roster cached before the user left and
  /// was invited back doesn't hold, the list's is the newer news. Another
  /// user's answer, or their row on the same roster, is never this user's.
  ///
  /// The attendance also carries where the user stands in the event's chat
  /// (#1439), from their access rows.
  ///
  /// Re-emits when an event, its occurrences, this user's answer or their
  /// attendee row changes, and on each write [watchAttendingEvents] emits
  /// for. As there, a write that changes nothing here may still emit the list
  /// unchanged.
  Stream<List<EventListItem>> watchAttendingEventListItems();

  /// Watches the events the current user has `household` access to whose
  /// `householdId` is [householdId] (#503), each as
  /// [watchAttendingEventListItems] builds an item: with its occurrences and
  /// the user's own answer. An event the user's own list has yet to cache,
  /// as after a failed hydrate, still carries the answer the household's list
  /// sent. In the same order, newest created first; the caller sorts by date.
  Stream<List<EventListItem>> watchHouseholdEventListItems(String householdId);

  // ── The queued create (#499) ───────────────────────────────────────────

  /// Creates the event [draft] describes, with the current user as its host.
  ///
  /// Writes the event locally with `isLocalOnly` and `isDirty` set, and
  /// enqueues a [CreateEventOperation] carrying [draft], in one transaction:
  /// if the enqueue fails, nothing is written. The event is listed and read
  /// at once, for the current user alone.
  ///
  /// The local event is what the server makes of [draft]:
  ///
  /// - its title trimmed, and where [draft] leaves them null, the type and
  ///   reach the server defaults to, a casual gathering for friends;
  /// - `planning` for a poll, with each date `proposed`, and otherwise
  ///   `scheduled`, with each date `confirmed` now;
  /// - each occurrence's `sortOrder` its position in [draft];
  /// - a roster of the current user alone, as host and attending.
  ///
  /// It has no policy and no invitees. The reconcile brings both.
  ///
  /// This does not contact the server. The sync queue sends the op and calls
  /// [reconcileCreatedEvent] with the answer. Until then the event belongs to
  /// the queue: no read writes over it, and no purge, [forgetEvent] or
  /// [removeDeletedEvent] removes it.
  ///
  /// Returns the local event, the `syncQueueId` of its op, which the caller
  /// passes to [reconcileCreatedEvent] so the op closes with it, and the
  /// `operation` as it was queued. A caller that sends it inline sends that
  /// `operation`, so the send carries every field a later drain's would.
  ///
  /// Throws [ArgumentError], before any write, for a draft the server is
  /// sure to refuse, since a queued create it refuses is parked on its first
  /// attempt: a blank title, more than one occurrence on a Fixed event, what
  /// [EventDraft.checkSendable] refuses, and a household created on this
  /// device that the server has yet to confirm, whose id it has never heard
  /// of. A household confirmed since, under the server's id, is sent and
  /// cached under that id. The url is the one field left to the caller to
  /// check, as [EventDraft.checkSendable] explains.
  Future<QueuedEventCreate> create(EventDraft draft);

  /// Creates the event [draft] describes in place of the refused create
  /// [syncQueueId] names, whose local event is [localId] (#590).
  ///
  /// The discard, as [discardQueuedOp] does it, and the [create] are one
  /// transaction. If either fails, the refused create and its event stay as
  /// they were, so what the user had saved is never lost to a change of it.
  ///
  /// Where [localId] went is recorded with them, for every tab over this
  /// database. So a second form open on the same refused create finds the
  /// event the first one made, and doesn't make another.
  ///
  /// Only a create whose refusal is still on record is discarded. One retried
  /// since has none, even once its retries run out: the server may have that
  /// event, and a new create would be a second one.
  ///
  /// Where [syncQueueId] can't be discarded, as when another tab retried,
  /// replaced or discarded it, or a hydrate settled it, this looks for what
  /// became of [localId]:
  ///
  /// - the event is there, under [localId] or the id it went to →
  ///   [EventCreateStands], and nothing is written;
  /// - it was discarded, or what took its place was → [draft] is created all
  ///   the same, in the place of every version of the event. A form still open
  ///   on another version then finds this one.
  ///
  /// [counted] is kept on the new op, as [CreateEventOperation.counted].
  ///
  /// Throws as [create] does, and as [discardQueuedOp] does for another
  /// repository's op. Either way nothing is written.
  Future<EventCreateReplacement> replaceQueuedCreate({
    required String syncQueueId,
    required String localId,
    required EventDraft draft,
    required bool counted,
  });

  /// Replaces the local event [create] wrote under [localId] with [server],
  /// the event the server made of it, in one transaction.
  ///
  /// The local event is removed with its occurrences, roster and access,
  /// while it is still `isLocalOnly`. Unless [deleted], [server] is then
  /// cached by the rules [cacheEvent] writes a read by: as attended, or as
  /// [EventAccessSource.read] where its roster leaves the current user off.
  /// Where its id differs from [localId] the move is recorded for
  /// [reconciledEventId]. When [completedSyncQueueId] is given, that queue
  /// entry is completed in the same transaction. If any step throws, all of
  /// it rolls back.
  ///
  /// The answer takes a ticket when it is called (#589), for every part
  /// it carries, so a page or a detail read sent before it can't write its
  /// older copy over [server]'s.
  ///
  /// The create may have settled already, by a hydrate when its answer was
  /// slow ([cacheEvents]), or by an earlier answer (#599). Once [localId]'s
  /// move onto [server]'s id is stored, by whichever tab, this completes the
  /// queue entry and writes nothing else: an edit or an RSVP made since
  /// stands, and an event forgotten or deleted since stays gone. The roster
  /// this answer carries is then left to the next detail read. A [deleted]
  /// one still removes the event.
  ///
  /// Where the create had not settled, a copy of [server] a hydrate cached
  /// beside the local event is written over, and one forgotten or deleted is
  /// brought back. The cache holds one event, under the server's id. A repeat
  /// of the create answers with the event as its creator may read it now, so
  /// one who has left it since is not listed as attending it, even where a
  /// hydrate cached it as attended first, and one who has lost read on it
  /// gets an empty roster and no policy, which mean what they mean to
  /// [cacheEvent]. The create's answer embeds each attendee's role and not
  /// their user, so it names no one: an attendee keeps the name a cached
  /// roster already gave them, and the rest come with the next detail read.
  ///
  /// [deleted] is for a repeat of a create whose event was deleted since:
  /// the local event goes, and so does a copy a hydrate cached under
  /// [server]'s id, for every user, since the server deleted it for
  /// everyone. Nothing is cached in its place, and no move is recorded, so
  /// a screen holding [localId] finds the event gone.
  Future<void> reconcileCreatedEvent(
    EventSnapshot server, {
    required String localId,
    required bool deleted,
    String? completedSyncQueueId,
  });

  /// The id of the event [reconcileCreatedEvent], or a [cacheEvents] page that
  /// settled the create, replaced [localId] with, or null if neither has:
  /// before the reconcile, when the server kept the local id, when the event
  /// was deleted before the create was answered, and when a reconcile rolled
  /// back.
  ///
  /// Also the local id of the event [replaceQueuedCreate] put in [localId]'s
  /// place, which moves on in turn once its own create lands. A caller that
  /// follows a move asks again of the id it was given.
  ///
  /// For a screen that holds an event by its local id when the id changes
  /// under it: one open during the reconcile, or one opened on the local id
  /// afterwards. The local event is gone by then, so the local id reads as
  /// an event that is not cached.
  ///
  /// The move is stored with the reconcile, so it is found whichever
  /// repository made it, another tab's over the same database included, and
  /// after a reload. This answers from the moves this repository last
  /// recorded or read: its own reconciles, and the watched event's move,
  /// which it reads before delivering each [watchEvent] emission. A
  /// subscriber that checks this for the event it watches on every emission
  /// therefore sees a move on the emission that drops the local event. Asked
  /// before [watchEvent] has emitted for [localId], it may answer null for a
  /// move another repository made.
  ///
  /// Never throws, including after disposal.
  String? reconciledEventId(String localId);

  /// Discards the queued event create [syncQueueId] names, and the local
  /// event [create] wrote for it.
  ///
  /// Only for a create that is stuck: the server refused it, or its retries
  /// ran out. The event is deleted with its occurrences, roster and access,
  /// and the queue entry with them through
  /// `SyncQueueRepository.discardStuck`, in one transaction; a create that
  /// isn't stuck by then, such as one another tab retried, changes nothing.
  /// Only an event still [Event.isLocalOnly] is deleted. If the server did
  /// make it, a lost answer being how the retries ran out, the next hydrate
  /// brings it back.
  ///
  /// A completed or unknown entry changes nothing. A payload that won't
  /// decode is deleted, with the local event it names where it is an event
  /// create ([CreateEventOperation.localIdOf]), as one a newer build queued
  /// may be. Returns whether the entry
  /// was deleted. Throws [ArgumentError] for a collection or household op,
  /// before any write.
  Future<bool> discardQueuedOp(String syncQueueId);
}
