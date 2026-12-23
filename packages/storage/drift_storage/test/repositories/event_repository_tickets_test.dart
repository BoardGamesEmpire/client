import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:drift_storage/src/databases/server_database.dart';
import 'package:drift_storage/src/repositories/event_repository_impl.dart';
import 'package:drift_storage/src/repositories/sync_queue_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

import '../support/event_fixture.dart';
import '../support/fixed_clock.dart';

// Request tickets order the server copies of one event (#589). A read takes
// its ticket as its request goes out, a write's answer takes one when it
// arrives, and a copy older than the newest one that touched the same part of
// the event is skipped, whatever order the copies reach the cache in. An
// event has four parts: its details, the rules only a detail read carries, its
// roster and the viewer's own answer.
// A forget or a delete is a removal kept for the session: an older copy no
// longer brings the event back.

const _kMe = 'user-me';
const _kOther = 'user-other';

final _clock = FixedClockService(DateTime.utc(2026, 10, 26, 12));

void main() {
  late ServerDatabase db;
  late EventRepositoryImpl repo;

  /// [userId]'s repository over the same database, with a queue of its own,
  /// as the session scope wires it. A second one is another user's session.
  EventRepositoryImpl repoFor(String userId) => EventRepositoryImpl(
    db,
    userId: userId,
    syncQueue: SyncQueueRepositoryImpl(db, _clock, userId: userId),
    clock: _clock,
  );

  setUp(() async {
    db = inMemoryServerDatabase();
    repo = repoFor(_kMe);
    await seedMembership(db, _kMe);
  });

  tearDown(() => db.close());

  /// The current user's place on `e-1`'s roster, answering [status].
  EventAttendee me([
    EventParticipationStatus status = EventParticipationStatus.invited,
  ]) => testAttendee('att-me', userId: _kMe).copyWith(status: status);

  EventAttendee other([
    EventParticipationStatus status = EventParticipationStatus.attending,
  ]) => testAttendee('att-other', userId: _kOther).copyWith(status: status);

  /// `e-1` as a detail read returns it: dates, a roster of the user and one
  /// other, and the user's own answer.
  EventSnapshot detail({
    String title = 'Game night',
    EventParticipationStatus answer = EventParticipationStatus.invited,
    EventAttendee? otherRow,
    List<EventOccurrence>? occurrences,
    EventPolicy? policy,
    List<EventOccurrencePolicy>? occurrencePolicies,
  }) => testSnapshot(
    'e-1',
    title: title,
    occurrences: occurrences,
    policy: policy,
    occurrencePolicies: occurrencePolicies,
    attendees: [me(answer), otherRow ?? other()],
    attendance: EventAttendance.fromAttendee(me(answer)),
  );

  /// `e-1` as a list page returns it: no roster, the user's own answer.
  EventSnapshot page({
    String title = 'Game night',
    EventParticipationStatus answer = EventParticipationStatus.invited,
    List<EventOccurrence>? occurrences,
    EventPolicy? policy,
  }) => testSnapshot(
    'e-1',
    title: title,
    occurrences: occurrences,
    policy: policy,
    attendance: EventAttendance.fromAttendee(me(answer)),
  );

  /// `e-1`'s date's own rules, seating [seats].
  EventOccurrencePolicy rule(int seats) =>
      testOccurrencePolicy('e-1-o1').copyWith(maxAttendees: seats);

  Future<bool> cacheDetail(
    EventSnapshot snapshot,
    int ticket, {
    EventRepositoryImpl? as,
  }) => (as ?? repo).cacheEvent(
    snapshot,
    source: EventAccessSource.read,
    ticket: ticket,
  );

  Future<void> cachePage(
    EventSnapshot snapshot,
    int ticket, {
    EventRepositoryImpl? as,
  }) => (as ?? repo).cacheEvents(
    [snapshot],
    source: EventAccessSource.attending,
    ticket: ticket,
  );

  Future<String?> title() async => (await repo.getEvent('e-1'))?.event.title;

  Future<List<String>> rosterNames() async => [
    for (final a
        in (await repo.getEvent('e-1'))?.attendees ?? <EventAttendee>[])
      a.id,
  ];

  /// What the user's `attending` access row holds as their answer.
  Future<String?> attendingAnswer() async =>
      (await (db.select(db.eventAccessTable)..where(
                (t) => t.userId.equals(_kMe) & t.source.equals('attending'),
              ))
              .getSingle())
          .attendanceStatus;

  /// What the user's own row on the cached roster holds as their answer.
  Future<EventParticipationStatus?> rosterAnswer() async =>
      (await repo.getCurrentUserAttendance('e-1'))?.status;

  final attending = EventParticipationStatus.attending.toWire();
  final invited = EventParticipationStatus.invited.toWire();

  Future<void> markDirty(String id) =>
      (db.update(db.eventsTable)..where((t) => t.id.equals(id))).write(
        const EventsTableCompanion(isDirty: Value(true)),
      );

  group('an older copy does not overwrite a newer one (#589)', () {
    test('an earlier 200 that completes after a later 200 leaves the later '
        'snapshot cached', () async {
      final earlier = repo.readTicket();
      final later = repo.readTicket();

      expect(await cacheDetail(detail(title: 'Later'), later), isTrue);
      await cacheDetail(detail(title: 'Earlier'), earlier);

      expect(await title(), 'Later');
    });

    test('an earlier page that is written after a later one leaves the later '
        'page cached', () async {
      final earlier = repo.readTicket();
      final later = repo.readTicket();

      await cachePage(page(title: 'Later'), later);
      await cachePage(page(title: 'Earlier'), earlier);

      expect(await title(), 'Later');
    });

    test(
      'cacheEvent says it wrote only when the details were written',
      () async {
        final earlier = repo.readTicket();
        final later = repo.readTicket();

        expect(await cacheDetail(detail(title: 'Later'), later), isTrue);
        // Older: its details are refused, and so nothing it carries is "the
        // event", whatever else of it the cache took.
        expect(await cacheDetail(detail(title: 'Earlier'), earlier), isFalse);
        // The same copy again is written again.
        expect(await cacheDetail(detail(title: 'Later'), later), isTrue);
      },
    );

    test('a write answer that touched no roster row does not refuse an '
        'older roster', () async {
      await cachePage(page(), repo.readTicket());
      final detailRead = repo.readTicket();

      // No roster is cached, so there is no row to change or to remove.
      expect(
        await repo.cacheAttendee(other(EventParticipationStatus.maybe)),
        isFalse,
      );
      expect(
        await repo.removeCachedAttendee(
          eventId: 'e-1',
          attendeeId: 'att-other',
        ),
        isFalse,
      );
      await cacheDetail(detail(), detailRead);

      expect(await rosterNames(), ['att-me', 'att-other']);
    });

    test('the same copy cached twice is unchanged', () async {
      final ticket = repo.readTicket();

      await cacheDetail(detail(title: 'Once'), ticket);
      await cacheDetail(detail(title: 'Twice'), ticket);

      expect(await title(), 'Twice');
    });

    test("an edit's cacheEventRow is not rolled back by a detail read sent "
        'before it', () async {
      await cacheDetail(detail(title: 'Before'), repo.readTicket());
      final sentBefore = repo.readTicket();

      final edited = testEvent('e-1', title: 'Edited');
      expect(await repo.cacheEventRow(edited), isTrue);
      await cacheDetail(detail(title: 'Before'), sentBefore);

      expect(await title(), 'Edited');
    });

    test("an edit's cacheEventPolicy is not rolled back by a detail read sent "
        'before it', () async {
      await cacheDetail(detail(policy: testPolicy()), repo.readTicket());
      final sentBefore = repo.readTicket();

      expect(
        await repo.cacheEventPolicy(testPolicy().copyWith(maxAttendees: 3)),
        isTrue,
      );
      await cacheDetail(detail(policy: testPolicy()), sentBefore);

      expect((await repo.getEvent('e-1'))!.policy!.maxAttendees, 3);
    });

    test('cacheOccurrence is not rolled back by a hydrate page read before '
        'it', () async {
      await cachePage(page(), repo.readTicket());
      final pageRead = repo.readTicket();

      final moved = testOccurrence('e-1-o1').copyWith(
        label: 'Moved',
      );
      expect(await repo.cacheOccurrence(moved), isTrue);
      await cachePage(page(), pageRead);

      final cached = (await repo.getEvent('e-1'))!.occurrences;
      expect([for (final o in cached) o.label], ['Moved']);
    });

    test('removeCachedOccurrence is not rolled back by a detail read sent '
        'before it', () async {
      final both = [
        testOccurrence('e-1-o1'),
        testOccurrence('e-1-o2', sortOrder: 1),
      ];
      await cacheDetail(detail(occurrences: both), repo.readTicket());
      final sentBefore = repo.readTicket();

      expect(
        await repo.removeCachedOccurrence(
          eventId: 'e-1',
          occurrenceId: 'e-1-o2',
        ),
        isTrue,
      );
      await cacheDetail(detail(occurrences: both), sentBefore);

      final cached = (await repo.getEvent('e-1'))!.occurrences;
      expect([for (final o in cached) o.id], ['e-1-o1']);
    });

    test('cacheAttendee is not rolled back by a detail read sent before it, '
        "for another's row", () async {
      await cacheDetail(detail(), repo.readTicket());
      final sentBefore = repo.readTicket();

      final moved = other(EventParticipationStatus.maybe);
      expect(await repo.cacheAttendee(moved), isTrue);
      await cacheDetail(detail(), sentBefore);

      final roster = (await repo.getEvent('e-1'))!.attendees!;
      expect(
        roster.singleWhere((a) => a.id == 'att-other').status,
        EventParticipationStatus.maybe,
      );
    });

    test('removeCachedAttendee is not rolled back by a detail read sent '
        'before it', () async {
      await cacheDetail(detail(), repo.readTicket());
      final sentBefore = repo.readTicket();

      expect(
        await repo.removeCachedAttendee(
          eventId: 'e-1',
          attendeeId: 'att-other',
        ),
        isTrue,
      );
      await cacheDetail(detail(), sentBefore);

      expect(await rosterNames(), ['att-me']);
    });

    test("removing the user's own row keeps the answer a page read before it "
        'does not restore', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final sentBefore = repo.readTicket();

      expect(
        await repo.removeCachedAttendee(eventId: 'e-1', attendeeId: 'att-me'),
        isTrue,
      );
      await cachePage(
        page(answer: EventParticipationStatus.attending),
        sentBefore,
      );

      expect(await attendingAnswer(), invited);
    });

    test('a hydrate page that overtakes a detail read keeps the roster and '
        'takes the page fields', () async {
      final detailRead = repo.readTicket();
      final pageRead = repo.readTicket();

      await cachePage(
        page(
          title: 'From the page',
          answer: EventParticipationStatus.attending,
        ),
        pageRead,
      );
      await cacheDetail(detail(title: 'From the detail'), detailRead);

      expect(await title(), 'From the page');
      expect(await rosterNames(), ['att-me', 'att-other']);
      // The page's answer is the newer one, on the roster row the detail
      // wrote as well as on the access row.
      expect(await attendingAnswer(), attending);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test('a detail read that lands after a newer page keeps the own row '
        'the page updated', () async {
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();
      final pageRead = repo.readTicket();

      await cachePage(
        page(answer: EventParticipationStatus.attending),
        pageRead,
      );
      await cacheDetail(
        detail(answer: EventParticipationStatus.maybe),
        detailRead,
      );

      expect(await attendingAnswer(), attending);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
      expect(await rosterNames(), ['att-me', 'att-other']);
    });

    test('a newer answer a detail read carries lands on the own roster row '
        'when the roster itself is older news', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      // Another attendee's change bumps the roster, not the user's answer.
      expect(
        await repo.cacheAttendee(other(EventParticipationStatus.maybe)),
        isTrue,
      );
      await cacheDetail(
        detail(answer: EventParticipationStatus.attending),
        detailRead,
      );

      expect(await attendingAnswer(), attending);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
      final roster = (await repo.getEvent('e-1'))!.attendees!;
      expect(
        roster.singleWhere((a) => a.id == 'att-other').status,
        EventParticipationStatus.maybe,
      );
    });

    test('the detail that overtakes a page leaves the roster to the next '
        'page, which carries none', () async {
      final pageRead = repo.readTicket();
      final detailRead = repo.readTicket();

      await cacheDetail(detail(title: 'From the detail'), detailRead);
      await cachePage(page(title: 'From the page'), pageRead);

      expect(await title(), 'From the detail');
      expect(await rosterNames(), ['att-me', 'att-other']);
    });

    test('a page read before an RSVP does not roll the answer back on either '
        'copy', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final pageRead = repo.readTicket();

      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );
      await cachePage(page(), pageRead);

      expect(await attendingAnswer(), attending);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test('a detail read sent before an RSVP does not roll the answer back on '
        'either copy', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      await repo.cacheAttendee(me(EventParticipationStatus.attending));
      await cacheDetail(detail(), detailRead);

      expect(await attendingAnswer(), attending);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test('an RSVP that lands only on the roster row is not rolled back by a '
        'page read before it', () async {
      // Opened from a link: a `read` row and the roster, no list row to copy
      // the answer onto.
      await cacheDetail(detail(), repo.readTicket());
      final pageRead = repo.readTicket();

      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );
      await cachePage(page(), pageRead);

      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test('an RSVP that lands only on the roster row is not rolled back by a '
        'detail read sent before it', () async {
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      // Another's change bumps the roster after the read went out, so the
      // read's roster is refused and only its answer is left to judge.
      expect(
        await repo.cacheAttendee(other(EventParticipationStatus.maybe)),
        isTrue,
      );
      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );
      await cacheDetail(detail(), detailRead);

      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test("a page read after an RSVP's answer is the newer copy", () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());

      await repo.cacheAttendee(me(EventParticipationStatus.attending));
      await cachePage(
        page(answer: EventParticipationStatus.maybe),
        repo.readTicket(),
      );

      expect(await attendingAnswer(), EventParticipationStatus.maybe.toWire());
    });

    test('an older page with no answer row to write still records the event '
        'the user attends', () async {
      final older = repo.readTicket();
      final newer = repo.readTicket();

      await cacheDetail(detail(title: 'Newer'), newer);
      await cachePage(page(title: 'Older'), older);

      expect(await title(), 'Newer');
      expect(
        await (db.select(db.eventAccessTable)..where(
              (t) => t.userId.equals(_kMe) & t.source.equals('attending'),
            ))
            .get(),
        hasLength(1),
      );
    });

    test('a detail read with an empty roster hides the roster even after a '
        'newer RSVP ticketed it', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );
      // The server refuses the roster to this read, sent before the RSVP.
      await cacheDetail(
        testSnapshot('e-1', attendees: const []),
        detailRead,
      );

      expect(await rosterNames(), isEmpty);
    });

    test("an older detail read's empty roster leaves the roster a newer "
        'detail read showed, even after a newer RSVP', () async {
      final olderRead = repo.readTicket();
      await cacheDetail(detail(), repo.readTicket());
      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );

      // The server refused the roster to the older read, and showed it to
      // the newer one: the newer read is the newer news about who may read
      // it.
      await cacheDetail(testSnapshot('e-1', attendees: const []), olderRead);

      expect(await rosterNames(), ['att-me', 'att-other']);
      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test("an older detail read's empty roster applies when a newer one's "
        'write failed', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      expect(await rosterNames(), ['att-me', 'att-other']);
      final olderRead = repo.readTicket();
      final newerRead = repo.readTicket();

      // Both reads are refused the roster. The newer one's write fails, here
      // on a date named twice, after it has taken its tickets.
      final twice = testOccurrence('e-1-o9');
      await expectLater(
        cacheDetail(
          testSnapshot('e-1', attendees: const [], occurrences: [twice, twice]),
          newerRead,
        ),
        throwsA(anything),
      );
      await cacheDetail(testSnapshot('e-1', attendees: const []), olderRead);

      expect(await rosterNames(), isEmpty);
    });

    test('a detail read older than a page that says the user has no answer '
        'does not put their roster row back', () async {
      final detailRead = repo.readTicket();

      // A household's list row with no answer: the user isn't attending.
      await repo.cacheEvents(
        [testSnapshot('e-1')],
        source: EventAccessSource.household,
        ticket: repo.readTicket(),
      );
      await cacheDetail(
        detail(answer: EventParticipationStatus.attending),
        detailRead,
      );

      expect(await rosterNames(), ['att-other']);
      expect(await rosterAnswer(), isNull);
    });

    test('a detail read older than an answer under a new attendee id puts '
        "the user's row under that id", () async {
      final detailRead = repo.readTicket();

      // The user left and was invited back: the page's answer names the new
      // row, and the older roster the old one.
      await cachePage(
        testSnapshot(
          'e-1',
          attendance: const EventAttendance(
            attendeeId: 'att-me-again',
            status: EventParticipationStatus.attending,
          ),
        ),
        repo.readTicket(),
      );
      await cacheDetail(detail(), detailRead);

      expect(
        await rosterNames(),
        unorderedEquals(['att-me-again', 'att-other']),
      );
      final own = await repo.getCurrentUserAttendance('e-1');
      expect(own?.id, 'att-me-again');
      expect(own?.status, EventParticipationStatus.attending);
    });

    test('an older page does not put back the attending row a newer detail '
        'read took away', () async {
      await cachePage(page(), repo.readTicket());
      final pageRead = repo.readTicket();

      // The user left: the detail read carries no answer, and a roster
      // without them.
      await cacheDetail(
        testSnapshot('e-1', attendees: [other()]),
        repo.readTicket(),
      );
      expect(await repo.watchAttendingEvents().first, isEmpty);
      await cachePage(page(), pageRead);

      expect(await repo.watchAttendingEvents().first, isEmpty);
    });

    test(
      'the attending row an older page adds keeps the newer answer',
      () async {
        final pageRead = repo.readTicket();

        // A household's list row carries the newer answer first.
        await repo.cacheEvents(
          [page(answer: EventParticipationStatus.attending)],
          source: EventAccessSource.household,
          ticket: repo.readTicket(),
        );
        await cachePage(page(), pageRead);

        expect(await attendingAnswer(), attending);
      },
    );

    test('a household row an older page adds keeps the newer RSVP on the '
        'roster row, for an older attending page after it', () async {
      final householdRead = repo.readTicket();
      final pageRead = repo.readTicket();
      // Opened from a link: a `read` row and the roster, no list row.
      await cacheDetail(detail(), repo.readTicket());
      expect(
        await repo.cacheAttendee(me(EventParticipationStatus.attending)),
        isTrue,
      );

      await repo.cacheEvents(
        [page()],
        source: EventAccessSource.household,
        ticket: householdRead,
      );
      await cachePage(page(), pageRead);

      expect(await attendingAnswer(), attending);
      expect(
        (await (db.select(db.eventAccessTable)..where(
                  (t) => t.userId.equals(_kMe) & t.source.equals('household'),
                ))
                .getSingle())
            .attendanceStatus,
        attending,
      );
    });

    test('removing a row a purge took already keeps a detail read sent '
        'before it from putting the row back', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());

      // The attending purge takes the user's own roster row; the `read` row
      // keeps the event cached.
      expect(
        await repo.purgeAttendanceAbsentFrom(
          const {},
          purgeable: await repo.purgeableAttendance(),
          ticket: repo.readTicket(),
        ),
        {'e-1'},
      );
      // Sent after the purge, so only the removal's own ticket is newer.
      final detailRead = repo.readTicket();
      expect(
        await repo.removeCachedAttendee(eventId: 'e-1', attendeeId: 'att-me'),
        isFalse,
      );
      await cacheDetail(detail(), detailRead);

      final rows = await (db.select(
        db.eventAttendeesTable,
      )..where((t) => t.eventId.equals('e-1'))).get();
      expect([for (final row in rows) row.id], ['att-other']);
    });

    test('reconcileCreatedEvent is not rolled back by a page read before the '
        'create answer', () async {
      final created = await repo.create(
        EventDraft(
          title: 'Game night',
          occurrences: [
            EventOccurrenceDraft(startDate: DateTime.utc(2026, 11)),
          ],
        ),
      );
      final pageRead = repo.readTicket();

      await repo.reconcileCreatedEvent(
        testSnapshot(
          'e-1',
          title: 'From the create',
          attendees: [me(EventParticipationStatus.attending)],
        ),
        localId: created.event.id,
        deleted: false,
        completedSyncQueueId: created.syncQueueId,
      );
      await cachePage(page(title: 'From the page'), pageRead);

      expect(await title(), 'From the create');
    });

    test('an older copy of an event a purge removed writes nothing, and '
        'leaves no access row behind', () async {
      final older = repo.readTicket();
      final newer = repo.readTicket();
      await cachePage(page(), newer);

      final purged = await repo.purgeAttendanceAbsentFrom(
        const {},
        purgeable: await repo.purgeableAttendance(),
        ticket: repo.readTicket(),
      );
      expect(purged, {'e-1'});
      await cachePage(page(title: 'Older'), older);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await db.select(db.eventAccessTable).get(), isEmpty);
      expect(await db.select(db.eventsTable).get(), isEmpty);
    });

    test(
      'an older page of an event a purge removed leaves no event row '
      'behind, though the last write before the purge was older still',
      () async {
        // The page's details admit it, as nothing newer wrote them; its answer
        // doesn't, as the purge's is newer, and without one no access row
        // goes on: an `events` row no read can reach.
        await cachePage(page(), repo.readTicket());
        final older = repo.readTicket();
        expect(
          await repo.purgeAttendanceAbsentFrom(
            const {},
            purgeable: await repo.purgeableAttendance(),
            ticket: repo.readTicket(),
          ),
          {'e-1'},
        );
        await cachePage(page(title: 'Older'), older);

        expect(await repo.getEvent('e-1'), isNull);
        expect(await db.select(db.eventAccessTable).get(), isEmpty);
        expect(await db.select(db.eventsTable).get(), isEmpty);
      },
    );

    test('an older page of an event a purge removed leaves a detail read '
        'sent before both free to bring the event back', () async {
      await cachePage(page(), repo.readTicket());
      final detailRead = repo.readTicket();
      final pageRead = repo.readTicket();
      expect(
        await repo.purgeAttendanceAbsentFrom(
          const {},
          purgeable: await repo.purgeableAttendance(),
          ticket: repo.readTicket(),
        ),
        {'e-1'},
      );
      await cachePage(page(title: 'Older page'), pageRead);
      expect(await db.select(db.eventsTable).get(), isEmpty);

      expect(await cacheDetail(detail(title: 'Detail'), detailRead), isTrue);

      expect(await title(), 'Detail');
      expect(
        [
          for (final row in await (db.select(
            db.eventAccessTable,
          )..where((t) => t.userId.equals(_kMe))).get())
            row.source,
        ],
        ['read'],
      );
    });

    test('a detail read sent before a purge puts back neither the answer nor '
        'the roster it took', () async {
      await cachePage(page(), repo.readTicket());
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      // Page 1 leaves the event out; the `read` row keeps it cached.
      expect(
        await repo.purgeAttendanceAbsentFrom(
          const {},
          purgeable: await repo.purgeableAttendance(),
          ticket: repo.readTicket(),
        ),
        {'e-1'},
      );
      expect(
        await cacheDetail(
          detail(title: 'Older', answer: EventParticipationStatus.attending),
          detailRead,
        ),
        isTrue,
      );

      // The details are the older read's, which the page says nothing of.
      expect(await title(), 'Older');
      final rows = await (db.select(
        db.eventAttendeesTable,
      )..where((t) => t.eventId.equals('e-1'))).get();
      expect([for (final row in rows) row.id], ['att-other']);
      expect(await rosterAnswer(), isNull);
      final read =
          await (db.select(db.eventAccessTable)..where(
                (t) => t.userId.equals(_kMe) & t.source.equals('read'),
              ))
              .getSingle();
      expect(read.rosterShown, isFalse);
    });

    test('a newer answer of none beats the roster row it left in place, for '
        'an older roster and an older page', () async {
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();
      final pageRead = repo.readTicket();

      // A household's list row with no answer: the user has no place on the
      // event. Their cached roster row stays as it was (#667).
      await repo.cacheEvents(
        [testSnapshot('e-1')],
        source: EventAccessSource.household,
        ticket: repo.readTicket(),
      );

      await cacheDetail(
        detail(answer: EventParticipationStatus.attending),
        detailRead,
      );
      expect(await rosterNames(), ['att-other']);
      expect(await rosterAnswer(), isNull);

      await cachePage(page(), pageRead);
      expect(await repo.watchAttendingEvents().first, isEmpty);
    });

    test('a newer answer under a new attendee id beats the roster row it '
        'left in place, for an older roster', () async {
      await cacheDetail(detail(), repo.readTicket());
      final detailRead = repo.readTicket();

      await cachePage(
        testSnapshot(
          'e-1',
          attendance: const EventAttendance(
            attendeeId: 'att-me-again',
            status: EventParticipationStatus.attending,
          ),
        ),
        repo.readTicket(),
      );

      await cacheDetail(detail(), detailRead);
      expect(
        await rosterNames(),
        unorderedEquals(['att-me-again', 'att-other']),
      );
      expect(await rosterAnswer(), EventParticipationStatus.attending);
    });

    test(
      'a queue-owned event takes no server copy, whatever its ticket',
      () async {
        await cacheDetail(detail(title: 'Cached'), repo.readTicket());
        await markDirty('e-1');

        final newest = repo.readTicket();
        expect(await cacheDetail(detail(title: 'Server'), newest), isFalse);
        await cachePage(page(title: 'Page'), repo.readTicket());

        expect(await title(), 'Cached');
      },
    );
  });

  group('the rules only a detail read carries (#1359)', () {
    test('a detail read a newer page overtakes still caches the rule lists and '
        "the dates' rules (#1359)", () async {
      final read = repo.readTicket();
      final listed = listedPolicy(testPolicy()).copyWith(maxAttendees: 20);
      await cachePage(page(title: 'Newer', policy: listed), repo.readTicket());

      final wrote = await cacheDetail(
        detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
        read,
      );

      final cached = (await repo.getEvent('e-1'))!;
      expect(wrote, isFalse, reason: "the details are the newer page's");
      expect(cached.event.title, 'Newer');
      expect(cached.policy!.maxAttendees, 20);
      expect(
        cached.policy!.allowedCategoryIds,
        testPolicy().allowedCategoryIds,
      );
      expect(cached.occurrencePolicies, [rule(6)]);
    });

    test(
      'it inserts its own policy where the newer page carried none',
      () async {
        final read = repo.readTicket();
        await cachePage(page(), repo.readTicket());
        await cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: const []),
          read,
        );
        expect((await repo.getEvent('e-1'))!.policy, testPolicy());
        expect((await repo.getEvent('e-1'))!.occurrencePolicies, isEmpty);
      },
    );

    test(
      "the dates' rules are not known where a newer page added a date",
      () async {
        final read = repo.readTicket();
        await cachePage(
          page(
            policy: listedPolicy(testPolicy()),
            occurrences: [
              testOccurrence('e-1-o1'),
              testOccurrence('e-1-o2', sortOrder: 1),
            ],
          ),
          repo.readTicket(),
        );
        await cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
          read,
        );
        final cached = (await repo.getEvent('e-1'))!;
        expect(cached.occurrencePolicies, isNull);
        // The event's own rule lists are the read's all the same.
        expect(
          cached.policy!.allowedCategoryIds,
          testPolicy().allowedCategoryIds,
        );
      },
    );

    test(
      "an older detail read does not overwrite a newer one's rules",
      () async {
        final older = repo.readTicket();
        await cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: [rule(9)]),
          repo.readTicket(),
        );
        await cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
          older,
        );
        expect((await repo.getEvent('e-1'))!.occurrencePolicies, [rule(9)]);
      },
    );

    test(
      'a saved date rule is not rolled back by a detail read sent before it, '
      'whose details still land',
      () async {
        await cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
          repo.readTicket(),
        );
        final read = repo.readTicket();
        expect(
          await repo.cacheOccurrencePolicy(eventId: 'e-1', policy: rule(3)),
          isTrue,
        );
        await cacheDetail(
          detail(
            title: 'Renamed',
            policy: testPolicy().copyWith(allowedCategoryIds: const ['old']),
            occurrencePolicies: [rule(6)],
          ),
          read,
        );
        final cached = (await repo.getEvent('e-1'))!;
        expect(cached.event.title, 'Renamed');
        expect(cached.occurrencePolicies, [rule(3)]);
        expect(
          cached.policy!.allowedCategoryIds,
          testPolicy().allowedCategoryIds,
        );
      },
    );

    test("the dates' rules land over a newer page's policy where the read "
        'carries no rule lists', () async {
      final read = repo.readTicket();
      final listed = listedPolicy(testPolicy());
      await cachePage(page(policy: listed), repo.readTicket());
      await cacheDetail(
        detail(policy: listed, occurrencePolicies: [rule(6)]),
        read,
      );
      final cached = (await repo.getEvent('e-1'))!;
      expect(cached.occurrencePolicies, [rule(6)]);
      expect(cached.policy, listed);
    });

    test("a create's answer that carries no rules leaves them to an older "
        'detail read', () async {
      // Its `allParts` admits a roster the snapshot has none of, never rules.
      final read = repo.readTicket();
      await repo.reconcileCreatedEvent(
        page(policy: listedPolicy(testPolicy())),
        localId: 'e-1',
        deleted: false,
      );
      await cacheDetail(
        detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
        read,
      );
      expect((await repo.getEvent('e-1'))!.occurrencePolicies, [rule(6)]);
    });

    test("a policy edit's answer a newer page refuses records neither "
        'part', () async {
      // A detail read still out, sent before the edit.
      final read = repo.readTicket();
      // A page ticketed past the edit's own, as one that went out and landed
      // while the edit's write waited for the database.
      await cachePage(page(policy: listedPolicy(testPolicy())), 1000);

      expect(
        await repo.cacheEventPolicy(testPolicy().copyWith(maxAttendees: 3)),
        isFalse,
      );
      expect((await repo.getEvent('e-1'))!.policy!.maxAttendees, 8);

      // Had the refused edit recorded `rules`, this older read would lose them.
      await cacheDetail(
        detail(policy: testPolicy(), occurrencePolicies: [rule(6)]),
        read,
      );
      expect((await repo.getEvent('e-1'))!.occurrencePolicies, [rule(6)]);
    });

    test("a removed date's rule stays out when a detail read sent before the "
        "removal brings the other dates' rules", () async {
      final both = [
        testOccurrence('e-1-o1'),
        testOccurrence('e-1-o2', sortOrder: 1),
      ];
      await cachePage(
        page(policy: listedPolicy(testPolicy()), occurrences: both),
        repo.readTicket(),
      );
      final read = repo.readTicket();
      expect(
        await repo.removeCachedOccurrence(
          eventId: 'e-1',
          occurrenceId: 'e-1-o2',
        ),
        isTrue,
      );
      await cacheDetail(
        detail(
          policy: testPolicy(),
          occurrences: both,
          occurrencePolicies: [rule(6), testOccurrencePolicy('e-1-o2')],
        ),
        read,
      );
      final cached = (await repo.getEvent('e-1'))!;
      expect([for (final o in cached.occurrences) o.id], ['e-1-o1']);
      expect(cached.occurrencePolicies, [rule(6)]);
    });

    test(
      'a saved date rule writes nothing over an event held as removed',
      () async {
        await cacheDetail(detail(policy: testPolicy()), repo.readTicket());
        await repo.removeDeletedEvent('e-1');
        expect(
          await repo.cacheOccurrencePolicy(eventId: 'e-1', policy: rule(3)),
          isFalse,
        );
      },
    );

    test('a 404 forgets an event whose only write since was a date rule read '
        'before it', () async {
      await cacheDetail(detail(policy: testPolicy()), repo.readTicket());
      final mark = await repo.lastWrite('e-1');
      await repo.cacheOccurrencePolicy(eventId: 'e-1', policy: rule(3));
      expect(
        await repo.forgetEvent(
          'e-1',
          lastWrite: mark,
          ticket: repo.readTicket(),
        ),
        isTrue,
      );
    });
  });

  group('a write that rolls back leaves an older read its parts', () {
    // What each write fails on: the generation it stamps on the event last,
    // or, where it stamps none, the access row it deletes.
    const stamp = 'BEFORE UPDATE ON events';
    const access = 'BEFORE DELETE ON event_access';

    final writers = <String, ({String fails, Future<void> Function() write})>{
      'cacheEvent': (
        fails: stamp,
        write: () => cacheDetail(
          detail(policy: testPolicy(), occurrencePolicies: [rule(9)]),
          repo.readTicket(),
        ),
      ),
      'cacheEvents': (
        fails: stamp,
        write: () => cachePage(page(), repo.readTicket()),
      ),
      'reconcileCreatedEvent': (
        fails: access,
        // A roster that leaves the user off, so it takes their `attending`
        // row once the server's copy is written.
        write: () => repo.reconcileCreatedEvent(
          testSnapshot('e-1', attendees: [other()]),
          localId: 'local-1',
          deleted: false,
        ),
      ),
      'purgeAttendanceAbsentFrom': (
        fails: access,
        write: () async => repo.purgeAttendanceAbsentFrom(
          const {},
          purgeable: await repo.purgeableAttendance(),
          ticket: repo.readTicket(),
        ),
      ),
      'cacheOccurrence': (
        fails: stamp,
        write: () => repo.cacheOccurrence(testOccurrence('e-1-o1')),
      ),
      'cacheAttendee': (fails: stamp, write: () => repo.cacheAttendee(me())),
      'removeCachedAttendee': (
        fails: stamp,
        write: () =>
            repo.removeCachedAttendee(eventId: 'e-1', attendeeId: 'att-me'),
      ),
      'cacheEventRow': (
        fails: stamp,
        write: () => repo.cacheEventRow(testEvent('e-1')),
      ),
      'cacheEventPolicy': (
        fails: stamp,
        write: () => repo.cacheEventPolicy(testPolicy()),
      ),
      'cacheOccurrencePolicy': (
        fails: stamp,
        write: () =>
            repo.cacheOccurrencePolicy(eventId: 'e-1', policy: rule(3)),
      ),
      'removeCachedOccurrence': (
        fails: stamp,
        write: () => repo.removeCachedOccurrence(
          eventId: 'e-1',
          occurrenceId: 'e-1-o1',
        ),
      ),
    };

    for (final MapEntry(key: name, value: (:fails, :write))
        in writers.entries) {
      test(name, () async {
        await cachePage(page(), repo.readTicket());
        await cacheDetail(detail(policy: testPolicy()), repo.readTicket());
        final read = repo.readTicket();

        await db.customStatement(
          "CREATE TRIGGER refuse $fails BEGIN SELECT RAISE(ABORT, 'refused'); "
          'END',
        );
        await expectLater(write(), throwsA(anything));
        await db.customStatement('DROP TRIGGER refuse');

        final policy = testPolicy().copyWith(
          maxAttendees: 4,
          allowedCategoryIds: const ['category-read'],
        );
        final sent = detail(
          title: 'From the read',
          answer: EventParticipationStatus.attending,
          otherRow: other(EventParticipationStatus.maybe),
          policy: policy,
          occurrencePolicies: [rule(6)],
        );
        expect(await cacheDetail(sent, read), isTrue);

        final cached = (await repo.getEvent('e-1'))!;
        expect(cached.event.title, 'From the read');
        expect(cached.policy, policy);
        expect(cached.occurrencePolicies, [rule(6)]);
        expect(cached.attendees, unorderedEquals(sent.attendees!));
        expect(await attendingAnswer(), attending);
      });
    }
  });

  group('a forget or a delete is kept for the session (#589)', () {
    /// The ids the user has access rows for.
    Future<List<String>> accessIds() async => [
      for (final row in await (db.select(
        db.eventAccessTable,
      )..where((t) => t.userId.equals(_kMe))).get())
        '${row.eventId}/${row.source}',
    ];

    /// Forgets `e-1` for the user the way a 404 does: the mark is taken first.
    Future<bool> forget(int ticket) async => repo.forgetEvent(
      'e-1',
      lastWrite: await repo.lastWrite('e-1'),
      ticket: ticket,
    );

    test("an earlier 200 that completes after a later 404's forget leaves "
        'the event forgotten', () async {
      await cacheDetail(detail(), repo.readTicket());
      final earlier = repo.readTicket();
      final later = repo.readTicket();

      expect(await forget(later), isTrue);
      expect(await cacheDetail(detail(title: 'Earlier'), earlier), isFalse);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
      expect(await db.select(db.eventsTable).get(), isEmpty);
    });

    test('a hydrate page read before a delete does not bring the event '
        'back', () async {
      await cachePage(page(), repo.readTicket());
      final pageRead = repo.readTicket();

      expect(await repo.removeDeletedEvent('e-1'), isTrue);
      await cachePage(page(), pageRead);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
      expect(await repo.watchAttendingEvents().first, isEmpty);
    });

    test('a delete of an event nothing is cached for keeps a read sent '
        'before it from caching it', () async {
      // Opened from a link: nothing is cached when the read goes out.
      final detailRead = repo.readTicket();

      expect(await repo.removeDeletedEvent('e-1'), isFalse);
      expect(await cacheDetail(detail(), detailRead), isFalse);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
      expect(await db.select(db.eventsTable).get(), isEmpty);
    });

    test('a detail read left running by a closed screen does not bring a '
        'deleted event back', () async {
      await cacheDetail(detail(), repo.readTicket());
      final closedScreensRead = repo.readTicket();

      expect(await repo.removeDeletedEvent('e-1'), isTrue);
      expect(await cacheDetail(detail(), closedScreensRead), isFalse);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
    });

    test('a forget the generation check refuses records no removal', () async {
      await cachePage(page(), repo.readTicket());
      final mark = (await repo.lastWrite('e-1'))!;
      final older = repo.readTicket();
      final forgotten = repo.readTicket();

      // A newer write lands before the 404 does, so the forget is refused.
      await cachePage(page(title: 'Newer'), repo.readTicket());
      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: forgotten),
        isFalse,
      );

      // So a copy read before the refused forget still writes what the newer
      // page carries none of.
      // The roster is written, but the page's details are newer, so it says no.
      expect(await cacheDetail(detail(), older), isFalse);
      expect(await rosterNames(), ['att-me', 'att-other']);
      expect(await title(), 'Newer');
    });

    test('a second 404 for an event the first forgot keeps out a 200 read '
        'between them', () async {
      await cacheDetail(detail(), repo.readTicket());
      // Three reads of the same cached event, with the same mark.
      final mark = await repo.lastWrite('e-1');
      final first = repo.readTicket();
      final between = repo.readTicket();
      final last = repo.readTicket();

      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: first),
        isTrue,
      );
      // Nothing is left to forget, but the 404 is newer than the 200 below.
      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: last),
        isFalse,
      );
      expect(await cacheDetail(detail(), between), isFalse);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
    });

    test('a 404 for an event a purge removed since keeps out a page read '
        'before it', () async {
      await cachePage(page(), repo.readTicket());
      final mark = await repo.lastWrite('e-1');
      final pageRead = repo.readTicket();
      final detailRead = repo.readTicket();
      expect(
        await repo.purgeAttendanceAbsentFrom(
          const {},
          purgeable: await repo.purgeableAttendance(),
          ticket: repo.readTicket(),
        ),
        {'e-1'},
      );

      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: detailRead),
        isFalse,
      );
      await cachePage(page(title: 'Older'), pageRead);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
    });

    test('a forget for an event nothing was cached for at the read still '
        'keeps an earlier 200 out', () async {
      // The first open of an event, from a link: no mark to take, since
      // nothing was cached when the read went out.
      final earlier = repo.readTicket();
      final later = repo.readTicket();

      expect(
        await repo.forgetEvent('e-1', lastWrite: null, ticket: later),
        isFalse,
      );
      expect(await cacheDetail(detail(title: 'Earlier'), earlier), isFalse);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
      expect(await db.select(db.eventsTable).get(), isEmpty);
      // A read sent after it brings the event.
      expect(
        await cacheDetail(detail(title: 'After'), repo.readTicket()),
        isTrue,
      );
      expect(await title(), 'After');
    });

    test('a forget with no mark that finds the event cached since records no '
        'removal', () async {
      final older = repo.readTicket();
      final forgotten = repo.readTicket();

      // Written after the read went out, so newer news than its 404.
      await cachePage(page(), repo.readTicket());
      expect(
        await repo.forgetEvent('e-1', lastWrite: null, ticket: forgotten),
        isFalse,
      );

      expect(await title(), 'Game night');
      expect(await cacheDetail(detail(), older), isFalse);
      expect(await rosterNames(), ['att-me', 'att-other']);
    });

    test('a 404 forgets an event an older copy wrote while its request was '
        'out', () async {
      await cacheDetail(detail(), repo.readTicket());
      final mark = await repo.lastWrite('e-1');
      final pageRead = repo.readTicket();
      final forgotten = repo.readTicket();

      // A page sent before the 404's request lands while it is out, and
      // gives the event a new generation.
      await cachePage(page(title: 'Older'), pageRead);
      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: forgotten),
        isTrue,
      );

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
    });

    test('a 404 with no mark forgets an event that only an older copy cached '
        'since', () async {
      // Opened from a link: nothing cached as the read goes out, and a page
      // sent before it caches the event while it is out.
      final pageRead = repo.readTicket();
      final forgotten = repo.readTicket();
      await cachePage(page(), pageRead);

      expect(
        await repo.forgetEvent('e-1', lastWrite: null, ticket: forgotten),
        isTrue,
      );

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
    });

    test("a 404 leaves an event another tab's read wrote while its request "
        'was out', () async {
      await cacheDetail(detail(), repo.readTicket());
      final mark = await repo.lastWrite('e-1');
      final pageRead = repo.readTicket();
      final forgotten = repo.readTicket();
      // The same user's repository in another tab, over the same database:
      // its tickets are its own, so its write can't be ordered by this one's.
      final otherTab = repoFor(_kMe);

      await cachePage(page(title: 'Older'), pageRead);
      await cacheDetail(
        detail(title: 'Other tab'),
        otherTab.readTicket(),
        as: otherTab,
      );
      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: forgotten),
        isFalse,
      );

      expect(await title(), 'Other tab');
      expect(await accessIds(), isNotEmpty);
    });

    test("a 404 leaves an event another tab's read wrote while its request "
        'was out, after an older page of its own wrote over it', () async {
      await cacheDetail(detail(), repo.readTicket());
      final mark = await repo.lastWrite('e-1');
      final pageRead = repo.readTicket();
      final forgotten = repo.readTicket();
      final otherTab = repoFor(_kMe);

      await cacheDetail(
        detail(title: 'Other tab'),
        otherTab.readTicket(),
        as: otherTab,
      );
      // This tab's own older page lands last, so the newest generation is
      // its own: the other tab's write is still news the 404 can't order.
      await cachePage(page(title: 'Older'), pageRead);
      expect(
        await repo.forgetEvent('e-1', lastWrite: mark, ticket: forgotten),
        isFalse,
      );

      expect(await accessIds(), isNotEmpty);
    });

    test("a forget with no mark leaves another user's copy alone", () async {
      final otherUser = repoFor(_kOther);
      await cacheDetail(detail(), otherUser.readTicket(), as: otherUser);

      expect(
        await repo.forgetEvent(
          'e-1',
          lastWrite: null,
          ticket: repo.readTicket(),
        ),
        isFalse,
      );

      expect(await otherUser.getEvent('e-1'), isNotNull);
    });

    test('a read sent after the forget brings the event back', () async {
      await cacheDetail(detail(), repo.readTicket());
      expect(await forget(repo.readTicket()), isTrue);
      expect(await repo.getEvent('e-1'), isNull);

      expect(
        await cacheDetail(detail(title: 'Back'), repo.readTicket()),
        isTrue,
      );

      expect(await title(), 'Back');
      expect(await accessIds(), ['e-1/read']);
    });

    test('a read sent after a delete brings the event back', () async {
      await cacheDetail(detail(), repo.readTicket());
      expect(await repo.removeDeletedEvent('e-1'), isTrue);

      await cachePage(page(title: 'Back'), repo.readTicket());

      expect(await title(), 'Back');
    });

    test('a copy read before a forget stays older than it after a newer page '
        'brought the event back', () async {
      await cacheDetail(detail(), repo.readTicket());
      final beforeForget = repo.readTicket();
      expect(await forget(repo.readTicket()), isTrue);
      await cachePage(page(title: 'Back'), repo.readTicket());

      // The page carries no roster, so only the forget keeps the old one out.
      expect(await cacheDetail(detail(title: 'Old'), beforeForget), isFalse);

      expect(await title(), 'Back');
      expect(await repo.getEvent('e-1'), isNotNull);
      expect(await rosterNames(), isEmpty);
      // Nor does it add the `read` row the forget took away.
      expect(await accessIds(), ['e-1/attending']);
    });

    test('a page read before a forget adds no attending row after a newer '
        'read brought the event back', () async {
      await cacheDetail(detail(), repo.readTicket());
      final beforeForget = repo.readTicket();
      expect(await forget(repo.readTicket()), isTrue);
      await cacheDetail(detail(title: 'Back'), repo.readTicket());

      await cachePage(page(title: 'Old'), beforeForget);

      expect(await title(), 'Back');
      expect(await accessIds(), ['e-1/read']);
      expect(await repo.watchAttendingEvents().first, isEmpty);
    });

    test("a page read before a create's deleted replay does not bring the "
        'event back', () async {
      final created = await repo.create(
        EventDraft(
          title: 'Game night',
          occurrences: [
            EventOccurrenceDraft(startDate: DateTime.utc(2026, 11)),
          ],
        ),
      );
      final pageRead = repo.readTicket();

      await repo.reconcileCreatedEvent(
        testSnapshot('e-1'),
        localId: created.event.id,
        deleted: true,
        completedSyncQueueId: created.syncQueueId,
      );
      await cachePage(page(), pageRead);

      expect(await repo.getEvent('e-1'), isNull);
      expect(await accessIds(), isEmpty);
      // A page read after it can.
      await cachePage(page(title: 'After'), repo.readTicket());
      expect(await title(), 'After');
    });

    group('a write answer after a forget', () {
      late EventRepositoryImpl otherUser;
      late int pageRead;

      setUp(() async {
        // Another user holds the event, so its row survives the forget.
        otherUser = repoFor(_kOther);
        await cacheDetail(
          detail(title: 'Held by the other'),
          otherUser.readTicket(),
          as: otherUser,
        );
        await cacheDetail(detail(), repo.readTicket());
        pageRead = repo.readTicket();
        expect(await forget(repo.readTicket()), isTrue);
        expect(await otherUser.getEvent('e-1'), isNotNull);
      });

      test('writes nothing and keeps the removal', () async {
        final held = await otherUser.getEvent('e-1');
        final writers = <String, Future<bool> Function()>{
          'cacheOccurrence': () => repo.cacheOccurrence(
            testOccurrence('e-1-o1').copyWith(label: 'Moved'),
          ),
          'cacheAttendee': () => repo.cacheAttendee(
            other(EventParticipationStatus.maybe),
          ),
          'removeCachedAttendee': () => repo.removeCachedAttendee(
            eventId: 'e-1',
            attendeeId: 'att-other',
          ),
          'cacheEventRow': () =>
              repo.cacheEventRow(testEvent('e-1', title: 'Edited')),
          'cacheEventPolicy': () => repo.cacheEventPolicy(testPolicy()),
          'removeCachedOccurrence': () => repo.removeCachedOccurrence(
            eventId: 'e-1',
            occurrenceId: 'e-1-o1',
          ),
        };

        for (final MapEntry(key: name, value: write) in writers.entries) {
          expect(await write(), isFalse, reason: name);
          expect(await otherUser.getEvent('e-1'), held, reason: name);
        }

        // A page read before the forget stays out, whatever the answers
        // above did.
        await cachePage(page(), pageRead);
        expect(await repo.getEvent('e-1'), isNull);
        expect(await accessIds(), isEmpty);

        // A read sent after the forget clears it, and the writers work again.
        await cacheDetail(detail(), repo.readTicket());
        expect(
          await repo.cacheEventRow(testEvent('e-1', title: 'Edited')),
          isTrue,
        );
      });

      test("a create's answer for the event clears the removal", () async {
        final created = await repo.create(
          EventDraft(
            title: 'Game night',
            occurrences: [
              EventOccurrenceDraft(startDate: DateTime.utc(2026, 11)),
            ],
          ),
        );

        await repo.reconcileCreatedEvent(
          testSnapshot(
            'e-1',
            title: 'From the create',
            attendees: [me(EventParticipationStatus.attending)],
          ),
          localId: created.event.id,
          deleted: false,
          completedSyncQueueId: created.syncQueueId,
        );

        expect(await title(), 'From the create');
        expect(
          await repo.cacheEventRow(testEvent('e-1', title: 'Edited')),
          isTrue,
        );
        // And a page read before the forget is still older than it.
        await cachePage(page(title: 'Stale'), pageRead);
        expect(await title(), 'Edited');
      });
    });
  });
}
