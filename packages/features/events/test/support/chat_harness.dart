import 'dart:async';

import 'package:bge_test_support/live_topics.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'event_list_items.dart';
import 'fake_event_chat_server.dart';
import 'fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

/// Event `e1`'s chat page, with its server, its live topic and its cache
/// (#1128).
class ChatHarness {
  ChatHarness({
    bool live = true,
    this.date,
    this.now,
    this.viewer = 'me',
    this.events,
    this.confirmSession,
  }) : topics = live ? FakeLiveTopics() : null {
    server.onFrame = (frame) {
      if (topics?.isFollowed ?? false) topics!.hear(frame);
    };
    registerFallbackValue(
      const ChatStanding(lastReadSequence: 0, unreadCount: 0),
    );
    when(() => repository.reconciledEventId(any())).thenReturn(null);
    when(() => repository.watchEvent(any())).thenAnswer((_) => _watch());
    when(() => repository.cacheChatStanding(any(), any())).thenAnswer((
      invocation,
    ) async {
      final standing = invocation.positionalArguments[1] as ChatStanding;
      saved.add(standing);
      if (event case final held?) cache(held.copyWith(chat: standing));
    });
    registerFallbackValue(chatEvent().snapshot);
    registerFallbackValue(EventAccessSource.read);
    when(repository.readTicket).thenReturn(1);
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((invocation) async {
      final snapshot = invocation.positionalArguments.first as EventSnapshot;
      cache(
        EventDetail(
          snapshot: snapshot,
          chat: snapshot.attendance?.chat ?? event?.chat,
        ),
      );
      return true;
    });
  }

  /// The server's event client, for a page that reads its event (#1441), or
  /// null for one with none.
  final FakeEventRemote? events;

  /// Whether the session is still the cache's user's, or null for always.
  final Future<bool> Function()? confirmSession;

  /// Each standing the page saved, in order. The cached event then holds it.
  final List<ChatStanding> saved = [];

  final EventRepository repository = _MockEventRepository();
  final FakeEventChatServer server = FakeEventChatServer();
  final FakeLiveTopics? topics;

  /// The date the route asks for.
  final String? date;

  /// Whose session it is, or null for one that can't say.
  final String? viewer;

  /// The page's clock: noon two days after the server's first message, unless
  /// given.
  final DateTime Function()? now;

  /// The cached event, or null for none.
  EventDetail? event = chatEvent();
  final StreamController<EventDetail?> _cache = StreamController.broadcast();

  final List<Uri> opened = [];
  final List<UserProfileSeed> people = [];
  final List<String?> datesChosen = [];

  static final DateTime today = DateTime(2026, 12, 22, 12);

  Stream<EventDetail?> _watch() async* {
    yield event;
    yield* _cache.stream;
  }

  /// Puts [next] in the cache.
  void cache(EventDetail? next) => _cache.add(event = next);

  /// The words on the page under this one, where it was `pushed`.
  static const String beneath = 'the page beneath';

  Widget page({
    ThemeData? theme,
    bool highContrast = false,
    bool offline = false,
    String? date,
    bool pushed = false,
    bool nested = false,
  }) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme ?? BgeTheme.light(),
    locale: const Locale('en', 'US'),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(highContrast: highContrast),
      child: BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: 'Needs a connection',
        // Draws nothing but its child on a touch platform.
        child: underSelectionRegion(context, child),
      ),
    ),
    // As in the app: the page on a navigator of its own, and pop-ups on the
    // one outside it.
    home: pushed
        ? null
        : nested
        ? BgeOuterRoute(
            child: Navigator(
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => _screen(date)),
            ),
          )
        : _screen(date),
    initialRoute: pushed ? '/chat' : null,
    routes: {
      if (pushed) ...{
        '/': (_) => const Text(beneath),
        '/chat': (_) => _screen(date),
      },
    },
  );

  Widget _screen(String? date) => EventChatScreen(
    eventId: 'e1',
    repository: repository,
    remote: server,
    eventRemote: events,
    confirmSession: confirmSession,
    liveTopics: topics,
    viewerUserId: () => viewer,
    date: date ?? this.date,
    onDateChanged: (_, date) => datesChosen.add(date),
    onOpenLink: opened.add,
    onOpenPerson: (_, person) => people.add(person),
    now: now ?? () => today,
  );

  /// Shows the page, and joins its live topic with [state].
  Future<void> open(
    WidgetTester tester, {
    Map<String, Object?>? state,
    ThemeData? theme,
    bool highContrast = false,
    bool offline = false,
    bool nested = false,
  }) async {
    await tester.pumpWidget(
      page(
        theme: theme,
        highContrast: highContrast,
        offline: offline,
        nested: nested,
      ),
    );
    await tester.pump();
    if (topics != null) await join(tester, state: state);
    await tester.pumpAndSettle();
  }

  Future<void> join(WidgetTester tester, {Map<String, Object?>? state}) => hear(
    tester,
    LiveTopicJoined(state: state ?? chatTopicJson(), resumed: false),
  );

  Future<void> hear(WidgetTester tester, LiveTopicEvent event) async {
    topics!.hear(event);
    await tester.pumpAndSettle();
  }

  /// Takes the page away, so that its timers end before the test does.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }
}

/// Event `e1`, with Mei, its viewer, Ada its host, Bo, and Cy, who has
/// written nothing.
EventDetail chatEvent({
  List<EventOccurrence> dates = const [],
  EventRole role = EventRole.participant,
  bool roster = true,
}) {
  EventAttendee person(String id, String name, EventRole role) => EventAttendee(
    id: 'att-$id',
    eventId: 'e1',
    userId: id,
    displayName: name,
    role: role,
    status: EventParticipationStatus.attending,
    createdAt: kItemInstant,
    updatedAt: kItemInstant,
  );
  final people = [
    person('me', 'Mei', role),
    person('ada', 'Ada', EventRole.host),
    person('bo', 'Bo', EventRole.participant),
    person('cy', 'Cyrus', EventRole.participant),
  ];
  return EventDetail(
    snapshot: EventSnapshot(
      event: item('e1', title: 'Catan night').event,
      occurrences: dates,
      attendees: roster ? people : null,
    ),
    attendance: people.first,
  );
}

/// Date [id] of `e1`, on the evening of January [day].
EventOccurrence chatDate(String id, {int day = 9, String? label}) => confirmed(
  id,
  DateTime(2027, 1, day, 19),
  sortOrder: day,
).copyWith(eventId: 'e1', label: label);
