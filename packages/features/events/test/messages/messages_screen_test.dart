import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/screens/messages_screen.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/chat_list.dart';
import '../support/fake_event_chat_server.dart';

/// The Messages page (#1441): the user's event chats, latest first.
void main() {
  const offline = EventChatTransientException('offline');
  const unread = ChatStanding(lastReadSequence: 1, unreadCount: 3);
  final now = DateTime.utc(2026, 12, 26, 12);

  // By predicate: the page's is a subclass.
  final page = find.byWidgetPredicate((widget) => widget is CustomScrollView);
  final chip = find.byKey(MessagesScreen.archivedKey);
  final loadMore = find.byKey(MessagesScreen.loadMoreKey);
  final refreshButton = find.byKey(MessagesScreen.refreshKey);

  Finder row(int n) => find.byKey(MessagesScreen.rowKey('e$n'));

  late FakeEventChatServer server;
  late StandingsRepository repository;

  /// The events opened, and what each open waits for.
  late List<String> opened;
  late List<Completer<void>> opens;

  /// Whether a chat is over the page, where [app] is routed.
  late ValueNotifier<bool> chatOpen;

  setUp(() {
    chatOpen = ValueNotifier(false);
    server = FakeEventChatServer();
    repository = StandingsRepository();
    opened = [];
    opens = [];
  });

  /// The page, alone or, [routed], on a navigator whose pages say what is over
  /// it, as go_router's do.
  Widget app({ThemeData? theme, bool routed = false}) {
    final screen = MessagesScreen(
      remote: server,
      repository: repository,
      now: () => now,
      onOpen: (context, eventId) {
        opened.add(eventId);
        final open = Completer<void>();
        opens.add(open);
        return open.future;
      },
    );
    return MaterialApp(
      theme: theme ?? BgeTheme.light(),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      home: !routed
          ? screen
          : ValueListenableBuilder(
              valueListenable: chatOpen,
              builder: (context, over, _) => Navigator(
                onDidRemovePage: (_) {},
                pages: [
                  MaterialPage<void>(child: screen),
                  if (over) const MaterialPage<void>(child: _Chat()),
                ],
              ),
            ),
    );
  }

  Future<void> pumpPage(
    WidgetTester tester, {
    ThemeData? theme,
    bool routed = false,
  }) async {
    await tester.pumpWidget(app(theme: theme, routed: routed));
    await tester.pumpAndSettle();
  }

  /// Holds each read from here on, until the test completes it.
  List<Completer<void>> holdReads() {
    final held = <Completer<void>>[];
    server.holdChats = () {
      final hold = Completer<void>();
      held.add(hold);
      return hold.future;
    };
    return held;
  }

  String semanticsOf(WidgetTester tester, String title) =>
      tester.getSemantics(find.text(title)).label;

  Future<void> focusRow(WidgetTester tester, int n) async {
    tester
        .widget<ListTile>(
          find.descendant(of: row(n), matching: find.byType(ListTile)),
        )
        .focusNode!
        .requestFocus();
    await tester.pump();
  }

  String when(WidgetTester tester, DateTime at) => eventWhenLabel(
    tester.element(find.byType(MessagesScreen)),
    at,
    now: now,
  );

  group('what it shows', () {
    testWidgets('a spinner, with no filter, until the first read answers', (
      tester,
    ) async {
      final held = holdReads();
      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.byKey(MessagesScreen.loadingKey), findsOneWidget);
      expect(chip, findsNothing);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Messages'),
        ),
        findsOneWidget,
      );

      held.single.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.loadingKey), findsNothing);
      expect(chip, findsOneWidget);
    });

    testWidgets('each chat, the latest message first, with when it was and '
        'what is unread', (tester) async {
      server.chats.addAll([chatEntry(1), chatEntry(0, standing: unread)]);

      await pumpPage(tester);

      expect(
        tester.getTopLeft(row(0)).dy,
        lessThan(tester.getTopLeft(row(1)).dy),
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text(
            'Last message ${when(tester, chatEntry(0).lastMessageAt)}',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(0), matching: find.text('3 unread messages')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(1), matching: find.byType(Icon)),
        findsNothing,
        reason: 'nothing unread is no line, and a row has no picture',
      );
    });

    testWidgets('a message of another year says which', (tester) async {
      server.chats.add(chatEntry(0, lastMessageAt: DateTime.utc(2025, 6, 2)));

      await pumpPage(tester);

      expect(find.textContaining('2025'), findsOneWidget);
    });

    testWidgets('a row is one button, saying all of it', (tester) async {
      server.chats.addAll([
        chatEntry(0, standing: unread),
        chatEntry(1, cancelledAt: DateTime.utc(2026, 12)),
        chatEntry(2, archivedAt: DateTime.utc(2026, 12)),
        chatEntry(
          3,
          cancelledAt: DateTime.utc(2026, 12),
          archivedAt: DateTime.utc(2026, 12),
          standing: const ChatStanding(lastReadSequence: 1, unreadCount: 1),
        ),
      ]);
      await pumpPage(tester);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();

      String last(int n) =>
          'Last message ${when(tester, chatEntry(n).lastMessageAt)}';

      expect(
        tester.getSemantics(find.text('Event 0')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          label: 'Event 0\n${last(0)}\n3 unread messages',
        ),
      );
      expect(
        semanticsOf(tester, 'Event 1'),
        'Event 1\n${last(1)}\nCancelled',
      );
      expect(semanticsOf(tester, 'Event 2'), 'Event 2\n${last(2)}\nArchived');
      expect(
        semanticsOf(tester, 'Event 3'),
        'Event 3\n${last(3)}\nCancelled, Archived\n1 unread message',
      );
      expect(find.text('Cancelled · Archived'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('that there are no chats', (tester) async {
      await pumpPage(tester);

      expect(find.byKey(MessagesScreen.emptyKey), findsOneWidget);
      expect(find.text('No chats yet'), findsOneWidget);
      expect(
        find.text('A chat shows here once someone sends a message in it.'),
        findsOneWidget,
      );
      expect(chip, findsOneWidget);
    });

    testWidgets('that the chats could not be read, with Try again', (
      tester,
    ) async {
      server
        ..chats.addAll(chatEntries(1))
        ..chatListErrors.add(offline);

      await pumpPage(tester);

      expect(find.byKey(MessagesScreen.failedKey), findsOneWidget);
      expect(find.text("Couldn't load your chats."), findsOneWidget);
      expect(
        find.text('Check your connection, then try again.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
      expect(chip, findsOneWidget);

      final held = holdReads();
      await tester.tap(find.text('Try again'));
      await tester.pump();

      expect(find.byKey(MessagesScreen.loadingKey), findsOneWidget);
      expect(chip, findsOneWidget, reason: 'the first load is over');

      held.single.complete();
      await tester.pumpAndSettle();

      expect(row(0), findsOneWidget);
    });

    for (final (name, error) in <(String, EventChatException)>[
      (
        'a refusal',
        const EventChatRefusedException(
          'no',
          statusCode: 403,
          code: 'EVENT_CHAT_USER_REQUIRED',
        ),
      ),
      (
        'a list it cannot read',
        const EventChatPermanentException('unreadable', statusCode: 200),
      ),
    ]) {
      testWidgets('that $name kept the chats back, without blaming the '
          'connection', (tester) async {
        server.chatListErrors.add(error);

        await pumpPage(tester);

        expect(find.text("Couldn't load your chats."), findsOneWidget);
        expect(
          find.text(
            "The server wouldn't send your chats. If trying again doesn't "
            "help, tell the server's admin.",
          ),
          findsOneWidget,
        );
        expect(find.textContaining('connection'), findsNothing);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      });
    }

    testWidgets('that the server has no list of chats', (tester) async {
      server.chatListErrors.add(
        const EventChatTransientException('not found', statusCode: 404),
      );

      await pumpPage(tester);

      expect(find.text("This server can't list chats yet."), findsOneWidget);
      expect(find.text("Couldn't load your chats."), findsNothing);
    });

    testWidgets('how many rows it holds', (tester) async {
      server.chats.addAll(chatEntries(30));
      await pumpPage(tester);
      final view = tester.widget<CustomScrollView>(page);

      expect(view.semanticChildCount, 25);
    });
  });

  group('the filter', () {
    testWidgets('lists the chats of archived events while it is on', (
      tester,
    ) async {
      server.chats.addAll([
        chatEntry(0),
        chatEntry(1, archivedAt: DateTime.utc(2026, 12)),
      ]);
      await pumpPage(tester);
      expect(row(1), findsNothing);
      expect(tester.widget<FilterChip>(chip).selected, isFalse);

      final held = holdReads();
      await tester.tap(chip);
      await tester.pump();

      expect(find.byKey(MessagesScreen.loadingKey), findsOneWidget);
      expect(row(0), findsNothing);
      expect(tester.widget<FilterChip>(chip).selected, isTrue);

      held.single.complete();
      await tester.pumpAndSettle();

      expect(server.chatReads.last.includeArchived, isTrue);
      expect(row(1), findsOneWidget);

      server.holdChats = null;
      await tester.tap(chip);
      await tester.pumpAndSettle();

      expect(server.chatReads.last.includeArchived, isFalse);
      expect(row(1), findsNothing);
    });

    testWidgets('is not remembered', (tester) async {
      await pumpPage(tester);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpPage(tester);

      expect(tester.widget<FilterChip>(chip).selected, isFalse);
    });
  });

  group('opening a chat', () {
    testWidgets('once, however often its row is tapped', (tester) async {
      server.chats.addAll(chatEntries(2));
      await pumpPage(tester);

      await tester.tap(row(0));
      await tester.tap(row(0));
      await tester.tap(row(1));
      await tester.pump();

      expect(opened, ['e0']);

      opens.single.complete();
      await tester.pump();
      await tester.tap(row(1));

      expect(opened, ['e0', 'e1']);
    });

    testWidgets('again after a page over this one went without saying so', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);
      await tester.tap(row(0));
      await _cover(tester);
      await _uncover(tester);

      await tester.tap(row(0));

      expect(opened, ['e0', 'e0']);
    });
  });

  group('reading again', () {
    testWidgets('a standing saved elsewhere takes the count off its row', (
      tester,
    ) async {
      server.chats.add(chatEntry(0, standing: unread));
      await pumpPage(tester);
      expect(find.text('3 unread messages'), findsOneWidget);

      repository.hear(
        'e0',
        const ChatStanding(lastReadSequence: 4, unreadCount: 0),
      );
      await tester.pumpAndSettle();

      expect(find.text('3 unread messages'), findsNothing);
      expect(server.chatReads, hasLength(1));
    });

    testWidgets('when the page is uncovered', (tester) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);

      await _cover(tester);
      expect(server.chatReads, hasLength(1));
      await _uncover(tester);

      expect(server.chatReads, hasLength(2));
    });

    testWidgets('when the app comes back', (tester) async {
      await pumpPage(tester);

      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();

      expect(server.chatReads, hasLength(2));
    });

    testWidgets('on Refresh, which says so while it runs', (tester) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);
      final held = holdReads();

      await tester.tap(refreshButton);
      await tester.pump();

      expect(find.byTooltip('Refreshing…'), findsOneWidget);
      expect(row(0), findsOneWidget);

      held.single.complete();
      await tester.pumpAndSettle();

      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(server.chatReads, hasLength(2));
    });

    testWidgets('on a pull, which holds until the read ends', (tester) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);
      final held = holdReads();

      await tester.fling(page, const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(server.chatReads, hasLength(2));
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);

      held.single.complete();
      await tester.pumpAndSettle();

      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('a refresh that fails keeps the rows under a banner, until '
        'one works', (tester) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);
      server.chatListErrors.add(offline);

      await tester.tap(refreshButton);
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.refreshFailedKey), findsOneWidget);
      expect(row(0), findsOneWidget);

      await tester.tap(find.byKey(MessagesScreen.refreshRetryKey));
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.refreshFailedKey), findsNothing);
    });

    testWidgets("the banner's focus goes to the title as it goes", (
      tester,
    ) async {
      server.chats.addAll(chatEntries(1));
      await pumpPage(tester);
      server.chatListErrors.add(offline);
      await tester.tap(refreshButton);
      await tester.pumpAndSettle();
      _focusOf(
        tester,
        find.byKey(MessagesScreen.refreshRetryKey),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.refreshFailedKey), findsNothing);
      expect(_focused(), 'Messages heading');
    });
  });

  group('focus as the rows are read again', () {
    void resume(WidgetTester tester) => [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);

    // A keyboard user, who is shown where focus is. A focused row is then
    // kept alive wherever the list moves it.
    setUp(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional,
    );
    tearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );

    /// Covers the page with a chat: by a push, or, [routed], by the pages.
    Future<void> openChat(WidgetTester tester, {required bool routed}) async {
      if (routed) {
        chatOpen.value = true;
        await tester.pumpAndSettle();
      } else {
        await _cover(tester);
      }
    }

    /// Leaves the chat: by a pop, or, [routed], by dropping its page, as the
    /// browser's Back does. With [slow], the read on the way back answers once
    /// the page is back and has focus again.
    Future<void> leaveChat(
      WidgetTester tester, {
      required bool routed,
      bool slow = false,
    }) async {
      final held = slow ? holdReads() : null;
      if (routed) {
        chatOpen.value = false;
      } else {
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
      }
      if (held != null) {
        // Not settled: the header's spinner never does.
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        held.single.complete();
        server.holdChats = null;
      }
      await tester.pumpAndSettle();
    }

    /// Each way the rows are read again while, or after, a row has focus:
    /// [change] is what the server has by then.
    final ways =
        <
          String,
          ({
            bool routed,
            Future<void> Function(WidgetTester, VoidCallback change) readAgain,
          })
        >{
          'the app coming back': (
            routed: false,
            readAgain: (tester, change) async {
              change();
              resume(tester);
              await tester.pumpAndSettle();
            },
          ),
          for (final (returning, routed) in [
            ('popped', false),
            ('dropped by the router', true),
          ]) ...{
            for (final (answering, slow) in [
              ('at once', false),
              ('late', true),
            ])
              'a chat $returning, read $answering': (
                routed: routed,
                readAgain: (tester, change) async {
                  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
                  await openChat(tester, routed: routed);
                  change();
                  await leaveChat(tester, routed: routed, slow: slow);
                },
              ),
            'a chat $returning, the app coming back under it': (
              routed: routed,
              readAgain: (tester, change) async {
                await tester.sendKeyEvent(LogicalKeyboardKey.enter);
                await openChat(tester, routed: routed);
                change();
                resume(tester);
                await tester.pumpAndSettle();
                await leaveChat(tester, routed: routed);
              },
            ),
          },
        };

    for (final MapEntry(key: way, value: (:routed, :readAgain))
        in ways.entries) {
      testWidgets('$way: a row moved out of the list in view hands on to its '
          'neighbour', (tester) async {
        server.chats.addAll(chatEntries(25));
        await pumpPage(tester, routed: routed);
        await tester.scrollUntilVisible(row(20), 200);
        await tester.pumpAndSettle();
        await focusRow(tester, 20);

        await readAgain(tester, () => bumpChat(server.chats, 'e20'));

        expect(_focused(), 'Messages row e21');
      });

      testWidgets('$way: a row no longer listed hands on to its neighbour', (
        tester,
      ) async {
        server.chats.addAll(chatEntries(5));
        await pumpPage(tester, routed: routed);
        await focusRow(tester, 2);

        await readAgain(tester, () => server.chats.removeAt(2));

        expect(row(2), findsNothing);
        expect(_focused(), 'Messages row e3');
      });

      testWidgets('$way: a row that is still there keeps focus, moved or not', (
        tester,
      ) async {
        server.chats.addAll(chatEntries(5));
        await pumpPage(tester, routed: routed);
        await focusRow(tester, 2);

        await readAgain(tester, () => bumpChat(server.chats, 'e2'));

        expect(_focused(), 'Messages row e2');
      });
    }

    testWidgets('a row moved out of view hands on for a touch user too', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      server.chats.addAll(chatEntries(25));
      await pumpPage(tester);
      await tester.scrollUntilVisible(row(20), 200);
      await tester.pumpAndSettle();
      await focusRow(tester, 20);
      bumpChat(server.chats, 'e20');

      resume(tester);
      await tester.pumpAndSettle();

      expect(_focused(), 'Messages row e21');
    });

    testWidgets('a row that is still built is not scrolled back to', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(25));
      await pumpPage(tester);
      await focusRow(tester, 1);
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position
            ..jumpTo(300);
      await tester.pumpAndSettle();

      resume(tester);
      await tester.pumpAndSettle();

      expect(position.pixels, 300);
      expect(_focused(), 'Messages row e1');
    });

    testWidgets('a row the user scrolled far from keeps focus, and the list '
        'stays where it is', (tester) async {
      server.chats.addAll(chatEntries(25));
      await pumpPage(tester);
      await focusRow(tester, 1);
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position
            ..jumpTo(1500);
      await tester.pumpAndSettle();

      resume(tester);
      await tester.pumpAndSettle();

      expect(position.pixels, 1500);
      expect(_focused(), 'Messages row e1');
    });

    for (final (returning, routed) in [
      ('popped', false),
      ('dropped by the router', true),
    ]) {
      testWidgets('a chat $returning: a chat no longer listed hands on to its '
          'neighbour, though focus comes back to the control before it', (
        tester,
      ) async {
        server.chats.addAll(chatEntries(5));
        await pumpPage(tester, routed: routed);
        _focusOf(tester, refreshButton).requestFocus();
        await tester.pump();
        await focusRow(tester, 2);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await openChat(tester, routed: routed);
        server.chats.removeAt(2);
        resume(tester);
        await tester.pumpAndSettle();
        await leaveChat(tester, routed: routed);

        expect(_focused(), 'Messages row e3');
      });

      testWidgets('a chat $returning: a row moved under it hands on though the '
          'read on the way back fails', (tester) async {
        server.chats.addAll(chatEntries(25));
        await pumpPage(tester, routed: routed);
        await tester.scrollUntilVisible(row(20), 200);
        await tester.pumpAndSettle();
        await focusRow(tester, 20);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await openChat(tester, routed: routed);
        bumpChat(server.chats, 'e20');
        resume(tester);
        await tester.pumpAndSettle();
        server.chatListErrors.add(offline);
        await leaveChat(tester, routed: routed);

        expect(server.chatListErrors, isEmpty, reason: 'that read failed');
        expect(_focused(), 'Messages row e21');
      });
    }

    for (final (returning, routed) in [
      ('popped', false),
      ('dropped by the router', true),
    ]) {
      for (final (what, change, next) in <(String, VoidCallback, String)>[
        ('dropped', () => server.chats.removeAt(21), 'e22'),
        ('moved', () => bumpChat(server.chats, 'e21'), 'e22'),
      ]) {
        testWidgets('a chat $returning, whose count went under it: a row moved '
            'to since and then $what hands on to its neighbour', (
          tester,
        ) async {
          server.chats.addAll(chatEntries(25));
          server.chats[20] = chatEntry(20, standing: unread);
          await pumpPage(tester, routed: routed);
          await tester.scrollUntilVisible(row(20), 200);
          await tester.pumpAndSettle();
          await focusRow(tester, 20);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await openChat(tester, routed: routed);
          repository.hear(
            'e20',
            const ChatStanding(lastReadSequence: 4, unreadCount: 0),
          );
          await tester.pumpAndSettle();
          // The read on the way back answers what the server has as it starts.
          change();

          final held = holdReads();
          if (routed) {
            chatOpen.value = false;
          } else {
            tester.state<NavigatorState>(find.byType(Navigator)).pop();
          }
          // Not settled: the header's spinner never does.
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(_focused(), 'Messages row e20');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(_focused(), 'Messages row e21');

          held.single.complete();
          await tester.pumpAndSettle();

          expect(_focused(), 'Messages row $next');
        });
      }
    }

    testWidgets('the last row gone hands on to the one before it', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(5));
      await pumpPage(tester);
      await focusRow(tester, 4);
      server.chats.removeAt(4);

      resume(tester);
      await tester.pumpAndSettle();

      expect(_focused(), 'Messages row e3');
    });

    testWidgets('every row gone hands on to the title', (tester) async {
      server.chats.addAll(chatEntries(3));
      await pumpPage(tester);
      await focusRow(tester, 1);
      server.chats.clear();

      resume(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.emptyKey), findsOneWidget);
      expect(_focused(), 'Messages heading');
    });

    testWidgets('focus that is on no row stays where it is', (tester) async {
      server.chats.addAll(chatEntries(5));
      await pumpPage(tester);
      await focusRow(tester, 2);
      final refresh = _focusOf(tester, refreshButton)..requestFocus();
      await tester.pump();
      server.chats.removeAt(2);

      resume(tester);
      await tester.pumpAndSettle();

      expect(row(2), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(refresh));
    });

    for (final (name, returning) in <(String, bool?)>[
      ('the app coming back', null),
      ('coming back from a popped page', false),
      ('coming back from a page the router dropped', true),
    ]) {
      testWidgets('after a first read that failed, $name hands focus from '
          'Try again to the title', (tester) async {
        server
          ..chats.addAll(chatEntries(1))
          ..chatListErrors.add(offline);
        await pumpPage(tester, routed: returning ?? false);
        expect(_focused(), isNot('Messages heading'));
        final held = holdReads();

        if (returning == null) {
          resume(tester);
        } else {
          await openChat(tester, routed: returning);
          if (returning) {
            chatOpen.value = false;
          } else {
            tester.state<NavigatorState>(find.byType(Navigator)).pop();
          }
        }
        // Not settled: the held load's spinner never does.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(find.byKey(MessagesScreen.loadingKey), findsOneWidget);
        expect(_focused(), 'Messages heading');
        held.single.complete();
        await tester.pumpAndSettle();
      });
    }

    testWidgets('a load after a failed one leaves focus that is elsewhere', (
      tester,
    ) async {
      server.chatListErrors.add(offline);
      await pumpPage(tester);
      final refresh = _focusOf(tester, refreshButton)..requestFocus();
      await tester.pump();

      resume(tester);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, same(refresh));
    });
  });

  group('Load more', () {
    testWidgets('reads the next page, and keeps focus while there is another', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(60));
      await pumpPage(tester);
      await tester.scrollUntilVisible(loadMore, 500);
      _focusOf(tester, loadMore).requestFocus();
      await tester.pump();
      final button = FocusManager.instance.primaryFocus;

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(server.chatReads.last.page, 2);
      expect(FocusManager.instance.primaryFocus, same(button));
    });

    testWidgets('goes with the last page, handing focus to the first row it '
        'added', (tester) async {
      server.chats.addAll(chatEntries(30));
      await pumpPage(tester);
      await tester.scrollUntilVisible(loadMore, 500);
      _focusOf(tester, loadMore).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(loadMore, findsNothing);
      expect(_focused(), 'Messages row e25');
    });

    testWidgets('says a failure on its button, and reads again', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(30));
      await pumpPage(tester);
      await tester.scrollUntilVisible(loadMore, 500);
      server.chatListErrors.add(offline);

      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.moreFailedKey), findsOneWidget);
      expect(find.text("Couldn't load more chats."), findsOneWidget);

      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      expect(find.byKey(MessagesScreen.moreFailedKey), findsNothing);
    });

    testWidgets('gives focus to the title when a refresh takes it away', (
      tester,
    ) async {
      server.chats.addAll(chatEntries(30));
      await pumpPage(tester);
      await tester.scrollUntilVisible(loadMore, 500);
      _focusOf(tester, loadMore).requestFocus();
      await tester.pump();
      server.chats.removeRange(10, 30);

      [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();

      expect(loadMore, findsNothing);
      expect(_focused(), 'Messages heading');
    });
  });

  group('accessibility audit', () {
    Widget audited(ThemeData theme) => app(theme: theme);

    auditScreen(
      'rows with a count',
      pump: (tester, theme) async {
        server.chats.addAll([
          chatEntry(
            0,
            title: 'Twilight Imperium, the long game at the lake house',
            standing: const ChatStanding(lastReadSequence: 1, unreadCount: 120),
            cancelledAt: DateTime.utc(2026, 12),
            archivedAt: DateTime.utc(2026, 12),
          ),
          chatEntry(1, standing: unread),
        ]);
        await tester.pumpWidget(audited(theme));
        await tester.pumpAndSettle();
        await tester.tap(chip);
      },
    );

    auditScreen('empty', build: audited);

    auditScreen(
      'failed',
      pump: (tester, theme) async {
        server.chatListErrors.add(offline);
        await tester.pumpWidget(audited(theme));
      },
    );
  });
}

/// A chat, which holds focus while it is over the page.
class _Chat extends StatelessWidget {
  const _Chat();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(
      autofocus: true,
      onPressed: () {},
      child: const Text('chat'),
    ),
  );
}

/// Puts an opaque page over the one showing, as a chat is.
Future<void> _cover(WidgetTester tester) async {
  tester
      .state<NavigatorState>(find.byType(Navigator))
      .push(MaterialPageRoute<void>(builder: (_) => const _Chat()));
  await tester.pumpAndSettle();
}

Future<void> _uncover(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator)).pop();
  await tester.pumpAndSettle();
}

/// The focus node of the button that is or holds [finder].
FocusNode _focusOf(WidgetTester tester, Finder finder) => tester
    .widget<ButtonStyleButton>(
      find.descendant(
        of: finder,
        matching: find.bySubtype<ButtonStyleButton>(),
        matchRoot: true,
      ),
    )
    .focusNode!;

String? _focused() => FocusManager.instance.primaryFocus?.debugLabel;
