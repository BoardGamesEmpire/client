import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';

const _failedCopy = "Couldn't load their events.";
const _moreFailedCopy = "Couldn't load more events.";
const _emptyCopy = 'Nothing to show';

const _refused = EventRemoteTransientException('unreachable');

final _now = DateTime.utc(2026, 10, 23, 18);
DateTime _day(int day) => DateTime.utc(2026, 10, day, 19);

/// An event as the list route serves it, with one confirmed date on [start].
EventSnapshot _event(String id, DateTime start, {DateTime? end}) {
  final base = item(
    id,
    title: 'Event $id',
    occurrences: [confirmed('o-$id', start, end: end)],
  );
  return EventSnapshot(event: base.event, occurrences: base.occurrences);
}

/// One whose only date has ended by [_now].
EventSnapshot _ended(String id) => _event(id, _day(20), end: _day(21));

PaginatedResult<EventSnapshot> _page(
  List<EventSnapshot> events, {
  bool hasMore = false,
}) => PaginatedResult(
  items: events,
  meta: PaginationMeta(
    page: 1,
    limit: 5,
    total: events.length,
    totalPages: 1,
    hasMore: hasMore,
  ),
);

typedef _Read = ({
  String userId,
  int page,
  int limit,
  Completer<PaginatedResult<EventSnapshot>> answer,
});

/// Holds every read until the test answers it.
class _Remote implements EventRemoteDataSource {
  final List<_Read> reads = [];

  List<(String, int)> get asked => [
    for (final read in reads) (read.userId, read.page),
  ];

  @override
  Future<PaginatedResult<EventSnapshot>> fetchUserEvents(
    String userId, {
    int page = 1,
    int limit = EventRemoteDataSource.maxPageSize,
  }) {
    final answer = Completer<PaginatedResult<EventSnapshot>>();
    reads.add((userId: userId, page: page, limit: limit, answer: answer));
    return answer.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Remote remote;
  late List<String> opened;
  late DateTime time;

  setUp(() {
    remote = _Remote();
    opened = [];
    time = _now;
  });

  Widget app(Widget child) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Widget section({String userId = 'u-2'}) => app(
    UserEventsSection(
      remote: remote,
      userId: userId,
      onOpen: (_, id) => opened.add(id),
      now: () => time,
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    // Not pumpAndSettle: a spinner never settles.
    await tester.pump();
    await tester.pump();
  }

  Future<void> answer(
    WidgetTester tester,
    List<EventSnapshot> events, {
    bool hasMore = false,
    int? read,
  }) async {
    (read == null ? remote.reads.last : remote.reads[read]).answer.complete(
      _page(events, hasMore: hasMore),
    );
    await settle(tester);
  }

  /// Answers with an upcoming event for each of [ids], in that order.
  Future<void> upcoming(
    WidgetTester tester,
    List<String> ids, {
    bool hasMore = false,
    int? read,
  }) => answer(
    tester,
    [for (final id in ids) _event(id, _day(25))],
    hasMore: hasMore,
    read: read,
  );

  Future<void> refuse(WidgetTester tester, {int? read}) async {
    (read == null ? remote.reads.last : remote.reads[read]).answer
        .completeError(_refused);
    await settle(tester);
  }

  Future<void> show(
    WidgetTester tester,
    List<String> ids, {
    bool hasMore = false,
  }) async {
    await tester.pumpWidget(section());
    await upcoming(tester, ids, hasMore: hasMore);
  }

  Finder row(String id) => find.byKey(UserEventsSection.rowKey(id));

  List<String> shown(WidgetTester tester) => [
    for (final tile in tester.widgetList<EventRowTile>(
      find.byType(EventRowTile),
    ))
      tile.row.event.id,
  ];

  Future<void> press(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.tap(find.byKey(key));
    await settle(tester);
  }

  Finder showMore() => find.byKey(UserEventsSection.showMoreKey);

  /// Whether keyboard focus is on [finder] or inside it.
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

  testWidgets('a level-2 heading over a spinner, then a row per event, read '
      'from the server a page of five', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(section());

    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(remote.asked, [('u-2', 1)]);
    expect(remote.reads.single.limit, 5);

    await upcoming(tester, ['a', 'b']);

    headingNode(tester, 'Upcoming events', level: 2);
    expect(shown(tester), ['a', 'b']);
    expect(showMore(), findsNothing);
    expect(find.byType(BgeLoadingState), findsNothing);
    handle.dispose();
  });

  testWidgets('every row opens its event', (tester) async {
    await show(tester, ['a', 'b']);

    await tester.tap(find.text('Event a'));
    await tester.tap(find.text('Event b'));

    expect(opened, ['a', 'b']);
  });

  testWidgets("a row says the viewer's own answer", (tester) async {
    final event = _event('a', _day(25));
    await tester.pumpWidget(section());
    await answer(tester, [
      EventSnapshot(
        event: event.event,
        occurrences: event.occurrences,
        attendance: const EventAttendance(
          attendeeId: 'at-1',
          status: EventParticipationStatus.maybe,
          role: EventRole.guest,
        ),
      ),
    ]);

    expect(find.textContaining('Maybe'), findsOneWidget);
  });

  testWidgets('Show more reads the next page in place, shows a repeated row '
      'once, and goes on the last page', (tester) async {
    await show(tester, ['1', '2', '3', '4', '5'], hasMore: true);

    await press(tester, UserEventsSection.showMoreKey);

    expect(remote.asked, [('u-2', 1), ('u-2', 2)]);
    expect(remote.reads.last.limit, 5);
    expect(shown(tester), ['1', '2', '3', '4', '5']);

    await upcoming(tester, ['5', '6'], hasMore: true);

    expect(shown(tester), ['1', '2', '3', '4', '5', '6']);

    await press(tester, UserEventsSection.showMoreKey);
    expect(remote.asked.last, ('u-2', 3));
    await upcoming(tester, ['7']);

    expect(shown(tester), ['1', '2', '3', '4', '5', '6', '7']);
    expect(showMore(), findsNothing);
  });

  testWidgets('rows keep the order the server sends them in, two that start '
      'together included, however many there are', (tester) async {
    await tester.pumpWidget(section());

    // Not the order `groupEvents` would give them: it sorts by start and then
    // by id.
    await answer(tester, [
      _event('b', _day(26)),
      _event('a', _day(26)),
      _event('c', _day(25)),
    ], hasMore: true);
    await press(tester, UserEventsSection.showMoreKey);
    await answer(tester, [
      _event('e', _day(24)),
      _event('d', _day(27)),
      for (var i = 0; i < 6; i++) _event('$i', _day(28)),
    ]);

    expect(shown(tester), [
      'b',
      'a',
      'c',
      'e',
      'd',
      for (var i = 0; i < 6; i++) '$i',
    ]);
  });

  testWidgets('an event that has ended is dropped as its page lands, and no '
      'timer drops one later', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, [
      _ended('gone'),
      _event('soon', _day(23), end: _day(23).add(const Duration(hours: 1))),
    ], hasMore: true);

    expect(shown(tester), ['soon']);

    time = _day(24);
    await tester.pump(const Duration(days: 1));

    expect(shown(tester), ['soon']);

    await press(tester, UserEventsSection.showMoreKey);
    await answer(tester, [
      _event('over', _day(23), end: _day(23).add(const Duration(hours: 1))),
      _event('later', _day(26)),
    ]);

    expect(shown(tester), ['soon', 'later']);
  });

  testWidgets('an empty first page reads Nothing to show', (tester) async {
    await show(tester, const []);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(showMore(), findsNothing);
  });

  testWidgets('a page whose rows were all dropped, with more to come, shows '
      'Show more, not Nothing to show', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, [_ended('a'), _ended('b')], hasMore: true);

    expect(find.text(_emptyCopy), findsNothing);
    expect(showMore(), findsOneWidget);

    await press(tester, UserEventsSection.showMoreKey);
    await answer(tester, [_ended('c')]);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(showMore(), findsNothing);
  });

  testWidgets('a failed first page says so, and Try again reads it again and '
      'moves focus to the heading', (tester) async {
    await tester.pumpWidget(section());
    await refuse(tester);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);

    await press(tester, UserEventsSection.retryKey);

    expect(remote.asked, [('u-2', 1), ('u-2', 1)]);
    expect(focusLabel(), UserEventsSection.headingFocusLabel);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    await upcoming(tester, ['a']);
    expect(shown(tester), ['a']);
    expect(find.text(_failedCopy), findsNothing);
  });

  testWidgets('a failed later page keeps the rows, says so, and its button '
      'reads it again', (tester) async {
    await show(tester, ['a'], hasMore: true);
    await press(tester, UserEventsSection.showMoreKey);
    await refuse(tester);

    expect(shown(tester), ['a']);
    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await press(tester, UserEventsSection.showMoreKey);
    expect(remote.asked.last, ('u-2', 2));
    await upcoming(tester, ['b']);

    expect(shown(tester), ['a', 'b']);
    expect(find.text(_moreFailedCopy), findsNothing);
  });

  testWidgets('another person is read afresh, and a late answer for the one '
      'before is dropped', (tester) async {
    await tester.pumpWidget(section());

    await tester.pumpWidget(section(userId: 'u-3'));
    await settle(tester);

    expect(remote.asked, [('u-2', 1), ('u-3', 1)]);
    await upcoming(tester, ['stale'], read: 0);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(shown(tester), isEmpty);

    await upcoming(tester, ['new']);
    expect(shown(tester), ['new']);
  });

  testWidgets('a late later page, or a late failure, for the one before is '
      'dropped', (tester) async {
    await show(tester, ['a'], hasMore: true);
    await press(tester, UserEventsSection.showMoreKey);

    await tester.pumpWidget(section(userId: 'u-3'));
    await upcoming(tester, ['new'], read: 2, hasMore: true);
    await upcoming(tester, ['stale'], read: 1);

    expect(shown(tester), ['new']);
    expect(showMore(), findsOneWidget);

    await press(tester, UserEventsSection.showMoreKey);
    await tester.pumpWidget(section(userId: 'u-4'));
    await refuse(tester, read: 3);

    expect(find.text(_moreFailedCopy), findsNothing);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late answer to a retry for the one before is dropped', (
    tester,
  ) async {
    await tester.pumpWidget(section());
    await refuse(tester);
    await press(tester, UserEventsSection.retryKey);

    await tester.pumpWidget(section(userId: 'u-3'));
    await upcoming(tester, ['stale'], read: 1);

    expect(shown(tester), isEmpty);
    expect(find.byType(BgeLoadingState), findsOneWidget);
  });

  testWidgets('another server is read afresh, and the one before is not asked '
      'again', (tester) async {
    await show(tester, ['a'], hasMore: true);
    final before = remote;
    remote = _Remote();

    await tester.pumpWidget(section());
    await upcoming(tester, ['b']);

    expect(shown(tester), ['b']);
    expect(before.reads, hasLength(1));
    expect(remote.asked, [('u-2', 1)]);
  });

  testWidgets('Show more keeps focus while its page loads, and once it goes '
      'hands focus to the first row that page brought', (tester) async {
    await show(tester, ['a'], hasMore: true);
    await tabTo(tester, showMore());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(focusIn(showMore()), isTrue);

    await upcoming(tester, ['b', 'c']);
    await tester.pumpAndSettle();

    expect(showMore(), findsNothing);
    expect(focusIn(row('b')), isTrue);
  });

  testWidgets('it hands focus to the heading where that page brought no row', (
    tester,
  ) async {
    await show(tester, ['a'], hasMore: true);
    await tabTo(tester, showMore());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await answer(tester, [_ended('b')]);
    await tester.pumpAndSettle();

    expect(focusLabel(), UserEventsSection.headingFocusLabel);
  });

  testWidgets('a Show more without focus takes none as it goes', (
    tester,
  ) async {
    await show(tester, ['a'], hasMore: true);
    await tabTo(tester, row('a'));

    await press(tester, UserEventsSection.showMoreKey);
    await tabTo(tester, row('a'));
    await upcoming(tester, ['b']);
    await tester.pumpAndSettle();

    expect(focusIn(row('a')), isTrue);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(section());
    final long = _event('a', _day(25));
    await answer(tester, [
      long.copyWith(
        event: long.event.copyWith(
          title: 'A very long title for an event that has to wrap',
          location: 'Somewhere with a long name, up the hill and round',
        ),
      ),
    ], hasMore: true);
    await press(tester, UserEventsSection.showMoreKey);
    await refuse(tester);

    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
