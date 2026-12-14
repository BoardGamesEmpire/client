import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_games_remote.dart';

const _onlineOnlyCopy = "Available when you're online";
const _savedCopy = 'Game updated';
const _failedTitle = 'Not saved';
const _invalidCopy = "The server didn't accept one of these values.";
const _wholeNumberCopy = 'Enter a whole number above 0';
const _tooLongCopy = 'Must be 20,000 characters or fewer';
const _leaveTitle = 'Discard your changes?';
const _leaveBody = "Your edits to this game haven't been saved.";
const _thumbnailHelper =
    'Lists show the thumbnail. Left empty, it uses the image.';
const _reimportNote =
    'If this game came from a DataGateway, re-importing it replaces these '
    'edits.';

final _at = DateTime.utc(2026, 12);

/// The answer of a caller with [update] on games.
CallerAccess _mayUpdate(AccessExtent update) => CallerAccess.known({
  ResourceType.game: ResourceAccess(
    create: AccessExtent.none,
    read: AccessExtent.all,
    update: update,
    delete: AccessExtent.none,
    manage: AccessExtent.none,
  ),
});

/// Catan with every field the form edits filled in.
final _catan = Game(
  id: 'g_catan',
  title: 'Catan',
  subtitle: 'Trade, build, settle',
  description: 'Settle the island.',
  image: 'https://example.com/catan.jpg',
  thumbnail: 'https://example.com/catan-small.jpg',
  publishYear: 1995,
  minPlayers: 3,
  maxPlayers: 4,
  minPlayTime: 60,
  maxPlayTime: 120,
  minAge: 10,
  complexity: 2.3,
  createdAt: _at,
  updatedAt: _at,
);

/// The game edit page (#1290) end to end, over a scripted server: what it
/// opens with, what Save sends, how each answer ends, and leaving with
/// edits unsaved.
///
/// Where the page goes when it leaves is the shell's business: it calls
/// `onLeave`, which here pops the page with whether the game was saved, as
/// the route above the game's page does.
void main() {
  late FakeGamesRemote remote;
  late FakeSessionLease lease;
  late ValueNotifier<bool> offline;
  late FakeCallerAccessRepository access;
  late GameEditLeaveGuard guard;

  /// Each `onLeave`, by whether the game was saved.
  late List<bool> leaves;

  /// How many times `onSaved` was called.
  late int saves;

  /// What the page's route was popped with, however it went.
  late List<Object?> results;

  setUp(() {
    remote = FakeGamesRemote();
    lease = FakeSessionLease();
    offline = ValueNotifier(false);
    access = FakeCallerAccessRepository(_mayUpdate(AccessExtent.all));
    guard = GameEditLeaveGuard();
    leaves = [];
    saves = 0;
    results = [];
  });

  tearDown(() {
    offline.dispose();
    access.dispose();
  });

  void serve([Game? game]) =>
      remote.onFetchGame = (_) async =>
          (game: game ?? _catan, platformGames: const <PlatformGame>[]);

  void answer(FutureOr<Game> Function(GameUpdate update) reply) =>
      remote.onUpdateGame = (_, update) async => reply(update);

  /// The page itself, as the route above the game's page builds it.
  Widget screen(BuildContext routeContext) => GameEditScreen(
    gameId: 'g_catan',
    remote: remote,
    access: access,
    session: lease,
    leaveGuard: guard,
    onSaved: () => saves++,
    onLeave: (saved) {
      leaves.add(saved);
      Navigator.of(routeContext).pop(saved);
    },
  );

  /// Opens the page from [context]'s navigator, recording what its route is
  /// popped with.
  void push(BuildContext context) => unawaited(
    Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: screen))
        .then(results.add),
  );

  Widget localized({required Widget home, ThemeData? theme}) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: GameCatalogLocalizations.localizationsDelegates,
    supportedLocales: GameCatalogLocalizations.supportedLocales,
    // As the shell hosts it, above the navigator.
    builder: (context, child) => ValueListenableBuilder<bool>(
      valueListenable: offline,
      child: child,
      builder: (context, isOffline, child) => BgeConnectivityScope(
        offline: isOffline,
        noticeShowing: isOffline,
        onlineOnlyReason: _onlineOnlyCopy,
        child: child!,
      ),
    ),
    home: home,
  );

  /// The page pushed above a page of its own, so that leaving shows.
  Widget harness({ThemeData? theme}) => localized(
    theme: theme,
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => push(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(harness());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String control) => find.byKey(GameEditScreen.fieldKey(control));

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String control, String text) async {
    await reveal(tester, field(control));
    await tester.enterText(field(control), text);
    await tester.pumpAndSettle();
  }

  /// Taps Save, then pumps once more: a press can land its work in a
  /// post-frame callback.
  Future<void> save(WidgetTester tester) async {
    final button = find.byKey(GameEditScreen.saveKey);
    await reveal(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();
  }

  Future<void> toggle(WidgetTester tester, String segment) async {
    final finder = find.descendant(
      of: find.byKey(GameEditScreen.descriptionModeKey),
      matching: find.text(segment),
    );
    await reveal(tester, finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder inSnackBar(String copy) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(copy));

  Finder inFailure(String copy) => find.descendant(
    of: find.byKey(GameEditScreen.failureKey),
    matching: find.text(copy),
  );

  /// Whether the text field of [control] has keyboard focus.
  bool focused(WidgetTester tester, String control) => tester
      .widget<EditableText>(
        find.descendant(
          of: field(control),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasPrimaryFocus;

  int reads() => remote.calls.where((c) => c.startsWith('fetchGame')).length;

  testWidgets("opens with the game's values, a field each, in order", (
    tester,
  ) async {
    serve();
    await open(tester);

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.map((f) => f.decoration?.labelText), [
      'Title',
      'Subtitle',
      'Description',
      'Image URL',
      'Thumbnail URL',
      'Year published',
      'Fewest players',
      'Most players',
      'Shortest play time (minutes)',
      'Longest play time (minutes)',
      'Minimum age',
      'Complexity',
    ]);
    expect(fields.map((f) => f.controller?.text), [
      'Catan',
      'Trade, build, settle',
      'Settle the island.',
      'https://example.com/catan.jpg',
      'https://example.com/catan-small.jpg',
      '1995',
      '3',
      '4',
      '60',
      '120',
      '10',
      '2.3',
    ]);
    // Numbers take a number keyboard, complexity one with a decimal point;
    // the addresses a URL keyboard, and the description new lines.
    expect(fields.map((f) => f.keyboardType), [
      TextInputType.text,
      TextInputType.text,
      TextInputType.multiline,
      TextInputType.url,
      TextInputType.url,
      TextInputType.number,
      TextInputType.number,
      TextInputType.number,
      TextInputType.number,
      TextInputType.number,
      TextInputType.number,
      const TextInputType.numberWithOptions(decimal: true),
    ]);
    expect(find.text('Edit game'), findsOneWidget);
    expect(reads(), 1);
  });

  testWidgets('saving a changed title calls updateGame with only the title '
      'and leaves with saved=true', (tester) async {
    serve();
    answer((_) => _catan.copyWith(title: 'Catan: Revised'));
    await open(tester);

    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);
    await tester.pumpAndSettle();

    expect(remote.updates, [
      const GameUpdate(id: 'g_catan', title: 'Catan: Revised'),
    ]);
    expect(saves, 1);
    expect(leaves, [true]);
    expect(results, [true]);
    expect(find.byType(GameEditScreen), findsNothing);
  });

  testWidgets('Game updated SnackBar shows after a changed save', (
    tester,
  ) async {
    serve();
    answer((_) => _catan.copyWith(title: 'Catan: Revised'));
    await open(tester);

    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);
    await tester.pumpAndSettle();

    expect(inSnackBar(_savedCopy), findsOneWidget);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('unchanged save leaves without a SnackBar', (tester) async {
    serve();
    await open(tester);

    await save(tester);
    await tester.pumpAndSettle();

    expect(remote.updates, isEmpty);
    expect(saves, 0);
    expect(leaves, [false]);
    expect(results, [false]);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(GameEditScreen), findsNothing);
  });

  testWidgets('invalid submit focuses the first error', (tester) async {
    serve();
    await open(tester);

    await type(tester, GameEditControls.minPlayers, '0');
    // A later field wrong too, and holding the focus as Save is pressed.
    await type(tester, GameEditControls.complexity, '0');
    expect(focused(tester, GameEditControls.complexity), isTrue);
    await save(tester);
    await tester.pumpAndSettle();

    expect(remote.updates, isEmpty);
    expect(leaves, isEmpty);
    expect(focused(tester, GameEditControls.minPlayers), isTrue);
    expect(
      find.descendant(
        of: field(GameEditControls.minPlayers),
        matching: find.text(_wholeNumberCopy),
      ),
      findsOneWidget,
    );
    expect(find.text('Enter a number above 0'), findsOneWidget);
  });

  testWidgets('Enter on the last field saves, as Save does', (tester) async {
    serve();
    answer((_) => _catan.copyWith(title: 'Catan: Revised'));
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    await type(tester, GameEditControls.complexity, '2.5');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(remote.updates, [
      const GameUpdate(
        id: 'g_catan',
        title: 'Catan: Revised',
        complexity: 2.5,
      ),
    ]);
    expect(leaves, [true]);
  });

  testWidgets('Enter on the last field with an error refuses as Save does', (
    tester,
  ) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.minPlayers, '0');
    await type(tester, GameEditControls.complexity, '0');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(remote.updates, isEmpty);
    expect(leaves, isEmpty);
    expect(focused(tester, GameEditControls.minPlayers), isTrue);
    expect(find.text('Enter a number above 0'), findsOneWidget);
  });

  testWidgets('Enter on the last field offline sends nothing', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.complexity, '2.5');
    offline.value = true;
    await tester.pumpAndSettle();

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(remote.updates, isEmpty);
    expect(leaves, isEmpty);
  });

  testWidgets('each refusal names what the field wants', (tester) async {
    serve();
    await open(tester);

    await type(tester, GameEditControls.title, '  ');
    await type(tester, GameEditControls.image, 'example.com/catan.jpg');
    await type(tester, GameEditControls.maxPlayers, '2');
    await save(tester);
    await tester.pumpAndSettle();

    expect(find.text('Enter a title'), findsOneWidget);
    expect(
      find.text('Enter a web address starting with http:// or https://'),
      findsOneWidget,
    );
    expect(find.text('Must be at least 3'), findsOneWidget);

    // Not a whole number, and below the fewest: the first is what to fix.
    await type(tester, GameEditControls.maxPlayers, '0');
    expect(
      find.descendant(
        of: field(GameEditControls.maxPlayers),
        matching: find.text(_wholeNumberCopy),
      ),
      findsOneWidget,
    );
    expect(find.text('Must be at least 3'), findsNothing);
    expect(remote.updates, isEmpty);
  });

  testWidgets('the least it may be is written as numbers are', (tester) async {
    serve();
    await open(tester);

    await type(tester, GameEditControls.minPlayTime, '1200');
    await type(tester, GameEditControls.maxPlayTime, '60');
    await save(tester);
    await tester.pumpAndSettle();

    // Grouped like the description's count, "1,234 of 20,000".
    expect(
      find.descendant(
        of: field(GameEditControls.maxPlayTime),
        matching: find.text('Must be at least 1,200'),
      ),
      findsOneWidget,
    );
    expect(remote.updates, isEmpty);
  });

  testWidgets('invalid failure banner shows above Save and an edit clears it', (
    tester,
  ) async {
    serve();
    answer(
      (_) => throw const GamesRemotePermanentException('no', statusCode: 400),
    );
    await open(tester);

    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);
    await tester.pumpAndSettle();

    expect(inFailure(_failedTitle), findsOneWidget);
    expect(inFailure(_invalidCopy), findsOneWidget);
    expect(
      tester.getRect(find.byKey(GameEditScreen.failureKey)).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(GameEditScreen.saveKey)).top,
      ),
    );
    expect(leaves, isEmpty);
    expect(find.byType(GameEditScreen), findsOneWidget);

    await type(tester, GameEditControls.subtitle, 'Trade, build');

    expect(find.byKey(GameEditScreen.failureKey), findsNothing);
    // The form is never read again under the user's edits.
    expect(reads(), 1);
  });

  testWidgets('each failed save says why under the one title', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');

    for (final (thrown, copy) in [
      (
        const GamesRemoteTransientException('down'),
        "Couldn't reach the server. Your edits are still here.",
      ),
      (
        const GamesForbiddenException('no', statusCode: 403),
        'You can no longer edit this game.',
      ),
      (Exception('boom'), 'Something went wrong. Try again.'),
    ]) {
      answer((_) => throw thrown);
      await save(tester);
      await tester.pumpAndSettle();
      expect(inFailure(_failedTitle), findsOneWidget);
      expect(inFailure(copy), findsOneWidget, reason: '$thrown');
    }
    expect(leaves, isEmpty);
  });

  testWidgets('back with edits asks; Keep editing stays; Discard leaves with '
      'saved=false', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(_leaveTitle), findsOneWidget);
    expect(find.text(_leaveBody), findsOneWidget);

    await tester.tap(find.byKey(GameEditScreen.keepEditingKey));
    await tester.pumpAndSettle();
    expect(find.text(_leaveTitle), findsNothing);
    expect(find.byType(GameEditScreen), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      'Catan: Revised',
    );
    expect(leaves, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(GameEditScreen.discardKey));
    await tester.pumpAndSettle();

    expect(leaves, [false]);
    expect(results, [false]);
    expect(find.byType(GameEditScreen), findsNothing);
    expect(remote.updates, isEmpty);
  });

  testWidgets('back untouched leaves at once', (tester) async {
    serve();
    await open(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text(_leaveTitle), findsNothing);
    expect(find.byType(GameEditScreen), findsNothing);
    // The pop was the user's, not the page's.
    expect(leaves, isEmpty);
    expect(results, [null]);
  });

  testWidgets('back with every edit undone leaves at once', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.subtitle, 'x');
    await type(tester, GameEditControls.subtitle, 'Trade, build, settle');

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text(_leaveTitle), findsNothing);
    expect(find.byType(GameEditScreen), findsNothing);
    expect(results, [null]);
  });

  testWidgets('system back with edits asks too', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.subtitle, 'Trade');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text(_leaveTitle), findsOneWidget);
    // Back again closes the question, and the page stays.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_leaveTitle), findsNothing);
    expect(find.byType(GameEditScreen), findsOneWidget);
    expect(leaves, isEmpty);
  });

  testWidgets('back while a save is on its way waits for its answer', (
    tester,
  ) async {
    serve();
    final reply = Completer<Game>();
    answer((_) => reply.future);
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_leaveTitle), findsNothing);
    expect(find.byType(GameEditScreen), findsOneWidget);

    reply.complete(_catan.copyWith(title: 'Catan: Revised'));
    await tester.pumpAndSettle();
    expect(leaves, [true]);
    expect(inSnackBar(_savedCopy), findsOneWidget);
  });

  testWidgets('a save that fails after a refused back stays, says why, and '
      'can be sent again', (tester) async {
    serve();
    final reply = Completer<Game>();
    answer((_) => reply.future);
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_leaveTitle), findsNothing);

    reply.completeError(const GamesRemoteTransientException('down'));
    await tester.pumpAndSettle();

    expect(find.byType(GameEditScreen), findsOneWidget);
    expect(leaves, isEmpty);
    expect(results, isEmpty);
    expect(inFailure(_failedTitle), findsOneWidget);
    expect(find.text(_leaveTitle), findsNothing);
    final button = find.descendant(
      of: find.byKey(GameEditScreen.saveKey),
      matching: find.byType(FilledButton),
    );
    await reveal(tester, button);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);

    // The refused back left nothing behind: the next one asks.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(_leaveTitle), findsOneWidget);
  });

  testWidgets('a game gone by the time it is saved leaves with saved=true, '
      'and says nothing', (tester) async {
    serve();
    answer((_) => throw const GameNotFoundException('gone', statusCode: 404));
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    remote.onFetchGame = (_) async =>
        throw const GameNotFoundException('gone', statusCode: 404);
    await save(tester);
    await tester.pumpAndSettle();

    // The game's page is told, to read the game again and find it gone.
    expect(saves, 1);
    expect(leaves, [true]);
    expect(results, [true]);
    expect(find.byType(SnackBar), findsNothing);
  });

  // A timeout can come after the server wrote the save: the page reads the
  // game to tell, and a save that landed is one, not a failure the user
  // might "fix" by typing the old value back.
  testWidgets('a save that timed out but landed is said, and leaves', (
    tester,
  ) async {
    serve();
    answer((_) => throw const GamesRemoteTransientException('timeout'));
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    serve(_catan.copyWith(title: 'Catan: Revised'));
    await save(tester);
    await tester.pumpAndSettle();

    expect(inSnackBar(_savedCopy), findsOneWidget);
    expect(saves, 1);
    expect(leaves, [true]);
  });

  // The server answers a route it doesn't have with the same 404.
  testWidgets('a save answered 404 for a game a read still finds keeps the '
      'form and its edits', (tester) async {
    serve();
    answer(
      (_) => throw const GameNotFoundException('no route', statusCode: 404),
    );
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);
    await tester.pumpAndSettle();

    expect(saves, 0);
    expect(leaves, isEmpty);
    expect(inFailure(_failedTitle), findsOneWidget);
    expect(find.text('Catan: Revised'), findsOneWidget);
  });

  // As Settings, opened from the menu over the page while it saves:
  // leaving would pop that page instead.
  for (final (name, reply, copy) in [
    ('a save', null, _savedCopy),
    (
      'a game gone',
      const GameNotFoundException('gone', statusCode: 404),
      _failedTitle,
    ),
  ]) {
    testWidgets('$name answered under another page is said, and the page '
        'on top stays', (tester) async {
      serve();
      final held = Completer<Game>();
      answer((_) => held.future);
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await save(tester);

      final context = tester.element(field(GameEditControls.title));
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('covering')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      if (reply != null) {
        remote.onFetchGame = (_) async => throw reply;
        held.completeError(reply);
      } else {
        held.complete(_catan.copyWith(title: 'Catan: Revised'));
      }
      await tester.pumpAndSettle();

      expect(find.text('covering'), findsOneWidget);
      expect(inSnackBar(copy), findsOneWidget);
      expect(saves, 1);
      expect(leaves, isEmpty);

      // Back from the page on top: the page leaves then, unasked.
      Navigator.of(tester.element(find.text('covering'))).pop();
      await tester.pumpAndSettle();
      expect(leaves, [true]);
      expect(results, [true]);
      expect(find.byType(GameEditScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
      expect(find.text(_leaveTitle), findsNothing);
    });
  }

  testWidgets('a failed save under another page stays, said on the page', (
    tester,
  ) async {
    serve();
    final held = Completer<Game>();
    answer((_) => held.future);
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    await save(tester);

    final context = tester.element(field(GameEditControls.title));
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('covering')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    held.completeError(const GamesRemoteTransientException('down'));
    await tester.pumpAndSettle();
    expect(find.text('covering'), findsOneWidget);

    Navigator.of(tester.element(find.text('covering'))).pop();
    await tester.pumpAndSettle();
    expect(inFailure(_failedTitle), findsOneWidget);
    expect(leaves, isEmpty);
  });

  testWidgets('Preview renders the typed Markdown', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.description, '**bold** move');

    await toggle(tester, 'Preview');

    final preview = find.byKey(GameEditScreen.previewKey);
    expect(preview, findsOneWidget);
    expect(field(GameEditControls.description), findsNothing);
    var bold = false;
    for (final text in tester.widgetList<RichText>(
      find.descendant(of: preview, matching: find.byType(RichText)),
    )) {
      text.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text == 'bold' &&
            span.style?.fontWeight == FontWeight.bold) {
          bold = true;
        }
        return !bold;
      });
    }
    expect(bold, isTrue);

    // Writing again finds the text as it was.
    await toggle(tester, 'Write');
    expect(find.byKey(GameEditScreen.previewKey), findsNothing);
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: field(GameEditControls.description),
              matching: find.byType(TextField),
            ),
          )
          .controller
          ?.text,
      '**bold** move',
    );
  });

  testWidgets('an empty description previews as nothing yet', (tester) async {
    serve();
    await open(tester);
    await type(tester, GameEditControls.description, '  ');

    await toggle(tester, 'Preview');

    expect(
      find.descendant(
        of: find.byKey(GameEditScreen.previewKey),
        matching: find.text('Nothing to preview yet.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a description too long to save, previewed: Save goes back to '
      'Write and focuses it', (tester) async {
    serve();
    await open(tester);
    // 20,001 characters, in words, which lay out faster than one long one.
    await type(tester, GameEditControls.description, '${'word ' * 4000}x');
    await toggle(tester, 'Preview');

    await save(tester);
    await tester.pumpAndSettle();

    expect(remote.updates, isEmpty);
    expect(find.byKey(GameEditScreen.previewKey), findsNothing);
    expect(focused(tester, GameEditControls.description), isTrue);
    expect(find.text(_tooLongCopy), findsOneWidget);
  });

  testWidgets('the description count follows the typing, in UTF-16 units', (
    tester,
  ) async {
    serve();
    await open(tester);
    Finder count(String copy) => find.descendant(
      of: find.byKey(GameEditScreen.descriptionCountKey),
      matching: find.text(copy),
      matchRoot: true,
    );
    expect(count('18 of 20,000 characters'), findsOneWidget);

    await type(tester, GameEditControls.description, 'x' * 1234);
    expect(count('1,234 of 20,000 characters'), findsOneWidget);

    // A die is one character on screen and two to the server.
    await type(tester, GameEditControls.description, '\u{1F3B2}');
    expect(count('2 of 20,000 characters'), findsOneWidget);

    // The preview keeps it.
    await toggle(tester, 'Preview');
    expect(count('2 of 20,000 characters'), findsOneWidget);
  });

  testWidgets('re-import note is shown, above Save', (tester) async {
    serve();
    await open(tester);

    final note = find.byKey(GameEditScreen.reimportNoteKey);
    await reveal(tester, note);
    expect(
      find.descendant(
        of: note,
        matching: find.text(_reimportNote),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    expect(
      tester.getRect(note).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(GameEditScreen.saveKey)).top,
      ),
    );
  });

  testWidgets('re-import note is read with Save, and not on its own', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    serve();
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    final button = find.descendant(
      of: find.byKey(GameEditScreen.saveKey),
      matching: find.byType(FilledButton),
    );
    await reveal(tester, button);

    // Tab lands on Save, never on the line above it.
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Save',
        hint: _reimportNote,
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    expect(find.text(_reimportNote), findsOneWidget);
    expect(find.bySemanticsLabel(_reimportNote), findsNothing);
    semantics.dispose();
  });

  testWidgets('offline, Save reads why first, then the re-import note', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    offline.value = true;
    serve();
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');
    final button = find.descendant(
      of: find.byKey(GameEditScreen.saveKey),
      matching: find.byType(FilledButton),
    );
    await reveal(tester, button);

    // One node, one hint: the connection's reason stays first.
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Save',
        hint: '$_onlineOnlyCopy\n$_reimportNote',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    semantics.dispose();
  });

  testWidgets('Write and Preview are read as the description', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    serve();
    await open(tester);
    final mode = find.byKey(GameEditScreen.descriptionModeKey);
    await reveal(tester, mode);

    // A group named for the field it switches, around both choices, so a
    // screen reader hears what Write and Preview are for before them.
    final group = tester.getSemantics(
      find.ancestor(of: mode, matching: find.byType(Semantics)).first,
    );
    expect(group.label, 'Description');
    for (final segment in ['Write', 'Preview']) {
      final node = tester.getSemantics(
        find.descendant(of: mode, matching: find.text(segment)),
      );
      var ancestor = node.parent;
      while (ancestor != null && ancestor != group) {
        ancestor = ancestor.parent;
      }
      expect(ancestor, same(group), reason: segment);
    }
    semantics.dispose();
  });

  testWidgets("the thumbnail's note is read with its field", (tester) async {
    final semantics = tester.ensureSemantics();
    serve();
    await open(tester);
    await reveal(tester, field(GameEditControls.thumbnail));

    expect(
      tester.getSemantics(
        find.descendant(
          of: field(GameEditControls.thumbnail),
          matching: find.byType(EditableText),
        ),
      ),
      isSemantics(
        isTextField: true,
        label: 'Thumbnail URL',
        hint: _thumbnailHelper,
      ),
    );
    // Shown once, and not read again on its own.
    expect(find.text(_thumbnailHelper), findsOneWidget);
    expect(find.bySemanticsLabel(_thumbnailHelper), findsNothing);
    semantics.dispose();
  });

  testWidgets('not allowed shows the empty state, no form', (tester) async {
    access.current = _mayUpdate(AccessExtent.none);
    serve();
    await open(tester);

    expect(find.byKey(GameEditScreen.notAllowedKey), findsOneWidget);
    expect(find.text("You can't edit this game"), findsOneWidget);
    expect(
      find.text(
        "You don't have permission to change this game's details.",
      ),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(GameEditScreen.saveKey), findsNothing);
  });

  group('access not yet answered', () {
    setUp(() {
      serve();
      access = FakeCallerAccessRepository();
    });

    testWidgets('asks again and shows Try again, never a refusal; an answer '
        'that allows it opens the form', (tester) async {
      await open(tester);

      expect(access.refreshCount, 1);
      expect(find.byKey(GameEditScreen.notAllowedKey), findsNothing);
      expect(find.byKey(GameEditScreen.accessUnknownKey), findsOneWidget);
      expect(find.text("Couldn't load this game"), findsOneWidget);
      expect(field(GameEditControls.title), findsNothing);

      access.current = _mayUpdate(AccessExtent.all);
      await tester.pumpAndSettle();

      expect(find.byKey(GameEditScreen.accessUnknownKey), findsNothing);
      expect(field(GameEditControls.title), findsOneWidget);
      // The game isn't read again for it.
      expect(reads(), 1);
    });

    testWidgets('an answer that refuses it says so', (tester) async {
      await open(tester);

      access.current = _mayUpdate(AccessExtent.none);
      await tester.pumpAndSettle();

      expect(find.byKey(GameEditScreen.notAllowedKey), findsOneWidget);
      expect(field(GameEditControls.title), findsNothing);
    });

    testWidgets('Try again reads and asks again', (tester) async {
      await open(tester);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(reads(), 2);
      expect(access.refreshCount, 2);
      expect(find.byKey(GameEditScreen.accessUnknownKey), findsOneWidget);
    });
  });

  testWidgets('a refusal opens the form once the access allows it', (
    tester,
  ) async {
    access.current = _mayUpdate(AccessExtent.none);
    serve();
    await open(tester);
    expect(find.byKey(GameEditScreen.notAllowedKey), findsOneWidget);

    access.current = _mayUpdate(AccessExtent.all);
    await tester.pumpAndSettle();

    expect(find.byKey(GameEditScreen.notAllowedKey), findsNothing);
    expect(field(GameEditControls.title), findsOneWidget);
  });

  testWidgets('a game the user created opens with update on their own', (
    tester,
  ) async {
    access.current = _mayUpdate(AccessExtent.some);
    serve(_catan.copyWith(createdById: 'u1'));
    await tester.pumpWidget(
      localized(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (routeContext) => GameEditScreen(
                    gameId: 'g_catan',
                    remote: remote,
                    access: access,
                    userId: () => 'u1',
                    session: lease,
                    onSaved: () {},
                    onLeave: (_) {},
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(field(GameEditControls.title), findsOneWidget);
  });

  testWidgets('unavailable shows its own empty state, no form', (tester) async {
    remote.onFetchGame = (_) async =>
        throw const GameNotFoundException('gone', statusCode: 404);
    await open(tester);

    expect(find.byKey(GameEditScreen.unavailableKey), findsOneWidget);
    expect(find.text("This game isn't available"), findsOneWidget);
    expect(
      find.text('It may have been removed, or you may no longer see it.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a failed read shows the error state, and Try again reads '
      'again', (tester) async {
    var answered = 0;
    remote.onFetchGame = (_) async {
      if (answered++ == 0) throw const GamesRemoteTransientException('down');
      return (game: _catan, platformGames: const <PlatformGame>[]);
    };
    await open(tester);

    expect(find.byType(BgeErrorState), findsOneWidget);
    expect(find.text("Couldn't load this game"), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(reads(), 2);
    expect(field(GameEditControls.title), findsOneWidget);
  });

  testWidgets('Save is disabled offline', (tester) async {
    offline.value = true;
    serve();
    await open(tester);
    await type(tester, GameEditControls.title, 'Catan: Revised');

    final button = find.descendant(
      of: find.byKey(GameEditScreen.saveKey),
      matching: find.byType(FilledButton),
    );
    await reveal(tester, button);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(find.text(_onlineOnlyCopy), findsOneWidget);

    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(remote.updates, isEmpty);
  });

  // The router taking the route without a pop (the browser's Back, a tab)
  // asks the page's guard first, which the router stands in for here.
  group('the leave guard', () {
    Finder question() => find.text(_leaveTitle);

    testWidgets('an untouched form lets the route go at once', (tester) async {
      serve();
      await open(tester);

      expect(guard.mayLeave(), isTrue);
      expect(question(), findsNothing);
    });

    testWidgets('a form with every edit undone lets the route go at once', (
      tester,
    ) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.subtitle, 'x');
      await type(tester, GameEditControls.subtitle, 'Trade, build, settle');

      expect(guard.mayLeave(), isTrue);
      expect(question(), findsNothing);
    });

    testWidgets('edits ask: Keep editing keeps the route, Discard lets it go '
        'and asks nothing more', (tester) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');

      final kept = guard.mayLeave();
      await tester.pumpAndSettle();
      expect(kept, isA<Future<bool>>());
      expect(question(), findsOneWidget);
      await tester.tap(find.byKey(GameEditScreen.keepEditingKey));
      await tester.pumpAndSettle();
      expect(await kept, isFalse);
      expect(question(), findsNothing);
      expect(find.byType(GameEditScreen), findsOneWidget);

      final discarded = guard.mayLeave();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(GameEditScreen.discardKey));
      await tester.pumpAndSettle();
      expect(await discarded, isTrue);
      // The router takes the route: the page doesn't leave by itself.
      expect(leaves, isEmpty);
      expect(guard.mayLeave(), isTrue);
    });

    testWidgets('a save on its way holds the route and asks nothing', (
      tester,
    ) async {
      serve();
      final reply = Completer<Game>();
      answer((_) => reply.future);
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await save(tester);

      expect(guard.mayLeave(), isFalse);
      // Not a settle: Save's spinner turns while the save is on its way.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(question(), findsNothing);

      reply.complete(_catan.copyWith(title: 'Catan: Revised'));
      await tester.pumpAndSettle();
      expect(leaves, [true]);
    });

    testWidgets('a save on its way holds the route with nothing edited, as '
        'one that only fills the thumbnail', (tester) async {
      serve(_catan.copyWith(thumbnail: null));
      final reply = Completer<Game>();
      answer((_) => reply.future);
      await open(tester);
      await save(tester);
      expect(remote.updates.single.thumbnail, _catan.image);

      expect(guard.mayLeave(), isFalse);
      final context = tester.element(field(GameEditControls.title));
      await Navigator.of(context).maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GameEditScreen), findsOneWidget);
      expect(question(), findsNothing);

      reply.completeError(const GamesRemoteTransientException('down'));
      await tester.pumpAndSettle();
      // The failure is on the page, to try again.
      expect(inFailure(_failedTitle), findsOneWidget);
      expect(leaves, isEmpty);
    });

    testWidgets('a saved form lets the route go unasked', (tester) async {
      serve();
      final reply = Completer<Game>();
      answer((_) => reply.future);
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await save(tester);
      final context = tester.element(field(GameEditControls.title));
      final bloc = BlocProvider.of<GameEditBloc>(context);

      reply.complete(_catan.copyWith(title: 'Catan: Revised'));
      await bloc.stream.firstWhere((state) => state is GameEditSaved);

      expect(guard.mayLeave(), isTrue);
      await tester.pumpAndSettle();
      expect(question(), findsNothing);
    });

    testWidgets('once the session has ended, the route goes unasked', (
      tester,
    ) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');

      lease.isLive = false;

      expect(guard.mayLeave(), isTrue);
      await tester.pumpAndSettle();
      expect(question(), findsNothing);
    });

    testWidgets("Discard after Back's question lets the router's own pop "
        'through unasked', (tester) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(GameEditScreen.discardKey));
      // As go_router asks the route's guard while it carries the pop out.
      expect(guard.mayLeave(), isTrue);
      await tester.pumpAndSettle();

      expect(question(), findsNothing);
      expect(leaves, [false]);
    });

    testWidgets("the router while Back's question is open waits on the one "
        'answer', (tester) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await tester.pageBack();
      await tester.pumpAndSettle();

      final kept = guard.mayLeave();
      await tester.pumpAndSettle();
      expect(question(), findsOneWidget);
      await tester.tap(find.byKey(GameEditScreen.keepEditingKey));
      await tester.pumpAndSettle();

      expect(await kept, isFalse);
      expect(question(), findsNothing);
      expect(find.byType(GameEditScreen), findsOneWidget);
      expect(leaves, isEmpty);
    });

    testWidgets("a second ask while the router's question is open waits on "
        'the one answer, and leaves the route to the router', (tester) async {
      serve();
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      final discarded = guard.mayLeave();
      await tester.pumpAndSettle();

      // As the browser's Back pressed twice: no second question.
      final again = guard.mayLeave();
      await tester.pumpAndSettle();
      expect(question(), findsOneWidget);
      await tester.tap(find.byKey(GameEditScreen.discardKey));
      await tester.pumpAndSettle();

      expect(await discarded, isTrue);
      expect(await again, isTrue);
      expect(leaves, isEmpty);
    });
  });

  // The edit page sits in the shell's own navigator, under its own
  // messenger (#414), and the question goes on the root navigator.
  group('under a shell navigator', () {
    final shellMessenger = GlobalKey<ScaffoldMessengerState>();
    final shellNavigator = GlobalKey<NavigatorState>();

    Widget shell() => localized(
      home: Scaffold(
        body: ScaffoldMessenger(
          key: shellMessenger,
          child: Navigator(
            key: shellNavigator,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => push(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> openInShell(WidgetTester tester) async {
      await tester.pumpWidget(shell());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(shellNavigator),
          matching: find.byType(GameEditScreen),
        ),
        findsOneWidget,
      );
    }

    testWidgets('the question covers the shell, and Discard leaves the page '
        'from its own navigator', (tester) async {
      serve();
      await openInShell(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(shellNavigator),
          matching: find.byType(AlertDialog),
        ),
        findsNothing,
      );

      await tester.tap(find.byKey(GameEditScreen.discardKey));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(GameEditScreen), findsNothing);
      expect(leaves, [false]);
      expect(results, [false]);
      expect(find.text('open'), findsOneWidget);
    });

    // The router can take the page with the question open, as the browser's
    // Back does on the web, and the question, on the root navigator, stays.
    testWidgets('Discard after the page was taken goes nowhere', (
      tester,
    ) async {
      serve();
      await openInShell(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      shellNavigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(GameEditScreen), findsOneWidget);
      await tester.tap(find.byKey(GameEditScreen.discardKey));
      await tester.pumpAndSettle();

      expect(leaves, isEmpty);
      expect(results, [null]);
      expect(find.byType(GameEditScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets("Game updated shows on the shell's messenger", (tester) async {
      serve();
      answer((_) => _catan.copyWith(title: 'Catan: Revised'));
      await openInShell(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');

      await save(tester);
      await tester.pumpAndSettle();

      expect(leaves, [true]);
      expect(
        find.descendant(
          of: find.byKey(shellMessenger),
          matching: inSnackBar(_savedCopy),
        ),
        findsOneWidget,
      );
    });
  });

  // Taken away mid-save by something PopScope doesn't hear, such as a `go`
  // elsewhere: the page's save still says how it went, on the page beneath,
  // and goes nowhere (#464).
  group('left mid-save', () {
    late Completer<Game> reply;
    late GameEditBloc bloc;

    Future<void> saveThenLeave(WidgetTester tester) async {
      serve();
      reply = Completer<Game>();
      answer((_) => reply.future);
      await open(tester);
      await type(tester, GameEditControls.title, 'Catan: Revised');
      await save(tester);
      final context = tester.element(field(GameEditControls.title));
      bloc = BlocProvider.of<GameEditBloc>(context);
      expect(bloc.state, isA<GameEditSaving>());

      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(find.byType(GameEditScreen), findsNothing);
    }

    Future<bool> closed(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      return bloc.isClosed;
    }

    testWidgets('the save is still said, and nothing more', (tester) async {
      await saveThenLeave(tester);
      expect(await closed(tester), isFalse);

      reply.complete(_catan.copyWith(title: 'Catan: Revised'));
      await tester.pumpAndSettle();

      expect(inSnackBar(_savedCopy), findsOneWidget);
      // The game's page still hears of it, to read the game again.
      expect(saves, 1);
      expect(leaves, isEmpty);
      expect(await closed(tester), isTrue);
    });

    testWidgets('a failure is said by its title', (tester) async {
      await saveThenLeave(tester);

      reply.completeError(const GamesRemoteTransientException('down'));
      await tester.pumpAndSettle();

      expect(inSnackBar(_failedTitle), findsOneWidget);
      expect(saves, 0);
      expect(leaves, isEmpty);
      expect(await closed(tester), isTrue);
    });

    testWidgets('nothing is said once the session has ended', (tester) async {
      await saveThenLeave(tester);
      lease.isLive = false;

      reply.complete(_catan.copyWith(title: 'Catan: Revised'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(leaves, isEmpty);
      expect(await closed(tester), isTrue);
    });

    // The popped route stays mounted through its exit, and its listener
    // hears a save that lands there: said once, as it would be once the
    // page had gone, and the page doesn't leave again, which would pop the
    // page beneath (#464).
    for (final (name, fails, copy) in [
      ('lands', false, _savedCopy),
      ('fails', true, _failedTitle),
    ]) {
      testWidgets("a save that $name on the route's way out is said once, "
          'and goes nowhere', (tester) async {
        serve();
        reply = Completer<Game>();
        answer((_) => reply.future);
        await open(tester);
        await type(tester, GameEditControls.title, 'Catan: Revised');
        await save(tester);
        final context = tester.element(field(GameEditControls.title));
        bloc = BlocProvider.of<GameEditBloc>(context);

        Navigator.of(context).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(GameEditScreen), findsOneWidget);

        if (fails) {
          reply.completeError(const GamesRemoteTransientException('down'));
        } else {
          reply.complete(_catan.copyWith(title: 'Catan: Revised'));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // Still on its way out, and one bar said, drawn in each page's
        // Scaffold while both are up.
        expect(find.byType(GameEditScreen), findsOneWidget);
        final said = {
          for (final bar in tester.widgetList<SnackBar>(find.byType(SnackBar)))
            bar.key,
        };
        expect(said, hasLength(1));
        await tester.pumpAndSettle();

        expect(inSnackBar(copy), findsOneWidget);
        expect(leaves, isEmpty);
        expect(results, [null]);
        expect(find.text('open'), findsOneWidget);
        expect(await closed(tester), isTrue);
      });
    }
  });

  group('accessibility audit', () {
    // GameEditScreen, opened from the page beneath it.
    Future<void> show(WidgetTester tester) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(GameEditScreen), findsOneWidget);
    }

    // The form runs several screens tall at 320dp × 2.0, and a scroll that
    // shows its end leaves a field half under the top edge, which Flutter's
    // tap-target check fails at its clipped size. So a state on the whole
    // form is audited in a view tall enough to hold it.
    Future<void> wholePage(
      WidgetTester tester,
      Future<void> Function(WidgetTester tester) reach,
    ) async {
      await useWholePage(tester, height: 12000);
      await reach(tester);
      await tester.pumpAndSettle();
      expectWholePage(tester);
    }

    Widget build(ThemeData theme) => harness(theme: theme);

    group('a game to edit', () {
      setUp(serve);

      auditScreen('editing', build: build, arrange: show);

      auditScreen(
        'editing, whole page',
        build: build,
        arrange: (tester) => wholePage(tester, show),
      );

      auditScreen(
        'previewing, whole page',
        build: build,
        arrange: (tester) => wholePage(tester, (tester) async {
          await show(tester);
          await type(tester, GameEditControls.description, '**Bold** move');
          await toggle(tester, 'Preview');
        }),
      );

      auditScreen(
        'every field refused, whole page',
        build: build,
        arrange: (tester) => wholePage(tester, (tester) async {
          await show(tester);
          await type(tester, GameEditControls.title, '');
          await type(tester, GameEditControls.image, 'catan.jpg');
          await type(tester, GameEditControls.maxPlayers, '2');
          await type(tester, GameEditControls.complexity, '0');
          await save(tester);
        }),
      );

      auditScreen(
        'a refused save, whole page',
        build: build,
        arrange: (tester) => wholePage(tester, (tester) async {
          answer(
            (_) => throw const GamesRemotePermanentException(
              'no',
              statusCode: 400,
            ),
          );
          await show(tester);
          await type(tester, GameEditControls.title, 'Catan: Revised');
          await save(tester);
        }),
      );

      auditScreen(
        'offline, whole page',
        build: build,
        arrange: (tester) => wholePage(tester, (tester) async {
          offline.value = true;
          await show(tester);
        }),
      );

      auditScreen(
        'the leave question',
        build: build,
        arrange: (tester) async {
          await show(tester);
          await type(tester, GameEditControls.subtitle, 'Trade');
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.text(_leaveTitle), findsOneWidget);
        },
      );
    });

    group('a game this user may not edit', () {
      setUp(() {
        access.current = _mayUpdate(AccessExtent.none);
        serve();
      });

      auditScreen('not allowed', build: build, arrange: show);
    });

    group('a game the server no longer has', () {
      setUp(
        () =>
            remote.onFetchGame = (_) async =>
                throw const GameNotFoundException('gone', statusCode: 404),
      );

      auditScreen('unavailable', build: build, arrange: show);
    });

    group('access that has no answer', () {
      setUp(() {
        serve();
        access = FakeCallerAccessRepository();
      });

      auditScreen('access unknown', build: build, arrange: show);
    });

    group('a read that failed', () {
      setUp(
        () =>
            remote.onFetchGame = (_) async =>
                throw const GamesRemoteTransientException('down'),
      );

      auditScreen('load failed', build: build, arrange: show);
    });
  });
}
