import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/active_server_fakes.dart';
import '../support/navigation.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _MockEventRepository extends Mock implements EventRepository {}

class _MockEventRemote extends Mock implements EventRemoteDataSource {}

class _MockNotifications extends Mock implements NotificationRemoteDataSource {}

/// One event's chat, with one message the user hasn't read. Its list goes on
/// saying so, as an answer sent before the chat was read would.
class _Chats implements EventChatRemoteDataSource {
  static const listed = ChatStanding(lastReadSequence: 3, unreadCount: 1);

  /// How often the list was read.
  int listReads = 0;

  /// The sequences marked read.
  final List<int> marks = [];

  @override
  Future<PaginatedResult<ChatListEntry>> fetchChats({
    int page = 1,
    int limit = 25,
    bool includeArchived = false,
  }) async {
    listReads++;
    return PaginatedResult(
      items: [
        ChatListEntry(
          eventId: 'e-0',
          title: 'Game night',
          lastMessageAt: DateTime.utc(2026, 12, 20),
          standing: listed,
        ),
      ],
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: 1,
        totalPages: 1,
        hasMore: false,
      ),
    );
  }

  @override
  Future<ChatPage> fetchMessages(
    String eventId, {
    int? before,
    int? after,
    String? occurrenceId,
    int limit = 50,
  }) async => (
    messages: [
      if (before == null && after == null)
        ChatMessage(
          id: 'm4',
          eventId: eventId,
          sequence: 4,
          revision: 1,
          body: 'See you there',
          author: const ChatAuthor(id: 'ada', username: 'ada'),
          mentions: const [],
          createdAt: DateTime.utc(2026, 12, 20),
        ),
    ],
    hasMore: false,
  );

  @override
  Future<ChatStanding> markRead(String eventId, int sequence) async {
    marks.add(sequence);
    return ChatStanding(lastReadSequence: sequence, unreadCount: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The shell wiring of the Messages page (#1441): its menu entry and their
/// gate, the route's builder, and the way to a chat and back. The page itself
/// is pinned in `events`.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _MockEventRepository repository;
  late StreamController<({String eventId, ChatStanding standing})> standings;

  setUpAll(() {
    registerFallbackValue(_Chats.listed);
  });

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    repository = _MockEventRepository();
    standings = StreamController.broadcast();
    when(repository.watchChatStandings).thenAnswer((_) => standings.stream);
    when(() => repository.cacheChatStanding(any(), any())).thenAnswer((
      call,
    ) async {
      standings.add((
        eventId: call.positionalArguments.first as String,
        standing: call.positionalArguments.last as ChatStanding,
      ));
    });
    when(repository.watchAttendingEventListItems)
        .thenAnswer((_) => Stream.multi((list) => list.add(const [])));
    when(() => repository.watchEvent(any()))
        .thenAnswer((_) => Stream.multi((cache) => cache.add(null)));
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  tearDown(() => unawaited(standings.close()));

  /// Signed in with a cache of events, and the server's [chat] client.
  /// [withEvents] false is a session with no event cache.
  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    EventChatRemoteDataSource? chat,
    bool withEvents = true,
    bool notifications = false,
    EventRemoteDataSource? events,
  }) async {
    final households = _MockHouseholdRepository();
    when(households.watchHouseholds)
        .thenAnswer((_) => Stream.value(const <Household>[]));
    final notificationRemote = _MockNotifications();
    when(notificationRemote.fetchUnreadCount).thenAnswer((_) async => 0);
    final active = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
      householdRepository: households,
      eventRepository: withEvents ? repository : null,
      eventChatRemoteDataSource: chat,
      eventRemoteDataSource: events,
      notificationRemoteDataSource: notifications ? notificationRemote : null,
    );
    addTearDown(active.container.dispose);
    when(
      () => cubit.activeServerScope,
    ).thenReturn(FakeActiveServerScope(active));
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
    await tester.pumpAndSettle();
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  final entry = find.byKey(MenuDrawer.entryKey('messages'));
  final row = find.byKey(MessagesScreen.rowKey('e-0'));

  testWidgets('the menu lists Messages straight after Notifications, and '
      'opens /messages', (tester) async {
    final router = await pumpApp(tester, chat: _Chats(), notifications: true);
    await openMenu(tester);

    final ids = [
      for (final each
          in tester.widget<MenuDrawer>(find.byType(MenuDrawer)).entries)
        each.id,
    ];
    expect(ids.indexOf('messages'), ids.indexOf('notifications') + 1);
    expect(
      find.descendant(of: entry, matching: find.text('Messages')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: entry,
        matching: find.byIcon(Icons.forum_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(NavigationShell.destinationKey('messages')),
      findsNothing,
      reason: 'the menu alone, not the bar or the rail',
    );

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byType(MessagesScreen), findsOneWidget);
    expect(router.state.uri.path, AppRoutes.messages);
    expect(row, findsOneWidget);
  });

  for (final (name, chat, withEvents) in [
    ('a server with no chat client', false, true),
    ('a session with no events', true, false),
  ]) {
    testWidgets('$name offers no entry, and /messages is not available', (
      tester,
    ) async {
      final router = await pumpApp(
        tester,
        chat: chat ? _Chats() : null,
        withEvents: withEvents,
      );
      await openMenu(tester);
      expect(entry, findsNothing);
      expect(find.byKey(MenuDrawer.entryKey('send_feedback')), findsOneWidget);
      Navigator.of(tester.element(find.byType(MenuDrawer))).pop();
      await tester.pumpAndSettle();

      router.go(AppRoutes.messages);
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byType(MessagesScreen), findsNothing);
    });
  }

  testWidgets('a row opens the chat, Back returns to the list, and what was '
      'read there is off its row', (tester) async {
    final chat = _Chats();
    final router = await pumpApp(tester, chat: chat);
    await openMenuEntry(tester, 'messages');
    expect(find.text('1 unread message'), findsOneWidget);
    expect(chat.listReads, 1);

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byType(EventChatScreen), findsOneWidget);
    expect(router.state.uri.path, AppRoutes.eventChatOf('e-0'));
    expect(chat.marks, [4]);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(EventChatScreen), findsNothing);
    expect(find.byType(MessagesScreen), findsOneWidget);
    // Read again on the way back, by a server that had not heard yet.
    expect(chat.listReads, 2);
    expect(find.text('1 unread message'), findsNothing);
  });

  testWidgets("a chat whose event isn't cached reads it from the server", (
    tester,
  ) async {
    // Failed, so that the test needs no more of the cache than the read does.
    final events = _MockEventRemote();
    when(() => events.fetchEvent(any()))
        .thenThrow(const EventRemoteTransientException('offline'));
    when(repository.readTicket).thenReturn(1);
    await pumpApp(tester, chat: _Chats(), events: events);
    await openMenuEntry(tester, 'messages');

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byType(EventChatScreen), findsOneWidget);
    verify(() => events.fetchEvent('e-0')).called(1);
  });
}
