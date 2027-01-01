import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:app_shell/src/share/link_sharer.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:bge_test_support/domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/services.dart';
import 'package:network_interface/network_interface.dart';

const _webEvent = 'https://bge.example/server/srv-1/event/e-1';
const _appEvent =
    'bge://server/srv-1/event/e-1?address=https%3A%2F%2Fbge.example';

const _copied = 'Link copied.';
const _copiedAppOnly =
    'Link copied. This server has no web page, so it opens only in the app.';
const _appOnly =
    'This server has no web page, so the link opens only in the app.';
const _copyFailed = "Couldn't copy the link.";
const _sheetFailedCopied = "Couldn't open sharing, so the link was copied.";
const _sheetFailedCopiedAppOnly =
    "Couldn't open sharing, so the link was copied. This server has no web "
    'page, so it opens only in the app.';
const _shareFailed = "Couldn't share the link.";
const _copiedLoopback =
    "Link copied. It won't open on other devices, because this server has no "
    'public address set.';
const _loopback =
    "The link won't open on other devices, because this server has no public "
    'address set.';
const _sheetFailedCopiedLoopback =
    "Couldn't open sharing, so the link was copied. It won't open on other "
    'devices, because this server has no public address set.';

class _FakeProbe implements WebPageProbe {
  _FakeProbe([this.answer = WebPageAnswer.page]);

  WebPageAnswer answer;

  /// Set to keep the next answer back until it is completed.
  Completer<WebPageAnswer>? held;

  final asked = <Uri>[];

  @override
  Future<WebPageAnswer> ask(Uri address) {
    asked.add(address);
    final waiting = held;
    held = null;
    return waiting?.future ?? Future.value(answer);
  }
}

class _FakeSheet implements LinkShareSheet {
  _FakeSheet([this.outcome = LinkShareOutcome.shared]);

  LinkShareOutcome outcome;
  Exception? error;

  /// Set to keep the sheet open until it is completed.
  Completer<void>? open;

  final shared = <Uri>[];
  final anchors = <ShareAnchor?>[];

  @override
  Future<LinkShareOutcome> share(Uri link, {ShareAnchor? anchor}) async {
    shared.add(link);
    anchors.add(anchor);
    final failure = error;
    if (failure != null) throw failure;
    await open?.future;
    return outcome;
  }
}

void main() {
  const event = SharedEvent('e-1');
  final identity = testServerIdentity().copyWith(
    issuer: 'https://bge.example',
    serverId: 'srv-1',
  );

  late List<String> copied;
  Exception? clipboardError;

  setUp(() {
    copied = [];
    clipboardError = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method != 'Clipboard.setData') return null;
          final failure = clipboardError;
          if (failure != null) throw failure;
          copied.add((call.arguments as Map)['text'] as String);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  /// Pumps a page holding one button, keyed [button], or an empty page when
  /// [button] is null.
  Future<void> pumpPage(WidgetTester tester, {Key? button}) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: ShellLocalizations.localizationsDelegates,
          supportedLocales: ShellLocalizations.supportedLocales,
          home: Scaffold(
            body: button == null
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 30, top: 40),
                      child: SizedBox(key: button, width: 50, height: 60),
                    ),
                  ),
          ),
        ),
      );

  /// Opens a page holding a button keyed [button] over the one showing,
  /// which stays mounted beneath it.
  Future<void> pushPage(WidgetTester tester, Key button) async {
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Center(child: SizedBox(key: button, width: 50, height: 60)),
            ),
          ),
        );
    await tester.pumpAndSettle();
  }

  const first = Key('first');
  const second = Key('second');

  BuildContext contextOf(WidgetTester tester, [Key key = first]) =>
      tester.element(find.byKey(key));

  group('with no probe and no sheet, as on the web', () {
    testWidgets('copies the https link within the press, and says so', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final sharer = LinkSharer();
      expect(sharer.opensSheet, isFalse);

      final done = sharer.share(contextOf(tester), identity, event);
      // Safari may refuse a copy that isn't part of the press, so the copy
      // is asked for before anything is awaited.
      expect(copied, [_webEvent]);
      await done;
      await tester.pump();

      expect(find.text(_copied), findsOneWidget);
    });

    testWidgets('a game is copied the same way', (tester) async {
      await pumpPage(tester, button: first);

      await LinkSharer().share(
        contextOf(tester),
        identity,
        const SharedGame('g-1'),
      );

      expect(copied, ['https://bge.example/server/srv-1/game/g-1']);
    });

    testWidgets('a clipboard that refuses says so, and throws nothing', (
      tester,
    ) async {
      clipboardError = PlatformException(code: 'no-clipboard');
      await pumpPage(tester, button: first);

      await LinkSharer().share(contextOf(tester), identity, event);
      await tester.pump();

      expect(copied, isEmpty);
      expect(find.text(_copyFailed), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets("a second copy replaces the first one's message", (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final sharer = LinkSharer();

      await sharer.share(contextOf(tester), identity, event);
      await tester.pump();
      await sharer.share(contextOf(tester), identity, event);
      await tester.pumpAndSettle();

      expect(copied, [_webEvent, _webEvent]);
      expect(find.text(_copied), findsOneWidget);
    });
  });

  group('with a probe and a sheet, as on a phone', () {
    testWidgets('a server with a page shares the https link, and says '
        'nothing', (tester) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe();
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);
      expect(sharer.opensSheet, isTrue);

      await sharer.share(contextOf(tester), identity, event);
      await tester.pump();

      expect(probe.asked, [Uri.parse(_webEvent)]);
      expect(sheet.shared, [Uri.parse(_webEvent)]);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the sheet is pointed at what was pressed', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet();

      await LinkSharer(
        probe: _FakeProbe(),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);

      expect(sheet.anchors.single, (
        left: 30.0,
        top: 40.0,
        width: 50.0,
        height: 60.0,
      ));
    });

    testWidgets('a server with no page shares the bge link, and then says '
        'it opens only in the app', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet();

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(sheet.shared, [Uri.parse(_appEvent)]);
      expect(find.text(_appOnly), findsOneWidget);
    });

    testWidgets('a sheet closed without sharing says nothing', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet(LinkShareOutcome.dismissed);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(sheet.shared, [Uri.parse(_appEvent)]);
      expect(find.byType(SnackBar), findsNothing);
    });

    // The platform doesn't say whether the link went anywhere. Someone who
    // did send it needs to know what they sent.
    testWidgets('a sheet that does not say how it went still says the link '
        'opens only in the app', (tester) async {
      await pumpPage(tester, button: first);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
        sheet: _FakeSheet(LinkShareOutcome.unknown),
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(find.text(_appOnly), findsOneWidget);
    });

    testWidgets('no answer in time shares the https link', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet();

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.unknown),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(sheet.shared, [Uri.parse(_webEvent)]);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('an issuer no web link can be built from shares the bge '
        'link, without asking', (tester) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe();
      final sheet = _FakeSheet();

      await LinkSharer(probe: probe, sheet: sheet).share(
        contextOf(tester),
        identity.copyWith(issuer: 'not a url'),
        event,
      );
      await tester.pump();

      expect(probe.asked, isEmpty);
      expect(sheet.shared, [Uri.parse('bge://server/srv-1/event/e-1')]);
      expect(find.text(_appOnly), findsOneWidget);
    });

    testWidgets('a sheet that cannot open copies the link and says so', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet()..error = Exception('no sheet');

      await LinkSharer(
        probe: _FakeProbe(),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(copied, [_webEvent]);
      expect(find.text(_sheetFailedCopied), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a sheet that cannot open, on a server with no page, says '
        'both', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet()..error = Exception('no sheet');

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(copied, [_appEvent]);
      expect(find.text(_sheetFailedCopiedAppOnly), findsOneWidget);
    });

    testWidgets('a sheet that cannot open and a clipboard that refuses says '
        'the link was not shared', (tester) async {
      clipboardError = PlatformException(code: 'no-clipboard');
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet()..error = Exception('no sheet');

      await LinkSharer(
        probe: _FakeProbe(),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(find.text(_shareFailed), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a probe that throws still shares the https link', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe()
        ..held = (Completer<WebPageAnswer>()..completeError(StateError('x')));
      final sheet = _FakeSheet();

      await LinkSharer(
        probe: probe,
        sheet: sheet,
      ).share(contextOf(tester), identity, event);

      expect(sheet.shared, [Uri.parse(_webEvent)]);
      expect(tester.takeException(), isNull);
    });
  });

  group('with a probe and no sheet, as on a desktop', () {
    testWidgets('a server with a page copies the https link', (tester) async {
      await pumpPage(tester, button: first);
      final sharer = LinkSharer(probe: _FakeProbe());
      expect(sharer.opensSheet, isFalse);

      await sharer.share(contextOf(tester), identity, event);
      await tester.pump();

      expect(copied, [_webEvent]);
      expect(find.text(_copied), findsOneWidget);
    });

    testWidgets('a server with no page copies the bge link and says it '
        'opens only in the app', (tester) async {
      await pumpPage(tester, button: first);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
      ).share(contextOf(tester), identity, event);
      await tester.pump();

      expect(copied, [_appEvent]);
      expect(find.text(_copiedAppOnly), findsOneWidget);
    });
  });

  group('while the probe is out', () {
    testWidgets('a page that goes shares, copies and says nothing', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      final done = sharer.share(contextOf(tester), identity, event);
      await pumpPage(tester);
      held.complete(WebPageAnswer.noPage);
      await done;
      await tester.pump();

      expect(sheet.shared, isEmpty);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second press does nothing', (tester) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      final done = sharer.share(contextOf(tester), identity, event);
      await sharer.share(contextOf(tester), identity, event);
      expect(probe.asked, hasLength(1));
      expect(sheet.shared, isEmpty);

      held.complete(WebPageAnswer.page);
      await done;

      expect(sheet.shared, [Uri.parse(_webEvent)]);
    });

    testWidgets('a press after it has answered shares again', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: _FakeProbe(), sheet: sheet);

      await sharer.share(contextOf(tester), identity, event);
      await sharer.share(contextOf(tester), identity, event);

      expect(sheet.shared, hasLength(2));
    });

    // The sharer outlives every screen. A press on a page that has gone
    // must not keep Share silent on the next one.
    testWidgets('a press on another page, after the first has gone, shares', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      final gone = sharer.share(contextOf(tester), identity, event);
      await pumpPage(tester, button: second);
      await sharer.share(
        contextOf(tester, second),
        identity,
        const SharedGame('g-1'),
      );

      expect(sheet.shared, [
        Uri.parse('https://bge.example/server/srv-1/game/g-1'),
      ]);

      held.complete(WebPageAnswer.page);
      await gone;

      expect(sheet.shared, hasLength(1));
    });

    // A page with another pushed over it stays mounted, so being mounted
    // doesn't say that it is what the user is looking at.
    testWidgets('a page that is covered shares and says nothing', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);
      final pressed = contextOf(tester);

      final done = sharer.share(pressed, identity, event);
      await pushPage(tester, second);
      expect(pressed.mounted, isTrue);
      held.complete(WebPageAnswer.noPage);
      await done;
      await tester.pump();

      expect(sheet.shared, isEmpty);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a press on the page that covers it shares, and the first '
        'stays silent once that page has gone again', (tester) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      final covered = sharer.share(contextOf(tester), identity, event);
      await pushPage(tester, second);
      await sharer.share(
        contextOf(tester, second),
        identity,
        const SharedGame('g-1'),
      );

      final game = Uri.parse('https://bge.example/server/srv-1/game/g-1');
      expect(sheet.shared, [game]);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      held.complete(WebPageAnswer.page);
      await covered;

      expect(sheet.shared, [game]);
    });

    testWidgets('a page covered and then shown again still shares', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final held = Completer<WebPageAnswer>();
      final probe = _FakeProbe()..held = held;
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      final done = sharer.share(contextOf(tester), identity, event);
      await pushPage(tester, second);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      held.complete(WebPageAnswer.page);
      await done;

      expect(sheet.shared, [Uri.parse(_webEvent)]);
    });

    testWidgets('a page covered while the sheet is open says nothing after '
        'it', (tester) async {
      await pumpPage(tester, button: first);
      final open = Completer<void>();
      final sheet = _FakeSheet()..open = open;

      final done = LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();
      expect(sheet.shared, [Uri.parse(_appEvent)]);
      await pushPage(tester, second);
      open.complete();
      await done;
      await tester.pump();

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a sheet that fails once the page is covered copies '
        'nothing', (tester) async {
      await pumpPage(tester, button: first);
      final open = Completer<void>();
      final sheet = _FakeSheet()..open = open;

      final done = LinkSharer(
        probe: _FakeProbe(),
        sheet: sheet,
      ).share(contextOf(tester), identity, event);
      await tester.pump();
      expect(sheet.shared, [Uri.parse(_webEvent)]);
      await pushPage(tester, second);
      open.completeError(Exception('no sheet'));
      await done;
      await tester.pump();

      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a probe that fails leaves the next press working', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe()
        ..held = (Completer<WebPageAnswer>()..completeError(StateError('x')));
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      await sharer.share(contextOf(tester), identity, event);
      await sharer.share(contextOf(tester), identity, event);

      expect(sheet.shared, hasLength(2));
    });
  });

  // As the app's shell holds its pages: a dialog goes on the root navigator,
  // and leaves the page the current one on its own.
  group('on a page of a nested navigator', () {
    final root = GlobalKey<NavigatorState>();

    Future<void> pumpNested(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        navigatorKey: root,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const Scaffold(
              body: Center(child: SizedBox(key: first, width: 50, height: 60)),
            ),
          ),
        ),
      ),
    );

    Future<void> openDialog(WidgetTester tester) async {
      unawaited(
        showDialog<void>(
          context: root.currentContext!,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a dialog over it while the probe is out stops the share', (
      tester,
    ) async {
      await pumpNested(tester);
      final held = Completer<WebPageAnswer>();
      final sheet = _FakeSheet();
      final done = LinkSharer(
        probe: _FakeProbe()..held = held,
        sheet: sheet,
      ).share(contextOf(tester), identity, event);

      await openDialog(tester);
      held.complete(WebPageAnswer.page);
      await done;
      await tester.pump();

      expect(sheet.shared, isEmpty);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a dialog closed again before the answer lets it share', (
      tester,
    ) async {
      await pumpNested(tester);
      final held = Completer<WebPageAnswer>();
      final sheet = _FakeSheet();
      final done = LinkSharer(
        probe: _FakeProbe()..held = held,
        sheet: sheet,
      ).share(contextOf(tester), identity, event);

      await openDialog(tester);
      root.currentState!.pop();
      await tester.pumpAndSettle();
      held.complete(WebPageAnswer.page);
      await done;

      expect(sheet.shared, [Uri.parse(_webEvent)]);
    });

    // A game not everyone can see asks first, and shares as its dialog
    // closes: before the frame that shows the page uncovered.
    testWidgets('a share made as a dialog closes is still said', (
      tester,
    ) async {
      await pumpNested(tester);
      await openDialog(tester);

      root.currentState!.pop();
      await LinkSharer().share(contextOf(tester), identity, event);
      await tester.pumpAndSettle();

      expect(copied, [_webEvent]);
      expect(find.text(_copied), findsOneWidget);
    });
  });

  // The backend's own compose file sets this address when the operator sets
  // none. It names whatever machine opens the link.
  group('a server whose public address is localhost', () {
    final unset = identity.copyWith(issuer: 'http://localhost:33333');
    const link = 'http://localhost:33333/server/srv-1/event/e-1';

    testWidgets('a copied link says it opens on no other device', (
      tester,
    ) async {
      await pumpPage(tester, button: first);

      await LinkSharer().share(contextOf(tester), unset, event);
      await tester.pump();

      expect(copied, [link]);
      expect(find.text(_copiedLoopback), findsOneWidget);
    });

    testWidgets('a link sent by the sheet says so after it', (tester) async {
      await pumpPage(tester, button: first);
      final sheet = _FakeSheet();

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.unknown),
        sheet: sheet,
      ).share(contextOf(tester), unset, event);
      await tester.pump();

      expect(sheet.shared, [Uri.parse(link)]);
      expect(find.text(_loopback), findsOneWidget);
    });

    testWidgets('a sheet closed without sharing says nothing', (tester) async {
      await pumpPage(tester, button: first);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.unknown),
        sheet: _FakeSheet(LinkShareOutcome.dismissed),
      ).share(contextOf(tester), unset, event);
      await tester.pump();

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a sheet that cannot open says both', (tester) async {
      await pumpPage(tester, button: first);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.unknown),
        sheet: _FakeSheet()..error = Exception('no sheet'),
      ).share(contextOf(tester), unset, event);
      await tester.pump();

      expect(copied, [link]);
      expect(find.text(_sheetFailedCopiedLoopback), findsOneWidget);
    });

    // The app's link still opens for someone who has the server, so that is
    // the word it gets.
    testWidgets('with no web page either, the link opens only in the app', (
      tester,
    ) async {
      await pumpPage(tester, button: first);

      await LinkSharer(
        probe: _FakeProbe(WebPageAnswer.noPage),
      ).share(contextOf(tester), unset, event);
      await tester.pump();

      expect(find.text(_copiedAppOnly), findsOneWidget);
    });
  });

  group('what is remembered', () {
    testWidgets('a server that served a page is not asked again, for any '
        'of its pages', (tester) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe();
      final sheet = _FakeSheet();
      final sharer = LinkSharer(probe: probe, sheet: sheet);

      await sharer.share(contextOf(tester), identity, event);
      await sharer.share(contextOf(tester), identity, const SharedGame('g-1'));
      await sharer.share(contextOf(tester), identity, const SharedEvent('e-2'));

      expect(probe.asked, hasLength(1));
      expect(sheet.shared, [
        Uri.parse(_webEvent),
        Uri.parse('https://bge.example/server/srv-1/game/g-1'),
        Uri.parse('https://bge.example/server/srv-1/event/e-2'),
      ]);
    });

    testWidgets('an issuer written another way is the same address', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe();
      final sharer = LinkSharer(probe: probe, sheet: _FakeSheet());

      await sharer.share(contextOf(tester), identity, event);
      await sharer.share(
        contextOf(tester),
        identity.copyWith(issuer: 'https://BGE.example/'),
        event,
      );

      expect(probe.asked, hasLength(1));
    });

    testWidgets('the same server at another issuer is asked again', (
      tester,
    ) async {
      await pumpPage(tester, button: first);
      final probe = _FakeProbe();
      final sharer = LinkSharer(probe: probe, sheet: _FakeSheet());

      await sharer.share(contextOf(tester), identity, event);
      await sharer.share(
        contextOf(tester),
        identity.copyWith(issuer: 'https://moved.example'),
        event,
      );

      expect(probe.asked, [
        Uri.parse(_webEvent),
        Uri.parse('https://moved.example/server/srv-1/event/e-1'),
      ]);
    });

    for (final answer in [WebPageAnswer.noPage, WebPageAnswer.unknown]) {
      testWidgets('a server that answered ${answer.name} is asked again', (
        tester,
      ) async {
        await pumpPage(tester, button: first);
        final probe = _FakeProbe(answer);
        final sharer = LinkSharer(probe: probe, sheet: _FakeSheet());

        await sharer.share(contextOf(tester), identity, event);
        await sharer.share(contextOf(tester), identity, event);

        expect(probe.asked, hasLength(2));
      });
    }
  });
}
