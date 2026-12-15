import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:game_collection/src/people/user_collection_screen.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_collection_remote.dart';

Widget _app(Widget home, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
  supportedLocales: GameCollectionLocalizations.supportedLocales,
  home: home,
);

/// Pins another person's whole collection (#540): its title, the medium
/// filter and paging with *Show more*.
void main() {
  late FakeUserCollectionRemote remote;

  UserCollectionScreen screen({String? name = 'Ada'}) => UserCollectionScreen(
    remote: remote,
    userId: 'user-9',
    personName: name,
  );

  Future<void> pumpScreen(
    WidgetTester tester, {
    String? name = 'Ada',
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(_app(screen(name: name), theme: theme));
    await tester.pumpAndSettle();
  }

  setUp(() {
    remote = FakeUserCollectionRemote(
      (request) => userPage([
        for (var i = 1; i <= 3; i++) userEntry('${request.medium?.name}$i'),
      ]),
    );
  });

  testWidgets('screen title names the person', (tester) async {
    await pumpScreen(tester);

    expect(find.text("Ada's collection"), findsOneWidget);
    expect(find.byType(UserCollectionRow), findsNWidgets(3));
  });

  testWidgets('screen title says Their collection with no name', (
    tester,
  ) async {
    await pumpScreen(tester, name: null);

    expect(find.text('Their collection'), findsOneWidget);
  });

  testWidgets('another remote starts over, and the one before is not asked '
      'again', (tester) async {
    await pumpScreen(tester);
    expect(find.text('Game null1'), findsOneWidget);

    final next = FakeUserCollectionRemote(
      (_) => userPage([userEntry('new', title: 'New game')]),
    );
    await tester.pumpWidget(
      _app(
        UserCollectionScreen(remote: next, userId: 'user-9', personName: 'Ada'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('New game'), findsOneWidget);
    expect(find.text('Game null1'), findsNothing);
    expect(next.requests, hasLength(1));
    expect(remote.requests, hasLength(1));
  });

  testWidgets('screen filters by medium', (tester) async {
    await pumpScreen(tester);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Physical'), findsOneWidget);
    expect(find.text('Digital'), findsOneWidget);

    await tester.tap(
      find.byKey(UserCollectionScreen.mediumKey(GameMedium.digital)),
    );
    await tester.pumpAndSettle();

    expect(remote.requests.last.medium, GameMedium.digital);
    expect(remote.requests.last.page, 1);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(UserCollectionScreen.mediumKey(GameMedium.digital)),
          )
          .selected,
      isTrue,
    );

    await tester.tap(find.byKey(UserCollectionScreen.allKey));
    await tester.pumpAndSettle();
    expect(remote.requests.last.medium, isNull);
  });

  testWidgets('screen pages with Show more and keeps the rows when a page '
      'fails', (tester) async {
    remote.respond = (request) => request.page == 1
        ? userPage(
            [for (var i = 1; i <= 20; i++) userEntry('p1-$i')],
            total: 21,
          )
        : throw const GameCollectionRemoteTransientException('down');
    useViewSize(tester, const Size(800, 20000));
    await pumpScreen(tester);

    expect(find.byType(UserCollectionRow), findsNWidgets(20));
    await tester.tap(find.byKey(UserCollectionScreen.showMoreKey));
    await tester.pumpAndSettle();

    expect(remote.requests.last.page, 2);
    expect(find.byType(UserCollectionRow), findsNWidgets(20));
    expect(find.text("Couldn't load more games."), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(UserCollectionScreen.showMoreKey),
        matching: find.text('Try again'),
      ),
      findsOneWidget,
    );

    remote.respond = (_) => userPage(
      [userEntry('p2-1')],
      total: 21,
      page: 2,
    );
    await tester.tap(find.byKey(UserCollectionScreen.showMoreKey));
    await tester.pumpAndSettle();

    expect(find.byType(UserCollectionRow), findsNWidgets(21));
    expect(find.byKey(UserCollectionScreen.showMoreKey), findsNothing);
    expect(find.text("Couldn't load more games."), findsNothing);
  });

  testWidgets('screen failed first page offers retry, not empty', (
    tester,
  ) async {
    remote.respond = (_) =>
        throw const GameCollectionRemoteTransientException('down');
    await pumpScreen(tester);

    expect(find.text("Couldn't load their collection."), findsOneWidget);
    expect(find.text('Nothing to show'), findsNothing);

    remote.respond = (_) => userPage(const []);
    await tester.tap(find.byKey(UserCollectionScreen.retryKey));
    await tester.pumpAndSettle();

    expect(find.byKey(UserCollectionScreen.emptyKey), findsOneWidget);
  });

  testWidgets('a retry of the first page by keyboard hands focus to the '
      'title and keeps it through the read', (tester) async {
    remote.respond = (_) =>
        throw const GameCollectionRemoteTransientException('down');
    await pumpScreen(tester);
    expect(find.byKey(UserCollectionScreen.errorKey), findsOneWidget);

    final retry = find.descendant(
      of: find.byKey(UserCollectionScreen.retryKey),
      matching: find.byType(Text),
    );
    Focus.of(tester.element(retry)).requestFocus();
    await tester.pump();
    expect(Focus.of(tester.element(retry)).hasPrimaryFocus, isTrue);

    final answer = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (_) => answer.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(UserCollectionScreen.retryKey), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      UserCollectionScreen.titleFocusLabel,
    );

    answer.complete(userPage(const []));
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      UserCollectionScreen.titleFocusLabel,
    );
  });

  testWidgets('Show more keeps its focus through the read and the failure', (
    tester,
  ) async {
    final next = Completer<PaginatedResult<GameCollectionWithSummary>>();
    remote.respond = (request) => request.page == 1
        ? userPage(
            [for (var i = 1; i <= 20; i++) userEntry('p1-$i')],
            total: 40,
          )
        : next.future;
    useViewSize(tester, const Size(800, 20000));
    await pumpScreen(tester);

    final label = find.descendant(
      of: find.byKey(UserCollectionScreen.showMoreKey),
      matching: find.byType(Text),
    );
    final focus = Focus.of(tester.element(label))..requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text('Loading more…'), findsOneWidget);
    expect(focus.hasPrimaryFocus, isTrue);

    next.completeError(const GameCollectionRemoteTransientException('down'));
    await tester.pumpAndSettle();

    expect(find.text("Couldn't load more games."), findsOneWidget);
    expect(focus.hasPrimaryFocus, isTrue);
  });

  testWidgets('the failed next page is told in the page footer, not the list', (
    tester,
  ) async {
    remote.respond = (request) => request.page == 1
        ? userPage(
            [for (var i = 1; i <= 20; i++) userEntry('p1-$i')],
            total: 40,
          )
        : throw const GameCollectionRemoteTransientException('down');
    useViewSize(tester, const Size(800, 20000));
    await pumpScreen(tester);
    await tester.tap(find.byKey(UserCollectionScreen.showMoreKey));
    await tester.pumpAndSettle();

    final banner = find.byKey(UserCollectionScreen.moreFailedKey);
    expect(banner, findsOneWidget);
    expect(
      find.descendant(of: find.byType(CustomScrollView), matching: banner),
      findsNothing,
    );
  });

  testWidgets('nothing to show after a filter is the announced empty state', (
    tester,
  ) async {
    await pumpScreen(tester);
    remote.respond = (_) => userPage(const []);

    await tester.tap(
      find.byKey(UserCollectionScreen.mediumKey(GameMedium.digital)),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget(find.byKey(UserCollectionScreen.emptyKey)),
      isA<BgeEmptyState>(),
    );
    expect(find.text('Nothing to show'), findsOneWidget);
  });

  group('accessibility audit', () {
    auditScreen(
      'loaded',
      pump: (tester, theme) => pumpScreen(tester, theme: theme),
      arrange: (tester) async {
        // The list is lazy, so a narrow, large-text view builds some.
        expect(find.byType(UserCollectionRow), findsWidgets);
      },
    );

    auditScreen(
      'loading',
      pump: (tester, theme) async {
        final never = Completer<PaginatedResult<GameCollectionWithSummary>>();
        remote.respond = (_) => never.future;
        await tester.pumpWidget(_app(screen(), theme: theme));
      },
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byType(UserCollectionRow), findsNothing);
      },
    );

    auditScreen(
      'failed',
      pump: (tester, theme) async {
        remote.respond = (_) =>
            throw const GameCollectionRemoteTransientException('down');
        await pumpScreen(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byKey(UserCollectionScreen.retryKey), findsOneWidget);
      },
    );

    auditScreen(
      'empty',
      pump: (tester, theme) async {
        remote.respond = (_) => userPage(const []);
        await pumpScreen(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byKey(UserCollectionScreen.emptyKey), findsOneWidget);
      },
    );

    auditScreen(
      'more to show',
      pump: (tester, theme) async {
        remote.respond = (_) => userPage(
          [for (var i = 1; i <= 20; i++) userEntry('$i')],
          total: 40,
        );
        await pumpScreen(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byType(UserCollectionRow), findsWidgets);
      },
    );
  });
}
