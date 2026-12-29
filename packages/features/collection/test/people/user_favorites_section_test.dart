import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:game_collection/src/people/user_favorites_section.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_collection_remote.dart';

const _failedCopy = "Couldn't load their favorites.";
const _moreFailedCopy = "Couldn't load more games.";

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
  supportedLocales: GameCollectionLocalizations.supportedLocales,
  home: BgePage(child: child),
);

/// Favorites `Game <id>`, one for each of [ids], with more after them for
/// [hasMore].
PaginatedResult<GameCollectionWithSummary> _favorites(
  List<String> ids, {
  bool hasMore = false,
}) => userPage([
  for (final id in ids) userEntry(id, favorite: true),
], hasMore: hasMore);

/// Pins the Favorites section of another person's profile (#1546): five
/// games, more in place, nothing where there are none to see, and a failed
/// read that says so.
void main() {
  const five = ['1', '2', '3', '4', '5'];

  late FakeUserCollectionRemote remote;

  setUp(() => remote = FakeUserCollectionRemote((_) => _favorites(five)));

  Widget section({FakeUserCollectionRemote? on, String userId = 'user-9'}) =>
      UserFavoritesSection(remote: on ?? remote, userId: userId);

  Future<void> open(WidgetTester tester, {ThemeData? theme}) async {
    await tester.pumpWidget(_app(section(), theme: theme));
    await tester.pumpAndSettle();
  }

  Never offline() => throw const GameCollectionRemoteTransientException('down');

  /// Five on the first page, and [next] for any after it.
  void answerMore(
    FutureOr<PaginatedResult<GameCollectionWithSummary>> Function() next,
  ) =>
      remote.respond = (request) =>
          request.page == 1 ? _favorites(five, hasMore: true) : next();

  /// The section below two controls and above one, so that Tab has somewhere
  /// to come from and go to.
  Widget between({FakeUserCollectionRemote? on}) => _app(
    Column(
      children: [
        TextButton(onPressed: () {}, child: const Text('Top')),
        TextButton(onPressed: () {}, child: const Text('Before')),
        section(on: on),
        TextButton(onPressed: () {}, child: const Text('After')),
      ],
    ),
  );

  bool focused(WidgetTester tester, String text) =>
      Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

  Future<void> focus(WidgetTester tester, String text) async {
    Focus.of(tester.element(find.text(text))).requestFocus();
    await tester.pump();
    expect(focused(tester, text), isTrue);
  }

  /// Opens the section between the other controls and focuses [text] in it.
  /// The top of the page has had focus first, as that is where the framework
  /// would give it back to.
  Future<void> openFocused(WidgetTester tester, String text) async {
    await tester.pumpWidget(between());
    await tester.pumpAndSettle();
    await focus(tester, 'Top');
    await focus(tester, text);
  }

  /// Enter on the focused control.
  Future<void> press(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  Future<void> expectTabGoesPast(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused(tester, 'After'), isTrue);
  }

  List<String> shown(WidgetTester tester) => [
    for (final row in tester.widgetList<UserCollectionRow>(
      find.byType(UserCollectionRow),
    ))
      row.item.summary.game.title,
  ];

  testWidgets('a level-2 heading over five of their favorites', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    expect(remote.requests, [
      (userId: 'user-9', page: 1, limit: 5, medium: null, favorite: true),
    ]);
    headingNode(tester, 'Favorites', level: 2);
    expect(shown(tester), ['Game 1', 'Game 2', 'Game 3', 'Game 4', 'Game 5']);
    expect(find.byKey(UserFavoritesSection.showMoreKey), findsNothing);
    handle.dispose();
  });

  testWidgets('none draws nothing, heading included', (tester) async {
    remote.respond = (_) => _favorites(const []);

    await open(tester);

    expect(tester.getSize(find.byType(UserFavoritesSection)).height, 0);
    expect(find.text('Favorites'), findsNothing);
  });

  testWidgets('a page with none and more to come offers Show more', (
    tester,
  ) async {
    remote.respond = (request) =>
        _favorites(const [], hasMore: request.page == 1);
    await openFocused(tester, 'Show more');

    // The next page has none either, and takes the whole section with it.
    await press(tester);

    expect(tester.getSize(find.byType(UserFavoritesSection)).height, 0);
    await expectTabGoesPast(tester);
  });

  testWidgets('draws nothing until the first answer', (tester) async {
    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (_) => answer.future;

    await tester.pumpWidget(_app(section()));
    await tester.pump();

    expect(tester.getSize(find.byType(UserFavoritesSection)).height, 0);
    expect(find.byType(BgeLoadingState), findsNothing);

    answer.complete(_favorites(five));
    await tester.pumpAndSettle();
    expect(find.byKey(UserFavoritesSection.headingKey), findsOneWidget);
  });

  testWidgets('a failed read says so, and Try again reads afresh', (
    tester,
  ) async {
    remote.respond = (_) => offline();
    await openFocused(tester, 'Try again');
    expect(find.text(_failedCopy), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);

    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (_) => answer.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(remote.requests, hasLength(2));
    expect(remote.requests.last.favorite, isTrue);
    expect(find.byKey(UserFavoritesSection.retryKey), findsNothing);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    // The heading has the focus the retry gave up.
    expect(focused(tester, 'Favorites'), isTrue);

    answer.complete(_favorites(five));
    await tester.pumpAndSettle();
    expect(shown(tester), hasLength(5));
    expect(find.byType(BgeLoadingState), findsNothing);
    expect(focused(tester, 'Favorites'), isTrue);
  });

  testWidgets('a retry that answers none leaves focus at the section', (
    tester,
  ) async {
    remote.respond = (_) => offline();
    await openFocused(tester, 'Try again');

    remote.respond = (_) => _favorites(const []);
    await press(tester);
    expect(find.text('Favorites'), findsNothing);

    await expectTabGoesPast(tester);
  });

  testWidgets('Show more adds the next page in place, and a repeated row '
      'shows once', (tester) async {
    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    answerMore(() => answer.future);
    await openFocused(tester, 'Show more');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    // The button keeps its place, and its focus, while the page is read.
    expect(shown(tester), hasLength(5));
    expect(focused(tester, 'Loading more…'), isTrue);
    expect(remote.requests.last, (
      userId: 'user-9',
      page: 2,
      limit: 5,
      medium: null,
      favorite: true,
    ));

    answer.complete(_favorites(['5', '6'], hasMore: true));
    await tester.pumpAndSettle();

    expect(shown(tester), [
      'Game 1',
      'Game 2',
      'Game 3',
      'Game 4',
      'Game 5',
      'Game 6',
    ]);
    expect(focused(tester, 'Show more'), isTrue);
  });

  testWidgets('a failed page keeps the rows and offers Try again', (
    tester,
  ) async {
    answerMore(offline);
    await openFocused(tester, 'Show more');

    await press(tester);

    expect(shown(tester), hasLength(5));
    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(find.text(_failedCopy), findsNothing);
    expect(focused(tester, 'Try again'), isTrue);

    answerMore(() => _favorites(['6']));
    await press(tester);

    expect(remote.requests.last.page, 2);
    expect(shown(tester), hasLength(6));
    expect(find.text(_moreFailedCopy), findsNothing);
  });

  testWidgets('the last page takes Show more away, and focus goes to the '
      'heading', (tester) async {
    answerMore(() => _favorites(['6']));
    await openFocused(tester, 'Show more');

    await press(tester);

    expect(find.byKey(UserFavoritesSection.showMoreKey), findsNothing);
    expect(focused(tester, 'Favorites'), isTrue);
  });

  testWidgets('focus that has left Show more stays where it is', (
    tester,
  ) async {
    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    answerMore(() => answer.future);
    await openFocused(tester, 'Show more');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await focus(tester, 'After');

    answer.complete(_favorites(['6']));
    await tester.pumpAndSettle();

    expect(find.byKey(UserFavoritesSection.showMoreKey), findsNothing);
    expect(focused(tester, 'After'), isTrue);
  });

  testWidgets('another remote is read afresh, and an older answer is '
      'dropped', (tester) async {
    final old = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (_) => old.future;
    await tester.pumpWidget(_app(section()));
    await tester.pump();

    final next = FakeUserCollectionRemote((_) => _favorites(['9']));
    await tester.pumpWidget(_app(section(on: next)));
    await tester.pumpAndSettle();
    old.complete(_favorites(five));
    await tester.pumpAndSettle();

    expect(shown(tester), ['Game 9']);
    expect(next.requests, hasLength(1));
    expect(remote.requests, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  for (final (name, failing) in [
    ('Try again', true),
    ('Favorites', true),
    ('Show more', false),
  ]) {
    testWidgets('another remote read while "$name" has focus leaves it at the '
        'section', (tester) async {
      if (failing) {
        remote.respond = (_) => offline();
      } else {
        answerMore(offline);
      }
      await openFocused(tester, name);

      final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
      final next = FakeUserCollectionRemote((_) => answer.future);
      await tester.pumpWidget(between(on: next));
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(UserFavoritesSection)).height, 0);
      await expectTabGoesPast(tester);
    });
  }

  testWidgets('another user, while a retry is out, is a first read again', (
    tester,
  ) async {
    remote.respond = (_) => offline();
    await open(tester);
    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (_) => answer.future;
    await tester.tap(find.byKey(UserFavoritesSection.retryKey));
    await tester.pump();
    await tester.pump();
    expect(find.byType(BgeLoadingState), findsOneWidget);

    await tester.pumpWidget(_app(section(userId: 'user-8')));
    await tester.pump();

    expect(remote.requests.last.userId, 'user-8');
    expect(tester.getSize(find.byType(UserFavoritesSection)).height, 0);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    remote.respond = (request) => request.page == 1
        ? userPage([
            for (final id in five)
              userEntry(
                id,
                title: 'A very long title for a game that wraps',
                favorite: true,
              ),
          ], hasMore: true)
        : offline();
    await tester.pumpWidget(between());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(UserFavoritesSection.showMoreKey));
    await tester.tap(find.byKey(UserFavoritesSection.showMoreKey));
    await tester.pumpAndSettle();

    expect(find.text(_moreFailedCopy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    auditScreen(
      'shown',
      pump: (tester, theme) {
        answerMore(offline);
        return open(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byKey(UserFavoritesSection.headingKey), findsOneWidget);
      },
    );

    auditScreen(
      'retrying',
      pump: (tester, theme) async {
        remote.respond = (_) => offline();
        await open(tester, theme: theme);
      },
      settle: false,
      arrange: (tester) async {
        final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
        remote.respond = (_) => answer.future;
        await tester.tap(find.byKey(UserFavoritesSection.retryKey));
        await tester.pump();
        await tester.pump();
        expect(find.byType(BgeLoadingState), findsOneWidget);
      },
    );

    auditScreen(
      'failed',
      pump: (tester, theme) async {
        remote.respond = (_) => offline();
        await open(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byKey(UserFavoritesSection.retryKey), findsOneWidget);
      },
    );

    auditScreen(
      'a failed page',
      pump: (tester, theme) async {
        answerMore(offline);
        await open(tester, theme: theme);
      },
      arrange: (tester) async {
        final more = find.byKey(UserFavoritesSection.showMoreKey);
        await tester.ensureVisible(more);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.text(_moreFailedCopy), findsOneWidget);
      },
    );
  });
}
