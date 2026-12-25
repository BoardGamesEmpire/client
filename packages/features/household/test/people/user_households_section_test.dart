import 'dart:async';
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:household/household.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _failedCopy = "Couldn't load their households.";
const _moreFailedCopy = "Couldn't load more households.";
const _emptyCopy = 'Nothing to show';

const _refused = HouseholdRemoteTransientException('unreachable');

Household _household(String id, {String? name, String? description}) =>
    Household(
      id: id,
      name: name ?? 'Household $id',
      description: description,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

PaginatedResult<HouseholdWithMembers> _page(
  List<String> ids, {
  bool hasMore = false,
}) => PaginatedResult(
  items: [
    for (final id in ids)
      (
        household: _household(id),
        members: const <HouseholdMember>[],
        createKey: null,
      ),
  ],
  meta: PaginationMeta(
    page: 1,
    limit: 5,
    total: ids.length,
    totalPages: 1,
    hasMore: hasMore,
  ),
);

typedef _Read = ({
  String userId,
  int page,
  int limit,
  Completer<PaginatedResult<HouseholdWithMembers>> answer,
});

/// Holds every read until the test answers it.
class _Remote implements HouseholdRemoteDataSource {
  final List<_Read> reads = [];

  List<(String, int)> get asked => [
    for (final read in reads) (read.userId, read.page),
  ];

  @override
  Future<PaginatedResult<HouseholdWithMembers>> fetchUserHouseholds(
    String userId, {
    int page = 1,
    int limit = HouseholdRemoteDataSource.maxPageSize,
  }) {
    final answer = Completer<PaginatedResult<HouseholdWithMembers>>();
    reads.add((userId: userId, page: page, limit: limit, answer: answer));
    return answer.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The viewer's own households, as their cache gives them to each listener.
class _Mine {
  List<String> _ids = const [];
  final List<MultiStreamController<List<Household>>> _listeners = [];

  int get listening => _listeners.length;

  Stream<List<Household>> watch() => Stream.multi((listener) {
    _listeners.add(listener);
    listener.onCancel = () => _listeners.remove(listener);
    listener.add([for (final id in _ids) _household(id)]);
  });

  void belongsTo(List<String> ids) {
    _ids = ids;
    for (final listener in [..._listeners]) {
      listener.add([for (final id in ids) _household(id)]);
    }
  }

  void fail() {
    for (final listener in [..._listeners]) {
      listener.addError(StateError('the read failed'));
    }
  }
}

void main() {
  late _Remote remote;
  late _Mine mine;
  late List<String> opened;

  setUp(() {
    remote = _Remote();
    mine = _Mine();
    opened = [];
  });

  Widget app(Widget child) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: HouseholdLocalizations.localizationsDelegates,
    supportedLocales: HouseholdLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Widget section({String userId = 'u-2'}) => app(
    UserHouseholdsSection(
      remote: remote,
      userId: userId,
      ownHouseholds: mine.watch,
      onOpen: (_, id) => opened.add(id),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    // Not pumpAndSettle: a spinner never settles.
    await tester.pump();
    await tester.pump();
  }

  Future<void> answer(
    WidgetTester tester,
    List<String> ids, {
    bool hasMore = false,
    int? read,
  }) async {
    (read == null ? remote.reads.last : remote.reads[read]).answer.complete(
      _page(ids, hasMore: hasMore),
    );
    await settle(tester);
  }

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
    await answer(tester, ids, hasMore: hasMore);
  }

  Finder row(String id) => find.byKey(UserHouseholdsSection.rowKey(id));

  List<String> shown(WidgetTester tester) => [
    for (final row in tester.widgetList<HouseholdRow>(
      find.byType(HouseholdRow),
    ))
      row.household.id,
  ];

  Future<void> press(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.tap(find.byKey(key));
    await settle(tester);
  }

  Finder showMore() => find.byKey(UserHouseholdsSection.showMoreKey);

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

  testWidgets('a level-2 heading over a spinner, then a row per household, '
      'read from the server a page of five', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(section());

    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(remote.asked, [('u-2', 1)]);
    expect(remote.reads.single.limit, 5);

    await answer(tester, ['a', 'b']);

    headingNode(tester, 'Households', level: 2);
    expect(shown(tester), ['a', 'b']);
    expect(showMore(), findsNothing);
    expect(find.byType(BgeLoadingState), findsNothing);
    handle.dispose();
  });

  testWidgets('Show more reads the next page in place, shows a repeated row '
      'once, and goes on the last page', (tester) async {
    await show(tester, ['1', '2', '3', '4', '5'], hasMore: true);

    await press(tester, UserHouseholdsSection.showMoreKey);

    expect(remote.asked, [('u-2', 1), ('u-2', 2)]);
    expect(remote.reads.last.limit, 5);
    expect(shown(tester), ['1', '2', '3', '4', '5']);

    await answer(tester, ['5', '6'], hasMore: true);

    expect(shown(tester), ['1', '2', '3', '4', '5', '6']);

    await press(tester, UserHouseholdsSection.showMoreKey);
    expect(remote.asked.last, ('u-2', 3));
    await answer(tester, ['7']);

    expect(shown(tester), ['1', '2', '3', '4', '5', '6', '7']);
    expect(showMore(), findsNothing);
  });

  testWidgets('an empty first page reads Nothing to show', (tester) async {
    await show(tester, const []);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(showMore(), findsNothing);
  });

  testWidgets('a page with no rows and more to come shows Show more, not '
      'Nothing to show', (tester) async {
    await show(tester, const [], hasMore: true);

    expect(find.text(_emptyCopy), findsNothing);
    expect(showMore(), findsOneWidget);

    await press(tester, UserHouseholdsSection.showMoreKey);
    await answer(tester, const []);

    expect(find.text(_emptyCopy), findsOneWidget);
    expect(showMore(), findsNothing);
  });

  testWidgets('a failed first page says so, and Try again reads it again and '
      'moves focus to the heading', (tester) async {
    await tester.pumpWidget(section());
    await refuse(tester);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text(_emptyCopy), findsNothing);

    await press(tester, UserHouseholdsSection.retryKey);

    expect(remote.asked, [('u-2', 1), ('u-2', 1)]);
    expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    await answer(tester, ['a']);
    expect(shown(tester), ['a']);
    expect(find.text(_failedCopy), findsNothing);
  });

  testWidgets('a failed later page keeps the rows, says so, and its button '
      'reads it again', (tester) async {
    await show(tester, ['a'], hasMore: true);
    await press(tester, UserHouseholdsSection.showMoreKey);
    await refuse(tester);

    expect(shown(tester), ['a']);
    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await press(tester, UserHouseholdsSection.showMoreKey);
    expect(remote.asked.last, ('u-2', 2));
    await answer(tester, ['b']);

    expect(shown(tester), ['a', 'b']);
    expect(find.text(_moreFailedCopy), findsNothing);
  });

  testWidgets('another person is read afresh, and a late answer for the one '
      'before is dropped', (tester) async {
    await tester.pumpWidget(section());

    await tester.pumpWidget(section(userId: 'u-3'));
    await settle(tester);

    expect(remote.asked, [('u-2', 1), ('u-3', 1)]);
    await answer(tester, ['stale'], read: 0);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(shown(tester), isEmpty);

    await answer(tester, ['new']);
    expect(shown(tester), ['new']);
    expect(mine.listening, 1);
  });

  testWidgets('a late later page, or a late failure, for the one before is '
      'dropped', (tester) async {
    await show(tester, ['a'], hasMore: true);
    await press(tester, UserHouseholdsSection.showMoreKey);

    await tester.pumpWidget(section(userId: 'u-3'));
    await answer(tester, ['new'], read: 2, hasMore: true);
    await answer(tester, ['stale'], read: 1);

    expect(shown(tester), ['new']);
    expect(showMore(), findsOneWidget);

    await press(tester, UserHouseholdsSection.showMoreKey);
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
    await press(tester, UserHouseholdsSection.retryKey);

    await tester.pumpWidget(section(userId: 'u-3'));
    await answer(tester, ['stale'], read: 1);

    expect(shown(tester), isEmpty);
    expect(find.byType(BgeLoadingState), findsOneWidget);
  });

  testWidgets('another server is read afresh, and the one before is not asked '
      'again', (tester) async {
    await show(tester, ['a'], hasMore: true);
    final before = remote;
    remote = _Remote();

    await tester.pumpWidget(section());
    await answer(tester, ['b']);

    expect(shown(tester), ['b']);
    expect(before.reads, hasLength(1));
    expect(remote.asked, [('u-2', 1)]);
  });

  testWidgets('a household you belong to is a button that opens it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    mine.belongsTo(['a']);

    await show(tester, ['a', 'b']);

    final data = tester
        .getSemantics(find.text('Household a'))
        .getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.flagsCollection.isButton, isTrue);
    await tester.tap(row('a'));
    expect(opened, ['a']);
    handle.dispose();
  });

  testWidgets('one you do not belong to has no tap and is no focus stop, and '
      'neither its colour nor its words say so', (tester) async {
    final handle = tester.ensureSemantics();
    mine.belongsTo(['a']);
    await show(tester, ['a', 'b']);

    final data = tester
        .getSemantics(find.text('Household b'))
        .getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    expect(data.hasAction(SemanticsAction.focus), isFalse);
    expect(data.flagsCollection.isButton, isFalse);
    expect(data.flagsCollection.isFocused, Tristate.none);
    // Not said to be disabled either.
    expect(data.flagsCollection.isEnabled, isNot(Tristate.isFalse));
    expect(data.label, 'Household b');
    expect(data.hint, isEmpty);
    expect(data.value, isEmpty);

    await tester.tap(row('b'), warnIfMissed: false);
    expect(opened, isEmpty);

    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusIn(row('b')), isFalse);
    }

    Color? titleColor(String id) => tester
        .widget<RichText>(
          find.descendant(
            of: find.text('Household $id'),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style
        ?.color;
    expect(titleColor('b'), titleColor('a'));
    expect(
      find.descendant(of: row('b'), matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row('b'), matching: find.byType(Icon)),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('it becomes a button when you join while the page is open, and '
      'a plain row again when you leave', (tester) async {
    await show(tester, ['a']);
    HouseholdRow only() => tester.widget<HouseholdRow>(row('a'));
    expect(only().onOpen, isNull);

    mine.belongsTo(['a']);
    await settle(tester);

    await tester.tap(row('a'));
    expect(opened, ['a']);

    mine.belongsTo(const []);
    await settle(tester);

    expect(only().onOpen, isNull);
  });

  testWidgets('leaving the household whose row has focus hands focus to the '
      'heading', (tester) async {
    mine.belongsTo(['a', 'b']);
    await show(tester, ['a', 'b']);
    await tabTo(tester, row('a'));

    mine.belongsTo(['b']);
    await tester.pumpAndSettle();

    expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
    // The next Tab goes on from there, to the row still a button.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusIn(row('b')), isTrue);
  });

  testWidgets('leaving a household whose row has no focus moves none', (
    tester,
  ) async {
    mine.belongsTo(['a', 'b']);
    await show(tester, ['a', 'b']);
    await tabTo(tester, row('b'));

    mine.belongsTo(['b']);
    await tester.pumpAndSettle();

    expect(focusIn(row('b')), isTrue);
  });

  testWidgets('a failed read of your own households leaves the rows shown as '
      'they were', (tester) async {
    mine.belongsTo(['a']);
    await show(tester, ['a', 'b']);

    mine.fail();
    await settle(tester);

    expect(shown(tester), ['a', 'b']);
    expect(tester.widget<HouseholdRow>(row('a')).onOpen, isNotNull);
    expect(tester.widget<HouseholdRow>(row('b')).onOpen, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Show more keeps focus while its page loads, and once it goes '
      'hands focus to the first row that page brought', (tester) async {
    mine.belongsTo(['a', 'b', 'c']);
    await show(tester, ['a'], hasMore: true);
    await tabTo(tester, showMore());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(focusIn(showMore()), isTrue);

    await answer(tester, ['b', 'c']);
    await tester.pumpAndSettle();

    expect(showMore(), findsNothing);
    expect(focusIn(row('b')), isTrue);
  });

  testWidgets('it hands focus to the heading where the first row that page '
      'brought is no button, or it brought none', (tester) async {
    mine.belongsTo(['c']);
    await show(tester, ['a'], hasMore: true);
    await tabTo(tester, showMore());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await answer(tester, ['b', 'c']);
    await tester.pumpAndSettle();

    expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);

    await tester.pumpWidget(section(userId: 'u-3'));
    await answer(tester, ['a'], hasMore: true);
    await tabTo(tester, showMore());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await answer(tester, const []);
    await tester.pumpAndSettle();

    expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(section());
    remote.reads.last.answer.complete(
      PaginatedResult(
        items: [
          (
            household: _household(
              'a',
              name: 'A very long name for a household that wraps',
              description: 'And a description long enough to wrap as well',
            ),
            members: const <HouseholdMember>[],
            createKey: null,
          ),
        ],
        meta: const PaginationMeta(
          page: 1,
          limit: 5,
          total: 6,
          totalPages: 2,
          hasMore: true,
        ),
      ),
    );
    await settle(tester);
    await press(tester, UserHouseholdsSection.showMoreKey);
    await refuse(tester);

    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('back from a household that a row opened', () {
    final pages = GlobalKey<NavigatorState>();

    /// The section on a page of a navigator inside the app's, as the shell's
    /// pages are, under a control of the page's own.
    Widget paged() => MaterialApp(
      theme: BgeTheme.light(),
      localizationsDelegates: HouseholdLocalizations.localizationsDelegates,
      supportedLocales: HouseholdLocalizations.supportedLocales,
      home: Navigator(
        key: pages,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  TextButton(
                    onPressed: () {},
                    child: const Text('Elsewhere'),
                  ),
                  UserHouseholdsSection(
                    remote: remote,
                    userId: 'u-2',
                    ownHouseholds: mine.watch,
                    onOpen: (_, id) => pages.currentState!.push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: TextButton(
                            autofocus: true,
                            onPressed: () {},
                            child: Text('Household page $id'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> openFromRow(WidgetTester tester, String id) async {
      mine.belongsTo(['a', 'b']);
      await tester.pumpWidget(paged());
      await answer(tester, ['a', 'b']);
      await tabTo(tester, row(id));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Household page $id'), findsOneWidget);
    }

    Future<void> back(WidgetTester tester) async {
      pages.currentState!.pop();
      await tester.pumpAndSettle();
    }

    testWidgets('left and joined again there, focus is back on its row', (
      tester,
    ) async {
      await openFromRow(tester, 'b');

      mine.belongsTo(['a']);
      await tester.pumpAndSettle();
      mine.belongsTo(['a', 'b']);
      await tester.pumpAndSettle();
      await back(tester);

      expect(focusIn(row('b')), isTrue);
    });

    testWidgets('left there, focus is on the heading', (tester) async {
      await openFromRow(tester, 'a');

      mine.belongsTo(['b']);
      await tester.pumpAndSettle();
      await back(tester);

      expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
    });

    testWidgets("by a tap that moved no focus, as a screen reader's does, "
        'focus is on the heading', (tester) async {
      mine.belongsTo(['a', 'b']);
      await tester.pumpWidget(paged());
      await answer(tester, ['a', 'b']);
      await tester.tap(find.text('Household a'));
      await tester.pumpAndSettle();

      mine.belongsTo(['b']);
      await tester.pumpAndSettle();
      await back(tester);

      expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
    });

    testWidgets('left only once the page is back, focus is on the heading', (
      tester,
    ) async {
      await openFromRow(tester, 'a');
      await back(tester);

      mine.belongsTo(['b']);
      await tester.pumpAndSettle();

      expect(focusLabel(), UserHouseholdsSection.headingFocusLabel);
    });

    testWidgets('still a member, focus is back on its row', (tester) async {
      await openFromRow(tester, 'b');

      await back(tester);

      expect(focusIn(row('b')), isTrue);
    });
  });

  testWidgets('a plain row with focus keeps it as Show more lands, where '
      'directional navigation gives it focus', (tester) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(navigationMode: NavigationMode.directional),
            child: UserHouseholdsSection(
              remote: remote,
              userId: 'u-2',
              ownHouseholds: mine.watch,
              onOpen: (_, id) => opened.add(id),
            ),
          ),
        ),
      ),
    );
    await answer(tester, ['a', 'b'], hasMore: true);
    await press(tester, UserHouseholdsSection.showMoreKey);
    await tabTo(tester, row('b'));

    await answer(tester, ['c'], hasMore: true);
    await tester.pumpAndSettle();

    expect(shown(tester), ['a', 'b', 'c']);
    expect(focusIn(row('b')), isTrue);
  });
}
