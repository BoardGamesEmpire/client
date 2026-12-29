import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_stats.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_collection_remote.dart';

const _counts = CollectionCounts(games: 42, expansions: 17);
const _none = CollectionCounts(games: 0, expansions: 0);

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
  supportedLocales: GameCollectionLocalizations.supportedLocales,
  home: BgePage(child: child),
);

/// Pins the Stats section of another person's profile (#1507): their counts,
/// nothing where there are none to see, and a failed read that says so.
void main() {
  late FakeUserCollectionRemote remote;

  setUp(() {
    remote = FakeUserCollectionRemote((_) => userPage(const []))
      ..respondStats = () => _counts;
  });

  Widget section({FakeUserCollectionRemote? on, String userId = 'user-9'}) =>
      UserCollectionStats(remote: on ?? remote, userId: userId);

  Future<void> open(WidgetTester tester, {ThemeData? theme}) async {
    await tester.pumpWidget(_app(section(), theme: theme));
    await tester.pumpAndSettle();
  }

  Never offline() => throw const GameCollectionRemoteTransientException('down');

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

  Future<void> openBetween(WidgetTester tester) async {
    await tester.pumpWidget(between());
    await tester.pumpAndSettle();
  }

  Finder retryText() => find.descendant(
    of: find.byKey(UserCollectionStats.retryKey),
    matching: find.byType(Text),
  );

  bool focused(WidgetTester tester, String text) =>
      Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

  testWidgets('a level-2 heading over the count', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    expect(remote.statsRequests, ['user-9']);
    headingNode(tester, 'Stats', level: 2);
    expect(
      find.descendant(
        of: find.byKey(UserCollectionStats.countKey),
        matching: find.text('42 games, 17 expansions'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('with no expansions, only the games', (tester) async {
    remote.respondStats = () => const CollectionCounts(games: 1, expansions: 0);

    await open(tester);

    expect(find.text('1 game'), findsOneWidget);
  });

  testWidgets('zero draws nothing, heading included', (tester) async {
    remote.respondStats = () => _none;

    await open(tester);

    expect(tester.getSize(find.byType(UserCollectionStats)).height, 0);
    expect(find.text('Stats'), findsNothing);
  });

  testWidgets('draws nothing until the first answer', (tester) async {
    final answer = Completer<CollectionCounts>();
    remote.respondStats = () => answer.future;

    await tester.pumpWidget(_app(section()));
    await tester.pump();

    expect(tester.getSize(find.byType(UserCollectionStats)).height, 0);
    expect(find.byType(BgeLoadingState), findsNothing);

    answer.complete(_counts);
    await tester.pumpAndSettle();
    expect(find.byKey(UserCollectionStats.countKey), findsOneWidget);
  });

  testWidgets('a failed read says so, and Try again reads afresh', (
    tester,
  ) async {
    remote.respondStats = offline;
    await open(tester);

    expect(find.text("Couldn't load their stats."), findsOneWidget);
    expect(find.text('Stats'), findsOneWidget);

    Focus.of(tester.element(retryText())).requestFocus();
    await tester.pump();
    final answer = Completer<CollectionCounts>();
    remote.respondStats = () => answer.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(remote.statsRequests, hasLength(2));
    expect(find.byKey(UserCollectionStats.retryKey), findsNothing);
    expect(find.text('Stats'), findsOneWidget);
    expect(find.byType(BgeLoadingState), findsOneWidget);
    // The heading has the focus the retry gave up.
    expect(
      Focus.of(tester.element(find.text('Stats'))).hasPrimaryFocus,
      isTrue,
    );

    answer.complete(_counts);
    await tester.pumpAndSettle();
    expect(find.byKey(UserCollectionStats.countKey), findsOneWidget);
    expect(find.byType(BgeLoadingState), findsNothing);
    expect(
      Focus.of(tester.element(find.text('Stats'))).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets('a retry that answers zero leaves focus at the section', (
    tester,
  ) async {
    remote.respondStats = offline;
    await openBetween(tester);

    // The top of the page had focus first, as where the framework would give
    // it back to.
    Focus.of(tester.element(find.text('Top'))).requestFocus();
    await tester.pump();
    Focus.of(tester.element(retryText())).requestFocus();
    await tester.pump();
    expect(focused(tester, 'Try again'), isTrue);

    remote.respondStats = () => _none;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Stats'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    expect(focused(tester, 'After'), isTrue);
  });

  testWidgets('another remote is read afresh, and an older answer is '
      'dropped', (tester) async {
    final old = Completer<CollectionCounts>();
    remote.respondStats = () => old.future;
    await tester.pumpWidget(_app(section()));
    await tester.pump();

    final next = FakeUserCollectionRemote((_) => userPage(const []))
      ..respondStats = () => const CollectionCounts(games: 3, expansions: 0);
    await tester.pumpWidget(_app(section(on: next)));
    await tester.pumpAndSettle();
    old.complete(_counts);
    await tester.pumpAndSettle();

    expect(find.text('3 games'), findsOneWidget);
    expect(find.text('42 games, 17 expansions'), findsNothing);
    expect(next.statsRequests, ['user-9']);
    expect(remote.statsRequests, ['user-9']);
    expect(tester.takeException(), isNull);
  });

  for (final name in ['Try again', 'Stats']) {
    testWidgets('another remote read while "$name" has focus leaves it at the '
        'section', (tester) async {
      remote.respondStats = offline;
      await openBetween(tester);

      // The top of the page had focus first, as where the framework would
      // give it back to.
      Focus.of(tester.element(find.text('Top'))).requestFocus();
      await tester.pump();
      Focus.of(tester.element(find.text(name))).requestFocus();
      await tester.pump();
      expect(focused(tester, name), isTrue);

      final answer = Completer<CollectionCounts>();
      final next = FakeUserCollectionRemote((_) => userPage(const []))
        ..respondStats = () => answer.future;
      await tester.pumpWidget(between(on: next));
      await tester.pumpAndSettle();

      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'UserCollectionStats section',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused(tester, 'After'), isTrue);
    });
  }

  testWidgets('another user is read afresh', (tester) async {
    await open(tester);

    await tester.pumpWidget(_app(section(userId: 'user-8')));
    await tester.pumpAndSettle();

    expect(remote.statsRequests, ['user-9', 'user-8']);
  });

  testWidgets('fits at 320dp and 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    remote.respondStats = () =>
        const CollectionCounts(games: 123456, expansions: 654321);

    await open(tester);

    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    auditScreen(
      'shown',
      pump: (tester, theme) => open(tester, theme: theme),
      arrange: (tester) async {
        expect(find.byKey(UserCollectionStats.countKey), findsOneWidget);
      },
    );

    auditScreen(
      'retrying',
      pump: (tester, theme) async {
        remote.respondStats = offline;
        await open(tester, theme: theme);
      },
      settle: false,
      arrange: (tester) async {
        final answer = Completer<CollectionCounts>();
        remote.respondStats = () => answer.future;
        await tester.tap(find.byKey(UserCollectionStats.retryKey));
        await tester.pump();
        await tester.pump();
        expect(find.byType(BgeLoadingState), findsOneWidget);
      },
    );

    auditScreen(
      'failed',
      pump: (tester, theme) async {
        remote.respondStats = offline;
        await open(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(find.byKey(UserCollectionStats.retryKey), findsOneWidget);
      },
    );
  });
}
