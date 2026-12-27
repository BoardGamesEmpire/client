import 'package:events/src/detail/read_event_into_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

void main() {
  late _MockEventRepository repository;

  /// The ticket the repository hands out next.
  late int ticket;

  setUpAll(() {
    registerFallbackValue(chatEvent().snapshot);
    registerFallbackValue(EventAccessSource.read);
    registerFallbackValue(
      const ChatStanding(lastReadSequence: 0, unreadCount: 0),
    );
  });

  setUp(() {
    repository = _MockEventRepository();
    ticket = 7;
    when(repository.readTicket).thenAnswer((_) => ticket);
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((_) async => true);
  });

  void verifyNothingWritten() => verifyNever(
    () => repository.cacheEvent(
      any(),
      source: any(named: 'source'),
      ticket: any(named: 'ticket'),
    ),
  );

  Future<bool> read(
    FakeEventRemote remote, {
    Future<bool> Function()? confirmSession,
    ChatStanding? Function()? markedStanding,
  }) => readEventIntoCache(
    repository: repository,
    remote: remote,
    eventId: 'e1',
    confirmSession: confirmSession,
    markedStanding: markedStanding,
  );

  /// The event as read, with [standing] for where the user stands in its chat.
  EventSnapshot standingAt(ChatStanding? standing) =>
      chatEvent().snapshot.copyWith(
        attendance: EventAttendance(
          attendeeId: 'att-me',
          status: EventParticipationStatus.attending,
          chat: standing,
        ),
      );

  EventSnapshot written() =>
      verify(
            () => repository.cacheEvent(
              captureAny(),
              source: any(named: 'source'),
              ticket: any(named: 'ticket'),
            ),
          ).captured.single
          as EventSnapshot;

  test('writes what it read as a read of the user, under the ticket taken '
      'before the request', () async {
    final remote = FakeEventRemote.detail((_) {
      // A read made while this one is out takes a later ticket.
      ticket = 8;
      return chatEvent().snapshot;
    });

    expect(await read(remote), isTrue);

    expect(remote.detailRequests, ['e1']);
    verify(
      () => repository.cacheEvent(
        chatEvent().snapshot,
        source: EventAccessSource.read,
        ticket: 7,
      ),
    ).called(1);
  });

  test('says so where the cache took nothing', () async {
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((_) async => false);

    expect(
      await read(FakeEventRemote.detail((_) => chatEvent().snapshot)),
      isFalse,
    );
  });

  for (final (name, error) in <(String, Object)>[
    ('a 404', const EventRemoteNotFoundException('gone')),
    (
      'a server that could not be reached',
      const EventRemoteTransientException('x'),
    ),
    ('an answer it could not take', StateError('broken')),
  ]) {
    test('$name writes nothing and throws nothing', () async {
      // The fake throws what it is handed.
      // ignore: only_throw_errors
      final remote = FakeEventRemote.detail((_) => throw error);

      expect(await read(remote), isFalse);
      verifyNothingWritten();
    });
  }

  test('a write that fails throws nothing', () async {
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenThrow(StateError('disposed'));

    expect(
      await read(FakeEventRemote.detail((_) => chatEvent().snapshot)),
      isFalse,
    );
  });

  group('where the chat was marked read meanwhile', () {
    const marked = ChatStanding(lastReadSequence: 5, unreadCount: 0);

    for (final (name, answered, kept) in [
      (
        'the mark is further on than the read',
        const ChatStanding(lastReadSequence: 4, unreadCount: 1),
        marked,
      ),
      (
        'the read is as far on, with what has arrived since',
        const ChatStanding(lastReadSequence: 5, unreadCount: 1),
        const ChatStanding(lastReadSequence: 5, unreadCount: 1),
      ),
      (
        'the read is further on',
        const ChatStanding(lastReadSequence: 7, unreadCount: 2),
        const ChatStanding(lastReadSequence: 7, unreadCount: 2),
      ),
    ]) {
      test('and $name, the write says so', () async {
        await read(
          FakeEventRemote.detail((_) => standingAt(answered)),
          markedStanding: () => marked,
        );

        expect(written().attendance?.chat, kept);
      });
    }

    test('and left messages unseen the read has not counted, the write says '
        'so', () async {
      const left = ChatStanding(lastReadSequence: 5, unreadCount: 2);

      await read(
        FakeEventRemote.detail(
          (_) => standingAt(
            const ChatStanding(lastReadSequence: 5, unreadCount: 0),
          ),
        ),
        markedStanding: () => left,
      );

      expect(written().attendance?.chat, left);
    });

    test('it is asked for once the answer is in', () async {
      ChatStanding? so;
      final remote = FakeEventRemote.detail((_) {
        so = marked;
        return standingAt(
          const ChatStanding(lastReadSequence: 4, unreadCount: 1),
        );
      });

      await read(remote, markedStanding: () => so);

      expect(written().attendance?.chat, marked);
    });

    test('the read is told of as it came, before the write', () async {
      const answered = ChatStanding(lastReadSequence: 4, unreadCount: 1);
      final told = <EventSnapshot>[];

      await readEventIntoCache(
        repository: repository,
        remote: FakeEventRemote.detail((_) => standingAt(answered)),
        eventId: 'e1',
        markedStanding: () => marked,
        onRead: (read) {
          verifyNothingWritten();
          told.add(read);
        },
      );

      expect(told.single.attendance?.chat, answered);
      expect(written().attendance?.chat, marked);
    });

    test('a read that says they have no standing keeps saying it', () async {
      await read(
        FakeEventRemote.detail((_) => standingAt(null)),
        markedStanding: () => marked,
      );

      expect(written().attendance?.chat, isNull);
    });

    test('a read with no answer of theirs is written as it came', () async {
      await read(
        FakeEventRemote.detail((_) => chatEvent().snapshot),
        markedStanding: () => marked,
      );

      expect(written(), chatEvent().snapshot);
    });

    test(
      'nothing is saved apart from the write, so nothing is emitted',
      () async {
        await read(
          FakeEventRemote.detail(
            (_) => standingAt(
              const ChatStanding(lastReadSequence: 4, unreadCount: 1),
            ),
          ),
          markedStanding: () => marked,
        );

        verifyNever(() => repository.cacheChatStanding(any(), any()));
      },
    );

    test('a read that fails writes and saves nothing', () async {
      await read(
        FakeEventRemote.detail(
          (_) => throw const EventRemoteTransientException('offline'),
        ),
        markedStanding: () => marked,
      );

      verifyNothingWritten();
      verifyNever(() => repository.cacheChatStanding(any(), any()));
    });
  });

  test('a session that is not confirmed asks for nothing', () async {
    final remote = FakeEventRemote.detail((_) => chatEvent().snapshot);

    expect(await read(remote, confirmSession: () async => false), isFalse);

    expect(remote.detailRequests, isEmpty);
    verifyNothingWritten();
  });

  test('a session that stops being confirmed while the request is out writes '
      'nothing', () async {
    var confirmed = true;
    final remote = FakeEventRemote.detail((_) {
      confirmed = false;
      return chatEvent().snapshot;
    });

    expect(await read(remote, confirmSession: () async => confirmed), isFalse);

    expect(remote.detailRequests, ['e1']);
    verifyNothingWritten();
  });
}
