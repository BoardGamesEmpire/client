import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:household/household.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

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

const _failedCopy = "Couldn't load your households.";

Household _household(
  String id, {
  String? name,
  Reach reach = Reach.unknown,
  bool isDirty = false,
}) => Household(
  id: id,
  name: name ?? 'Household $id',
  reach: reach,
  isDirty: isDirty,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// Households whose every listener gets a stream of its own, so that a
/// retry's listen is seen.
class _Repository implements HouseholdRepository {
  final List<StreamController<List<Household>>> watches = [];

  @override
  Stream<List<Household>> watchHouseholds() {
    final watch = StreamController<List<Household>>();
    watches.add(watch);
    return watch.stream;
  }

  /// The listeners still there.
  int get listening =>
      watches.where((watch) => watch.hasListener && !watch.isClosed).length;

  void emit(List<Household> households) {
    for (final watch in watches) {
      if (watch.hasListener) watch.add(households);
    }
  }

  void fail() {
    for (final watch in watches) {
      if (watch.hasListener) watch.addError(StateError('the read failed'));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Repository repository;
  late StreamController<Hydration> hydration;
  late List<String> opened;
  late int seeAll;

  setUp(() {
    repository = _Repository();
    hydration = StreamController<Hydration>.broadcast();
    opened = [];
    seeAll = 0;
  });

  tearDown(() => unawaited(hydration.close()));

  Widget app(Widget child) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: HouseholdLocalizations.localizationsDelegates,
    supportedLocales: HouseholdLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Widget section({bool hydrate = true}) => app(
    OwnHouseholdsSection(
      repository: repository,
      hydration: hydrate ? hydration.stream : null,
      onOpen: (_, id) => opened.add(id),
      onSeeAll: () => seeAll++,
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    // Not pumpAndSettle: a spinner never settles.
    await tester.pump();
    await tester.pump();
  }

  Future<void> answer(
    WidgetTester tester, {
    List<Household>? households,
    Hydration? status,
  }) async {
    if (status != null) {
      hydration.add(status);
      await tester.pump();
    }
    if (households != null) repository.emit(households);
    await settle(tester);
  }

  Future<void> show(WidgetTester tester, List<Household> households) async {
    await tester.pumpWidget(section(hydrate: false));
    await answer(tester, households: households);
  }

  String? privateLine(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(OwnHouseholdsSection.privateKey)).data;

  testWidgets('a level-2 heading over a row per household, which opens it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await show(tester, [_household('a'), _household('b')]);

    headingNode(tester, 'Households', level: 2);
    expect(find.byType(HouseholdRow), findsNWidgets(2));
    expect(find.byKey(OwnHouseholdsSection.seeAllKey), findsNothing);

    await tester.tap(find.text('Household b'));
    expect(opened, ['b']);
    handle.dispose();
  });

  testWidgets('shows five, and See all when there are more', (tester) async {
    await show(tester, [for (var i = 0; i < 6; i++) _household('$i')]);

    expect(find.byType(HouseholdRow), findsNWidgets(5));
    expect(find.text('Household 5'), findsNothing);

    await tester.ensureVisible(find.byKey(OwnHouseholdsSection.seeAllKey));
    await tester.tap(find.byKey(OwnHouseholdsSection.seeAllKey));
    expect(seeAll, 1);
  });

  testWidgets('five households have no See all', (tester) async {
    await show(tester, [for (var i = 0; i < 5; i++) _household('$i')]);

    expect(find.byType(HouseholdRow), findsNWidgets(5));
    expect(find.byKey(OwnHouseholdsSection.seeAllKey), findsNothing);
  });

  testWidgets('says how many are set to Members only', (tester) async {
    await show(tester, [
      _household('a', reach: Reach.private),
      _household('b', reach: Reach.friends),
      _household('c'),
    ]);

    expect(privateLine(tester), '1 household set to Members only');
  });

  testWidgets('counts every one set to Members only, not just those shown', (
    tester,
  ) async {
    await show(tester, [
      for (var i = 0; i < 7; i++) _household('$i', reach: Reach.private),
    ]);

    expect(privateLine(tester), '7 households set to Members only');
  });

  testWidgets('with none set to Members only there is no line', (tester) async {
    await show(tester, [
      _household('a', reach: Reach.friends),
      _household('b'),
    ]);

    expect(find.byKey(OwnHouseholdsSection.privateKey), findsNothing);
  });

  testWidgets('a spinner until the collection of households is known, and no '
      'set to line during a first fill', (tester) async {
    await tester.pumpWidget(section());
    await settle(tester);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    await answer(tester, status: _running, households: const []);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(find.text('Nothing to show'), findsNothing);

    await answer(
      tester,
      households: [_household('a', reach: Reach.private)],
    );
    expect(find.byType(HouseholdRow), findsOneWidget);
    expect(find.byKey(OwnHouseholdsSection.privateKey), findsNothing);

    await answer(tester, status: _landed);
    expect(privateLine(tester), '1 household set to Members only');
  });

  testWidgets('known and empty reads Nothing to show', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, status: _landed, households: const []);

    expect(find.text('Nothing to show'), findsOneWidget);
    expect(find.byType(BgeLoadingState), findsNothing);
  });

  testWidgets('a first pass that failed over an empty cache is said to have '
      'failed, not shown as empty', (tester) async {
    await tester.pumpWidget(section());

    await answer(tester, status: _failedFirst, households: const []);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text('Nothing to show'), findsNothing);
    expect(find.byType(BgeLoadingState), findsNothing);
    expect(find.byKey(OwnHouseholdsSection.retryKey), findsNothing);
  });

  testWidgets('a first pass that failed part way shows the rows it got, and '
      'says they may be out of date', (tester) async {
    const copy =
        "This list may be out of date \u{2014} we couldn't refresh it.";
    await tester.pumpWidget(section());

    await answer(tester, status: _failedFirst, households: [_household('a')]);
    expect(find.byType(HouseholdRow), findsOneWidget);
    expect(find.text(copy), findsOneWidget);

    await answer(tester, status: _landed);
    expect(find.byType(HouseholdRow), findsOneWidget);
    expect(find.text(copy), findsNothing);
  });

  testWidgets("started offline over an earlier session's households, it still "
      'says how many are set to Members only, as it may be out of date', (
    tester,
  ) async {
    await tester.pumpWidget(section());
    final households = [
      _household('a', reach: Reach.private),
      _household('b'),
    ];

    await answer(tester, status: _running, households: households);
    expect(find.byKey(OwnHouseholdsSection.privateKey), findsNothing);

    // No pass has landed this session, and nothing says one did before.
    await answer(tester, status: _failedFirst);
    expect(find.byType(BgeInlineBanner), findsOneWidget);
    expect(privateLine(tester), '1 household set to Members only');
  });

  testWidgets('a failed read says so, and Try again listens afresh and moves '
      'focus to the heading', (tester) async {
    await tester.pumpWidget(section(hydrate: false));
    await settle(tester);

    repository.fail();
    await settle(tester);

    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text('Nothing to show'), findsNothing);

    await tester.tap(find.byKey(OwnHouseholdsSection.retryKey));
    await settle(tester);

    expect(repository.watches, hasLength(2));
    expect(repository.listening, 1);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      OwnHouseholdsSection.headingFocusLabel,
    );

    await answer(tester, households: [_household('a')]);
    expect(find.byType(HouseholdRow), findsOneWidget);
    expect(find.text(_failedCopy), findsNothing);
  });

  testWidgets('another repository is read, and the one before let go', (
    tester,
  ) async {
    await show(tester, [_household('a')]);
    final before = repository;
    repository = _Repository();

    await tester.pumpWidget(section(hydrate: false));
    await answer(tester, households: [_household('b')]);

    expect(find.text('Household b'), findsOneWidget);
    expect(before.listening, 0);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await show(tester, [
      for (var i = 0; i < 6; i++)
        _household(
          '$i',
          name: 'A very long name for a household that wraps',
          reach: Reach.private,
          isDirty: true,
        ),
    ]);

    expect(find.byKey(OwnHouseholdsSection.privateKey), findsOneWidget);
    expect(find.byKey(OwnHouseholdsSection.seeAllKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('keeping keyboard focus', () {
    final pages = GlobalKey<NavigatorState>();

    void openPage(String householdId) {
      opened.add(householdId);
      pages.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () {},
              child: Text('Household page $householdId'),
            ),
          ),
        ),
      );
    }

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
                  TextButton(onPressed: () {}, child: const Text('Elsewhere')),
                  OwnHouseholdsSection(
                    repository: repository,
                    onOpen: (_, id) => openPage(id),
                    onSeeAll: () => seeAll++,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Finder row(String id) => find.byKey(OwnHouseholdsSection.rowKey(id));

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

    Future<void> change(WidgetTester tester, List<String> ids) async {
      repository.emit([for (final id in ids) _household(id)]);
      await tester.pumpAndSettle();
    }

    Future<void> showPaged(WidgetTester tester, List<String> ids) async {
      await tester.pumpWidget(paged());
      await answer(tester, households: [for (final id in ids) _household(id)]);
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

    testWidgets('back from a household that has gone, focus is on the row '
        'after it', (tester) async {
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
      await tester.tap(find.text('Household b'));
      await tester.pumpAndSettle();

      await change(tester, ['a', 'c']);
      await back(tester);

      expect(focusIn(row('c')), isTrue);
    });

    testWidgets('with no household left, it is on the heading', (tester) async {
      await open(tester, ['b']);

      await change(tester, const []);
      await back(tester);

      expect(focusLabel(), OwnHouseholdsSection.headingFocusLabel);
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
      expect(focusLabel(), OwnHouseholdsSection.headingFocusLabel);
    });

    testWidgets('a failed read that takes the focused row hands focus to the '
        'heading', (tester) async {
      await showPaged(tester, ['a', 'b']);
      await tabTo(tester, row('b'));

      repository.fail();
      await tester.pumpAndSettle();

      expect(focusLabel(), OwnHouseholdsSection.headingFocusLabel);
    });

    testWidgets('a focused row that moves keeps focus', (tester) async {
      await showPaged(tester, ['a', 'b', 'c']);
      await tabTo(tester, row('b'));

      await change(tester, ['b', 'a', 'c']);

      expect(focusIn(row('b')), isTrue);
    });
  });
}
