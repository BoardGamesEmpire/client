import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/detail/outside_links.dart';
import 'package:events/src/widgets/event_outside_lines.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_url_launcher.dart';

const _venue = '12 High St,\nLeeds';
const _encoded = '12%20High%20St%2C%20Leeds';
const _link = 'https://example.com/catan-night';
const _venueFailed =
    "We couldn't open a maps app. You can copy the venue instead.";
const _linkFailed = "We couldn't open the link. You can copy it instead.";

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

/// An event's venue and link, as links that leave the app with Copy beside
/// each (#526).
void main() {
  late FakeUrlLauncher launcher;

  setUp(() => launcher = useFakeUrlLauncher());

  Widget app(Widget line, {ThemeData? theme}) => MaterialApp(
    // Its own navigator each time, for a test that shows one line and then
    // another.
    key: UniqueKey(),
    theme: theme ?? BgeTheme.light(),
    locale: const Locale('en', 'US'),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => Scaffold(
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [line]),
                  ),
                ),
              ),
            ),
          ),
          child: const Text('go'),
        ),
      ),
    ),
  );

  /// Shows [line] on a page over another, so that it can be left.
  Future<void> show(WidgetTester tester, Widget line) async {
    useViewSize(tester, const Size(400, 800));
    await tester.pumpWidget(app(line));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  void leave(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator)).pop();

  Finder link() => find.byType(BgeTextLink);

  /// The link as a screen reader has it: its target's node, not the page's.
  SemanticsNode linkNode(WidgetTester tester) => tester.getSemantics(
    find.descendant(of: link(), matching: find.byType(InkWell)),
  );

  /// What the sheet offers, from the top; empty with no sheet.
  List<String> offered(WidgetTester tester) => [
    for (final title in tester.widgetList<Text>(
      find.descendant(of: find.byType(ListTile), matching: find.byType(Text)),
    ))
      title.data!,
  ];

  testWidgets('a press opens the venue, and Copy copies it exactly', (
    tester,
  ) async {
    final copies = captureClipboardCopies();
    await show(tester, const EventVenueLine(venue: _venue));

    await tester.tap(link());
    await tester.pumpAndSettle();
    expect(launcher.launched, ['geo:0,0?q=$_encoded']);
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.byTooltip('Copy the venue'));
    await tester.pumpAndSettle();
    expect(copies, [_venue]);
    expect(find.text('Venue copied.'), findsOneWidget);
    expect(launcher.launched, hasLength(1));
  }, variant: _android);

  testWidgets('a press opens the link, and Copy copies it exactly', (
    tester,
  ) async {
    final copies = captureClipboardCopies();
    await show(tester, const EventLinkLine(url: ' $_link'));

    await tester.tap(link());
    await tester.pumpAndSettle();
    expect(launcher.launched, [_link]);

    await tester.tap(find.byTooltip('Copy the link'));
    await tester.pumpAndSettle();
    expect(copies, [' $_link']);
    expect(find.text('Link copied.'), findsOneWidget);
  });

  testWidgets('each is a link that says where it goes', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, const EventVenueLine(venue: 'The Mill'));
    expect(
      linkNode(tester),
      isSemantics(
        label: 'The Mill',
        hint: 'Opens in a maps app',
        isLink: true,
        hasTapAction: true,
      ),
    );

    await show(tester, const EventLinkLine(url: _link));
    expect(
      linkNode(tester),
      isSemantics(
        label: _link,
        hint: 'Opens outside the app',
        isLink: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a copy that fails says so', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'denied');
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await show(tester, const EventVenueLine(venue: _venue));
    await tester.tap(find.byTooltip('Copy the venue'));
    await tester.pumpAndSettle();
    expect(find.text("We couldn't copy the venue."), findsOneWidget);

    await show(tester, const EventLinkLine(url: _link));
    await tester.tap(find.byTooltip('Copy the link'));
    await tester.pumpAndSettle();
    expect(find.text("We couldn't copy the link."), findsOneWidget);
  });

  group('on iOS', () {
    testWidgets('it asks when Google Maps or Waze is installed', (
      tester,
    ) async {
      launcher.installed = {'comgooglemaps', 'waze'};
      await show(tester, const EventVenueLine(venue: _venue));

      await tester.tap(link());
      await tester.pumpAndSettle();
      expect(find.text('Open in'), findsOneWidget);
      expect(offered(tester), ['Apple Maps', 'Google Maps', 'Waze']);
      expect(launcher.launched, isEmpty);

      await tester.tap(find.text('Waze'));
      await tester.pumpAndSettle();
      expect(offered(tester), isEmpty);
      expect(launcher.launched, ['https://waze.com/ul?q=$_encoded']);
      expect(find.byType(SnackBar), findsNothing);
    }, variant: _ios);

    testWidgets('closing the sheet opens nothing and says nothing', (
      tester,
    ) async {
      launcher.installed = {'waze'};
      await show(tester, const EventVenueLine(venue: _venue));

      await tester.tap(link());
      await tester.pumpAndSettle();
      expect(offered(tester), ['Apple Maps', 'Waze']);
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();

      expect(offered(tester), isEmpty);
      expect(launcher.launched, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    }, variant: _ios);

    testWidgets('Apple Maps opens straight away with neither', (tester) async {
      await show(tester, const EventVenueLine(venue: _venue));

      await tester.tap(link());
      await tester.pumpAndSettle();

      expect(find.text('Open in'), findsNothing);
      expect(launcher.launched, ['https://maps.apple.com/?q=$_encoded']);
    }, variant: _ios);

    testWidgets('the sheet is named by its heading', (tester) async {
      final handle = tester.ensureSemantics();
      launcher.installed = {'waze'};
      await show(tester, const EventVenueLine(venue: _venue));
      await tester.tap(link());
      await tester.pumpAndSettle();

      expect(
        tester
            .getSemantics(find.text('Open in'))
            .getSemanticsData()
            .headingLevel,
        1,
      );
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.getSemanticsData().flagsCollection.namesRoute &&
              node.label == 'Open in',
        ),
        findsOne,
      );
      handle.dispose();
    }, variant: _ios);
  });

  testWidgets(
    'only iOS looks for installed apps',
    (tester) async {
      launcher.installed = {'comgooglemaps', 'waze'};
      await show(tester, const EventVenueLine(venue: _venue));

      await tester.tap(link());
      await tester.pumpAndSettle();

      expect(launcher.asked, isEmpty);
      expect(launcher.launched, hasLength(1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('off iOS the launch is in the same turn as the press', (
    tester,
  ) async {
    // A browser opens a new tab only for a recent press, so nothing may be
    // waited for first.
    for (final (line, address) in [
      (const EventVenueLine(venue: _venue), 'geo:0,0?q=$_encoded'),
      (const EventLinkLine(url: _link), _link),
    ]) {
      launcher.launched.clear();
      await show(tester, line);

      tester.widget<BgeTextLink>(link()).onOpen();
      expect(launcher.launched, [address]);
      await tester.pumpAndSettle();
    }
  }, variant: _android);

  group('a second press while one is handled does nothing', () {
    testWidgets('during the lookup, and while the sheet is up', (tester) async {
      launcher
        ..installed = {'waze'}
        ..holdCanLaunch = Completer<void>();
      await show(tester, const EventVenueLine(venue: _venue));

      await tester.tap(link());
      await tester.pump();
      await tester.tap(link());
      await tester.pump();
      launcher.holdCanLaunch!.complete();
      await tester.pumpAndSettle();
      expect(offered(tester), ['Apple Maps', 'Waze']);
      // One lookup, and so one sheet.
      expect(launcher.asked, hasLength(2));

      // By the link's own tap: the sheet's barrier takes a finger's.
      tester.widget<BgeTextLink>(link()).onOpen();
      await tester.pumpAndSettle();
      expect(offered(tester), ['Apple Maps', 'Waze']);

      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      expect(offered(tester), isEmpty);

      await tester.tap(link());
      await tester.pumpAndSettle();
      expect(offered(tester), ['Apple Maps', 'Waze']);
    }, variant: _ios);

    for (final (name, line) in [
      ('venue', const EventVenueLine(venue: _venue)),
      ('link', const EventLinkLine(url: _link)),
    ]) {
      testWidgets('during the launch of the $name', (tester) async {
        launcher.holdLaunch = Completer<void>();
        await show(tester, line);

        await tester.tap(link());
        await tester.pump();
        await tester.tap(link());
        await tester.pump();
        expect(launcher.launched, hasLength(1));
        launcher.holdLaunch!.complete();
        await tester.pumpAndSettle();
        expect(launcher.launched, hasLength(1));

        await tester.tap(link());
        await tester.pumpAndSettle();
        expect(launcher.launched, hasLength(2));
      }, variant: _android);
    }
  });

  testWidgets('a press keeps focus on the link', (tester) async {
    launcher.holdLaunch = Completer<void>();
    await show(tester, const EventVenueLine(venue: _venue));
    final ink = find.descendant(of: link(), matching: find.byType(InkWell));
    bool focused() => Focus.of(
      tester.element(find.descendant(of: ink, matching: find.text(_venue))),
    ).hasPrimaryFocus;

    while (!focused()) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(launcher.launched, hasLength(1));
    expect(focused(), isTrue);

    launcher.holdLaunch!.complete();
    await tester.pumpAndSettle();
    expect(focused(), isTrue);
  }, variant: _android);

  testWidgets('a venue that is a link opens as that link', (tester) async {
    final handle = tester.ensureSemantics();
    final copies = captureClipboardCopies();
    launcher.opens = (_) => false;
    await show(
      tester,
      const EventVenueLine(venue: _link, style: TextStyle(fontSize: 31)),
    );

    expect(
      linkNode(tester),
      isSemantics(label: _link, hint: 'Opens outside the app', isLink: true),
    );
    expect(tester.widget<Text>(find.text(_link)).style?.fontSize, 31);

    await tester.tap(link());
    await tester.pumpAndSettle();
    expect(launcher.launched, [_link]);
    expect(find.text(_linkFailed), findsOneWidget);

    await tester.tap(find.byTooltip('Copy the link'));
    await tester.pumpAndSettle();
    expect(copies, [_link]);
    expect(find.text('Link copied.'), findsOneWidget);
    handle.dispose();
  });

  for (final refused in ['javascript:alert(1)', 'example.com']) {
    testWidgets("a link the app won't open is text with Copy: $refused", (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final copies = captureClipboardCopies();
      await show(
        tester,
        EventLinkLine(url: refused, style: const TextStyle(fontSize: 11)),
      );

      expect(link(), findsNothing);
      expect(
        find.semantics.byPredicate(
          (node) => node.getSemanticsData().flagsCollection.isLink,
        ),
        findsNothing,
      );
      expect(tester.widget<Text>(find.text(refused)).style?.fontSize, 11);
      // Level with Copy's icon, as a link's words are.
      expect(
        tester.getCenter(find.text(refused)).dy,
        moreOrLessEquals(tester.getCenter(find.byIcon(Icons.copy_outlined)).dy),
      );

      await tester.tap(find.byTooltip('Copy the link'));
      await tester.pumpAndSettle();
      expect(copies, [refused]);
      expect(launcher.launched, isEmpty);
      handle.dispose();
    });
  }

  testWidgets('says when nothing opened', (tester) async {
    for (final opens in <bool Function(String)>[
      (_) => false,
      (_) => throw PlatformException(code: 'failed'),
    ]) {
      launcher.opens = opens;
      await show(tester, const EventVenueLine(venue: _venue));
      await tester.tap(link());
      await tester.pumpAndSettle();
      expect(find.text(_venueFailed), findsOneWidget);

      await show(tester, const EventLinkLine(url: _link));
      await tester.tap(link());
      await tester.pumpAndSettle();
      expect(find.text(_linkFailed), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('with no maps app on Android the browser opens instead', (
    tester,
  ) async {
    launcher.opens = (url) => !url.startsWith('geo:');
    await show(tester, const EventVenueLine(venue: _venue));
    await tester.tap(link());
    await tester.pumpAndSettle();

    expect(launcher.launched, [
      'geo:0,0?q=$_encoded',
      'https://www.google.com/maps/search/?api=1&query=$_encoded',
    ]);
    expect(find.byType(SnackBar), findsNothing);
  }, variant: _android);

  group('does nothing more once the page has been left', () {
    const exit = Duration(milliseconds: 50);

    for (final installed in [
      {'waze'},
      <String>{},
    ]) {
      for (final during in [true, false]) {
        testWidgets('with ${installed.isEmpty ? 'nothing' : 'Waze'} installed, '
            'answered ${during ? 'during' : 'after'} its exit', (tester) async {
          launcher
            ..installed = installed
            ..holdCanLaunch = Completer<void>();
          await show(tester, const EventVenueLine(venue: _venue));

          await tester.tap(link());
          await tester.pump();
          leave(tester);
          await tester.pump();
          await tester.pump(exit);
          if (during) {
            // Still mounted: the page is on its way out.
            expect(link(), findsOneWidget);
          } else {
            await tester.pumpAndSettle();
            expect(link(), findsNothing);
          }
          launcher.holdCanLaunch!.complete();
          await tester.pumpAndSettle();

          expect(find.text('Open in'), findsNothing);
          expect(launcher.launched, isEmpty);
          expect(find.byType(SnackBar), findsNothing);
          expect(tester.takeException(), isNull);
        }, variant: _ios);
      }
    }

    for (final during in [true, false]) {
      testWidgets('with the launch answered ${during ? 'during' : 'after'} its '
          'exit', (tester) async {
        launcher
          ..opens = ((_) => false)
          ..holdLaunch = Completer<void>();
        await show(tester, const EventLinkLine(url: _link));

        await tester.tap(link());
        await tester.pump();
        leave(tester);
        await tester.pump();
        await tester.pump(exit);
        if (!during) await tester.pumpAndSettle();
        launcher.holdLaunch!.complete();
        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: _ios);
    }

    // Android tries a maps app, and then the browser.
    for (final (how, go) in <(String, Future<void> Function(WidgetTester))>[
      (
        'during its exit',
        (tester) async {
          leave(tester);
          await tester.pump();
          await tester.pump(exit);
          expect(link(), findsOneWidget);
        },
      ),
      (
        'after its exit',
        (tester) async {
          leave(tester);
          await tester.pumpAndSettle();
          expect(link(), findsNothing);
        },
      ),
      (
        'under another page',
        (tester) async {
          tester
              .state<NavigatorState>(find.byType(Navigator))
              .push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
          await tester.pumpAndSettle();
        },
      ),
    ]) {
      testWidgets('with no maps app on Android, answered $how', (tester) async {
        launcher
          ..opens = ((url) => !url.startsWith('geo:'))
          ..holdLaunch = Completer<void>();
        await show(tester, const EventVenueLine(venue: _venue));

        await tester.tap(link());
        await tester.pump();
        await go(tester);
        launcher.holdLaunch!.complete();
        await tester.pumpAndSettle();

        expect(launcher.launched, ['geo:0,0?q=$_encoded']);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: _android);
    }
  });

  group('accessibility audit', () {
    auditScreen(
      'the choice of maps app',
      build: (theme) => app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMapsAppChoice(context, MapsApp.values),
            child: const Text('ask'),
          ),
        ),
        theme: theme,
      ),
      arrange: (tester) async {
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ask'));
        await tester.pumpAndSettle();
        expect(offered(tester), ['Apple Maps', 'Google Maps', 'Waze']);
      },
    );
  });
}
