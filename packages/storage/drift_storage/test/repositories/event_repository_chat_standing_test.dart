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

// Where each user stands in an event's chat (#1439): kept beside their answer
// on their access rows, where the higher read position always wins.

const _kUserA = 'user-a';
const _kUserB = 'user-b';

final _clock = FixedClockService(DateTime.utc(2026, 12, 26, 12));

ChatStanding _standing(int read, int unread) =>
    ChatStanding(lastReadSequence: read, unreadCount: unread);

/// [userId]'s answer as a read carries it, with [chat].
EventAttendance _answer(String userId, [ChatStanding? chat]) => EventAttendance(
  attendeeId: 'att-$userId',
  status: EventParticipationStatus.attending,
  role: EventRole.participant,
  chat: chat,
);

void main() {
  late ServerDatabase db;
  late EventRepositoryImpl a;

  EventRepositoryImpl repoFor(String userId) => EventRepositoryImpl(
    db,
    userId: userId,
    syncQueue: SyncQueueRepositoryImpl(db, _clock, userId: userId),
    clock: _clock,
  );

  setUp(() async {
    db = inMemoryServerDatabase();
    a = repoFor(_kUserA);
    await seedMembership(db, _kUserA);
    await seedMembership(db, _kUserB);
  });

  tearDown(() => db.close());

  /// Caches `e-1` as a read under [source] returned it, with [chat] on the
  /// user's answer.
  Future<void> read(
    EventAccessSource source, {
    ChatStanding? chat,
    int? ticket,
    EventRepositoryImpl? repo,
    String userId = _kUserA,
    List<EventAttendee>? attendees,
  }) => (repo ?? a).cacheEvent(
    testSnapshot(
      'e-1',
      attendance: _answer(userId, chat),
      attendees: attendees,
    ),
    source: source,
    ticket: ticket ?? (repo ?? a).readTicket(),
  );

  Future<ChatStanding?> attendingStanding([EventRepositoryImpl? repo]) async =>
      (await (repo ?? a).watchAttendingEventListItems().first)
          .single
          .attendance
          ?.chat;

  Future<ChatStanding?> householdStanding() async =>
      (await a.watchHouseholdEventListItems('household-1').first)
          .single
          .attendance
          ?.chat;

  Future<ChatStanding?> detailStanding([EventRepositoryImpl? repo]) async =>
      (await (repo ?? a).watchEvent('e-1').first)!.chat;

  /// The position and count stored on each of [userId]'s access rows.
  Future<Map<String, (int?, int?)>> rows([String userId = _kUserA]) async => {
    for (final row in await (db.select(
      db.eventAccessTable,
    )..where((t) => t.userId.equals(userId))).get())
      row.source: (row.chatLastReadSequence, row.chatUnreadCount),
  };

  test(
    "a list page's standing shows on the lists that list the event",
    () async {
      await read(EventAccessSource.attending, chat: _standing(4, 2));
      await read(EventAccessSource.household, chat: _standing(4, 2));

      expect(await attendingStanding(), _standing(4, 2));
      expect(await householdStanding(), _standing(4, 2));
    },
  );

  test("a household's list shows its standing with no attending row", () async {
    await read(EventAccessSource.household, chat: _standing(4, 2));

    expect(await householdStanding(), _standing(4, 2));
  });

  test(
    'a list page sent before the chat was read does not bring its count back',
    () async {
      await read(EventAccessSource.attending, chat: _standing(5, 4));
      final sentBefore = a.readTicket();
      await a.cacheChatStanding('e-1', _standing(9, 0));

      await read(
        EventAccessSource.attending,
        chat: _standing(5, 4),
        ticket: sentBefore,
      );
      expect(await attendingStanding(), _standing(9, 0));

      // A household's page adds a row of its own, and the higher one still
      // wins.
      await read(EventAccessSource.household, chat: _standing(5, 4));
      expect(await attendingStanding(), _standing(9, 0));
      expect(await householdStanding(), _standing(9, 0));
      expect(await detailStanding(), _standing(9, 0));
    },
  );

  for (final (source, name) in [
    (EventAccessSource.attending, 'attending'),
    (EventAccessSource.household, 'household'),
  ]) {
    test('a row the $name list adds takes the standing already known, not the '
        'older one its page brings', () async {
      await read(EventAccessSource.read, chat: _standing(5, 4));
      final sentBefore = a.readTicket();
      await a.cacheChatStanding('e-1', _standing(9, 0));

      await read(source, chat: _standing(5, 4), ticket: sentBefore);

      expect(await rows(), {'read': (9, 0), name: (9, 0)});
      expect(
        source == EventAccessSource.attending
            ? await attendingStanding()
            : await householdStanding(),
        _standing(9, 0),
      );
    });

    test('a row the $name list adds beside a newer answer takes its standing '
        'too', () async {
      final sentBefore = a.readTicket();
      await read(
        EventAccessSource.read,
        chat: _standing(9, 3),
        attendees: [testAttendee('att-$_kUserA', userId: _kUserA)],
      );

      await read(source, chat: _standing(5, 4), ticket: sentBefore);

      expect(await rows(), {'read': (9, 3), name: (9, 3)});
    });
  }

  test('a higher position a list brings goes on every row', () async {
    await read(EventAccessSource.read, chat: _standing(5, 4));

    await read(EventAccessSource.attending, chat: _standing(9, 1));

    expect(await rows(), {'read': (9, 1), 'attending': (9, 1)});
  });

  test('at the same read position the later count wins', () async {
    await read(EventAccessSource.attending, chat: _standing(9, 0));
    await read(EventAccessSource.attending, chat: _standing(9, 3));

    expect(await attendingStanding(), _standing(9, 3));

    await a.cacheChatStanding('e-1', _standing(9, 1));

    expect(await attendingStanding(), _standing(9, 1));
  });

  test('a page sent before a standing was saved does not lower its count at '
      'the same position, and one sent after does', () async {
    await read(EventAccessSource.attending, chat: _standing(9, 0));
    final sentBefore = a.readTicket();
    await a.cacheChatStanding('e-1', _standing(9, 1));

    await read(
      EventAccessSource.attending,
      chat: _standing(9, 0),
      ticket: sentBefore,
    );
    expect(await attendingStanding(), _standing(9, 1));

    // It may have counted what has arrived since.
    await read(
      EventAccessSource.attending,
      chat: _standing(9, 2),
      ticket: sentBefore,
    );
    expect(await attendingStanding(), _standing(9, 2));

    await read(EventAccessSource.attending, chat: _standing(9, 0));
    expect(await attendingStanding(), _standing(9, 0));
  });

  test('a lower position is not saved over a higher one', () async {
    await read(EventAccessSource.attending, chat: _standing(9, 0));

    await a.cacheChatStanding('e-1', _standing(5, 4));

    expect(await rows(), {'attending': (9, 0)});
  });

  test('a page whose attendance has no chat clears it', () async {
    await read(EventAccessSource.attending, chat: _standing(9, 0));
    await read(EventAccessSource.household, chat: _standing(9, 0));
    await read(EventAccessSource.read, chat: _standing(9, 0));

    await read(EventAccessSource.attending);

    expect(await rows(), {
      'attending': (null, null),
      'household': (null, null),
      'read': (null, null),
    });
    expect(await attendingStanding(), isNull);
    expect(await detailStanding(), isNull);
  });

  test("a read that says the user doesn't attend clears it", () async {
    await read(EventAccessSource.read, chat: _standing(9, 0));
    await read(EventAccessSource.household, chat: _standing(9, 0));

    await a.cacheEvent(
      testSnapshot('e-1'),
      source: EventAccessSource.read,
      ticket: a.readTicket(),
    );

    expect(await rows(), {'household': (null, null), 'read': (null, null)});
  });

  test('an RSVP saved locally leaves it alone', () async {
    final mine = testAttendee('att-$_kUserA', userId: _kUserA);
    await read(
      EventAccessSource.read,
      chat: _standing(4, 2),
      attendees: [mine],
    );
    await read(EventAccessSource.attending, chat: _standing(4, 2));

    await a.cacheAttendee(
      mine.copyWith(status: EventParticipationStatus.notAttending),
    );

    final items = await a.watchAttendingEventListItems().first;
    expect(
      items.single.attendance!.status,
      EventParticipationStatus.notAttending,
      reason: 'the RSVP was saved',
    );
    expect(items.single.attendance!.chat, _standing(4, 2));
    expect(await rows(), {'attending': (4, 2), 'read': (4, 2)});
  });

  test("a detail read's roster rows leave another user's alone", () async {
    final b = repoFor(_kUserB);
    await read(
      EventAccessSource.attending,
      chat: _standing(7, 1),
      repo: b,
      userId: _kUserB,
    );

    await read(
      EventAccessSource.read,
      chat: _standing(4, 2),
      attendees: [
        testAttendee('att-$_kUserA', userId: _kUserA),
        testAttendee(
          'att-$_kUserB',
          userId: _kUserB,
        ).copyWith(status: EventParticipationStatus.maybe),
      ],
    );

    final theirs = (await b.watchAttendingEventListItems().first).single;
    expect(
      theirs.attendance!.status,
      EventParticipationStatus.maybe,
      reason: 'the roster wrote their answer',
    );
    expect(theirs.attendance!.chat, _standing(7, 1));
    expect(await rows(), {'read': (4, 2)});
  });

  group('the purges', () {
    test('the attendance purge clears it on the rows it leaves', () async {
      final b = repoFor(_kUserB);
      await read(EventAccessSource.read, chat: _standing(4, 2));
      await read(EventAccessSource.household, chat: _standing(4, 2));
      await read(EventAccessSource.attending, chat: _standing(4, 2));
      await read(
        EventAccessSource.attending,
        chat: _standing(7, 1),
        repo: b,
        userId: _kUserB,
      );

      final purged = await a.purgeAttendanceAbsentFrom(
        const {},
        purgeable: await a.purgeableAttendance(),
        ticket: a.readTicket(),
      );

      expect(purged, {'e-1'});
      expect(await rows(), {'household': (null, null), 'read': (null, null)});
      expect(await detailStanding(), isNull);
      expect(await householdStanding(), isNull);
      expect(await rows(_kUserB), {'attending': (7, 1)});
      expect(await attendingStanding(b), _standing(7, 1));
      expect(await detailStanding(b), _standing(7, 1));
    });

    test(
      "a household's purge clears it where no answer is left",
      () async {
        await read(EventAccessSource.read, chat: _standing(4, 2));
        await read(EventAccessSource.household, chat: _standing(4, 2));

        final purged = await a.purgeHouseholdEventsAbsentFrom(
          'household-1',
          const {},
          purgeable: await a.purgeableHouseholdEvents('household-1'),
        );

        expect(purged, {'e-1'});
        expect(await rows(), {'read': (null, null)});
      },
    );

    test(
      "a household's purge leaves it on an event the user still attends",
      () async {
        await read(EventAccessSource.attending, chat: _standing(4, 2));
        await read(EventAccessSource.household, chat: _standing(4, 2));

        await a.purgeHouseholdEventsAbsentFrom(
          'household-1',
          const {},
          purgeable: await a.purgeableHouseholdEvents('household-1'),
        );

        expect(await rows(), {'attending': (4, 2)});
        expect(await attendingStanding(), _standing(4, 2));
      },
    );
  });

  test("another user's standing is never served", () async {
    final b = repoFor(_kUserB);
    await read(EventAccessSource.attending, chat: _standing(4, 2));
    await b.cacheEvent(
      testSnapshot('e-1', attendance: _answer(_kUserB)),
      source: EventAccessSource.attending,
      ticket: b.readTicket(),
    );

    expect(await attendingStanding(b), isNull);
    expect(await detailStanding(b), isNull);

    await b.cacheChatStanding('e-1', _standing(9, 0));

    expect(await attendingStanding(), _standing(4, 2));
    expect(await attendingStanding(b), _standing(9, 0));
  });

  test(
    'watchEvent serves it from a read row, and emits when one is saved',
    () async {
      await read(EventAccessSource.read, chat: _standing(4, 2));
      final emissions = a.watchEvent('e-1').take(2).toList();
      await pumpEventQueue();

      await a.cacheChatStanding('e-1', _standing(6, 0));

      expect(
        [
          for (final detail in await emissions.timeout(
            const Duration(seconds: 5),
          ))
            detail!.chat,
        ],
        [_standing(4, 2), _standing(6, 0)],
      );
    },
  );

  group('watchChatStandings', () {
    test('hears a standing saved for an event that is not cached, which '
        'writes no row', () async {
      final heard = <({String eventId, ChatStanding standing})>[];
      final subscription = a.watchChatStandings().listen(heard.add);
      addTearDown(subscription.cancel);

      await a.cacheChatStanding('e-elsewhere', _standing(3, 0));
      await pumpEventQueue();

      expect(heard, [(eventId: 'e-elsewhere', standing: _standing(3, 0))]);
      expect(await db.select(db.eventAccessTable).get(), isEmpty);
    });

    test('hears one the cache does not take, and replays nothing', () async {
      await read(EventAccessSource.attending, chat: _standing(9, 0));
      await a.cacheChatStanding('e-1', _standing(9, 0));
      final heard = <({String eventId, ChatStanding standing})>[];
      final subscription = a.watchChatStandings().listen(heard.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();
      expect(heard, isEmpty);

      await a.cacheChatStanding('e-1', _standing(5, 4));
      await pumpEventQueue();

      expect(heard, [(eventId: 'e-1', standing: _standing(5, 4))]);
    });

    test('closes with the session', () async {
      final done = expectLater(a.watchChatStandings(), emitsDone);

      await a.onDispose();

      await done;
      await expectLater(a.watchChatStandings(), emitsDone);
      expect(
        () => a.cacheChatStanding('e-1', _standing(3, 0)),
        throwsStateError,
      );
    });
  });
}
