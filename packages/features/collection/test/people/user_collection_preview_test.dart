import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_preview.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_collection_remote.dart';

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
  supportedLocales: GameCollectionLocalizations.supportedLocales,
  home: BgePage(child: child),
);

/// Pins the preview on another person's profile (#540): the first five
/// entries, *See all* only when there are more, empty and failed told apart.
void main() {
  late FakeUserCollectionRemote remote;
  var seeAll = 0;

  setUp(() {
    seeAll = 0;
    remote = FakeUserCollectionRemote((_) => userPage(const []));
  });

  Future<void> pumpPreview(WidgetTester tester, {ThemeData? theme}) async {
    await tester.pumpWidget(
      _app(
        UserCollectionPreview(
          remote: remote,
          userId: 'user-9',
          onSeeAll: () => seeAll++,
        ),
        theme: theme,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('preview shows at most five rows and See all when there are '
      'more', (tester) async {
    remote.respond = (_) => userPage(
      [for (var i = 1; i <= 5; i++) userEntry('$i')],
      total: 7,
      limit: 5,
    );

    await pumpPreview(tester);

    expect(remote.requests.single, (
      userId: 'user-9',
      page: 1,
      limit: UserCollectionPreview.previewCount,
      medium: null,
      favorite: null,
    ));
    expect(find.text('Game collection'), findsOneWidget);
    expect(find.byType(UserCollectionRow), findsNWidgets(5));

    await tester.tap(find.byKey(UserCollectionPreview.seeAllKey));
    expect(seeAll, 1);
  });

  testWidgets('preview offers no See all for five or fewer', (tester) async {
    remote.respond = (_) => userPage(
      [for (var i = 1; i <= 5; i++) userEntry('$i')],
      limit: 5,
    );

    await pumpPreview(tester);

    expect(find.byType(UserCollectionRow), findsNWidgets(5));
    expect(find.byKey(UserCollectionPreview.seeAllKey), findsNothing);
  });

  // The page's total counts entries, expansions included: the stats above
  // say how many games there are (#1507).
  testWidgets('says no number of its own (#1507)', (tester) async {
    remote.respond = (_) => userPage(
      [for (var i = 1; i <= 5; i++) userEntry('$i')],
      total: 12,
      limit: 5,
    );

    await pumpPreview(tester);

    expect(find.textContaining(RegExp(r'\d+ games?')), findsNothing);
    expect(find.byKey(UserCollectionPreview.seeAllKey), findsOneWidget);
  });

  testWidgets('another remote is read afresh, and the one before is not '
      'asked again', (tester) async {
    remote.respond = (_) => userPage([userEntry('old', title: 'Old game')]);
    await pumpPreview(tester);
    expect(find.text('Old game'), findsOneWidget);

    final next = FakeUserCollectionRemote(
      (_) => userPage([userEntry('new', title: 'New game')]),
    );
    await tester.pumpWidget(
      _app(
        UserCollectionPreview(
          remote: next,
          userId: 'user-9',
          onSeeAll: () => seeAll++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('New game'), findsOneWidget);
    expect(find.text('Old game'), findsNothing);
    expect(next.requests, hasLength(1));
    expect(remote.requests, hasLength(1));
  });

  testWidgets('preview with no rows says nothing to show', (tester) async {
    await pumpPreview(tester);

    expect(find.byKey(UserCollectionPreview.emptyKey), findsOneWidget);
    expect(find.text('Nothing to show'), findsOneWidget);
    expect(find.text("Couldn't load their collection."), findsNothing);
    expect(find.byKey(UserCollectionPreview.seeAllKey), findsNothing);
  });

  testWidgets('preview transient failure offers retry', (tester) async {
    remote.respond = (_) =>
        throw const GameCollectionRemoteTransientException('down');

    await pumpPreview(tester);

    expect(find.text("Couldn't load their collection."), findsOneWidget);
    expect(find.text('Nothing to show'), findsNothing);
    expect(remote.requests, hasLength(1));

    remote.respond = (_) => userPage([userEntry('1')], limit: 5);
    await tester.tap(find.byKey(UserCollectionPreview.retryKey));
    await tester.pumpAndSettle();

    expect(remote.requests, hasLength(2));
    expect(find.byType(UserCollectionRow), findsOneWidget);
    expect(find.text("Couldn't load their collection."), findsNothing);
  });

  testWidgets('a retry by keyboard hands focus to the heading and keeps it '
      'through the read', (tester) async {
    remote.respond = (_) =>
        throw const GameCollectionRemoteTransientException('down');
    await pumpPreview(tester);

    final retry = find.descendant(
      of: find.byKey(UserCollectionPreview.retryKey),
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

    // The retry went with the read, and focus did not go with it.
    expect(find.byKey(UserCollectionPreview.retryKey), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      UserCollectionPreview.headingFocusLabel,
    );

    answer.complete(userPage([userEntry('1')], limit: 5));
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      UserCollectionPreview.headingFocusLabel,
    );
  });

  testWidgets('the heading is a level 2 header', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpPreview(tester);

    headingNode(tester, 'Game collection', level: 2);
    handle.dispose();
  });
}
