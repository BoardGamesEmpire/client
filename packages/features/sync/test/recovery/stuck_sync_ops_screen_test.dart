import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:sync_queue/l10n/sync_localizations.dart';
import 'package:sync_queue/sync_queue.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

class _MockRecovery extends Mock implements SyncRecovery {}

const _ops = [
  StuckSyncOp(
    entryId: 'q1',
    kind: StuckSyncOpKind.addToCollection,
    subject: 'Brass',
  ),
  StuckSyncOp(entryId: 'q2', kind: StuckSyncOpKind.updateCollection),
  StuckSyncOp(
    entryId: 'q3',
    kind: StuckSyncOpKind.removeFromCollection,
    subject: 'Catan',
  ),
  StuckSyncOp(
    entryId: 'q4',
    kind: StuckSyncOpKind.createHousehold,
    subject: 'Smiths',
  ),
  StuckSyncOp(entryId: 'q5', kind: StuckSyncOpKind.unreadable),
];

/// A create the server refused.
const _eventCreate = StuckSyncOp(
  entryId: 'q6',
  kind: StuckSyncOpKind.createEvent,
  subject: 'Game night',
  reason: StuckRefused(),
);

const _copyOps = [
  StuckSyncOp(
    entryId: 'q7',
    kind: StuckSyncOpKind.addCopy,
    subject: 'Brass',
  ),
  StuckSyncOp(entryId: 'q8', kind: StuckSyncOpKind.addCopy),
  StuckSyncOp(
    entryId: 'q9',
    kind: StuckSyncOpKind.removeCopy,
    subject: 'Catan',
  ),
  StuckSyncOp(entryId: 'q10', kind: StuckSyncOpKind.removeCopy),
];

/// A stuck collection sharing op of each kind (#493), each with what it
/// names, and then each with nothing it names known here.
const _sharingOps = [
  StuckSyncOp(
    entryId: 's1',
    kind: StuckSyncOpKind.setCollectionSharing,
    household: 'Smiths',
    collectionSharing: true,
  ),
  StuckSyncOp(
    entryId: 's2',
    kind: StuckSyncOpKind.setCollectionSharing,
    household: 'Smiths',
    collectionSharing: false,
  ),
  StuckSyncOp(
    entryId: 's3',
    kind: StuckSyncOpKind.excludeGame,
    subject: 'Brass',
    household: 'Smiths',
  ),
  StuckSyncOp(
    entryId: 's4',
    kind: StuckSyncOpKind.excludeGame,
    subject: 'Brass',
    household: 'Smiths',
    changesReason: true,
  ),
  StuckSyncOp(
    entryId: 's5',
    kind: StuckSyncOpKind.restoreExcludedGame,
    subject: 'Brass',
    household: 'Smiths',
  ),
];

const _unnamedSharingOps = [
  StuckSyncOp(
    entryId: 'u1',
    kind: StuckSyncOpKind.setCollectionSharing,
    collectionSharing: true,
  ),
  StuckSyncOp(
    entryId: 'u2',
    kind: StuckSyncOpKind.setCollectionSharing,
    collectionSharing: false,
  ),
  StuckSyncOp(
    entryId: 'u3',
    kind: StuckSyncOpKind.excludeGame,
    household: 'Smiths',
  ),
  StuckSyncOp(
    entryId: 'u4',
    kind: StuckSyncOpKind.excludeGame,
    household: 'Smiths',
    changesReason: true,
  ),
  StuckSyncOp(
    entryId: 'u5',
    kind: StuckSyncOpKind.restoreExcludedGame,
    household: 'Smiths',
  ),
  StuckSyncOp(
    entryId: 'u6',
    kind: StuckSyncOpKind.excludeGame,
    subject: 'Brass',
  ),
  StuckSyncOp(
    entryId: 'u7',
    kind: StuckSyncOpKind.excludeGame,
    subject: 'Brass',
    changesReason: true,
  ),
  StuckSyncOp(
    entryId: 'u8',
    kind: StuckSyncOpKind.restoreExcludedGame,
    subject: 'Brass',
  ),
  StuckSyncOp(entryId: 'u9', kind: StuckSyncOpKind.excludeGame),
  StuckSyncOp(
    entryId: 'u10',
    kind: StuckSyncOpKind.excludeGame,
    changesReason: true,
  ),
  StuckSyncOp(entryId: 'u11', kind: StuckSyncOpKind.restoreExcludedGame),
];

/// A stuck home layout change of each kind (#1371).
const _homeLayoutOps = [
  StuckSyncOp(entryId: 'h1', kind: StuckSyncOpKind.saveHomeLayout),
  StuckSyncOp(entryId: 'h2', kind: StuckSyncOpKind.useDefaultHomeLayout),
];

/// The retry-or-discard screen (#190) over a mocked [SyncRecovery].
void main() {
  late _MockRecovery recovery;
  late StreamController<List<StuckSyncOp>> stuck;

  setUp(() {
    recovery = _MockRecovery();
    stuck = StreamController<List<StuckSyncOp>>.broadcast();
    when(() => recovery.watch()).thenAnswer((_) => stuck.stream);
    when(() => recovery.retry(any())).thenAnswer((_) async => true);
    when(() => recovery.discard(any())).thenAnswer((_) async {});
  });

  tearDown(() => unawaited(stuck.close()));

  /// [textScaler], when given, overrides the scale the view gives the app.
  Widget harness({
    ThemeData? theme,
    TextScaler? textScaler,
    void Function(BuildContext context, String entryId)? onChangeEvent,
  }) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: SyncLocalizations.localizationsDelegates,
    supportedLocales: SyncLocalizations.supportedLocales,
    builder: textScaler == null
        ? null
        : (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
    home: StuckSyncOpsScreen(
      recovery: recovery,
      onChangeEvent: onChangeEvent,
    ),
  );

  Future<void> show(
    WidgetTester tester,
    List<StuckSyncOp> ops, {
    void Function(BuildContext context, String entryId)? onChangeEvent,
  }) async {
    await tester.pumpWidget(harness(onChangeEvent: onChangeEvent));
    stuck.add(ops);
    await tester.pumpAndSettle();
  }

  testWidgets('describes each stuck op in plain words', (tester) async {
    await show(tester, _ops);

    for (final text in [
      'Add Brass to your collection',
      'Change a game in your collection',
      'Remove Catan from your collection',
      'Create the household “Smiths”',
      "A change this version of the app can't read",
    ]) {
      await tester.scrollUntilVisible(find.text(text), 100);
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text("Couldn't sync"), findsNWidgets(_visibleRows(tester)));
  });

  testWidgets("each row's status is the stuck sync badge, read with its "
      'description', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, _ops.take(1).toList());

    expect(
      tester.getSemantics(find.text('Add Brass to your collection')),
      isSemantics(label: "Add Brass to your collection\nCouldn't sync"),
    );
    // The badge every other stuck row shows (#47), not one of its own.
    final badge = find.descendant(
      of: find.byKey(StuckSyncOpsScreen.rowKey('q1')),
      matching: find.byType(BgeSyncBadge),
    );
    expect(badge, findsOneWidget);
    final widget = tester.widget<BgeSyncBadge>(badge);
    expect(widget.state, BgeSyncState.stuck);
    expect(widget.label, "Couldn't sync");
    handle.dispose();
  });

  testWidgets('a stuck event create reads "Create the event “Game night”"', (
    tester,
  ) async {
    await show(tester, const [_eventCreate]);

    expect(find.text('Create the event “Game night”'), findsOneWidget);
  });

  testWidgets('describes a stuck copy op in plain words (#1134)', (
    tester,
  ) async {
    await show(tester, _copyOps);

    for (final text in [
      'Add a copy of Brass',
      'Add a copy of a game',
      'Remove a copy of Catan',
      'Remove a copy of a game',
    ]) {
      await tester.scrollUntilVisible(find.text(text), 100);
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('describes a stuck home layout change in plain words '
      '(#1371)', (tester) async {
    await show(tester, _homeLayoutOps);

    expect(find.text('Save your home page'), findsOneWidget);
    expect(find.text('Use the default home page'), findsOneWidget);

    await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('h1')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        "It won't be sent, and it's undone on this device. This can't be "
        'reversed.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('describes a stuck collection sharing op in plain words '
      '(#493)', (tester) async {
    await show(tester, [..._sharingOps, ..._unnamedSharingOps]);

    for (final text in [
      'Turn on collection sharing with “Smiths”',
      'Turn off collection sharing with “Smiths”',
      'Exclude Brass from the game pool of “Smiths”',
      'Change why Brass is excluded from the game pool of “Smiths”',
      'Put Brass back in the game pool of “Smiths”',
      'Turn on collection sharing with a household',
      'Turn off collection sharing with a household',
      'Exclude a game from the game pool of “Smiths”',
      'Change why a game is excluded from the game pool of “Smiths”',
      'Put a game back in the game pool of “Smiths”',
      "Exclude Brass from a household's game pool",
      "Change why Brass is excluded from a household's game pool",
      "Put Brass back in a household's game pool",
      "Exclude a game from a household's game pool",
      "Change why a game is excluded from a household's game pool",
      "Put a game back in a household's game pool",
    ]) {
      await tester.scrollUntilVisible(find.text(text), 100);
      expect(find.text(text), findsWidgets, reason: text);
    }
  });

  group('what tells one stuck copy add from another (#1134)', () {
    const told = [
      StuckSyncOp(
        entryId: 'q1',
        kind: StuckSyncOpKind.addCopy,
        subject: 'Brass',
        detail: 'A friend',
      ),
      StuckSyncOp(
        entryId: 'q2',
        kind: StuckSyncOpKind.addCopy,
        subject: 'Brass',
        detail: 'A flea market',
      ),
      StuckSyncOp(
        entryId: 'q3',
        kind: StuckSyncOpKind.addCopy,
        subject: 'Brass',
      ),
    ];

    Finder inRow(String entryId, Finder matching) => find.descendant(
      of: find.byKey(StuckSyncOpsScreen.rowKey(entryId)),
      matching: matching,
    );

    testWidgets('is a second line on its row, read with it', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, told);

      for (final (id, detail) in [
        ('q1', 'A friend'),
        ('q2', 'A flea market'),
      ]) {
        final title = inRow(id, find.text('Add a copy of Brass'));
        final line = inRow(id, find.text(detail));
        expect(
          tester.getTopLeft(line).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
        );
        expect(
          tester.getSemantics(title).label,
          "Add a copy of Brass\n$detail\nCouldn't sync",
        );
      }
      expect(
        tester
            .getSemantics(inRow('q3', find.text('Add a copy of Brass')))
            .label,
        "Add a copy of Brass\nCouldn't sync",
      );
      handle.dispose();
    });

    testWidgets(
      'is said as its discard is asked for, with what the change is',
      (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await show(tester, told);
        for (final (id, detail) in [
          ('q1', 'A friend'),
          ('q2', 'A flea market'),
        ]) {
          await tester.ensureVisible(
            find.byKey(StuckSyncOpsScreen.discardKey(id)),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey(id)));
          await tester.pumpAndSettle();

          Finder inDialog(String text) => find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(text),
          );
          expect(inDialog('Add a copy of Brass'), findsOneWidget);
          expect(inDialog(detail), findsOneWidget);
          // Read together, before what the discard does.
          expect(
            tester.getSemantics(inDialog(detail)).label,
            'Add a copy of Brass\n$detail',
          );
          await tester.tap(find.text('Keep it'));
          await tester.pumpAndSettle();
        }
        handle.dispose();
      },
    );

    testWidgets('a discard of one with nothing to tell it by names what it '
        'is', (tester) async {
      await show(tester, told);
      await tester.ensureVisible(
        find.byKey(StuckSyncOpsScreen.discardKey('q3')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q3')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Add a copy of Brass'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('wraps, at 320dp and 2x text', (tester) async {
      useViewSize(tester, const Size(320, 4000));
      await tester.pumpWidget(harness(textScaler: const TextScaler.linear(2)));
      stuck.add([
        StuckSyncOp(
          entryId: 'q1',
          kind: StuckSyncOpKind.addCopy,
          subject: 'Brass',
          detail: 'a flea market ' * 14,
        ),
      ]);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final line = find.textContaining('a flea market');
      expect(tester.widget<Text>(line).maxLines, isNull);
      expect(tester.getRect(line).right, lessThanOrEqualTo(320));
    });
  });

  group('why a change was refused (#1498)', () {
    StuckSyncOp refused(StuckSyncReason? reason, {String id = 'q6'}) =>
        StuckSyncOp(
          entryId: id,
          kind: StuckSyncOpKind.createEvent,
          subject: 'Game night',
          reason: reason,
        );

    for (final (name, reason, text) in <(String, StuckSyncReason, String)>[
      (
        'the event invite limit',
        const StuckByLimit(
          QuotaRefusal(
            resource: QuotaRefusal.eventInvites,
            scope: QuotaRefusal.scopeUser,
            limit: 1500,
          ),
        ),
        "You can't send that many event invites for now: your limit is 1,500.",
      ),
      (
        'an event invite limit of 0',
        const StuckByLimit(
          QuotaRefusal(
            resource: QuotaRefusal.eventInvites,
            scope: QuotaRefusal.scopeUser,
            limit: 0,
          ),
        ),
        'A limit on the server was reached.',
      ),
      (
        'an event invite limit that says no number',
        const StuckByLimit(
          QuotaRefusal(
            resource: QuotaRefusal.eventInvites,
            scope: QuotaRefusal.scopeUser,
          ),
        ),
        'A limit on the server was reached.',
      ),
      (
        "a household's event invite limit",
        const StuckByLimit(
          QuotaRefusal(
            resource: QuotaRefusal.eventInvites,
            scope: QuotaRefusal.scopeHousehold,
            limit: 3,
          ),
        ),
        'A limit on the server was reached.',
      ),
      (
        "another resource's limit",
        const StuckByLimit(
          QuotaRefusal(
            resource: QuotaRefusal.householdInvites,
            scope: QuotaRefusal.scopeUser,
            limit: 3,
          ),
        ),
        'A limit on the server was reached.',
      ),
      (
        'a named invitee',
        const StuckByInvitee('Bea'),
        "Bea can't be invited.",
      ),
      (
        'an invitee with no name',
        const StuckByInvitee(null),
        "Someone you invited can't be invited.",
      ),
      (
        'who was invited',
        const StuckEventRefused(invited: true, inHousehold: false),
        'Someone you invited may not accept invites from you.',
      ),
      (
        'the household',
        const StuckEventRefused(invited: false, inHousehold: true),
        'You may no longer be allowed to create events in its household.',
      ),
      (
        'who was invited, or the household',
        const StuckEventRefused(invited: true, inHousehold: true),
        'Someone you invited may not accept invites from you, or you may no '
            'longer be allowed to create events in its household.',
      ),
      (
        'an event refused with neither',
        const StuckEventRefused(invited: false, inHousehold: false),
        "The server didn't accept it.",
      ),
      (
        'any other refusal',
        const StuckRefused(),
        "The server didn't accept it.",
      ),
    ]) {
      testWidgets('its row says $name, under its status and read with it', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await show(tester, [refused(reason)]);

        final row = find.byKey(StuckSyncOpsScreen.rowKey('q6'));
        final line = find.descendant(of: row, matching: find.text(text));
        final badge = find.descendant(
          of: row,
          matching: find.byType(BgeSyncBadge),
        );
        expect(line, findsOneWidget);
        expect(
          tester.getTopLeft(line).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(badge).dy),
        );
        expect(
          tester.getSemantics(find.text('Create the event “Game night”')).label,
          "Create the event “Game night”\nCouldn't sync\n$text",
        );
        handle.dispose();
      });
    }

    testWidgets('a row with no reason shows its status alone', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, [refused(null)]);

      expect(
        tester.getSemantics(find.text('Create the event “Game night”')).label,
        "Create the event “Game night”\nCouldn't sync",
      );
      handle.dispose();
    });

    testWidgets('the longest reason wraps, at 320dp and 2x text', (
      tester,
    ) async {
      useViewSize(tester, const Size(320, 4000));
      await tester.pumpWidget(harness(textScaler: const TextScaler.linear(2)));
      stuck.add([
        refused(const StuckEventRefused(invited: true, inHousehold: true)),
      ]);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final line = find.textContaining('or you may no longer be allowed');
      expect(tester.widget<Text>(line).maxLines, isNull);
      expect(tester.getRect(line).right, lessThanOrEqualTo(320));
    });

    testWidgets('the discard dialog names the change and no reason', (
      tester,
    ) async {
      await show(tester, [refused(const StuckRefused())]);

      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q6')));
      await tester.pumpAndSettle();

      Finder inDialog(String text) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(text),
      );
      expect(inDialog('Create the event “Game night”'), findsOneWidget);
      expect(inDialog("The server didn't accept it."), findsNothing);
    });
  });

  testWidgets('tells a screen reader how many stuck ops there are, and '
      'numbers only them', (tester) async {
    await show(tester, _ops.take(2).toList());

    final scrollable = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    expect(scrollable.semanticChildCount, 2);
    // The list's own children are the rows alone, so its semantic indexes
    // agree with that count: the intro is not "item 1".
    final list = tester.widget<SliverList>(find.byType(SliverList));
    expect(list.delegate.estimatedChildCount, 2);
  });

  testWidgets('says when nothing is stuck', (tester) async {
    await show(tester, const []);

    expect(find.byKey(StuckSyncOpsScreen.emptyKey), findsOneWidget);
    expect(
      find.text("There's nothing here to retry or discard."),
      findsOneWidget,
    );
  });

  testWidgets('a read failure shows the error', (tester) async {
    await tester.pumpWidget(harness());
    stuck.addError(StateError('read failed'));
    await tester.pumpAndSettle();

    expect(find.byKey(StuckSyncOpsScreen.errorKey), findsOneWidget);
  });

  testWidgets('try again retries that op', (tester) async {
    await show(tester, _ops.take(1).toList());

    await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q1')));
    await tester.pumpAndSettle();

    verify(() => recovery.retry('q1')).called(1);
  });

  testWidgets('while a retry runs, its button stays put, disabled and '
      'labelled', (tester) async {
    final sending = Completer<bool>();
    when(() => recovery.retry('q1')).thenAnswer((_) => sending.future);
    await show(tester, _ops.take(1).toList());

    await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q1')));
    await tester.pump();

    final button = find.byKey(StuckSyncOpsScreen.retryKey('q1'));
    expect(button, findsOneWidget);
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    expect(
      find.descendant(of: button, matching: find.text('Sending…')),
      findsOneWidget,
    );

    sending.complete(true);
    await tester.pumpAndSettle();
  });

  testWidgets('a row keeps its focus when a row above it leaves', (
    tester,
  ) async {
    await show(tester, _ops.take(2).toList());
    FocusNode focusOf(String entryId) => Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(StuckSyncOpsScreen.retryKey(entryId)),
          matching: find.byType(Text),
        ),
      ),
    );
    focusOf('q2').requestFocus();
    await tester.pump();

    stuck.add([_ops[1]]);
    await tester.pumpAndSettle();

    expect(focusOf('q2').hasPrimaryFocus, isTrue);
  });

  testWidgets('an unreadable op offers only a discard', (tester) async {
    await show(tester, [_ops.last]);

    expect(find.byKey(StuckSyncOpsScreen.retryKey('q5')), findsNothing);
    expect(find.byKey(StuckSyncOpsScreen.discardKey('q5')), findsOneWidget);
  });

  group('changing a stuck event create (#590)', () {
    final change = find.byKey(StuckSyncOpsScreen.changeKey('q6'));

    /// Records what each tap asks to change.
    late List<String> changed;
    void onChange(BuildContext context, String entryId) => changed.add(entryId);

    setUp(() => changed = []);

    testWidgets('is offered on an event create alone, before Try again', (
      tester,
    ) async {
      await show(tester, [
        _eventCreate,
        _ops.first,
        _ops[3],
      ], onChangeEvent: onChange);

      expect(find.text('Change event'), findsOneWidget);
      expect(
        tester.getTopLeft(change).dx,
        lessThan(
          tester.getTopLeft(find.byKey(StuckSyncOpsScreen.retryKey('q6'))).dx,
        ),
      );

      await tester.tap(change);
      expect(changed, ['q6']);
    });

    // Its retries ran out: the server may have it, and a change would send a
    // second event.
    testWidgets('is not offered on one with no reason on record', (
      tester,
    ) async {
      await show(tester, const [
        StuckSyncOp(
          entryId: 'q6',
          kind: StuckSyncOpKind.createEvent,
          subject: 'Game night',
        ),
      ], onChangeEvent: onChange);

      expect(change, findsNothing);
      expect(find.byKey(StuckSyncOpsScreen.retryKey('q6')), findsOneWidget);
    });

    testWidgets('is not offered where nothing can change one', (tester) async {
      await show(tester, const [_eventCreate]);

      expect(change, findsNothing);
      expect(find.text('Change event'), findsNothing);
    });

    testWidgets('takes no press while the row is busy', (tester) async {
      final held = Completer<bool>();
      addTearDown(() => held.complete(true));
      when(() => recovery.retry(any())).thenAnswer((_) => held.future);
      await show(tester, const [_eventCreate], onChangeEvent: onChange);

      await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q6')));
      await tester.pump();

      expect(tester.widget<TextButton>(change).onPressed, isNull);
    });
  });

  group('discard', () {
    testWidgets('asks first, and keeping it changes nothing', (tester) async {
      await show(tester, _ops.take(1).toList());

      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q1')));
      await tester.pumpAndSettle();

      expect(find.text('Discard this change?'), findsOneWidget);
      routeNameNode(tester, 'Discard this change?');
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();

      verifyNever(() => recovery.discard(any()));
      expect(find.text('Discard this change?'), findsNothing);
    });

    testWidgets('once confirmed, discards that op', (tester) async {
      await show(tester, _ops.take(1).toList());

      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(StuckSyncOpsScreen.discardConfirmKey));
      await tester.pumpAndSettle();

      verify(() => recovery.discard('q1')).called(1);
    });

    const goesWithIt =
        "It won't be sent, and it's undone on this device. Later changes to "
        "the same game that haven't synced may be discarded with it. This "
        "can't be reversed.";
    const alone =
        "It won't be sent, and it's undone on this device. This can't be "
        'reversed.';
    for (final (entryId, body) in [
      ('q1', goesWithIt),
      ('q3', goesWithIt),
      ('q2', alone),
      ('q4', alone),
      ('q7', alone),
      ('q9', alone),
    ]) {
      testWidgets('for $entryId, says what goes with it', (tester) async {
        await show(tester, [..._ops, ..._copyOps]);

        final discard = find.byKey(StuckSyncOpsScreen.discardKey(entryId));
        await tester.scrollUntilVisible(discard, 100);
        // Built is not yet on screen in a list this long.
        await tester.ensureVisible(discard);
        await tester.pumpAndSettle();
        await tester.tap(discard);
        await tester.pumpAndSettle();

        expect(find.text(body), findsOneWidget);
      });
    }

    testWidgets('for a collection sharing op, says it goes alone '
        '(#493)', (tester) async {
      await show(tester, _sharingOps);

      for (final op in _sharingOps) {
        final discard = find.byKey(StuckSyncOpsScreen.discardKey(op.entryId));
        await tester.scrollUntilVisible(discard, 100);
        await tester.ensureVisible(discard);
        await tester.pumpAndSettle();
        await tester.tap(discard);
        await tester.pumpAndSettle();

        expect(find.text(alone), findsOneWidget, reason: op.entryId);
        await tester.tap(find.text('Keep it'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('for an event create, says it goes alone', (tester) async {
      await show(tester, const [_eventCreate]);

      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q6')));
      await tester.pumpAndSettle();

      expect(find.text(alone), findsOneWidget);
    });
  });

  testWidgets('an action that throws says so', (tester) async {
    when(() => recovery.retry('q1')).thenThrow(StateError('disposed'));
    await show(tester, _ops.take(1).toList());

    await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q1')));
    await tester.pumpAndSettle();

    expect(find.byKey(StuckSyncOpsScreen.actionFailedKey), findsOneWidget);
  });

  testWidgets('a retry the server refuses again says so', (tester) async {
    when(() => recovery.retry('q1')).thenAnswer((_) async => false);
    await show(tester, _ops.take(1).toList());

    await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q1')));
    await tester.pumpAndSettle();

    expect(find.byKey(StuckSyncOpsScreen.refusedAgainKey), findsOneWidget);
    expect(
      find.text(
        "The server still didn't accept that change. You can try again later "
        'or discard it.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(StuckSyncOpsScreen.actionFailedKey), findsNothing);
  });

  testWidgets('a row lays out at 200% text on a narrow window', (tester) async {
    useViewSize(tester, const Size(320, 800));
    await tester.pumpWidget(harness(textScaler: const TextScaler.linear(2)));
    stuck.add(_ops.take(1).toList());
    await tester.pumpAndSettle();

    final discard = find.byKey(StuckSyncOpsScreen.discardKey('q1'));
    await tester.scrollUntilVisible(discard, 100);

    expect(tester.takeException(), isNull);
    expect(find.byKey(StuckSyncOpsScreen.retryKey('q1')), findsOneWidget);
    expect(discard, findsOneWidget);
  });

  group('accessibility audit', () {
    Widget build(ThemeData theme) => harness(theme: theme);

    // At 320dp × 2.0 the intro alone fills most of the view, so the rows can
    // sit below the fold and unbuilt; the intro is what proves the state.
    Future<void> ready(WidgetTester tester, List<StuckSyncOp> ops) async {
      stuck.add(ops);
      await tester.pumpAndSettle();
      expect(find.textContaining("These changes didn't reach"), findsOneWidget);
    }

    // Scrolls to the row's [button], taps it, and settles.
    Future<void> tapRowButton(WidgetTester tester, Key button) async {
      await scrollListToEnd(tester, find.byKey(button), mustScroll: false);
      await tester.tap(find.byKey(button));
      await tester.pumpAndSettle();
    }

    auditScreen(
      'ready',
      build: build,
      arrange: (tester) => ready(tester, _ops),
    );

    auditScreen(
      'ready, scrolled to the end',
      build: build,
      arrange: (tester) async {
        await ready(tester, _ops);
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('q5')),
        );
      },
    );

    auditScreen(
      'ready, with a copy told apart',
      build: build,
      arrange: (tester) async {
        await ready(tester, const [
          StuckSyncOp(
            entryId: 'q1',
            kind: StuckSyncOpKind.addCopy,
            subject: 'Brass',
            detail: 'A flea market',
          ),
        ]);
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('q1')),
          mustScroll: false,
        );
      },
    );

    auditScreen(
      'ready, with collection sharing ops (#493)',
      build: build,
      arrange: (tester) async {
        await ready(tester, _sharingOps);
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('s5')),
        );
      },
    );

    auditScreen(
      'ready, with home layout changes (#1371)',
      build: build,
      arrange: (tester) => ready(tester, _homeLayoutOps),
    );

    auditScreen(
      'ready, with an event to change (#590)',
      build: (theme) => harness(theme: theme, onChangeEvent: (_, _) {}),
      arrange: (tester) async {
        await ready(tester, const [_eventCreate]);
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('q6')),
          mustScroll: false,
        );
      },
    );

    auditScreen(
      'ready, with a reason (#1498)',
      build: build,
      arrange: (tester) async {
        await ready(tester, const [
          StuckSyncOp(
            entryId: 'q6',
            kind: StuckSyncOpKind.createEvent,
            subject: 'Game night',
            reason: StuckEventRefused(invited: true, inHousehold: true),
          ),
        ]);
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('q6')),
          mustScroll: false,
        );
      },
    );

    auditScreen(
      'empty',
      build: build,
      arrange: (tester) async {
        stuck.add(const []);
        await tester.pumpAndSettle();
        expect(find.byKey(StuckSyncOpsScreen.emptyKey), findsOneWidget);
      },
    );

    auditScreen(
      'failure',
      build: build,
      arrange: (tester) async {
        stuck.addError(StateError('read failed'));
        await tester.pumpAndSettle();
        expect(find.byKey(StuckSyncOpsScreen.errorKey), findsOneWidget);
      },
    );

    // Nothing has been added to the stream, so the first read never answers.
    auditScreen(
      'loading',
      build: build,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(StuckSyncOpsScreen.loadingKey), findsOneWidget);
      },
      settle: false,
    );

    auditScreen(
      'retrying',
      build: build,
      arrange: (tester) async {
        final sending = Completer<bool>();
        addTearDown(() => sending.complete(true));
        when(() => recovery.retry('q1')).thenAnswer((_) => sending.future);
        await ready(tester, _ops.take(1).toList());
        await tapRowButton(tester, StuckSyncOpsScreen.retryKey('q1'));
        await scrollListToEnd(
          tester,
          find.byKey(StuckSyncOpsScreen.discardKey('q1')),
          mustScroll: false,
        );
        expect(
          tester
              .widget<TextButton>(find.byKey(StuckSyncOpsScreen.retryKey('q1')))
              .onPressed,
          isNull,
        );
        expect(find.text('Sending…'), findsOneWidget);
      },
    );

    auditScreen(
      'retry refused again',
      build: build,
      arrange: (tester) async {
        when(() => recovery.retry('q1')).thenAnswer((_) async => false);
        await ready(tester, _ops.take(1).toList());
        await tapRowButton(tester, StuckSyncOpsScreen.retryKey('q1'));
        await scrollPageToTop(tester);
        expect(find.byKey(StuckSyncOpsScreen.refusedAgainKey), findsOneWidget);
      },
    );

    auditScreen(
      'action failed',
      build: build,
      arrange: (tester) async {
        when(() => recovery.retry('q1')).thenThrow(StateError('disposed'));
        await ready(tester, _ops.take(1).toList());
        await tapRowButton(tester, StuckSyncOpsScreen.retryKey('q1'));
        await scrollPageToTop(tester);
        expect(find.byKey(StuckSyncOpsScreen.actionFailedKey), findsOneWidget);
      },
    );

    auditScreen(
      'discard dialog open, with a copy told apart',
      build: build,
      arrange: (tester) async {
        await ready(tester, [
          StuckSyncOp(
            entryId: 'q1',
            kind: StuckSyncOpKind.addCopy,
            subject: 'Brass',
            detail: 'a flea market ' * 14,
          ),
        ]);
        await tapRowButton(tester, StuckSyncOpsScreen.discardKey('q1'));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    auditScreen(
      'discard dialog open',
      build: build,
      arrange: (tester) async {
        await ready(tester, _ops.take(1).toList());
        await tapRowButton(tester, StuckSyncOpsScreen.discardKey('q1'));
        expect(find.text('Discard this change?'), findsOneWidget);
      },
    );
  });
}

/// How many rows are built, which is how many status lines to expect.
int _visibleRows(WidgetTester tester) => _ops
    .where(
      (op) => find
          .byKey(StuckSyncOpsScreen.rowKey(op.entryId))
          .evaluate()
          .isNotEmpty,
    )
    .length;
