import 'package:drift/drift.dart';

import 'package:drift_storage/src/tables/event_table.dart';

/// Which users each cached event was sent to (#496): one row per user, event
/// and [source], shaped like `GameAccessTable` (#434).
///
/// `events` holds each event once per server, shared by every user signed in
/// to it on this device. Every event read returns only events the reading user
/// has a row here for, so one user can't list or look up an event the server
/// sent only to another.
///
/// - **[source] is part of the key.** An event a user both attends and has
///   read keeps both reasons, so removing one can't take away the other.
/// - **`attending` rows come from the list, `read` rows from a detail read,
///   `household` rows from a household's list.**
///   The `GET /events` hydrate writes `attending` rows, and its purge removes
///   only the signed-in user's: their list speaks for their own attendance,
///   not anyone else's. A `GET /events/:id` the user made writes a `read` row,
///   which that purge leaves alone. A household's list writes `household`
///   rows (#503), which only its own purge removes, and the user leaving the
///   household (#779).
/// - **An `attending` row keeps the list's answer (#667), and a `household`
///   row its list's (#503).** Each list carries the user's own attendance on
///   every row, and its pass writes it here, on the row it already writes for
///   them. The `GET /events` purge removes the `attending` row, and the
///   answer with it, and clears the answer on the `household` row, whether or
///   not an `attending` row was beside it (#780). It isn't put on the roster:
///   one row on an event with no roster cached would read as a roster of one.
/// - **An event goes with its last row.** Once no row is left for an event, it
///   is deleted, with its occurrences, roster and policy.
/// - **Indexed on [eventId].** The primary key leads with [userId], so it
///   can't find an event's rows. Two lookups need them: the check for a last
///   row, and SQLite's foreign key check on every change to an `events` key.
///   Without the index, each scans the whole table.
@TableIndex(name: 'event_access_event_id_idx', columns: {#eventId})
class EventAccessTable extends Table {
  TextColumn get userId => text()();
  TextColumn get eventId => text().references(EventsTable, #id)();

  /// [eventAccessSourceAttending], [eventAccessSourceRead] or
  /// [eventAccessSourceHousehold].
  TextColumn get source => text()();

  /// The user's own answer as the `GET /events` row carried it (#667): their
  /// attendee id, `EventParticipationStatus` and `EventRole` by wire name,
  /// stored as `event_attendees` stores them, and when they last answered.
  ///
  /// Set only on `attending` and `household` rows, all four from one answer.
  /// Every write of an answer goes on both, where the rows exist, so they
  /// agree. Null on a row the list carried no answer for, or hasn't written
  /// since v15, and the list item then falls back to the user's own row on a
  /// cached roster. A detail read that carries an answer writes it here
  /// where the rows exist, and adds none.
  TextColumn get attendeeId => text().nullable()();
  TextColumn get attendanceStatus => text().nullable()();
  TextColumn get attendanceRole => text().nullable()();
  DateTimeColumn get rsvpDate => dateTime().nullable()();

  /// Whether this user's own detail read was shown the event's roster (#567):
  /// true when it carried at least one attendee, false when it carried none.
  ///
  /// Set only on `read` rows, by a write under the `read` source: a detail
  /// read, which is the one read that speaks for the roster, and the reconcile
  /// of a queued create, which writes the server's copy by a read's rules. A
  /// list row, which carries none, never touches it. A cached roster is served
  /// to a user it names and to one whose `read` row has this set, so it covers
  /// household members and staff without the client copying the server's role
  /// table. A row written before v17 holds false until the user's next detail
  /// read.
  ///
  /// The attendance purge also clears it, on the events it purges (#567): the
  /// flag can't tell whether the server showed the roster because the user
  /// attended, and the purge is the server saying they no longer do. So a
  /// household member whose answer the purge clears reads the roster empty
  /// until their next detail read, though the server still shows it. A
  /// household's purge leaves it, as a household's list says nothing of the
  /// roster.
  ///
  /// Leaving the household clears it too (#779), on every event of it: the
  /// server may have shown the user the roster as a member. A detail read in
  /// flight while they left can set it again, or cache the event again with a
  /// `read` row. That isn't stopped, since the server may still serve them the
  /// event. Their next detail read corrects both.
  /// False also answers for an event with no roster cached: the user reads it
  /// empty, as withheld, not null (#585). Besides a read the server refused
  /// the roster, that covers a flag a purge or a leave cleared, a row from
  /// before v17, and a read whose roster a newer purge kept out. Each says
  /// less than the server might, never more, until the next detail read. It
  /// says nothing of a user whose `attending` or `household` row holds an
  /// answer: they joined since, and read null.
  BoolColumn get rosterShown => boolean().withDefault(const Constant(false))();

  /// Where the user stands in the event's chat (#1439): the sequence of the
  /// last message that counts as read, and the count past it. Null where none
  /// is known. Both are set together.
  ///
  /// Unlike the answer's columns, they are written on every row of the user's
  /// for the event, `read` rows included, as a detail read and marking the
  /// chat read both say where they stand. A write never lowers a row's read
  /// position, so an answer to a read sent before the chat was read can't
  /// bring its count back. A read saying there is no standing clears them, as
  /// do the purges. A row added later takes the standing the others hold, so a
  /// user's rows for one event agree, and a reader may take any of them.
  IntColumn get chatLastReadSequence => integer().nullable()();
  IntColumn get chatUnreadCount => integer().nullable()();

  @override
  Set<Column> get primaryKey => {userId, eventId, source};

  @override
  String get tableName => 'event_access';
}

/// The source of an access row the `GET /events` hydrate wrote: an event the
/// user attends. It is the only source that hydrate's purge removes, and only
/// from the signed-in user's rows.
const String eventAccessSourceAttending = 'attending';

/// The source of an access row a `GET /events/:id` the user made wrote: an
/// event they read by id, whether or not they attend it.
const String eventAccessSourceRead = 'read';

/// The source of an access row a household's event list wrote (#503): an
/// event the household showed the user. Only that household's purge removes
/// it, from the signed-in user's rows, and a user leaving the household, from
/// theirs (#779).
const String eventAccessSourceHousehold = 'household';
