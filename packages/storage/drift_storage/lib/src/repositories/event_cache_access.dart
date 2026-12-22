import 'package:drift/drift.dart';
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/tables/event_access_table.dart';

/// Takes the events of [householdIds] from [userIds], whose memberships of
/// them are going (#779).
///
/// A household's event list shows a member its events, and no pass runs for a
/// household that has left the user's list, so nothing else would take back
/// what it showed them. Of each user's:
///
/// - Their `household` access goes, and an event with no access left from any
///   user goes with it.
/// - Their record that a detail read showed them a roster is cleared, on every
///   event of the household they have read, listed or not: they may have been
///   shown it as a member. They read the roster empty until their next detail
///   read.
/// - Their `attending` and `read` access and their own roster rows stay. They
///   may attend an event still, and the server may still serve them one by id.
///
/// An event the sync queue owns is left alone, as by every purge.
///
/// Run it inside the transaction that deletes the member rows. The row is what
/// says the user has gone, so no generation is checked, as a list's purge does.
Future<void> forgetHouseholdEvents(
  ServerDatabase db, {
  required Iterable<String> householdIds,
  required Iterable<String> userIds,
}) async {
  if (householdIds.isEmpty || userIds.isEmpty) return;

  final events = db.eventsTable;
  final theirs = db.selectOnly(events)
    ..addColumns([events.id])
    ..where(
      events.householdId.isIn(householdIds) &
          events.isDirty.equals(false) &
          events.isLocalOnly.equals(false),
    );
  final eventIds = {
    for (final row in await theirs.get()) row.read(events.id)!,
  };
  if (eventIds.isEmpty) return;

  await (db.update(db.eventAccessTable)..where(
        (t) =>
            t.userId.isIn(userIds) &
            t.source.equals(eventAccessSourceRead) &
            t.eventId.isIn(eventIds),
      ))
      .write(const EventAccessTableCompanion(rosterShown: Value(false)));
  final removed =
      await (db.delete(db.eventAccessTable)..where(
            (t) =>
                t.userId.isIn(userIds) &
                t.source.equals(eventAccessSourceHousehold) &
                t.eventId.isIn(eventIds),
          ))
          .goAndReturn();
  await deleteUnreachableEvents(db, {for (final row in removed) row.eventId});
}

/// Deletes each of [eventIds] that no user, by any source, has an access
/// row for any longer, with its occurrences, roster, policy and its dates'
/// rules: an event no read can reach.
///
/// The children go first, for their foreign keys, none of which cascades.
/// This is the only delete of an `events` row, so every child table is
/// cleared here. Run inside the transaction that removed the access.
Future<void> deleteUnreachableEvents(
  ServerDatabase db,
  Set<String> eventIds,
) async {
  await (db.delete(
    db.eventOccurrencesTable,
  )..where((t) => _unreachable(db, t.eventId, eventIds))).go();
  await (db.delete(
    db.eventAttendeesTable,
  )..where((t) => _unreachable(db, t.eventId, eventIds))).go();
  await (db.delete(
    db.eventPoliciesTable,
  )..where((t) => _unreachable(db, t.eventId, eventIds))).go();
  await (db.delete(
    db.eventOccurrencePoliciesTable,
  )..where((t) => _unreachable(db, t.eventId, eventIds))).go();
  await (db.delete(
    db.eventsTable,
  )..where((t) => _unreachable(db, t.id, eventIds))).go();
}

/// Whether [eventId] is one of [eventIds] that no user, by any source, has
/// an access row for any longer.
Expression<bool> _unreachable(
  ServerDatabase db,
  Expression<String> eventId,
  Set<String> eventIds,
) {
  final access = db.eventAccessTable;
  return eventId.isIn(eventIds) &
      eventId.isNotInQuery(
        db.selectOnly(access)
          ..addColumns([access.eventId])
          ..where(access.eventId.isIn(eventIds)),
      );
}
