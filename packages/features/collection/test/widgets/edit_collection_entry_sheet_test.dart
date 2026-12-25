import 'dart:async';

import 'package:bge_test_support/analytics.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/list_items.dart';

class _MockGameCollectionRepository extends Mock
    implements GameCollectionRepository {}

class _MockSyncOperationSender extends Mock implements SyncOperationSender {}

class _MockLogger extends Mock implements BgeLogger {}

const _updateOp = UpdateCollectionOperation(
  collectionId: 'gc_1',
  comment: 'better',
);

const _openKey = Key('test.open_sheet');
const _failedTitle = "Couldn't save your changes";

const _hidden =
    'Your privacy settings hide your collection from friends, friends of '
    'friends and your extended network. Until you change that, only '
    'Everyone shows this entry to anyone besides your households and this '
    "server's staff.";

void main() {
  late _MockGameCollectionRepository repository;
  late _MockSyncOperationSender sender;
  late StreamController<GameCollectionListItem?> watch;
  late CollectionEntryBloc bloc;

  setUpAll(() {
    registerFallbackValue(_updateOp);
    registerFallbackValue(<ClearableEntryField>{});
    registerFallbackValue(StackTrace.empty);
  });

  setUp(() {
    repository = _MockGameCollectionRepository();
    sender = _MockSyncOperationSender();
    watch = StreamController<GameCollectionListItem?>();
    addTearDown(watch.close);
    when(() => repository.watchCollectionListItem('gc_1'))
        .thenAnswer((_) => watch.stream);
    when(() => repository.watchCopies('gc_1'))
        .thenAnswer((_) => const Stream.empty());
    when(() => sender.deliver(any(), any()))
        .thenAnswer((_) async => const SyncDelivered());
    when(
      () => repository.updateCollectionEntry(
        id: any(named: 'id'),
        rating: any(named: 'rating'),
        playAgain: any(named: 'playAgain'),
        favorite: any(named: 'favorite'),
        comment: any(named: 'comment'),
        reach: any(named: 'reach'),
        clear: any(named: 'clear'),
      ),
    ).thenAnswer(
      (_) async => (
        entry: listItem('gc_1').entry,
        syncQueueId: 'sq_1',
        operation: _updateOp,
      ),
    );
  });

  /// The entry the sheet starts from: rating 7, comment 'ok', favorite off,
  /// play again on. [rating] and [comment] can be unset.
  GameCollectionListItem row({
    int? rating = 7,
    String? comment = 'ok',
    Reach reach = Reach.unknown,
  }) {
    final base = listItem('gc_1');
    return GameCollectionListItem(
      entry: GameCollection(
        id: base.entry.id,
        userId: base.entry.userId,
        platformGameId: base.entry.platformGameId,
        medium: base.entry.medium,
        quantity: base.entry.quantity,
        rating: rating,
        comment: comment,
        playAgain: true,
        reach: reach,
        createdAt: base.entry.createdAt,
        updatedAt: base.entry.updatedAt,
      ),
      gameId: base.gameId,
      title: 'Wingspan',
      subtitle: base.subtitle,
      platformName: base.platformName,
      thumbnail: base.thumbnail,
    );
  }

  void verifyNoUpdate() => verifyNever(
    () => repository.updateCollectionEntry(
      id: any(named: 'id'),
      rating: any(named: 'rating'),
      playAgain: any(named: 'playAgain'),
      favorite: any(named: 'favorite'),
      comment: any(named: 'comment'),
      reach: any(named: 'reach'),
      clear: any(named: 'clear'),
    ),
  );

  /// A screen with a button that opens the sheet, over a bloc whose row is
  /// already in.
  ///
  /// With [nested], that screen is on a navigator nested in the root one,
  /// as a page under the navigation shell is (#414).
  Future<void> open(
    WidgetTester tester, {
    GameCollectionListItem? item,
    TextScaler textScaler = TextScaler.noScaling,
    bool reopen = false,
    bool nested = false,
    Stream<bool> Function()? watchFriendsSeeCollection,
    ValueListenable<bool>? offline,
  }) async {
    if (!reopen) {
      bloc = CollectionEntryBloc(
        repository: repository,
        sender: sender,
        entryId: 'gc_1',
        logger: _MockLogger(),
        analytics: noAnalytics,
      );
      addTearDown(bloc.close);
      watch.add(item ?? row());
      await tester.pump();
      await tester.pump();
    }
    final opener = Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: _openKey,
          onPressed: () => showEditCollectionEntrySheet(
            context,
            bloc: bloc,
            watchFriendsSeeCollection: watchFriendsSeeCollection,
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates:
            GameCollectionLocalizations.localizationsDelegates,
        supportedLocales: GameCollectionLocalizations.supportedLocales,
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: offline ?? ValueNotifier(false),
          builder: (context, offline, _) => BgeConnectivityScope(
            offline: offline,
            noticeShowing: offline,
            onlineOnlyReason: 'Needs a connection to the server',
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child!,
            ),
          ),
        ),
        home: nested
            ? Navigator(
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => opener),
              )
            : opener,
      ),
    );
    await tester.tap(find.byKey(_openKey));
    await tester.pumpAndSettle();
  }

  Future<void> tapInView(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, Key field, String label) async {
    await tapInView(tester, find.byKey(field));
    await tapInView(
      tester,
      find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text(label),
      ),
    );
  }

  Future<void> type(WidgetTester tester, Key field, String text) async {
    await tester.ensureVisible(find.byKey(field));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(field), text);
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) =>
      tapInView(tester, find.byKey(EditCollectionEntrySheet.submitKey));

  Finder within(Key key, Finder matching) =>
      find.descendant(of: find.byKey(key), matching: matching);

  Finder switchOf(Key key) =>
      find.descendant(of: find.byKey(key), matching: find.byType(Switch));

  /// The node a screen reader lands on for [label]: the one the labelled
  /// node is merged into, when it is.
  SemanticsNode nodeFor(String label) {
    var node = find.semantics.byLabel(label).evaluate().single;
    while (node.isMergedIntoParent) {
      node = node.parent!;
    }
    return node;
  }

  testWidgets("starts from the entry's values", (tester) async {
    await open(tester);

    expect(find.text('Edit Wingspan'), findsOneWidget);
    expect(
      within(EditCollectionEntrySheet.ratingKey, find.text('7 out of 10')),
      findsOneWidget,
    );
    expect(
      within(EditCollectionEntrySheet.commentKey, find.text('ok')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Switch>(switchOf(EditCollectionEntrySheet.favoriteKey))
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<Switch>(switchOf(EditCollectionEntrySheet.playAgainKey))
          .value,
      isTrue,
    );
  });

  // A screen reader says the route's name as the sheet opens. Material's
  // sheet left it empty on iOS and macOS (#762).
  testWidgets("the sheet's route is named by its heading", (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);

    expect(
      routeNameNode(tester, 'Edit Wingspan').flagsCollection.scopesRoute,
      isTrue,
    );
    semantics.dispose();
  }, variant: TargetPlatformVariant.all());

  testWidgets('"No rating" on a rated entry clears it', (tester) async {
    await open(tester);

    await pick(tester, EditCollectionEntrySheet.ratingKey, 'No rating');
    expect(
      within(EditCollectionEntrySheet.ratingKey, find.text('No rating')),
      findsOneWidget,
    );
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(
        id: 'gc_1',
        clear: {ClearableEntryField.rating},
      ),
    ).called(1);
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  testWidgets('a rating is cleared from the keyboard alone', (tester) async {
    await open(tester, item: row(rating: 1));
    Focus.of(
      tester.element(
        within(EditCollectionEntrySheet.ratingKey, find.byType(InkWell)),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();

    // The menu opens on the rating held; "No rating" is the choice above 1.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(
        id: 'gc_1',
        clear: {ClearableEntryField.rating},
      ),
    ).called(1);
  });

  testWidgets('a screen reader is offered "No rating" on a rated entry, '
      'unchosen', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await tapInView(tester, find.byKey(EditCollectionEntrySheet.ratingKey));

    expect(
      nodeFor('No rating'),
      isSemantics(hasTapAction: true, isSelected: false),
    );
    expect(nodeFor('7 out of 10'), isSemantics(isSelected: true));
    semantics.dispose();
  });

  testWidgets('a rating cleared and put back saves nothing', (tester) async {
    await open(tester);

    await pick(tester, EditCollectionEntrySheet.ratingKey, 'No rating');
    await pick(tester, EditCollectionEntrySheet.ratingKey, '7 out of 10');
    await submit(tester);

    verifyNoUpdate();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  testWidgets('an unrated entry starts at and offers "No rating"', (
    tester,
  ) async {
    await open(tester, item: row(rating: null));

    expect(
      within(EditCollectionEntrySheet.ratingKey, find.text('No rating')),
      findsOneWidget,
    );
    await tapInView(tester, find.byKey(EditCollectionEntrySheet.ratingKey));
    expect(
      find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text('No rating'),
      ),
      findsOneWidget,
    );
  });

  for (final (what, typed) in [
    ('an emptied comment', ''),
    ('a comment of only whitespace', '   '),
  ]) {
    testWidgets('$what clears it', (tester) async {
      await open(tester);

      await type(tester, EditCollectionEntrySheet.commentKey, typed);
      await submit(tester);

      verify(
        () => repository.updateCollectionEntry(
          id: 'gc_1',
          clear: {ClearableEntryField.comment},
        ),
      ).called(1);
      expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
    });
  }

  testWidgets('clearing what was never set saves nothing', (tester) async {
    await open(tester, item: row(rating: null, comment: null));

    await pick(tester, EditCollectionEntrySheet.ratingKey, 'No rating');
    await type(tester, EditCollectionEntrySheet.commentKey, '  ');
    await submit(tester);

    verifyNoUpdate();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  testWidgets('setting a rating and emptying the comment queues one change '
      'with both', (tester) async {
    await open(tester);

    await pick(tester, EditCollectionEntrySheet.ratingKey, '9 out of 10');
    await type(tester, EditCollectionEntrySheet.commentKey, '');
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(
        id: 'gc_1',
        rating: 9,
        clear: {ClearableEntryField.comment},
      ),
    ).called(1);
  });

  // Each copy is added and removed on its own (#1134).
  testWidgets('has no copies field', (tester) async {
    await open(tester);

    expect(find.text('Copies'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(EditCollectionEntrySheet.sheetKey),
        matching: find.byType(TextField),
      ),
      findsOne,
    );
  });

  testWidgets('save submits the whole form and closes on saved', (
    tester,
  ) async {
    await open(tester);

    await type(tester, EditCollectionEntrySheet.commentKey, 'better');
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(id: 'gc_1', comment: 'better'),
    ).called(1);
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  // #414: a page under the navigation shell is on a nested navigator. The
  // sheet goes on the root one, so its barrier covers the shell's bar too.
  testWidgets('opened from a nested navigator, it goes on the root one and '
      'still saves through the bloc it was given', (tester) async {
    await open(tester, nested: true);

    final sheet = tester.element(find.byKey(EditCollectionEntrySheet.sheetKey));
    final opener = tester.element(find.byKey(_openKey));
    expect(
      Navigator.of(sheet),
      same(Navigator.of(opener, rootNavigator: true)),
    );
    expect(Navigator.of(sheet), isNot(same(Navigator.of(opener))));

    await type(tester, EditCollectionEntrySheet.commentKey, 'better');
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(id: 'gc_1', comment: 'better'),
    ).called(1);
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
    expect(find.byKey(_openKey), findsOneWidget);
  });

  testWidgets('save with nothing changed calls no update and closes', (
    tester,
  ) async {
    await open(tester);

    await submit(tester);

    verifyNoUpdate();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  testWidgets('a failed save keeps the sheet open with the failure and the '
      'input', (tester) async {
    when(
      () => repository.updateCollectionEntry(
        id: any(named: 'id'),
        rating: any(named: 'rating'),
        playAgain: any(named: 'playAgain'),
        favorite: any(named: 'favorite'),
        comment: any(named: 'comment'),
        reach: any(named: 'reach'),
        clear: any(named: 'clear'),
      ),
    ).thenThrow(StateError('disposed'));
    await open(tester);

    await type(tester, EditCollectionEntrySheet.commentKey, 'better');
    await submit(tester);

    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsOneWidget);
    expect(find.text(_failedTitle), findsOneWidget);
    expect(
      within(EditCollectionEntrySheet.commentKey, find.text('better')),
      findsOneWidget,
    );

    // Editing retires the failure: it was about what was there before.
    await type(tester, EditCollectionEntrySheet.commentKey, 'better yet');
    expect(find.text(_failedTitle), findsNothing);
  });

  testWidgets('a sheet re-opened after a failed save does not open on the '
      'old failure', (tester) async {
    when(
      () => repository.updateCollectionEntry(
        id: any(named: 'id'),
        rating: any(named: 'rating'),
        playAgain: any(named: 'playAgain'),
        favorite: any(named: 'favorite'),
        comment: any(named: 'comment'),
        reach: any(named: 'reach'),
        clear: any(named: 'clear'),
      ),
    ).thenThrow(StateError('disposed'));
    await open(tester);
    await type(tester, EditCollectionEntrySheet.commentKey, 'better');
    await submit(tester);
    expect(find.text(_failedTitle), findsOneWidget);
    expect(bloc.state.action, CollectionEntryAction.saveFailed);

    // Dismiss it by tapping the barrier, then open it again.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
    expect(bloc.state.action, CollectionEntryAction.saveFailed);
    await tester.tap(find.byKey(_openKey));
    await tester.pumpAndSettle();

    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsOneWidget);
    expect(find.text(_failedTitle), findsNothing);
  });

  testWidgets('one save carries a changed rating, favorite and play again', (
    tester,
  ) async {
    await open(tester);

    await pick(tester, EditCollectionEntrySheet.ratingKey, '9 out of 10');
    await tapInView(tester, find.byKey(EditCollectionEntrySheet.favoriteKey));
    await tapInView(tester, find.byKey(EditCollectionEntrySheet.playAgainKey));
    await submit(tester);

    verify(
      () => repository.updateCollectionEntry(
        id: 'gc_1',
        rating: 9,
        favorite: true,
        playAgain: false,
      ),
    ).called(1);
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  // In-flight forms go read-only, never disabled (STYLE_GUIDE \u00a74): a switch
  // keeps its place in the focus order and its value, as the rating's
  // read-only dropdown does, and reads to assistive tech as that dropdown
  // does: enabled and read-only, with no tap to offer.
  testWidgets('a save held open leaves the switches read-only, not disabled, '
      'and a failed one frees them again', (tester) async {
    final semantics = tester.ensureSemantics();
    final held =
        Completer<
          ({
            GameCollection entry,
            String syncQueueId,
            UpdateCollectionOperation operation,
          })
        >();
    when(
      () => repository.updateCollectionEntry(
        id: any(named: 'id'),
        rating: any(named: 'rating'),
        playAgain: any(named: 'playAgain'),
        favorite: any(named: 'favorite'),
        comment: any(named: 'comment'),
        reach: any(named: 'reach'),
        clear: any(named: 'clear'),
      ),
    ).thenAnswer((_) => held.future);
    await open(tester);
    final l10n = GameCollectionLocalizations.of(
      tester.element(find.byKey(EditCollectionEntrySheet.sheetKey)),
    );
    bool favorite() => tester
        .widget<Switch>(switchOf(EditCollectionEntrySheet.favoriteKey))
        .value;
    // The tile's own focus, which a keyboard user lands on.
    final favoriteFocus = Focus.of(
      tester.element(
        within(EditCollectionEntrySheet.favoriteKey, find.text('Favorite')),
      ),
    );

    await tapInView(tester, find.byKey(EditCollectionEntrySheet.playAgainKey));
    await tester.ensureVisible(find.byKey(EditCollectionEntrySheet.submitKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(EditCollectionEntrySheet.submitKey));
    await tester.pump();
    await tester.pump();

    expect(bloc.state.action, CollectionEntryAction.saving);
    // The rating's read-only dropdown, which the switches follow.
    expect(
      find.semantics
          .byLabel(RegExp(RegExp.escape(l10n.addToCollectionRatingLabel)))
          .evaluate()
          .single,
      isSemantics(
        hasEnabledState: true,
        isEnabled: true,
        isReadOnly: true,
        isFocusable: true,
        hasFocusAction: true,
        hasTapAction: false,
      ),
    );
    for (final (label, on) in [
      (l10n.editCollectionFavorite, false),
      (l10n.editCollectionPlayAgain, false),
    ]) {
      expect(
        nodeFor(label),
        isSemantics(
          hasEnabledState: true,
          isEnabled: true,
          isReadOnly: true,
          isFocusable: true,
          hasFocusAction: true,
          hasToggledState: true,
          isToggled: on,
          hasTapAction: false,
        ),
        reason: label,
      );
    }
    expect(
      find.semantics.byLabel(l10n.editCollectionInProgress).evaluate().single,
      isSemantics(hasEnabledState: true, isEnabled: false),
    );

    // Neither a tap nor the keyboard toggles it, and it keeps the focus.
    await tester.tap(
      find.byKey(EditCollectionEntrySheet.favoriteKey),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(favorite(), isFalse);
    favoriteFocus.requestFocus();
    await tester.pump();
    expect(favoriteFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(favorite(), isFalse);
    expect(favoriteFocus.hasPrimaryFocus, isTrue);

    held.completeError(StateError('disposed'));
    await tester.pumpAndSettle();

    expect(find.text(_failedTitle), findsOneWidget);
    expect(favoriteFocus.hasPrimaryFocus, isTrue);
    expect(
      nodeFor(l10n.editCollectionFavorite),
      isSemantics(
        hasEnabledState: true,
        isEnabled: true,
        isReadOnly: false,
        hasTapAction: true,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(favorite(), isTrue);
    await tapInView(tester, find.byKey(EditCollectionEntrySheet.favoriteKey));
    expect(favorite(), isFalse);
    semantics.dispose();
  });

  testWidgets('a no-change save over an outcome nobody cleared still closes', (
    tester,
  ) async {
    await open(tester);
    await submit(tester);
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
    expect(bloc.state.action, CollectionEntryAction.saved);
    expect(bloc.state.changed, isFalse);

    await tester.tap(find.byKey(_openKey));
    await tester.pumpAndSettle();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsOneWidget);
    await submit(tester);

    verifyNoUpdate();
    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });

  testWidgets('the comment field stays above the keyboard', (tester) async {
    useViewSize(tester, const Size(400, 800));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await open(tester);

    final comment = find.byKey(EditCollectionEntrySheet.commentKey);
    await tester.showKeyboard(comment);
    await tester.pumpAndSettle();

    expect(tester.getRect(comment).bottom, lessThanOrEqualTo(800 - 300));
  });

  testWidgets('lays out at 320dp and 2x text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    await open(tester, textScaler: const TextScaler.linear(2));

    await pick(tester, EditCollectionEntrySheet.ratingKey, '10 out of 10');

    expect(tester.takeException(), isNull);
    expect(find.text('Edit Wingspan'), findsOneWidget);
    expect(find.text('10 out of 10'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(EditCollectionEntrySheet.playAgainKey),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('who can see it (#264)', () {
    const prefix = EditCollectionEntrySheet.reachKeyPrefix;

    Finder option(Reach reach) =>
        find.byKey(BgeReachOptions.optionKey(prefix, reach));

    final unchanged = find.byKey(BgeReachOptions.unchangedKey(prefix));

    /// The reach the sheet's one group holds, null for none.
    Reach? held(WidgetTester tester) => tester
        .widget<RadioGroup<Reach?>>(find.byType(RadioGroup<Reach?>))
        .groupValue;

    bool chosen(WidgetTester tester, Reach reach) => held(tester) == reach;

    // #1332: the privacy setting that hides the collection from friends.
    group('where friends are kept from the collection', () {
      final hidden = find.text(_hidden);

      late StreamController<bool> setting;

      setUp(() => setting = StreamController<bool>());
      // Not awaited: closing a stream nothing listened to never completes.
      tearDown(() => unawaited(setting.close()));

      Future<void> openWatching(WidgetTester tester) => open(
        tester,
        item: row(reach: Reach.friends),
        watchFriendsSeeCollection: () => setting.stream,
      );

      Future<void> tell(WidgetTester tester, {required bool sees}) async {
        setting.add(sees);
        await tester.pump();
        await tester.pump();
      }

      testWidgets('says so under the note', (tester) async {
        await openWatching(tester);
        await tell(tester, sees: false);

        expect(hidden, findsOneWidget);
        expect(
          tester.getTopLeft(hidden).dy,
          greaterThan(
            tester
                .getBottomLeft(
                  find.textContaining('Households you share your games with'),
                )
                .dy,
          ),
        );
      });

      testWidgets('says nothing where they see it, or before that is known', (
        tester,
      ) async {
        await openWatching(tester);
        expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsOneWidget);
        expect(hidden, findsNothing);

        await tell(tester, sees: true);
        expect(hidden, findsNothing);
      });

      testWidgets('says nothing where there is no way to know', (
        tester,
      ) async {
        await open(tester, item: row(reach: Reach.friends));

        expect(hidden, findsNothing);
      });

      testWidgets('says nothing offline, and says it again once back, with '
          'focus kept', (tester) async {
        final offline = ValueNotifier(false);
        addTearDown(offline.dispose);
        await open(
          tester,
          item: row(reach: Reach.friends),
          watchFriendsSeeCollection: () => setting.stream,
          offline: offline,
        );
        await tell(tester, sees: false);
        await tester.ensureVisible(option(Reach.friends));
        await tester.pumpAndSettle();
        final node = Focus.of(
          tester.element(
            find
                .descendant(
                  of: option(Reach.friends),
                  matching: find.byType(Text),
                )
                .first,
          ),
        )..requestFocus();
        await tester.pump();
        expect(hidden, findsOneWidget);

        offline.value = true;
        await tester.pumpAndSettle();
        expect(hidden, findsNothing);
        expect(node.hasPrimaryFocus, isTrue);

        offline.value = false;
        await tester.pumpAndSettle();
        expect(hidden, findsOneWidget);
        expect(node.hasPrimaryFocus, isTrue);
      });

      testWidgets('leaves the form as it was where the read fails', (
        tester,
      ) async {
        await openWatching(tester);
        setting.addError(StateError('unreachable'));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(hidden, findsNothing);
        expect(chosen(tester, Reach.friends), isTrue);
      });

      testWidgets('follows a change while open, keeping focus, unannounced', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await openWatching(tester);
        await tester.ensureVisible(option(Reach.friends));
        await tester.pumpAndSettle();
        final node = Focus.of(
          tester.element(
            find
                .descendant(
                  of: option(Reach.friends),
                  matching: find.byType(Text),
                )
                .first,
          ),
        )..requestFocus();
        await tester.pump();
        expect(node.hasPrimaryFocus, isTrue);

        await tell(tester, sees: false);
        expect(hidden, findsOneWidget);
        expect(node.hasPrimaryFocus, isTrue);
        expect(
          tester.getSemantics(hidden).flagsCollection.isLiveRegion,
          isFalse,
        );
        expect(tester.takeAnnouncements(), isEmpty);

        await tell(tester, sees: true);
        expect(hidden, findsNothing);
        expect(node.hasPrimaryFocus, isTrue);
        semantics.dispose();
      });

      testWidgets('stops listening as the sheet closes', (tester) async {
        await openWatching(tester);
        expect(setting.hasListener, isTrue);

        Navigator.of(
          tester.element(find.byKey(EditCollectionEntrySheet.sheetKey)),
        ).pop();
        await tester.pumpAndSettle();

        expect(setting.hasListener, isFalse);
      });
    });

    testWidgets('an entry that reaches friends opens on Friends, with no '
        'unchanged option', (tester) async {
      await open(tester, item: row(reach: Reach.friends));
      await tester.ensureVisible(option(Reach.friends));
      await tester.pumpAndSettle();

      expect(chosen(tester, Reach.friends), isTrue);
      expect(chosen(tester, Reach.private), isFalse);
      expect(unchanged, findsNothing);
    });

    testWidgets('picking Everyone saves reach: public', (tester) async {
      await open(tester, item: row(reach: Reach.friends));

      await tapInView(tester, option(Reach.public));
      await submit(tester);

      verify(
        () => repository.updateCollectionEntry(
          id: 'gc_1',
          reach: Reach.public,
        ),
      ).called(1);
      expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
    });

    testWidgets('picking the reach it has saves nothing', (tester) async {
      await open(tester, item: row(reach: Reach.friends));

      await tapInView(tester, option(Reach.public));
      await tapInView(tester, option(Reach.friends));
      await submit(tester);

      verifyNoUpdate();
    });

    // An entry cached before v27 is edited for its rating only, and its
    // reach stays unread.
    testWidgets('unknown reach saves rating without reach', (tester) async {
      await open(tester, item: row());
      await tester.ensureVisible(unchanged);
      await tester.pumpAndSettle();

      expect(unchanged, findsOneWidget);
      expect(
        tester.widget<RadioListTile<Reach?>>(unchanged).value,
        isNull,
      );
      expect(held(tester), isNull);
      expect(find.text('Leave it as it is'), findsOneWidget);
      expect(
        find.text(
          "This app couldn't read who can see it now, so it keeps that "
          'setting.',
        ),
        findsOneWidget,
      );

      await pick(tester, EditCollectionEntrySheet.ratingKey, '9 out of 10');
      await submit(tester);

      // The reach is left out: it stays as the server has it.
      verify(
        () => repository.updateCollectionEntry(
          id: 'gc_1',
          rating: 9,
          reach: any(named: 'reach', that: isNull),
        ),
      ).called(1);
    });

    testWidgets('an unknown reach can be picked, then left again', (
      tester,
    ) async {
      await open(tester, item: row());

      await tapInView(tester, option(Reach.friends));
      expect(chosen(tester, Reach.friends), isTrue);
      await tapInView(tester, unchanged);
      expect(chosen(tester, Reach.friends), isFalse);
      await submit(tester);

      verifyNoUpdate();
    });

    testWidgets('lists the five rungs in ladder order with their lines, and '
        'the note under them', (tester) async {
      await open(tester, item: row(reach: Reach.friends));
      await tester.ensureVisible(option(Reach.public));
      await tester.pumpAndSettle();

      final tops = [
        for (final reach in Reach.ladder) tester.getTopLeft(option(reach)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(Reach.ladder, hasLength(5));
      for (final (label, detail) in [
        (
          'Only me',
          "You, the households you share your games with, and this server's "
              'staff',
        ),
        ('Friends', 'Your friends too'),
        ('Friends of friends', 'Your friends and their friends too'),
        ('Extended network', 'Everyone up to three friendships away too'),
        ('Everyone', 'Anyone on this server, signed in or not'),
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
        expect(find.text(detail), findsOneWidget, reason: detail);
      }
      final note = find.text(
        'Households you share your games with always see it. Anyone else it '
        "reaches sees your rating, comment and each copy's edition, "
        'condition and store.',
      );
      expect(note, findsOneWidget);
      expect(
        tester.getTopLeft(note).dy,
        greaterThan(tester.getTopLeft(option(Reach.public)).dy),
      );
    });

    testWidgets('the heading is a level 2 heading', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, item: row(reach: Reach.friends));
      await tester.ensureVisible(option(Reach.public));
      await tester.pumpAndSettle();

      final node = find.semantics.byLabel('Who can see it').evaluate().single;
      final data = node.getSemanticsData();
      expect(data.headingLevel, 2);
      expect(data.flagsCollection.isHeader, isTrue);
      semantics.dispose();
    });

    testWidgets('while saving the options are read-only, not disabled', (
      tester,
    ) async {
      final pending =
          Completer<
            ({
              GameCollection entry,
              String syncQueueId,
              UpdateCollectionOperation operation,
            })
          >();
      when(
        () => repository.updateCollectionEntry(
          id: any(named: 'id'),
          rating: any(named: 'rating'),
          playAgain: any(named: 'playAgain'),
          favorite: any(named: 'favorite'),
          comment: any(named: 'comment'),
          reach: any(named: 'reach'),
          clear: any(named: 'clear'),
        ),
      ).thenAnswer((_) => pending.future);
      await open(tester, item: row(reach: Reach.friends));
      await tapInView(tester, option(Reach.public));
      await tester.ensureVisible(
        find.byKey(EditCollectionEntrySheet.submitKey),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EditCollectionEntrySheet.submitKey));
      await tester.pump();
      await tester.pump();
      expect(bloc.state.action, CollectionEntryAction.saving);

      for (final reach in Reach.ladder) {
        expect(
          tester.widget<RadioListTile<Reach?>>(option(reach)).enabled,
          isTrue,
          reason: reach.name,
        );
      }
      await tester.ensureVisible(option(Reach.private));
      // Pumped, not settled: the submit button spins while the save is out.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(option(Reach.private), warnIfMissed: false);
      await tester.pump();
      expect(chosen(tester, Reach.public), isTrue);
      expect(chosen(tester, Reach.private), isFalse);

      pending.completeError(StateError('disposed'));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('opens nothing when the bloc has no item', (tester) async {
    bloc = CollectionEntryBloc(
      repository: repository,
      sender: sender,
      entryId: 'gc_1',
      logger: _MockLogger(),
      analytics: noAnalytics,
    );
    addTearDown(bloc.close);
    await open(tester, reopen: true);

    expect(find.byKey(EditCollectionEntrySheet.sheetKey), findsNothing);
  });
}
