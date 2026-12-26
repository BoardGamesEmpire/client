import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';

class _MockEventRepository extends Mock implements EventRepository {}

const _running = Hydration(state: HydrationState.running);
const _landed = Hydration(
  state: HydrationState.refreshed,
  everRefreshed: true,
  everConfirmed: true,
);
const _failedFirst = Hydration(
  state: HydrationState.failed,
  lastPassFailed: true,
);
const _runningAfterFailure = Hydration(
  state: HydrationState.running,
  lastPassFailed: true,
);

const _failedCopy = "Couldn't load your events.";
const _emptyCopy = 'Nothing to show';

/// The caller: [item] makes events this user created.
const _me = 'user-host';

void main() {
  final now = DateTime.utc(2026, 10, 23, 18);
  DateTime day(int day) => DateTime.utc(2026, 10, day, 19);

  late _MockEventRepository repository;
  late List<StreamController<List<EventListItem>>> watches;
  late StreamController<Hydration> hydration;
  late List<String> opened;
  late int seeAll;
  late DateTime time;

  setUp(() {
    repository = _MockEventRepository();
    watches = [];
    hydration = StreamController<Hydration>.broadcast();
    opened = [];
    seeAll = 0;
    time = now;
    when(repository.watchAttendingEventListItems).thenAnswer((_) {
      final watch = StreamController<List<EventListItem>>();
      watches.add(watch);
      return watch.stream;
    });
  });

  tearDown(() => unawaited(hydration.close()));

  /// An event of the caller's with a confirmed date on [start].
  EventListItem mine(
    String id,
    DateTime start, {
    Reach reach = Reach.friends,
    DateTime? end,
  }) {
    final base = item(
      id,
      title: 'Event $id',
      occurrences: [confirmed('o-$id', start, end: end)],
    );
    return EventListItem(
      event: base.event.copyWith(reach: reach),
      occurrences: base.occurrences,
    );
  }

  EventListItem changed(EventListItem base, Event event) => EventListItem(
    event: event,
    occurrences: base.occurrences,
    attendance: base.attendance,
  );

  Widget app(Widget child) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Widget section({
    bool hydrate = true,
    Future<void> Function()? onRetry,
    String userId = _me,
    Stream<List<Household>>? Function()? households,
  }) => app(
    OwnEventsSection(
      repository: repository,
      userId: userId,
      households: households,
      hydration: hydrate ? hydration.stream : null,
      onRetry: onRetry,
      onOpen: (_, id) => opened.add(id),
      onSeeAll: () => seeAll++,
      now: () => time,
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    // Not pumpAndSettle: a spinner never settles.
    await tester.pump();
    await tester.pump();
  }

  void emit(List<EventListItem> items) {
    for (final watch in watches) {
      if (watch.hasListener) watch.add(items);
    }
  }

  Future<void> answer(
    WidgetTester tester, {
    List<EventListItem>? items,
    Hydration? status,
  }) async {
    if (status != null) {
      hydration.add(status);
      await tester.pump();
    }
    if (items != null) emit(items);
    await settle(tester);
  }

  Future<void> show(WidgetTester tester, List<EventListItem> items) async {
    await tester.pumpWidget(section(hydrate: false));
    await answer(tester, items: items);
  }

  List<String> shownTitles(WidgetTester tester) => [
    for (final tile in tester.widgetList<EventRowTile>(
      find.byType(EventRowTile),
    ))
      tile.row.event.title,
  ];

  String? privateLine(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(OwnEventsSection.privateKey)).data;

  testWidgets('a level-2 heading over a row per event, which opens it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await show(tester, [mine('a', day(25))]);

    headingNode(tester, 'Upcoming events', level: 2);
    expect(shownTitles(tester), ['Event a']);
    expect(find.byKey(OwnEventsSection.seeAllKey), findsNothing);

    await tester.tap(find.text('Event a'));
    expect(opened, ['a']);
    handle.dispose();
  });

  testWidgets("lists the caller's own upcoming events, soonest first", (
    tester,
  ) async {
    final theirs = mine('theirs', day(24));
    final cancelled = mine('cancelled', day(26));
    await show(tester, [
      mine('later', day(29)),
      changed(theirs, theirs.event.copyWith(createdById: 'someone-else')),
      mine('ended', day(20), end: day(21)),
      changed(
        cancelled,
        cancelled.event.copyWith(status: EventStatus.cancelled),
      ),
      item('undated', title: 'Event undated'),
      mine('sooner', day(25)),
    ]);

    expect(shownTitles(tester), ['Event sooner', 'Event later']);
  });

  testWidgets('shows five, and See all when there are more', (tester) async {
    await show(tester, [for (var i = 0; i < 6; i++) mine('$i', day(24 + i))]);

    expect(shownTitles(tester), [for (var i = 0; i < 5; i++) 'Event $i']);

    await tester.ensureVisible(find.byKey(OwnEventsSection.seeAllKey));
    await tester.tap(find.byKey(OwnEventsSection.seeAllKey));
    expect(seeAll, 1);
  });

  testWidgets('says how many of those it lists from are set to Private', (
    tester,
  ) async {
    final theirs = mine('theirs', day(24), reach: Reach.private);
    await show(tester, [
      for (var i = 0; i < 5; i++) mine('$i', day(24 + i)),
      mine('p1', day(30), reach: Reach.private),
      mine('p2', day(31), reach: Reach.private),
      changed(theirs, theirs.event.copyWith(createdById: 'someone-else')),
      mine('old', day(1), end: day(2), reach: Reach.private),
    ]);

    expect(privateLine(tester), '2 events set to Private');
  });

  testWidgets('with none set to Private there is no line', (tester) async {
    await show(tester, [
      mine('a', day(25)),
      mine('b', day(26), reach: Reach.unknown),
    ]);

    expect(find.byKey(OwnEventsSection.privateKey), findsNothing);
  });

  testWidgets('names the household of a row', (tester) async {
    final households = StreamController<List<Household>>.broadcast();
    addTearDown(households.close);
    final event = mine('a', day(25));
    await tester.pumpWidget(
      section(hydrate: false, households: () => households.stream),
    );
    households.add([
      Household(
        id: 'h1',
        name: 'The Meeples',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ]);
    await answer(
      tester,
      items: [changed(event, event.event.copyWith(householdId: 'h1'))],
    );

    expect(find.textContaining('The Meeples'), findsOneWidget);
  });

  testWidgets('a spinner until the events are known, and no set to line '
      'during a first fill', (tester) async {
    await tester.pumpWidget(section());
    await settle(tester);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    await answer(tester, status: _running, items: const []);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);

    await answer(tester, items: [mine('a', day(25), reach: Reach.private)]);
    expect(shownTitles(tester), ['Event a']);
    expect(find.byKey(OwnEventsSection.privateKey), findsNothing);

    await answer(tester, status: _landed);
    expect(privateLine(tester), '1 event set to Private');
  });

  testWidgets('no empty text before a pass has been heard of', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, items: const []);

    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);
  });

  testWidgets('known and empty reads Nothing to show', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, status: _landed, items: const []);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(find.byType(BgeLoadingState), findsNothing);
  });

  testWidgets('a first pass that failed over an empty cache is said to have '
      'failed, not shown as empty, and can be retried', (tester) async {
    final pass = Completer<void>();
    var retries = 0;
    await tester.pumpWidget(
      section(
        onRetry: () {
          retries++;
          return pass.future;
        },
      ),
    );
    await answer(tester, status: _failedFirst, items: const []);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);

    // By keyboard, so that the button has focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(retries, 1);

    // The pass running over nothing is a first fill again.
    await answer(tester, status: _runningAfterFailure);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      OwnEventsSection.headingFocusLabel,
    );

    await answer(tester, status: _landed);
    pass.complete();
    await settle(tester);

    expect(find.text(_failedCopy), findsNothing);
    expect(find.text(_emptyCopy), findsOneWidget);
  });

  testWidgets('a cache read before the first pass starts reads Nothing to '
      'show once the pass lands', (tester) async {
    final status = EventHydrationStatus();
    addTearDown(status.close);
    await tester.pumpWidget(
      app(
        OwnEventsSection(
          repository: repository,
          userId: _me,
          hydration: status.watch(),
          onOpen: (_, _) {},
          onSeeAll: () {},
          now: () => time,
        ),
      ),
    );
    await answer(tester, items: const []);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    // Both before a frame, as a pass that is quick may be.
    status
      ..started()
      ..finished(EventHydrateOutcome.complete);
    await settle(tester);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(find.byType(BgeLoadingState), findsNothing);
  });

  testWidgets('a first pass that failed part way shows the rows it got, says '
      'they may be out of date, and can be retried', (tester) async {
    const copy =
        "Couldn't refresh your events. What's shown may be out of date.";
    final pass = Completer<void>();
    var retries = 0;
    await tester.pumpWidget(
      section(
        onRetry: () {
          retries++;
          return pass.future;
        },
      ),
    );
    await answer(tester, status: _failedFirst, items: [mine('a', day(25))]);

    expect(shownTitles(tester), ['Event a']);
    expect(find.text(copy), findsOneWidget);

    // By keyboard, so that the button has focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(retries, 1);

    // The button keeps its place and its focus while the pass runs.
    await answer(tester, status: _runningAfterFailure);
    expect(shownTitles(tester), ['Event a']);
    expect(find.byKey(OwnEventsSection.retryKey), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot(OwnEventsSection.headingFocusLabel),
    );

    await answer(tester, status: _landed);
    pass.complete();
    await settle(tester);

    expect(shownTitles(tester), ['Event a']);
    expect(find.byKey(OwnEventsSection.retryKey), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      OwnEventsSection.headingFocusLabel,
    );
  });

  testWidgets("started offline over an earlier session's events, it still says "
      'how many are set to Private, as it may be out of date', (tester) async {
    await tester.pumpWidget(section());
    final items = [
      mine('a', day(25), reach: Reach.private),
      mine('b', day(26)),
    ];

    await answer(tester, status: _running, items: items);
    expect(find.byKey(OwnEventsSection.privateKey), findsNothing);

    // No pass has landed this session, and nothing says one did before.
    await answer(tester, status: _failedFirst);
    expect(find.byType(BgeRefreshBanner), findsOneWidget);
    expect(privateLine(tester), '1 event set to Private');
  });

  testWidgets('Try again runs the pass and reads the cache again, stays in '
      'place while it runs, and leaves focus on the heading', (tester) async {
    final pass = Completer<void>();
    var retries = 0;
    await tester.pumpWidget(
      section(
        hydrate: false,
        onRetry: () {
          retries++;
          return pass.future;
        },
      ),
    );
    await settle(tester);
    watches.single.addError(StateError('the read failed'));
    await settle(tester);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);

    // By keyboard, so that the button has focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);

    expect(retries, 1);
    expect(watches, hasLength(2));
    final retry = find.byKey(OwnEventsSection.retryKey);
    expect(retry, findsOneWidget);
    expect(
      tester.widget<ButtonStyleButton>(retry).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.tap(retry);
    await settle(tester);
    expect(retries, 1);

    watches.last.add([mine('a', day(25))]);
    await settle(tester);
    pass.complete();
    await settle(tester);

    expect(retry, findsNothing);
    expect(find.text(_failedCopy), findsNothing);
    expect(shownTitles(tester), ['Event a']);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      OwnEventsSection.headingFocusLabel,
    );
  });

  testWidgets('with no pass to run, a failed read offers no button', (
    tester,
  ) async {
    await tester.pumpWidget(section(hydrate: false));
    await settle(tester);

    watches.single.addError(StateError('the read failed'));
    await settle(tester);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.byKey(OwnEventsSection.retryKey), findsNothing);
  });

  testWidgets('a row leaves when its event ends while the page is open', (
    tester,
  ) async {
    final items = [
      mine('a', day(23), end: day(23).add(const Duration(hours: 1))),
      mine('b', day(25)),
    ];
    await show(tester, items);
    expect(shownTitles(tester), ['Event a', 'Event b']);

    final next = nextRegroupAt(items, now: time)!;
    final wait = next.difference(time);
    time = next;
    await tester.pump(wait);
    await settle(tester);

    expect(shownTitles(tester), ['Event b']);
  });

  testWidgets('another user is read afresh', (tester) async {
    await show(tester, [mine('a', day(25))]);

    await tester.pumpWidget(section(hydrate: false, userId: 'someone-else'));
    final theirs = mine('b', day(26));
    await answer(
      tester,
      items: [
        mine('a', day(25)),
        changed(theirs, theirs.event.copyWith(createdById: 'someone-else')),
      ],
    );

    expect(shownTitles(tester), ['Event b']);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await show(tester, [
      for (var i = 0; i < 6; i++) mine('$i', day(24 + i), reach: Reach.private),
    ]);

    expect(find.byKey(OwnEventsSection.privateKey), findsOneWidget);
    expect(find.byKey(OwnEventsSection.seeAllKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('keeping keyboard focus', () {
    final pages = GlobalKey<NavigatorState>();

    void openPage(String eventId) {
      opened.add(eventId);
      pages.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () {},
              child: Text('Event page $eventId'),
            ),
          ),
        ),
      );
    }

    /// The section on a page of a navigator inside the app's, as the shell's
    /// pages are, under a control of the page's own.
    Widget paged() => MaterialApp(
      theme: BgeTheme.light(),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      home: Navigator(
        key: pages,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  TextButton(onPressed: () {}, child: const Text('Elsewhere')),
                  OwnEventsSection(
                    repository: repository,
                    userId: _me,
                    onOpen: (_, id) => openPage(id),
                    onSeeAll: () => seeAll++,
                    now: () => time,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Finder row(String id) => find.byKey(OwnEventsSection.rowKey(id));

    bool focusIn(Finder finder) {
      final focused = FocusManager.instance.primaryFocus?.context;
      return find
          .descendant(
            of: finder,
            matching: find.byElementPredicate((e) => identical(e, focused)),
            matchRoot: true,
          )
          .evaluate()
          .isNotEmpty;
    }

    String? focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

    Future<void> tabTo(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 20 && !focusIn(finder); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focusIn(finder), isTrue);
    }

    /// [ids], a day apart.
    List<EventListItem> events(List<String> ids) => [
      for (final id in ids) mine(id, day(25 + 'abc'.indexOf(id))),
    ];

    Future<void> change(WidgetTester tester, List<String> ids) async {
      emit(events(ids));
      await tester.pumpAndSettle();
    }

    Future<void> showPaged(WidgetTester tester, List<String> ids) async {
      await tester.pumpWidget(paged());
      await answer(tester, items: events(ids));
    }

    Future<void> open(WidgetTester tester, List<String> ids) async {
      await showPaged(tester, ids);
      await tabTo(tester, row('b'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, ['b']);
    }

    Future<void> back(WidgetTester tester) async {
      pages.currentState!.pop();
      await tester.pumpAndSettle();
    }

    testWidgets('back from an event that has gone, focus is on the row after '
        'it', (tester) async {
      await open(tester, ['a', 'b', 'c']);

      await change(tester, ['a', 'c']);
      await back(tester);

      expect(focusIn(row('c')), isTrue);
    });

    testWidgets('and once the page is back', (tester) async {
      await open(tester, ['a', 'b', 'c']);
      await back(tester);

      await change(tester, ['a', 'c']);

      expect(focusIn(row('c')), isTrue);
    });

    testWidgets('opened by a tap that moved no focus, the same', (
      tester,
    ) async {
      await showPaged(tester, ['a', 'b', 'c']);
      await tester.tap(find.text('Event b'));
      await tester.pumpAndSettle();

      await change(tester, ['a', 'c']);
      await back(tester);

      expect(focusIn(row('c')), isTrue);
    });

    testWidgets('with no event left, it is on the heading', (tester) async {
      await open(tester, ['b']);

      await change(tester, const []);
      await back(tester);

      expect(focusLabel(), OwnEventsSection.headingFocusLabel);
    });

    testWidgets('back from one that is still there, focus is on its row', (
      tester,
    ) async {
      await open(tester, ['a', 'b', 'c']);

      await back(tester);

      expect(focusIn(row('b')), isTrue);
    });

    testWidgets('a focused row that goes hands focus to the one after it, and '
        'to the heading once none is left', (tester) async {
      await showPaged(tester, ['a', 'b', 'c']);
      await tabTo(tester, row('b'));

      await change(tester, ['a', 'c']);
      expect(focusIn(row('c')), isTrue);

      await change(tester, ['a']);
      expect(focusIn(row('a')), isTrue);

      await change(tester, const []);
      expect(focusLabel(), OwnEventsSection.headingFocusLabel);
    });

    testWidgets('a focused row whose event ends hands focus on', (
      tester,
    ) async {
      final items = [
        mine('a', day(23), end: day(23).add(const Duration(hours: 1))),
        mine('b', day(25)),
      ];
      await tester.pumpWidget(paged());
      await answer(tester, items: items);
      await tabTo(tester, row('a'));

      final next = nextRegroupAt(items, now: time)!;
      final wait = next.difference(time);
      time = next;
      await tester.pump(wait);
      await tester.pumpAndSettle();

      expect(focusIn(row('b')), isTrue);
    });

    testWidgets('a failed read that takes the focused row hands focus to the '
        'heading', (tester) async {
      await showPaged(tester, ['a', 'b']);
      await tabTo(tester, row('b'));

      watches.single.addError(StateError('the read failed'));
      await tester.pumpAndSettle();

      expect(focusLabel(), OwnEventsSection.headingFocusLabel);
    });
  });
}
