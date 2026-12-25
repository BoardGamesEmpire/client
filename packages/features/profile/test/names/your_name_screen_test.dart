import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/harness.dart';

const _savedCopy = 'Name saved.';
const _notSavedTitle = 'Name not saved';
const _note =
    "Your display name and username don't change. People who find you in "
    'search see these names too.';
const _unreachable =
    "Couldn't reach the server. Check your connection and try again.";

void main() {
  late List<OwnNamesPatch> sent;
  late int reloads;
  Exception? saveError;
  Completer<void>? heldSave;
  Completer<void>? heldReload;

  setUp(() {
    sent = [];
    reloads = 0;
    saveError = null;
    heldSave = null;
    heldReload = null;
  });

  Widget app({
    String? firstName = 'Ada',
    String? lastName = 'Lovelace',
    Future<bool> Function()? confirmSession,
    ThemeData? theme,
    bool offline = false,
  }) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: ProfileLocalizations.localizationsDelegates,
    supportedLocales: ProfileLocalizations.supportedLocales,
    builder: (context, child) => BgeConnectivityScope(
      offline: offline,
      noticeShowing: offline,
      onlineOnlyReason: onlineOnlyCopy,
      child: child!,
    ),
    home: YourNameScreen(
      firstName: firstName,
      lastName: lastName,
      save: (patch) async {
        sent.add(patch);
        await heldSave?.future;
        if (saveError case final error?) throw error;
      },
      reloadSession: () async {
        reloads++;
        await heldReload?.future;
      },
      confirmSession: confirmSession,
    ),
  );

  Finder field(Key key) =>
      find.descendant(of: find.byKey(key), matching: find.byType(EditableText));
  final first = field(YourNameScreen.firstNameKey);
  final last = field(YourNameScreen.lastNameKey);
  final save = find.descendant(
    of: find.byKey(YourNameScreen.saveKey),
    matching: find.byType(FilledButton),
  );

  EditableText editable(WidgetTester tester, Finder finder) =>
      tester.widget<EditableText>(finder);
  String textOf(WidgetTester tester, Finder finder) =>
      editable(tester, finder).controller.text;

  Future<void> tapSave(WidgetTester tester) async {
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, Finder finder, String text) async {
    await tester.enterText(finder, text);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the title, the names from the session, the note and '
      'Save', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Your name'), findsOneWidget);
    expect(find.text('First name'), findsOneWidget);
    expect(find.text('Last name'), findsOneWidget);
    expect(textOf(tester, first), 'Ada');
    expect(textOf(tester, last), 'Lovelace');
    expect(find.text('Save name'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(_note)).dy,
      greaterThan(tester.getBottomLeft(last).dy),
    );
  });

  testWidgets('a name the user has none of is an empty field', (tester) async {
    await tester.pumpWidget(app(firstName: null, lastName: null));
    await tester.pumpAndSettle();

    expect(textOf(tester, first), '');
    expect(textOf(tester, last), '');
  });

  // Tab passes a note by, so each field carries it.
  testWidgets('a screen reader reads the note with each field', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    for (final name in [first, last]) {
      expect(tester.getSemantics(name).hint, contains(_note));
    }
    expect(find.bySemanticsLabel(_note), findsNothing);
    handle.dispose();
  });

  testWidgets('a save says so, reads the session, and shows the trimmed '
      'name', (tester) async {
    await tester.pumpWidget(app());
    await enter(tester, first, '  Grace ');
    await tapSave(tester);

    expect(sent, const [OwnNamesPatch(firstName: SettingValue.set('Grace'))]);
    expect(find.text(_savedCopy), findsOneWidget);
    expect(reloads, 1);
    expect(textOf(tester, first), 'Grace');
  });

  testWidgets('with nothing changed, Save sends the names shown and says they '
      'are saved', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tapSave(tester);

    expect(sent, const [
      OwnNamesPatch(
        firstName: SettingValue.set('Ada'),
        lastName: SettingValue.set('Lovelace'),
      ),
    ]);
    expect(find.text(_savedCopy), findsOneWidget);
  });

  testWidgets('an edit retires the outcome', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tapSave(tester);
    await enter(tester, first, 'Adele');
    expect(find.text(_savedCopy), findsNothing);

    saveError = const AuthNetworkException(message: 'down');
    await tapSave(tester);
    expect(find.text(_notSavedTitle), findsOneWidget);
    await enter(tester, first, 'Grace');
    expect(find.text(_notSavedTitle), findsNothing);
  });

  testWidgets('a session check that says no sends nothing, and says what the '
      'profile form does', (tester) async {
    await tester.pumpWidget(app(confirmSession: () async => false));
    await enter(tester, first, 'Grace');
    await tapSave(tester);

    expect(sent, isEmpty);
    expect(find.text(_notSavedTitle), findsOneWidget);
    expect(find.text(_unreachable), findsOneWidget);
  });

  for (final (what, error, body) in <(String, Exception, String)>[
    (
      'a 429 with a wait',
      const AuthRateLimitedException(retryAfter: Duration(seconds: 30)),
      'Too many attempts. Try again in 30 seconds.',
    ),
    (
      'a 429 with a second to wait',
      const AuthRateLimitedException(retryAfter: Duration(seconds: 1)),
      'Too many attempts. Try again in 1 second.',
    ),
    (
      'a 429 with no wait',
      const AuthRateLimitedException(),
      'Too many attempts. Wait a moment, then try again.',
    ),
    (
      'a 429 with a wait of nothing',
      const AuthRateLimitedException(retryAfter: Duration.zero),
      'Too many attempts. Wait a moment, then try again.',
    ),
    (
      'a 400',
      const AuthServerException(message: '', statusCode: 400),
      "The server didn't accept that name. Check it and try again.",
    ),
    (
      'a 403',
      const AuthServerException(message: '', statusCode: 403),
      "This server doesn't let you change your name.",
    ),
    ('no connection', const AuthNetworkException(message: ''), _unreachable),
    (
      'a 500',
      const AuthServerException(message: '', statusCode: 500),
      'Something went wrong on the server. Try again.',
    ),
  ]) {
    testWidgets('$what says why, and keeps what was typed', (tester) async {
      saveError = error;
      await tester.pumpWidget(app());
      await enter(tester, first, 'Grace ');
      await tapSave(tester);

      expect(find.text(_notSavedTitle), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.text(_savedCopy), findsNothing);
      expect(textOf(tester, first), 'Grace ');
    });
  }

  testWidgets('offline, Save is disabled and says why, and the fields are '
      'read-only', (tester) async {
    await tester.pumpWidget(app(offline: true));
    await tester.pumpAndSettle();

    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(find.text(onlineOnlyCopy), findsOneWidget);
    expect(editable(tester, first).readOnly, isTrue);
    expect(editable(tester, last).readOnly, isTrue);
  });

  testWidgets('while saving, the fields are read-only and a second submit '
      'sends nothing', (tester) async {
    final held = heldSave = Completer<void>();
    await tester.pumpWidget(app());
    await enter(tester, first, 'Grace');
    await tester.showKeyboard(last);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Not settled: the save's spinner never lets it.
    await tester.pump();
    await tester.pump();

    expect(sent, hasLength(1));
    expect(editable(tester, first).readOnly, isTrue);
    expect(editable(tester, last).readOnly, isTrue);
    expect(find.text('Saving…'), findsOneWidget);
    await tester.tap(save, warnIfMissed: false);
    await tester.pump();
    expect(sent, hasLength(1));

    held.complete();
    await tester.pumpAndSettle();
    expect(find.text(_savedCopy), findsOneWidget);
    expect(editable(tester, first).readOnly, isFalse);
  });

  testWidgets('a session read that lands while the user types changes no '
      'field', (tester) async {
    final held = heldReload = Completer<void>();
    await tester.pumpWidget(app());
    await enter(tester, first, 'Grace');
    await tapSave(tester);
    expect(find.text(_savedCopy), findsOneWidget);

    await enter(tester, last, 'Hop');
    held.complete();
    await tester.pumpWidget(app(firstName: 'Grace'));
    await tester.pumpAndSettle();

    expect(textOf(tester, first), 'Grace');
    expect(textOf(tester, last), 'Hop');
  });

  testWidgets('a keyboard Save keeps its focus, in view, as the outcome '
      'arrives', (tester) async {
    await tester.pumpWidget(app());
    await enter(tester, first, 'Grace');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text(_savedCopy), findsOneWidget);
    expect(sent, hasLength(1));
    expect(Focus.of(tester.element(find.text('Save name'))).hasFocus, isTrue);
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) page({
      bool offline = false,
    }) => (tester, theme) async {
      await tester.pumpWidget(app(theme: theme, offline: offline));
      await tester.pumpAndSettle();
    };

    Future<void> wholePage(WidgetTester tester) async {
      await useWholePage(tester);
      expect(find.byType(YourNameScreen), findsOneWidget);
      expectWholePage(tester);
    }

    auditScreen('at rest, whole page', pump: page(), arrange: wholePage);

    auditScreen(
      'saved, whole page',
      pump: page(),
      arrange: (tester) async {
        await wholePage(tester);
        await tapSave(tester);
        expect(find.text(_savedCopy), findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'not saved, whole page',
      pump: page(),
      arrange: (tester) async {
        saveError = const AuthRateLimitedException(
          retryAfter: Duration(seconds: 30),
        );
        await wholePage(tester);
        await enter(tester, first, 'Grace');
        await tapSave(tester);
        expect(find.text(_notSavedTitle), findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'offline, whole page',
      pump: page(offline: true),
      arrange: (tester) async {
        await wholePage(tester);
        expect(find.text(onlineOnlyCopy), findsOneWidget);
      },
    );
  });
}
