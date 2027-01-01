import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/live_topics.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/server_logs.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/log_records.dart';

const _joined = LiveTopicJoined(state: null, resumed: false);
const _interrupted = LiveTopicInterrupted();
const _denied = LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404);
const _overLimit = LiveTopicLost(code: 'LIVE_TOPIC_LIMIT_REACHED');

const _notConnected = "Not connected. New records aren't arriving.";

void main() {
  late FakeLiveTopics topics;
  late FakeCallerAccessRepository access;
  late int logged;

  setUp(() {
    topics = FakeLiveTopics();
    access = FakeCallerAccessRepository();
    logged = 0;
  });

  Widget app({
    LiveTopics? liveTopics,
    TargetPlatform platform = TargetPlatform.macOS,
    ThemeData? theme,
    bool region = false,
    bool reduceMotion = false,
  }) => MaterialApp(
    theme: (theme ?? BgeTheme.light()).copyWith(platform: platform),
    localizationsDelegates: ServerLogsLocalizations.localizationsDelegates,
    supportedLocales: ServerLogsLocalizations.supportedLocales,
    builder: (context, child) {
      final page = MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      );
      return region ? BgeSelectionRegion(child: page) : page;
    },
    home: ServerLogsScreen(liveTopics: liveTopics ?? topics, access: access),
  );

  void hearAll(LiveTopicEvent event) {
    for (final follow in [...topics.follows]) {
      if (!follow.cancelled) follow.hear(event);
    }
  }

  /// Sends a record of each of [messages], each logged a second after the
  /// last.
  void send(
    List<String> messages, {
    ServerLogLevel level = ServerLogLevel.info,
    String processRole = 'api',
    int dropped = 0,
    Map<String, Object?> fields = const {},
  }) => topics
      .followOf(serverLogTopic(level))
      .hear(
        LiveTopicFrame(
          event: 'server-logs:records',
          data: {
            'level': level.name,
            'processRole': processRole,
            'instance': '3f2a',
            'dropped': dropped,
            'records': [
              for (final message in messages)
                {
                  'time': sampleTime
                      .add(Duration(seconds: logged++))
                      .millisecondsSinceEpoch,
                  'message': message,
                  'fields': fields,
                  'truncated': false,
                },
            ],
          },
        ),
      );

  /// Lets what was sent be shown.
  Future<void> flush(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(ServerLogsBloc.flushEvery);
    await tester.pump();
    await tester.pump();
  }

  Future<void> log(
    WidgetTester tester,
    List<String> messages, {
    ServerLogLevel level = ServerLogLevel.info,
    String processRole = 'api',
    int dropped = 0,
    Map<String, Object?> fields = const {},
  }) async {
    send(
      messages,
      level: level,
      processRole: processRole,
      dropped: dropped,
      fields: fields,
    );
    await flush(tester);
  }

  /// Opens the page with every level joined.
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(800, 2000),
    double textScale = 1,
    TargetPlatform platform = TargetPlatform.macOS,
    bool region = false,
    bool reduceMotion = false,
    bool joined = true,
  }) async {
    useViewSize(tester, size);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      app(platform: platform, region: region, reduceMotion: reduceMotion),
    );
    await tester.pump();
    if (joined) {
      hearAll(_joined);
      await tester.pump();
      await tester.pump();
    }
  }

  Finder key(Key key) => find.byKey(key);
  Finder waiting(String text) => find.descendant(
    of: key(ServerLogsScreen.showWaitingKey),
    matching: find.text(text),
  );

  /// The messages on the page, from the top.
  List<String> shown(WidgetTester tester) => [
    for (final row in tester.widgetList<ServerLogRow>(
      find.byType(ServerLogRow),
    ))
      row.record.message!,
  ];

  String? focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  ScrollPosition pagePosition(WidgetTester tester) =>
      Scrollable.of(tester.element(key(ServerLogsScreen.announceKey))).position;

  group('what stands in the place of the list', () {
    testWidgets('waits for the session, then follows', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          localizationsDelegates:
              ServerLogsLocalizations.localizationsDelegates,
          supportedLocales: ServerLogsLocalizations.supportedLocales,
          home: const ServerLogsScreen(liveTopics: null),
        ),
      );
      expect(key(ServerLogsScreen.loadingKey), findsOneWidget);
      expect(find.text('Server logs'), findsOneWidget);

      await tester.pumpWidget(app());
      await tester.pump();
      expect(topics.follows, hasLength(4));
      expect(key(ServerLogsScreen.loadingKey), findsOneWidget);
    });

    testWidgets('another session is followed afresh', (tester) async {
      await open(tester);
      await log(tester, ['theirs']);
      final other = FakeLiveTopics();

      await tester.pumpWidget(app(liveTopics: other));
      await tester.pump();

      expect(find.text('theirs'), findsNothing);
      expect(topics.isFollowed, isFalse);
      expect(other.follows, hasLength(4));
    });

    testWidgets('waits for records once a level has joined', (tester) async {
      await open(tester);

      expect(key(ServerLogsScreen.emptyKey), findsOneWidget);
      expect(find.text('Waiting for records'), findsOneWidget);
    });

    testWidgets('records heard before any level joins show', (tester) async {
      await open(tester, joined: false);
      expect(key(ServerLogsScreen.loadingKey), findsOneWidget);

      await log(tester, ['early']);
      expect(find.text('early'), findsOneWidget);
      expect(key(ServerLogsScreen.loadingKey), findsNothing);
    });

    testWidgets('no level chosen comes before connecting', (tester) async {
      await open(tester, joined: false);
      for (final level in [
        ServerLogLevel.info,
        ServerLogLevel.warn,
        ServerLogLevel.error,
        ServerLogLevel.fatal,
      ]) {
        await tester.tap(key(ServerLogsScreen.levelKey(level)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(key(ServerLogsScreen.noLevelsKey), findsOneWidget);
      expect(topics.isFollowed, isFalse);
    });

    testWidgets('a failure with nothing to keep offers to try again, and says '
        'that it does', (tester) async {
      await open(tester);
      topics.followOf('server:logs:warn').hear(_overLimit);
      await tester.pumpAndSettle();
      expect(key(ServerLogsScreen.failedKey), findsOneWidget);
      expect(key(ServerLogsScreen.reconnectKey), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      expect(key(ServerLogsScreen.failedKey), findsOneWidget);
      expect(find.text('Connecting…'), findsOneWidget);

      hearAll(_joined);
      await tester.pumpAndSettle();
      expect(key(ServerLogsScreen.failedKey), findsNothing);
      // Not "Waiting for records": the server may have said something in the
      // meantime.
      expect(find.byType(ServerLogLine), findsOneWidget);
    });

    testWidgets('a failure keeps the records there are, under a banner', (
      tester,
    ) async {
      await open(tester);
      await log(tester, ['kept']);
      topics.followOf('server:logs:warn').hear(_overLimit);
      await tester.pumpAndSettle();
      expect(find.text('kept'), findsOneWidget);
      expect(find.text("New records aren't arriving."), findsOneWidget);

      await tester.tap(key(ServerLogsScreen.reconnectKey));
      await tester.pump();
      await tester.pump();
      expect(key(ServerLogsScreen.reconnectKey), findsOneWidget);

      hearAll(_joined);
      await tester.pumpAndSettle();
      expect(key(ServerLogsScreen.reconnectKey), findsNothing);
      expect(find.text('kept'), findsOneWidget);
      expect(
        find.text('The connection was lost here. Some records may be missing.'),
        findsOneWidget,
      );
    });

    testWidgets('a denial takes every record and control, and hands focus to '
        'the heading', (tester) async {
      await open(tester);
      await log(tester, ['secret']);
      await tester.tap(find.text('secret'));
      await tester.pumpAndSettle();
      final row = tester.widget<ServerLogRow>(find.byType(ServerLogRow));
      row.focusNode!.requestFocus();
      await tester.pump();
      expect(row.focusNode!.hasFocus, isTrue);

      hearAll(_denied);
      await tester.pumpAndSettle();

      expect(key(ServerLogsScreen.deniedKey), findsOneWidget);
      expect(find.text('secret'), findsNothing);
      expect(key(ServerLogsScreen.searchKey), findsNothing);
      expect(key(ServerLogsScreen.pauseKey), findsNothing);
      expect(focusLabel(), 'server logs heading');
      expect(access.refreshCount, 1);
    });
  });

  group('filters', () {
    testWidgets('start at Info and up, every process role shown', (
      tester,
    ) async {
      await open(tester);
      bool selected(Key chip) => tester
          .widget<FilterChip>(
            find.descendant(of: key(chip), matching: find.byType(FilterChip)),
          )
          .selected;

      expect(
        {
          for (final level in ServerLogLevel.values)
            if (selected(ServerLogsScreen.levelKey(level))) level,
        },
        serverLogsFirstLevels,
      );
      for (final role in serverLogsKnownRoles) {
        expect(selected(ServerLogsScreen.roleKey(role)), isTrue, reason: role);
      }
    });

    testWidgets('Debug and Trace say what following them does to the server', (
      tester,
    ) async {
      await open(tester);
      final note = find.textContaining('every process on the server logs');
      expect(note, findsNothing);

      await tester.tap(key(ServerLogsScreen.levelKey(ServerLogLevel.debug)));
      await tester.pumpAndSettle();
      expect(note, findsOneWidget);
      expect(topics.followOf('server:logs:debug').cancelled, isFalse);

      await tester.tap(key(ServerLogsScreen.levelKey(ServerLogLevel.debug)));
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testWidgets('a search narrows the list, and clearing it brings the rest '
        'back', (tester) async {
      await open(tester);
      await log(tester, ['Imported a game', 'Signed in']);

      await tester.enterText(key(ServerLogsScreen.searchKey), 'import');
      await tester.pumpAndSettle();
      expect(shown(tester), ['Imported a game']);

      await tester.enterText(key(ServerLogsScreen.searchKey), 'nothing');
      await tester.pumpAndSettle();
      expect(key(ServerLogsScreen.noMatchKey), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(shown(tester), ['Signed in', 'Imported a game']);
    });

    testWidgets('a process role can be hidden', (tester) async {
      await open(tester);
      await log(tester, ['mine']);
      await log(tester, ['theirs'], processRole: 'worker');

      await tester.tap(key(ServerLogsScreen.roleKey('worker')));
      await tester.pumpAndSettle();

      expect(shown(tester), ['mine']);
    });
  });

  group('holding still', () {
    testWidgets('new records go on top while nobody reads', (tester) async {
      await open(tester);
      await log(tester, ['a']);
      await log(tester, ['b']);

      expect(shown(tester), ['b', 'a']);
      expect(waiting('Nothing waiting'), findsOneWidget);
    });

    testWidgets('getting to the first record on a small phone at 200% holds '
        'nothing, and going past it does', (tester) async {
      await open(tester, size: const Size(320, 800), textScale: 2);
      await log(tester, [for (var i = 0; i < 20; i++) 'record $i']);
      final position = pagePosition(tester);
      expect(find.text('record 19').hitTestable(), findsNothing);

      // The filters fill the view, so the reader scrolls the first record to
      // its top.
      await tester.scrollUntilVisible(
        find.text('record 19'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // Its last scroll isn't laid out yet.
      await tester.pump();
      final first = find
          .ancestor(
            of: find.text('record 19'),
            matching: find.byType(ServerLogRow),
          )
          .first;
      position.jumpTo(
        position.pixels +
            tester.getTopLeft(first).dy -
            tester.getBottomLeft(find.byType(AppBar)).dy,
      );
      await tester.pump();
      await log(tester, ['new']);
      expect(waiting('Nothing waiting'), findsOneWidget);
      expect(shown(tester), contains('new'));

      position.jumpTo(position.pixels + 100);
      await tester.pump();
      await tester.pump();
      await log(tester, ['newer']);
      expect(waiting('Show 1 new'), findsOneWidget);
      expect(shown(tester), isNot(contains('newer')));
    });

    testWidgets('an open record holds it until it is closed', (tester) async {
      await open(tester);
      await log(tester, ['a', 'b', 'c']);
      await tester.tap(find.text('a'));
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(find.text('a'));

      await log(tester, ['d', 'e']);
      expect(tester.getTopLeft(find.text('a')), top);
      expect(waiting('Show 2 new'), findsOneWidget);

      await tester.tap(find.text('Info').last);
      await tester.pumpAndSettle();
      expect(shown(tester), ['e', 'd', 'c', 'b', 'a']);
    });

    testWidgets('closing a record by mouse hands the focus inside it to its '
        'row', (tester) async {
      await open(tester);
      await log(tester, ['a']);
      await tester.tap(find.text('a'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final copy = Focus.of(tester.element(find.text('Copy record')))
        ..requestFocus();
      await tester.pump();
      expect(copy.hasPrimaryFocus, isTrue);

      final row = tester.widget<ServerLogRow>(find.byType(ServerLogRow));
      row.onToggle();
      await tester.pumpAndSettle();

      expect(find.text('Copy record'), findsNothing);
      expect(row.focusNode!.hasPrimaryFocus, isTrue);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('closing a record on a phone lets it go, though its text was '
          'pressed (${platform.name})', (tester) async {
        await open(tester, platform: platform);
        await log(tester, ['a']);
        await tester.tap(find.text('a'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('a'));
        await tester.pump(kDoubleTapTimeout);
        expect(
          FocusManager.instance.primaryFocus,
          isNot(isA<FocusScopeNode>()),
        );

        await tester.tap(find.text('Info').last);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Copy record'), findsNothing);
        await log(tester, ['b']);

        expect(shown(tester), ['b', 'a']);
      });
    }

    for (final many in [1, 60]) {
      testWidgets('keyboard focus in it holds it while another window is in '
          'front, as $many come', (tester) async {
        FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        await open(tester, size: const Size(800, 900));
        await log(tester, ['a', 'b', 'c']);
        final row = tester
            .widget<ServerLogRow>(find.byType(ServerLogRow).at(1))
            .focusNode!;
        while (!row.hasFocus) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(row.hasFocus, isFalse);
        await log(tester, [for (var i = 0; i < many; i++) 'new $i']);
        expect(waiting('Show $many new'), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump();
        expect(row.hasFocus, isTrue);
        expect(waiting('Show $many new'), findsOneWidget);

        // And it still ends as focus leaves.
        FocusManager.instance.primaryFocus!.unfocus();
        await tester.pump();
        await tester.pump();
        expect(waiting('Nothing waiting'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets('keyboard focus in it holds it until it leaves', (
      tester,
    ) async {
      await open(tester);
      await log(tester, ['a']);
      final row = tester
          .widget<ServerLogRow>(find.byType(ServerLogRow))
          .focusNode!;
      while (!row.hasFocus) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await log(tester, ['b']);
      expect(shown(tester), ['a']);
      expect(row.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.pump();
      expect(shown(tester), ['b', 'a']);
    });

    testWidgets('selected text in it holds it until a click elsewhere', (
      tester,
    ) async {
      await open(tester, region: true);
      await log(tester, ['some words']);
      final text = tester.getRect(find.text('some words'));

      await mouseDrag(
        tester,
        text.centerLeft + const Offset(1, 0),
        text.centerRight - const Offset(1, 0),
      );
      await log(tester, ['b']);
      expect(shown(tester), ['some words']);
      expect(waiting('Show 1 new'), findsOneWidget);

      await tester.tapAt(
        tester.getCenter(find.text('Process roles')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(kDoubleTapTimeout);
      await tester.pump();
      expect(shown(tester), ['b', 'some words']);
    });

    testWidgets('selected text holds it however far the reader scrolls', (
      tester,
    ) async {
      await open(tester, size: const Size(800, 700), region: true);
      await log(tester, [for (var i = 0; i < 80; i++) 'record $i']);
      final text = tester.getRect(find.text('record 79'));
      await mouseDrag(
        tester,
        text.centerLeft + const Offset(1, 0),
        text.centerRight - const Offset(1, 0),
      );
      final position = pagePosition(tester)..jumpTo(3000);
      await tester.pump();
      await tester.pump();
      position.jumpTo(0);
      await tester.pump();
      await tester.pump();

      await log(tester, ['held']);
      expect(waiting('Show 1 new'), findsOneWidget);
    });

    testWidgets('a screen reader on a record holds it until it leaves', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['a', 'b']);
      void perform(String text, SemanticsAction action) {
        final node = tester.getSemantics(find.text(text));
        node.owner!.performAction(node.id, action);
      }

      perform('a', SemanticsAction.didGainAccessibilityFocus);
      await log(tester, ['c']);
      expect(shown(tester), ['b', 'a']);

      // It moves on, and the first record's word that it has left comes late.
      perform('b', SemanticsAction.didGainAccessibilityFocus);
      perform('a', SemanticsAction.didLoseAccessibilityFocus);
      await log(tester, ['d']);
      expect(shown(tester), ['b', 'a']);

      // Or it comes first.
      perform('b', SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump(const Duration(milliseconds: 50));
      perform('a', SemanticsAction.didGainAccessibilityFocus);
      await tester.pump(const Duration(seconds: 1));
      expect(shown(tester), ['b', 'a']);

      perform('a', SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(shown(tester), ['d', 'c', 'b', 'a']);
      handle.dispose();
    });

    testWidgets('a screen reader on a line that says records are missing holds '
        'it too', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['a'], dropped: 40);
      final node = tester.getSemantics(find.textContaining('40 records left'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.didGainAccessibilityFocus,
      );

      await log(tester, ['b']);
      expect(shown(tester), ['a']);
      handle.dispose();
    });

    testWidgets('a pause holds it by hand, and keeps focus through its own '
        'press', (tester) async {
      await open(tester);
      await log(tester, ['a']);
      final pause =
          tester
                .widget<OutlinedButton>(key(ServerLogsScreen.pauseKey))
                .focusNode!
            ..requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Resume'), findsOneWidget);
      expect(pause.hasFocus, isTrue);
      await log(tester, ['b']);
      expect(shown(tester), ['a']);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Pause'), findsOneWidget);
      expect(pause.hasFocus, isTrue);
      expect(shown(tester), ['b', 'a']);
    });
  });

  group('opening them all', () {
    Finder expand(String label) => find.descendant(
      of: key(ServerLogsScreen.expandAllKey),
      matching: find.text(label),
    );
    int opened(WidgetTester tester) => tester
        .widgetList<ServerLogRow>(find.byType(ServerLogRow))
        .where((row) => row.open)
        .length;

    testWidgets('opens every record, and those that come after, and holds '
        'nothing', (tester) async {
      await open(tester);
      await log(tester, ['a', 'b']);
      await tester.tap(expand('Expand all'));
      await tester.pumpAndSettle();
      expect(opened(tester), 2);

      await log(tester, ['c']);
      expect(shown(tester), ['c', 'b', 'a']);
      expect(opened(tester), 3);

      await tester.tap(expand('Collapse all'));
      await tester.pumpAndSettle();
      expect(opened(tester), 0);
      await log(tester, ['d']);
      expect(shown(tester), ['d', 'c', 'b', 'a']);
      expect(opened(tester), 0);
    });

    testWidgets('a screen reader anywhere in one holds the list until it '
        'leaves', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['a']);
      await tester.tap(expand('Expand all'));
      await tester.pumpAndSettle();
      void perform(Finder on, SemanticsAction action) {
        final node = tester.getSemantics(on);
        node.owner!.performAction(node.id, action);
      }

      // From the record's button into what is under it.
      final header = find.text('Info').last;
      perform(header, SemanticsAction.didGainAccessibilityFocus);
      perform(header, SemanticsAction.didLoseAccessibilityFocus);
      perform(find.text('a'), SemanticsAction.didGainAccessibilityFocus);
      await tester.pump(const Duration(seconds: 1));
      await log(tester, ['b']);
      expect(shown(tester), ['a']);

      perform(find.text('a'), SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(shown(tester), ['b', 'a']);
      handle.dispose();
    });

    testWidgets('leaves one closed by hand closed, and lets the list go on', (
      tester,
    ) async {
      await open(tester);
      await log(tester, ['a', 'b']);
      await tester.tap(expand('Expand all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info').last);
      await tester.pumpAndSettle();
      expect(opened(tester), 1);

      await log(tester, ['c']);
      expect(shown(tester), ['c', 'b', 'a']);
      expect(opened(tester), 2);
    });

    testWidgets('lets go of a list that an open record held', (tester) async {
      await open(tester);
      await log(tester, ['a']);
      await tester.tap(find.text('a'));
      await tester.pumpAndSettle();
      await log(tester, ['b']);
      expect(waiting('Show 1 new'), findsOneWidget);

      await tester.tap(expand('Expand all'));
      await tester.pumpAndSettle();
      expect(shown(tester), ['b', 'a']);
      expect(opened(tester), 2);
    });

    testWidgets('can be chosen before any record comes', (tester) async {
      await open(tester);
      await tester.tap(expand('Expand all'));
      await tester.pumpAndSettle();

      await log(tester, ['a']);
      expect(opened(tester), 1);
    });

    testWidgets('keeps focus on its button, and closing them by mouse takes '
        'it from inside a record to the heading', (tester) async {
      await open(tester);
      await log(tester, ['a']);
      final button =
          tester
                .widget<OutlinedButton>(key(ServerLogsScreen.expandAllKey))
                .focusNode!
            ..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(expand('Collapse all'), findsOneWidget);
      expect(button.hasFocus, isTrue);

      Focus.of(tester.element(find.text('Copy record'))).requestFocus();
      await tester.pump();
      await tester.tap(
        expand('Collapse all'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(focusLabel(), 'server logs heading');
    });

    testWidgets('goes to the start of an open record that is partly in view', (
      tester,
    ) async {
      await open(tester, size: const Size(390, 900));
      await tester.tap(expand('Expand all'));
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      await log(tester, ['a'], fields: sampleFields);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pumpAndSettle();

      expect(find.text('a').hitTestable(), findsOneWidget);
      expect(find.text('Copy record').hitTestable(), findsOneWidget);
    });
  });

  group('a reason that goes by itself lets the list go', () {
    testWidgets('as an open record is filtered out', (tester) async {
      await open(tester);
      await log(tester, ['apple', 'pear']);
      await tester.tap(find.text('apple'));
      await tester.pumpAndSettle();
      await tester.enterText(key(ServerLogsScreen.searchKey), 'pear');
      await tester.pumpAndSettle();

      await log(tester, ['new pear']);
      expect(shown(tester), ['new pear', 'pear']);

      // And it is closed when it is back.
      await tester.enterText(key(ServerLogsScreen.searchKey), '');
      await tester.pumpAndSettle();
      expect(find.text('Copy record'), findsNothing);
    });

    testWidgets('as the record that focus is in is', (tester) async {
      await open(tester);
      await log(tester, ['apple', 'pear']);
      tester
          .widget<ServerLogRow>(find.byType(ServerLogRow).last)
          .focusNode!
          .requestFocus();
      await tester.pump();
      await log(tester, ['held pear']);
      expect(waiting('Show 1 new'), findsOneWidget);

      tester
          .widget<BgeSearchField>(find.byType(BgeSearchField))
          .onChanged('pear');
      await tester.pumpAndSettle();

      expect(shown(tester), ['held pear', 'pear']);
      expect(focusLabel(), 'server logs heading');
    });

    testWidgets('as the record with selected text is', (tester) async {
      await open(tester, region: true);
      await log(tester, ['apple', 'pear']);
      final text = tester.getRect(find.text('apple'));
      await mouseDrag(
        tester,
        text.centerLeft + const Offset(1, 0),
        text.centerRight - const Offset(1, 0),
      );
      await log(tester, ['held pear']);
      expect(waiting('Show 1 new'), findsOneWidget);

      tester
          .widget<BgeSearchField>(find.byType(BgeSearchField))
          .onChanged('pear');
      await tester.pumpAndSettle();
      await log(tester, ['new pear']);
      expect(shown(tester), ['new pear', 'held pear', 'pear']);
    });

    testWidgets('as the record a screen reader was on is', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['apple', 'pear']);
      final node = tester.getSemantics(find.text('apple'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.didGainAccessibilityFocus,
      );
      await tester.enterText(key(ServerLogsScreen.searchKey), 'pear');
      await tester.pumpAndSettle();

      await log(tester, ['new pear']);
      expect(shown(tester), ['new pear', 'pear']);
      handle.dispose();
    });

    testWidgets('as the record a screen reader was on is scrolled away, which '
        'not every one says', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, size: const Size(800, 700));
      await log(tester, [for (var i = 0; i < 200; i++) 'record $i']);
      final node = tester.getSemantics(find.text('record 199'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.didGainAccessibilityFocus,
      );
      final position = pagePosition(tester)..jumpTo(6000);
      await tester.pump();
      await tester.pump();
      expect(find.text('record 199', skipOffstage: false), findsNothing);
      position.jumpTo(0);
      await tester.pump();
      await tester.pump();

      await log(tester, ['new']);
      expect(waiting('Nothing waiting'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('as a list that was scrolled is filtered to nothing', (
      tester,
    ) async {
      await open(tester, size: const Size(800, 700));
      await log(tester, [for (var i = 0; i < 40; i++) 'record $i']);
      pagePosition(tester).jumpTo(1000);
      await tester.pump();
      await tester.pump();
      await log(tester, ['held']);
      expect(waiting('Show 1 new'), findsOneWidget);

      tester
          .widget<BgeSearchField>(
            find.byType(BgeSearchField, skipOffstage: false),
          )
          .onChanged('nothing');
      await tester.pumpAndSettle();
      expect(waiting('Nothing waiting'), findsOneWidget);

      await log(tester, ['nothing much']);
      expect(shown(tester), ['nothing much']);
    });
  });

  group('showing what waits', () {
    testWidgets('ends the hold of a screen reader that never said it left', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['a']);
      final node = tester.getSemantics(find.text('a'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.didGainAccessibilityFocus,
      );
      await log(tester, ['b']);
      expect(waiting('Show 1 new'), findsOneWidget);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pumpAndSettle();
      await log(tester, ['c']);

      expect(shown(tester), ['c', 'b', 'a']);
      handle.dispose();
    });

    testWidgets('puts it in, goes to the newest and keeps focus', (
      tester,
    ) async {
      await open(tester, size: const Size(800, 700));
      await log(tester, [for (var i = 0; i < 40; i++) 'record $i']);
      pagePosition(tester).jumpTo(1000);
      await tester.pump();
      await tester.pump();
      await log(tester, ['a', 'b', 'c', 'd', 'e']);
      final show =
          tester
                .widget<ButtonStyleButton>(key(ServerLogsScreen.showWaitingKey))
                .focusNode!
            ..requestFocus();
      await tester.pump();
      expect(waiting('Show 5 new'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('e').hitTestable(), findsOneWidget);
      expect(waiting('Nothing waiting'), findsOneWidget);
      expect(show.hasFocus, isTrue);

      // Back at the top, the list goes on by itself.
      await log(tester, ['f']);
      expect(find.text('f').hitTestable(), findsOneWidget);
      expect(waiting('Nothing waiting'), findsOneWidget);
    });

    testWidgets('moves nothing when the newest is in view already', (
      tester,
    ) async {
      await open(tester);
      await log(tester, ['a']);
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      await log(tester, ['b']);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pumpAndSettle();

      expect(shown(tester), ['b', 'a']);
      expect(pagePosition(tester).pixels, 0);
    });

    testWidgets('goes to the newest when only the start of the list is in '
        'view', (tester) async {
      await open(tester, size: const Size(390, 1600));
      await log(tester, ['a']);
      final first = tester.getTopLeft(find.byType(ServerLogRow)).dy;
      final footer =
          1600 - tester.getTopLeft(key(ServerLogsScreen.pauseKey)).dy;
      // The list starts a little above the footer.
      useViewSize(tester, Size(390, first + footer + 30));
      await tester.pump();
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      await log(tester, [for (var i = 0; i < 12; i++) 'new $i']);
      expect(find.text('new 11').hitTestable(), findsNothing);
      expect(pagePosition(tester).pixels, 0);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pumpAndSettle();

      expect(find.text('new 11').hitTestable(), findsOneWidget);
    });

    testWidgets('a note alone can be shown', (tester) async {
      await open(tester);
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      await log(tester, [], dropped: 4);
      expect(find.byType(ServerLogLine), findsNothing);

      await tester.tap(waiting("Show what's new"));
      await tester.pumpAndSettle();

      expect(find.byType(ServerLogLine), findsOneWidget);
      expect(waiting('Nothing waiting'), findsOneWidget);
    });

    testWidgets('says how many were let go for good while they wait', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      final show = key(ServerLogsScreen.showWaitingKey);
      await log(tester, ['first']);
      final before = tester.getTopLeft(show);
      await log(tester, [for (var i = 0; i < 1002; i++) 'record $i']);
      final note = find.text('3 waiting records were let go to make room.');
      expect(waiting('Show 1,000 new'), findsOneWidget);
      expect(note, findsOneWidget);
      expect(tester.getTopLeft(show), before);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pumpAndSettle();
      // It is in the list now, below them.
      expect(note, findsNothing);
    });

    testWidgets('jumps there under reduced motion', (tester) async {
      await open(tester, size: const Size(800, 700), reduceMotion: true);
      await log(tester, [for (var i = 0; i < 40; i++) 'record $i']);
      final position = pagePosition(tester)..jumpTo(1000);
      await tester.pump();
      await tester.pump();
      await log(tester, ['new']);

      await tester.tap(key(ServerLogsScreen.showWaitingKey));
      await tester.pump();
      await tester.pump();

      expect(position.isScrollingNotifier.value, isFalse);
      expect(find.text('new').hitTestable(), findsOneWidget);
    });
  });

  group('copying what is shown', () {
    testWidgets(
      'takes the list as filtered, oldest first, and not what waits',
      (
        tester,
      ) async {
        final copies = captureClipboardCopies();
        await open(tester);
        await log(tester, ['a']);
        hearAll(_interrupted);
        hearAll(_joined);
        await log(tester, ['b']);
        await log(tester, ['hidden'], processRole: 'worker');
        await tester.tap(key(ServerLogsScreen.roleKey('worker')));
        await tester.tap(key(ServerLogsScreen.pauseKey));
        await tester.pumpAndSettle();
        await log(tester, ['waits']);

        await tester.tap(key(ServerLogsScreen.copyShownKey));
        await tester.pumpAndSettle();

        final a = serverLogTime(sampleTime);
        final b = serverLogTime(sampleTime.add(const Duration(seconds: 1)));
        expect(copies.single, '''
$a INFO api (3f2a)
a

[the connection was lost here, and some records may be missing]

$b INFO api (3f2a)
b''');
        expect(find.textContaining('check before you share'), findsOneWidget);
      },
    );

    testWidgets('that is too much for the clipboard says to filter it', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.setData'
            ? throw PlatformException(code: 'error')
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester, platform: TargetPlatform.android);
      await log(tester, ['a']);

      await tester.tap(key(ServerLogsScreen.copyShownKey));
      await tester.pumpAndSettle();

      expect(
        find.text(
          "Couldn't copy the records. If there are many, filter the list and "
          'try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('does nothing with nothing shown', (tester) async {
      final copies = captureClipboardCopies();
      await open(tester);

      await tester.tap(key(ServerLogsScreen.copyShownKey));
      await tester.pumpAndSettle();

      expect(copies, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('the connection', () {
    testWidgets('one banner while it is down, whose button tries again', (
      tester,
    ) async {
      await open(tester);
      await log(tester, ['a']);
      hearAll(_interrupted);
      await tester.pumpAndSettle();
      expect(find.text(_notConnected), findsOneWidget);
      expect(find.text('a'), findsOneWidget);

      await tester.tap(key(ServerLogsScreen.reconnectKey));
      await tester.pumpAndSettle();
      expect(topics.retries, 1);

      hearAll(_joined);
      await tester.pumpAndSettle();
      expect(find.text(_notConnected), findsNothing);
    });

    testWidgets('its button hands focus to the heading as it goes', (
      tester,
    ) async {
      await open(tester);
      hearAll(_interrupted);
      await tester.pumpAndSettle();
      tester
          .widget<ButtonStyleButton>(key(ServerLogsScreen.reconnectKey))
          .focusNode!
          .requestFocus();
      await tester.pump();

      hearAll(_joined);
      await tester.pumpAndSettle();

      expect(focusLabel(), 'server logs heading');
    });
  });

  group('reading out', () {
    testWidgets('says how many came, in a live region, until it is off', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await log(tester, ['a', 'b', 'c']);
      expect(
        find.semantics.byLabel('3 new records'),
        isSemantics(isLiveRegion: true),
      );

      await tester.tap(key(ServerLogsScreen.announceKey));
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('3 new records'), findsNothing);
      await log(tester, ['d']);
      expect(find.semantics.byLabel('1 new record'), findsNothing);
      handle.dispose();
    });

    testWidgets('says that they wait while the list is held', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await tester.tap(key(ServerLogsScreen.pauseKey));
      await tester.pumpAndSettle();
      await log(tester, ['a']);

      expect(find.semantics.byLabel('1 new record waiting'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the list says how long it is', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, size: const Size(320, 480));
      await log(tester, ['a', 'b'], dropped: 4);

      expect(scrollChildCountOnScrollingNode(tester), 3);
      handle.dispose();
    });
  });

  testWidgets('half an emoji costs a record that half, and not its text', (
    tester,
  ) async {
    await open(tester);
    await log(
      tester,
      ['Imported a game \ud83c'],
      fields: {
        'context': 'Import \ud83c',
        'list': ['cut \ud83c'],
      },
    );
    await tester.tap(find.text('Imported a game \ufffd'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Import \ufffd'), findsOneWidget);
    expect(find.textContaining('cut \ufffd'), findsOneWidget);
  });

  testWidgets('a pop-up over the page keeps its focus as records come', (
    tester,
  ) async {
    await open(tester);
    await log(tester, ['a']);
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    final node = FocusNode();
    addTearDown(node.dispose);
    unawaited(
      showDialog<void>(
        context: tester.element(key(ServerLogsScreen.searchKey)),
        builder: (_) => ValueListenableBuilder(
          valueListenable: enabled,
          builder: (_, on, _) => TextButton(
            focusNode: node,
            onPressed: on ? () {} : null,
            child: const Text('Send'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    node.requestFocus();
    await tester.pump();

    send(['b']);
    await tester.pump();
    // In the frame that shows the record.
    enabled.value = false;
    await tester.pump(ServerLogsBloc.flushEvery);
    await flush(tester);

    expect(focusLabel(), isNot('server logs heading'));
  });

  testWidgets('goes on following while the app is hidden', (tester) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await open(tester);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump(const Duration(minutes: 1));

    expect(topics.follows.where((follow) => !follow.cancelled), hasLength(4));
  });

  testWidgets('a phone has no selection region, and the page does without', (
    tester,
  ) async {
    await open(tester, platform: TargetPlatform.android);
    await log(tester, ['a']);
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Copy record'), findsOneWidget);
  });

  group('accessibility audit', () {
    Future<void> pump(WidgetTester tester, ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates:
              ServerLogsLocalizations.localizationsDelegates,
          supportedLocales: ServerLogsLocalizations.supportedLocales,
          home: ServerLogsScreen(liveTopics: topics, access: access),
        ),
      );
      await tester.pump();
    }

    Future<void> joinAll(WidgetTester tester) async {
      hearAll(_joined);
      await tester.pump();
      await tester.pump();
    }

    Future<void> everyLevel(WidgetTester tester) async {
      await tester.pump();
      for (final level in [ServerLogLevel.debug, ServerLogLevel.trace]) {
        tester
            .widget<FilterChip>(
              find.descendant(
                of: key(ServerLogsScreen.levelKey(level)),
                matching: find.byType(FilterChip),
              ),
            )
            .onSelected!(true);
        await tester.pump();
      }
      await joinAll(tester);
      for (final level in ServerLogLevel.values) {
        send(
          ['A record at ${level.name}'],
          level: level,
          fields: sampleFields,
          dropped: level == ServerLogLevel.info ? 40 : 0,
        );
      }
      await flush(tester);
    }

    auditScreen(
      'connecting',
      pump: pump,
      settle: false,
    );
    auditScreen('waiting for records', pump: pump, arrange: joinAll);
    auditScreen(
      'waiting for records, at the end',
      pump: pump,
      arrange: (tester) async {
        await joinAll(tester);
        await scrollPageToEnd(tester);
      },
    );
    auditScreen(
      'denied',
      pump: pump,
      arrange: (tester) async => hearAll(_denied),
    );
    auditScreen(
      'failed',
      pump: pump,
      arrange: (tester) async {
        hearAll(_overLimit);
        await scrollPageToEnd(tester);
      },
    );
    auditScreen('every level', pump: pump, arrange: everyLevel);
    auditScreen(
      'every record open',
      pump: pump,
      arrange: (tester) async {
        await everyLevel(tester);
        tester
            .widget<OutlinedButton>(key(ServerLogsScreen.expandAllKey))
            .onPressed!();
        await tester.pumpAndSettle();
        await scrollPageToEnd(tester);
      },
    );
    auditScreen(
      'paused, with waiting records let go and the connection down',
      pump: pump,
      arrange: (tester) async {
        await joinAll(tester);
        await tester.tap(key(ServerLogsScreen.pauseKey));
        await tester.pump();
        send([for (var i = 0; i < 1003; i++) 'record $i']);
        hearAll(_interrupted);
        await flush(tester);
        expect(find.textContaining('were let go'), findsOneWidget);
        await scrollPageToEnd(tester);
      },
    );
    auditScreen(
      'a record open, held, with the connection down',
      pump: pump,
      arrange: (tester) async {
        await everyLevel(tester);
        final row = find.widgetWithText(
          ServerLogRow,
          'A record at fatal',
          skipOffstage: false,
        );
        await tester.scrollUntilVisible(
          row,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        tester.widget<ServerLogRow>(row).onToggle();
        await tester.pumpAndSettle();
        send(['new']);
        hearAll(_interrupted);
        await flush(tester);
      },
    );
  });
}
