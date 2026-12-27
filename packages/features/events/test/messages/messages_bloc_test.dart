import 'dart:async';

import 'package:events/src/messages/messages_bloc.dart';
import 'package:events/src/messages/messages_event.dart';
import 'package:events/src/messages/messages_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_list.dart';
import '../support/fake_event_chat_server.dart';

/// The list of the event chats a user takes part in (#1441).
void main() {
  const offline = EventChatTransientException('offline');

  late FakeEventChatServer server;
  late StandingsRepository repository;
  late List<Completer<void>> held;

  setUp(() {
    server = FakeEventChatServer();
    repository = StandingsRepository();
    held = [];
  });

  MessagesBloc blocOf({Future<bool> Function()? confirmSession}) {
    final bloc = MessagesBloc(
      remote: server,
      repository: repository,
      confirmSession: confirmSession,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<void> send(MessagesBloc bloc, MessagesEvent event) async {
    bloc.add(event);
    await pumpEventQueue();
  }

  /// A bloc whose first page has answered.
  Future<MessagesBloc> loaded({Future<bool> Function()? confirmSession}) async {
    final bloc = blocOf(confirmSession: confirmSession);
    await send(bloc, const MessagesLoadRequested());
    return bloc;
  }

  Future<void> more(MessagesBloc bloc) =>
      send(bloc, const MessagesMoreRequested());

  Future<void> refresh(MessagesBloc bloc) =>
      send(bloc, const MessagesRefreshRequested());

  /// Holds each read from here on, until the test completes it.
  void holdReads() => server.holdChats = () {
    final hold = Completer<void>();
    held.add(hold);
    return hold.future;
  };

  Future<void> answer(int index) async {
    held[index].complete();
    await pumpEventQueue();
  }

  List<String> ids(MessagesBloc bloc) => [
    for (final chat in bloc.state.chats) chat.eventId,
  ];

  ChatStanding standingOf(MessagesBloc bloc, String eventId) =>
      bloc.state.chats.singleWhere((chat) => chat.eventId == eventId).standing;

  List<String> numbered(int from, int to) => [
    for (var i = from; i < to; i++) 'e$i',
  ];

  group('loading', () {
    test('reads page 1 of 25, the latest message first', () async {
      server.chats.addAll(chatEntries(30));

      final bloc = await loaded();

      expect(server.chatReads, [(page: 1, limit: 25, includeArchived: false)]);
      expect(bloc.state.status, MessagesStatus.loaded);
      expect(ids(bloc), numbered(0, 25));
      expect(bloc.state.hasMore, isTrue);
    });

    test('a failure takes the page, and a load again reads it', () async {
      server
        ..chats.addAll(chatEntries(2))
        ..chatListErrors.add(offline);

      final bloc = await loaded();

      expect(bloc.state.status, MessagesStatus.loadFailed);
      expect(bloc.state.failure, offline);
      expect(bloc.state.chats, isEmpty);

      await send(bloc, const MessagesLoadRequested());

      expect(bloc.state.status, MessagesStatus.loaded);
      expect(bloc.state.failure, isNull);
      expect(ids(bloc), numbered(0, 2));
    });

    test('a refresh with nothing loaded loads', () async {
      server
        ..chats.addAll(chatEntries(2))
        ..chatListErrors.add(offline);
      final bloc = await loaded();

      await refresh(bloc);

      expect(bloc.state.status, MessagesStatus.loaded);
      expect(ids(bloc), numbered(0, 2));
    });
  });

  group('the next page', () {
    test('is read at 25, and added below', () async {
      server.chats.addAll(chatEntries(60));
      final bloc = await loaded();

      await more(bloc);

      expect(
        server.chatReads.last,
        (page: 2, limit: 25, includeArchived: false),
      );
      expect(ids(bloc), numbered(0, 50));
      expect(bloc.state.hasMore, isTrue);

      await more(bloc);

      expect(ids(bloc), numbered(0, 60));
      expect(bloc.state.hasMore, isFalse);

      await more(bloc);

      expect(server.chatReads, hasLength(3));
    });

    // The server orders by the latest message, so a message moves its chat to
    // the top and every chat above its old place down one.
    test('lists no event twice after a chat moves to the top', () async {
      server.chats.addAll(chatEntries(75));
      final bloc = await loaded();
      await more(bloc);
      final shown = ids(bloc);

      bumpChat(server.chats, 'e60');
      await more(bloc);

      // Page 3 is now led by the last row of page 2.
      expect(ids(bloc).toSet(), hasLength(bloc.state.chats.length));
      expect(ids(bloc).take(50), shown, reason: 'held rows keep their place');
      expect(ids(bloc), [
        ...numbered(0, 50),
        ...numbered(50, 60),
        ...numbered(61, 75),
      ]);
    });

    // 75 asked for and 60 held: page 3 repeated 15 rows.
    test('is the one after the rows asked for, not after those held', () async {
      server.chats.addAll(chatEntries(100));
      final bloc = await loaded();
      await more(bloc);
      for (var i = 75; i < 90; i++) {
        bumpChat(server.chats, 'e$i');
      }
      await more(bloc);
      expect(bloc.state.chats, hasLength(60));

      await more(bloc);

      expect(server.chatReads.last.page, 4);
    });

    test('is not asked for while another read is out', () async {
      server.chats.addAll(chatEntries(60));
      holdReads();
      final bloc = blocOf();

      await send(bloc, const MessagesLoadRequested());
      await more(bloc);
      expect(server.chatReads, hasLength(1), reason: 'while loading');
      await answer(0);

      await more(bloc);
      await more(bloc);
      expect(server.chatReads, hasLength(2), reason: 'while a More is out');
      expect(bloc.state.loadingMore, isTrue);
      await answer(1);
      expect(bloc.state.loadingMore, isFalse);

      await refresh(bloc);
      await more(bloc);
      expect(server.chatReads, hasLength(3), reason: 'while refreshing');
      await answer(2);
    });

    test('a failure keeps the rows, and can be asked for again', () async {
      server.chats.addAll(chatEntries(60));
      final bloc = await loaded();
      server.chatListErrors.add(offline);

      await more(bloc);

      expect(bloc.state.moreFailed, isTrue);
      expect(bloc.state.loadingMore, isFalse);
      expect(bloc.state.status, MessagesStatus.loaded);
      expect(ids(bloc), numbered(0, 25));

      await more(bloc);

      expect(bloc.state.moreFailed, isFalse);
      expect(server.chatReads.last.page, 2);
      expect(ids(bloc), numbered(0, 50));
    });
  });

  group('refreshing', () {
    // 75 asked for and 60 held: page 3 repeated 15 rows.
    test('reads as many rows as were asked for, not held, and pages on from '
        'there', () async {
      server.chats.addAll(chatEntries(100));
      final bloc = await loaded();
      await more(bloc);
      for (var i = 75; i < 90; i++) {
        bumpChat(server.chats, 'e$i');
      }
      await more(bloc);
      expect(bloc.state.chats, hasLength(60));
      server.chatReads.clear();

      await refresh(bloc);

      expect(server.chatReads, [(page: 1, limit: 75, includeArchived: false)]);
      expect(bloc.state.chats, hasLength(75));
      expect(ids(bloc).first, 'e89');

      await more(bloc);

      expect(server.chatReads.last.page, 4);
      expect(server.chatReads.last.limit, 25);
      expect(bloc.state.chats, hasLength(100));
    });

    test('reads at most 100, and pages on from what it read', () async {
      server.chats.addAll(chatEntries(160));
      final bloc = await loaded();
      for (var i = 0; i < 5; i++) {
        await more(bloc);
      }
      expect(bloc.state.chats, hasLength(150));

      await refresh(bloc);

      expect(server.chatReads.last.limit, 100);
      expect(ids(bloc), numbered(0, 100));

      await more(bloc);

      expect(server.chatReads.last.page, 5);
      expect(ids(bloc), numbered(0, 125));
    });

    test('replaces every row', () async {
      server.chats.addAll(chatEntries(3));
      final bloc = await loaded();
      server.chats.removeAt(1);

      await refresh(bloc);

      expect(ids(bloc), ['e0', 'e2']);
    });

    test('a failure keeps the rows until one works', () async {
      server.chats.addAll(chatEntries(3));
      final bloc = await loaded();
      server.chatListErrors.add(offline);

      await refresh(bloc);

      expect(bloc.state.refreshFailed, isTrue);
      expect(bloc.state.refreshing, isFalse);
      expect(bloc.state.status, MessagesStatus.loaded);
      expect(ids(bloc), numbered(0, 3));

      holdReads();
      await refresh(bloc);
      expect(bloc.state.refreshing, isTrue);
      expect(bloc.state.refreshFailed, isTrue);
      await answer(0);

      expect(bloc.state.refreshFailed, isFalse);
      expect(bloc.state.refreshing, isFalse);
    });
  });

  group('the order of reads', () {
    test('a More that answers after a refresh adds nothing', () async {
      server.chats.addAll(chatEntries(60));
      final bloc = await loaded();
      holdReads();
      await more(bloc);

      server.chats.removeAt(30);
      await refresh(bloc);
      expect(bloc.state.loadingMore, isFalse);
      await answer(1);
      await answer(0);

      expect(ids(bloc), numbered(0, 25));
      expect(bloc.state.moreFailed, isFalse);

      // The page after the rows the refresh read.
      server.holdChats = null;
      await more(bloc);
      expect(server.chatReads.last.page, 2);
    });

    test('a refresh that answers after a load started is dropped', () async {
      server.chats.addAll(chatEntries(3));
      final bloc = await loaded();
      holdReads();
      await refresh(bloc);
      server.chats.removeAt(0);
      await send(bloc, const MessagesLoadRequested());

      await answer(1);
      await answer(0);

      expect(ids(bloc), ['e1', 'e2']);
      expect(bloc.state.refreshing, isFalse);
    });

    test('a stale failure says nothing', () async {
      server.chats.addAll(chatEntries(60));
      final bloc = await loaded();
      holdReads();
      server.chatListErrors.add(offline);
      await more(bloc);
      await refresh(bloc);
      await answer(1);
      await answer(0);

      expect(bloc.state.moreFailed, isFalse);
      expect(bloc.state.refreshFailed, isFalse);
    });
  });

  group('the filter', () {
    test('clears the rows, and loads page 1 with archived events', () async {
      server.chats.addAll([
        chatEntry(0),
        chatEntry(1, archivedAt: DateTime.utc(2026, 12)),
      ]);
      final bloc = await loaded();
      expect(ids(bloc), ['e0']);
      holdReads();

      await send(bloc, const MessagesArchivedChanged(include: true));

      expect(bloc.state.status, MessagesStatus.loading);
      expect(bloc.state.chats, isEmpty);
      expect(bloc.state.includeArchived, isTrue);
      await answer(0);

      expect(server.chatReads.last, (
        page: 1,
        limit: 25,
        includeArchived: true,
      ));
      expect(ids(bloc), ['e0', 'e1']);

      server.holdChats = null;
      await refresh(bloc);
      expect(server.chatReads.last.includeArchived, isTrue);
    });

    test('drops the answer of a read before it', () async {
      server.chats.addAll([
        chatEntry(0),
        chatEntry(1, archivedAt: DateTime.utc(2026, 12)),
      ]);
      holdReads();
      final bloc = blocOf();
      await send(bloc, const MessagesLoadRequested());
      await send(bloc, const MessagesArchivedChanged(include: true));

      await answer(1);
      await answer(0);

      expect(ids(bloc), ['e0', 'e1']);
    });

    test('set as it is already reads nothing', () async {
      final bloc = await loaded();

      await send(bloc, const MessagesArchivedChanged(include: false));

      expect(server.chatReads, hasLength(1));
    });
  });

  group('standings', () {
    const marked = ChatStanding(lastReadSequence: 9, unreadCount: 0);
    const listed = ChatStanding(lastReadSequence: 5, unreadCount: 4);

    test('each one a page brings is saved, and hearing it back changes '
        'nothing', () async {
      server.chats.addAll([chatEntry(0, standing: listed), chatEntry(1)]);
      final bloc = blocOf();
      final states = <MessagesState>[];
      addTearDown(bloc.stream.listen(states.add).cancel);

      await send(bloc, const MessagesLoadRequested());

      expect(repository.saved, [
        (eventId: 'e0', standing: listed),
        (eventId: 'e1', standing: chatEntry(1).standing),
      ]);
      // The page's own, and nothing for the two heard back.
      expect(states, hasLength(1));
    });

    test('one heard updates its row at once', () async {
      server.chats.addAll([chatEntry(0, standing: listed), chatEntry(1)]);
      final bloc = await loaded();

      repository.hear('e0', marked);
      await pumpEventQueue();

      expect(standingOf(bloc, 'e0'), marked);
      expect(standingOf(bloc, 'e1'), chatEntry(1).standing);
    });

    /// What the row of `e0` shows in each state from here on, so that a count
    /// that comes back for a moment is seen too.
    List<ChatStanding> shownOn(MessagesBloc bloc) {
      final shown = <ChatStanding>[];
      final states = bloc.stream.listen((state) {
        for (final chat in state.chats) {
          if (chat.eventId == 'e0') shown.add(chat.standing);
        }
      });
      addTearDown(states.cancel);
      return shown;
    }

    test('a mark heard after the page it was out for stands', () async {
      server.chats.add(chatEntry(0, standing: listed));
      final bloc = await loaded();

      repository.hear('e0', marked);
      await pumpEventQueue();

      expect(standingOf(bloc, 'e0'), marked);

      // The server may still answer from before the mark.
      final shown = shownOn(bloc);
      await refresh(bloc);
      expect(shown, isNotEmpty);
      expect(shown, everyElement(marked));
    });

    test('a mark heard before the page it was out for stands', () async {
      server.chats.add(chatEntry(0, standing: listed));
      holdReads();
      final bloc = blocOf();
      await send(bloc, const MessagesLoadRequested());

      final shown = shownOn(bloc);
      repository.hear('e0', marked);
      await pumpEventQueue();
      await answer(0);

      expect(shown, isNotEmpty);
      expect(shown, everyElement(marked));
    });

    test('a page behind what is known saves what is known', () async {
      server.chats.add(chatEntry(0, standing: listed));
      final bloc = await loaded();
      repository.hear('e0', marked);
      await pumpEventQueue();
      repository.saved.clear();

      await refresh(bloc);

      expect(repository.saved, [(eventId: 'e0', standing: marked)]);
    });

    test('a later count at the same position takes its place', () async {
      server.chats.add(chatEntry(0, standing: marked));
      final bloc = await loaded();
      const posted = ChatStanding(lastReadSequence: 9, unreadCount: 2);
      server.chats[0] = chatEntry(0, standing: posted);

      await refresh(bloc);

      expect(standingOf(bloc, 'e0'), posted);
    });

    // The closing mark of a chat with messages left unseen answers at the
    // position it had, and nothing says which count was made first.
    test('a count heard while a page is out is not lowered by it', () async {
      server.chats.add(chatEntry(0, standing: marked));
      final bloc = await loaded();
      const left = ChatStanding(lastReadSequence: 9, unreadCount: 1);
      holdReads();
      await refresh(bloc);
      repository.hear('e0', left);
      await pumpEventQueue();
      repository.saved.clear();

      final shown = shownOn(bloc);
      await answer(0);

      expect(shown, isNotEmpty);
      expect(shown, everyElement(left));
      expect(repository.saved, [(eventId: 'e0', standing: left)]);
    });

    test('a page with more than was heard while it was out stands', () async {
      const later = ChatStanding(lastReadSequence: 9, unreadCount: 1);
      server.chats.add(chatEntry(0, standing: later));
      holdReads();
      final bloc = blocOf();
      await send(bloc, const MessagesLoadRequested());
      repository.hear('e0', marked);
      await pumpEventQueue();

      await answer(0);

      expect(standingOf(bloc, 'e0'), later);
    });

    test(
      'a lower count from a read sent after what was heard stands',
      () async {
        const left = ChatStanding(lastReadSequence: 9, unreadCount: 1);
        server.chats.add(chatEntry(0, standing: marked));
        holdReads();
        final bloc = blocOf();
        await send(bloc, const MessagesLoadRequested());
        repository.hear('e0', left);
        await pumpEventQueue();
        await answer(0);
        expect(standingOf(bloc, 'e0'), left);

        // The message was deleted since.
        server.holdChats = null;
        await refresh(bloc);

        expect(standingOf(bloc, 'e0'), marked);
      },
    );

    test('a standing heard back unchanged while a page is out holds nothing '
        'against it', () async {
      const left = ChatStanding(lastReadSequence: 9, unreadCount: 1);
      server.chats.add(chatEntry(0, standing: left));
      final bloc = await loaded();
      server.chats[0] = chatEntry(0, standing: marked);
      holdReads();
      await refresh(bloc);
      repository.hear('e0', left);
      await pumpEventQueue();

      await answer(0);

      expect(standingOf(bloc, 'e0'), marked);
    });

    test('a repeated row brings its standing to the row held', () async {
      server.chats.addAll(chatEntries(50));
      final bloc = await loaded();
      bumpChat(server.chats, 'e30');
      server.chats[server.chats.indexWhere((chat) => chat.eventId == 'e24')] =
          chatEntry(24, standing: marked);

      await more(bloc);

      expect(standingOf(bloc, 'e24'), marked);
    });
  });

  group('the session check', () {
    test('is asked before the request, and a no sends none', () async {
      server.chats.addAll(chatEntries(2));

      final bloc = await loaded(confirmSession: () async => false);

      expect(server.chatReads, isEmpty);
      expect(bloc.state.status, MessagesStatus.loadFailed);
      expect(bloc.state.failure, isNotNull);
    });

    test('is asked again before the answer is used', () async {
      server.chats.addAll(chatEntries(2));
      var confirmed = true;
      holdReads();
      final bloc = blocOf(confirmSession: () async => confirmed);
      await send(bloc, const MessagesLoadRequested());

      confirmed = false;
      await answer(0);

      expect(bloc.state.status, MessagesStatus.loadFailed);
      expect(bloc.state.chats, isEmpty);
      expect(repository.saved, isEmpty);
    });

    test('a no fails a refresh and a More, and keeps the rows', () async {
      server.chats.addAll(chatEntries(60));
      var confirmed = true;
      final bloc = await loaded(confirmSession: () async => confirmed);
      confirmed = false;

      await more(bloc);
      expect(bloc.state.moreFailed, isTrue);

      await refresh(bloc);
      expect(bloc.state.refreshFailed, isTrue);
      expect(ids(bloc), numbered(0, 25));
      expect(server.chatReads, hasLength(1));
    });
  });

  test('once closed, it hears no standing and saves none', () async {
    server.chats.add(chatEntry(0));
    holdReads();
    final bloc = MessagesBloc(remote: server, repository: repository);
    await send(bloc, const MessagesLoadRequested());
    expect(repository.listened, isTrue);

    await bloc.close();
    await answer(0);
    repository.hear(
      'e0',
      const ChatStanding(lastReadSequence: 1, unreadCount: 0),
    );
    await pumpEventQueue();

    expect(repository.listened, isFalse);
    expect(repository.saved, isEmpty);
  });
}
