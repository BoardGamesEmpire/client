import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

const ValueKey<String> _beforeKey = ValueKey('before');
const ValueKey<String> _buttonKey = ValueKey('more-button');
const ValueKey<String> _failureKey = ValueKey('more-failure');

/// The footer under a list's rows, with a control before it to Tab from, and
/// the state a bloc would hold.
class _Harness {
  final loading = ValueNotifier<bool>(false);
  final held = ValueNotifier<bool>(false);
  final failure = ValueNotifier<String?>(null);
  int presses = 0;

  Widget build({
    String label = 'Load more',
    String loadingLabel = 'Loading more…',
    AlignmentGeometry alignment = Alignment.center,
  }) => ListenableBuilder(
    listenable: Listenable.merge([loading, held, failure]),
    builder: (context, _) => ListView(
      children: [
        TextButton(
          key: _beforeKey,
          autofocus: true,
          onPressed: () {},
          child: const Text('Before'),
        ),
        for (var i = 0; i < 3; i++) ListTile(title: Text('Row $i')),
        BgeLoadMoreFooter(
          label: label,
          loadingLabel: loadingLabel,
          loading: loading.value,
          held: held.value,
          failure: failure.value,
          failureKey: _failureKey,
          buttonKey: _buttonKey,
          alignment: alignment,
          onPressed: () => presses++,
        ),
      ],
    ),
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Harness harness, {
  Size size = const Size(400, 800),
  double textScale = 1,
  String label = 'Load more',
}) async {
  addTearDown(harness.loading.dispose);
  addTearDown(harness.held.dispose);
  addTearDown(harness.failure.dispose);
  await tester.pumpWidget(
    hostAtSize(
      tester,
      Scaffold(body: harness.build(label: label)),
      size: size,
      textScale: textScale,
    ),
  );
  await tester.pump();
}

Future<void> _tabToButton(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  expect(_buttonHasFocus(tester), isTrue);
}

bool _buttonHasFocus(WidgetTester tester) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  return find
      .descendant(
        of: find.byKey(_buttonKey),
        matching: find.byElementPredicate((element) => element == focus),
        matchRoot: true,
      )
      .evaluate()
      .isNotEmpty;
}

void main() {
  group('BgeLoadMoreFooter', () {
    testWidgets('keeps focus while it loads, reads as not enabled, and a '
        'press sends nothing', (tester) async {
      final handle = tester.ensureSemantics();
      final harness = _Harness();
      await _pump(tester, harness);

      await _tabToButton(tester);
      final focused = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(harness.presses, 1);

      harness.loading.value = true;
      await tester.pump();

      expect(FocusManager.instance.primaryFocus, same(focused));
      expect(_buttonHasFocus(tester), isTrue);
      expect(
        tester.getSemantics(find.byKey(_buttonKey)),
        isSemantics(
          label: 'Loading more…',
          isButton: true,
          isFocusable: true,
          isFocused: true,
          hasEnabledState: true,
          isEnabled: false,
          isLiveRegion: false,
          hasFocusAction: true,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();
      expect(
        harness.presses,
        1,
        reason: 'a press while it loads sends nothing',
      );
      handle.dispose();
    });

    testWidgets('is named by what it is doing', (tester) async {
      final handle = tester.ensureSemantics();
      final harness = _Harness();
      await _pump(tester, harness);

      String name() => tester.getSemantics(find.byKey(_buttonKey)).label;
      Finder words(String text) => find.descendant(
        of: find.byKey(_buttonKey),
        matching: find.text(text),
      );

      expect(name(), 'Load more');
      expect(words('Load more'), findsOneWidget);

      harness.loading.value = true;
      await tester.pump();
      expect(name(), 'Loading more…');
      expect(words('Loading more…'), findsOneWidget);

      // Inert for another read: the label stays.
      harness.loading.value = false;
      harness.held.value = true;
      await tester.pump();
      expect(name(), 'Load more');
      expect(words('Load more'), findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(_buttonKey)),
        isSemantics(
          label: 'Load more',
          isButton: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: false,
          hasFocusAction: true,
        ),
      );

      await tester.tap(find.byKey(_buttonKey));
      await tester.pump();
      expect(harness.presses, 0, reason: 'held, a press sends nothing');
      handle.dispose();
    });

    testWidgets('a failure shows above the button, and the button keeps its '
        'focus', (tester) async {
      final harness = _Harness();
      await _pump(tester, harness);

      await _tabToButton(tester);
      final focused = FocusManager.instance.primaryFocus;
      final button = tester.element(find.byKey(_buttonKey));

      harness.loading.value = true;
      await tester.pump();
      harness.loading.value = false;
      harness.failure.value = "Couldn't load more.";
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(FocusManager.instance.primaryFocus, same(focused));
      expect(_buttonHasFocus(tester), isTrue);
      expect(
        tester.element(find.byKey(_buttonKey)),
        same(button),
        reason: 'the button keeps its element as the banner arrives',
      );
      expect(find.byKey(_failureKey), findsOneWidget);
      expect(find.text("Couldn't load more."), findsOneWidget);
      expect(
        tester.getRect(find.byKey(_failureKey)).bottom,
        lessThan(tester.getRect(find.byKey(_buttonKey)).top),
        reason: 'the banner is above the button',
      );
    });

    testWidgets('a failure that goes leaves the button its focus', (
      tester,
    ) async {
      final harness = _Harness();
      await _pump(tester, harness);
      harness.failure.value = "Couldn't load more.";
      await tester.pump();

      await _tabToButton(tester);
      final focused = FocusManager.instance.primaryFocus;
      final button = tester.element(find.byKey(_buttonKey));

      harness.loading.value = true;
      harness.failure.value = null;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(_failureKey), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(focused));
      expect(_buttonHasFocus(tester), isTrue);
      expect(tester.element(find.byKey(_buttonKey)), same(button));
    });

    testWidgets('at 320dp and 2.0 text the label wraps', (tester) async {
      const long = 'Load more of the households from the server';
      final harness = _Harness();
      await _pump(
        tester,
        harness,
        size: const Size(320, 640),
        textScale: 2,
        label: long,
      );
      harness.failure.value = 'Could not read the next page of households.';
      await tester.pump();

      final button = find.byKey(_buttonKey);
      final words = find.descendant(of: button, matching: find.text(long));
      final lineHeight = tester.getSize(find.text('Before')).height;
      expect(words, findsOneWidget);
      expect(tester.getSize(words).height, greaterThan(lineHeight * 2));
      expect(tester.getRect(button).left, greaterThanOrEqualTo(0));
      expect(tester.getRect(button).right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    });

    testWidgets('adds no padding round itself, and aligns the button where '
        'asked', (tester) async {
      final harness = _Harness();
      addTearDown(harness.loading.dispose);
      addTearDown(harness.held.dispose);
      addTearDown(harness.failure.dispose);
      await tester.pumpWidget(
        hostAtSize(
          tester,
          Scaffold(
            body: harness.build(alignment: AlignmentDirectional.centerStart),
          ),
        ),
      );
      await tester.pump();

      final footer = tester.getRect(find.byType(BgeLoadMoreFooter));
      final button = tester.getRect(find.byKey(_buttonKey));
      expect(button.top, footer.top);
      expect(button.bottom, footer.bottom);
      expect(button.left, footer.left);
    });
  });

  group('where a failure takes the page', () {
    /// A page of [rows] rows, [rowHeight] tall, with the footer after them.
    Future<ValueNotifier<String?>> pumpPage(
      WidgetTester tester, {
      required ValueNotifier<bool> loading,
      int rows = 50,
      double rowHeight = 56,
      Size size = const Size(390, 700),
      double textScale = 1,
      bool reduceMotion = false,
    }) async {
      final failure = ValueNotifier<String?>(null);
      addTearDown(failure.dispose);
      addTearDown(loading.dispose);
      await tester.pumpWidget(
        hostAtSize(
          tester,
          ListenableBuilder(
            listenable: Listenable.merge([failure, loading]),
            builder: (context, _) => BgePage.slivers(
              title: const Text('List'),
              slivers: [
                for (var i = 0; i < rows; i++)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: rowHeight,
                      child: ListTile(title: Text('Row $i'), onTap: () {}),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: BgeLoadMoreFooter(
                    label: 'Load more',
                    loadingLabel: 'Loading more…',
                    loading: loading.value,
                    failure: failure.value,
                    failureKey: _failureKey,
                    buttonKey: _buttonKey,
                    onPressed: () {},
                  ),
                ),
              ],
            ),
          ),
          size: size,
          textScale: textScale,
          builder: reduceMotion
              ? (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: true),
                  child: child!,
                )
              : null,
        ),
      );
      await tester.pumpAndSettle();
      return failure;
    }

    ScrollPosition positionOf(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Rect viewportOf(WidgetTester tester) =>
        tester.getRect(find.byType(CustomScrollView).first);

    void expectButtonWhole(WidgetTester tester) {
      final viewport = viewportOf(tester);
      final button = tester.getRect(find.byKey(_buttonKey));
      expect(button.top, greaterThanOrEqualTo(viewport.top));
      expect(button.bottom, lessThanOrEqualTo(viewport.bottom));
    }

    testWidgets('scrolled away from the end, a failure moves nothing, and '
        'is there when the user comes back', (tester) async {
      final loading = ValueNotifier(false);
      final failure = await pumpPage(tester, loading: loading);
      final position = positionOf(tester);

      // Pressed at the end, then scrolled back up while the page was read.
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      loading.value = true;
      await tester.pumpAndSettle();
      final away = position.maxScrollExtent / 2;
      position.jumpTo(away);
      await tester.pumpAndSettle();

      loading.value = false;
      failure.value = "Couldn't load more.";
      await tester.pumpAndSettle();

      expect(position.pixels, away);

      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(_failureKey), findsOneWidget);
      expectButtonWhole(tester);
    });

    testWidgets('scrolled away, a second failure after a retry moves '
        'nothing either', (tester) async {
      final loading = ValueNotifier(false);
      final failure = await pumpPage(tester, loading: loading);
      final position = positionOf(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();

      failure.value = 'First failure.';
      await tester.pumpAndSettle();
      loading.value = true;
      failure.value = null;
      await tester.pumpAndSettle();
      final away = position.maxScrollExtent / 3;
      position.jumpTo(away);
      await tester.pumpAndSettle();

      loading.value = false;
      failure.value = 'First failure.';
      await tester.pumpAndSettle();

      expect(position.pixels, away);
    });

    for (final (size, scale) in [
      (const Size(390, 700), 1.0),
      (const Size(320, 568), 2.0),
    ]) {
      testWidgets('with the button on screen and focused, a failure shows '
          'the banner and leaves the button whole, at ${size.width.toInt()}dp '
          'x $scale', (tester) async {
        final loading = ValueNotifier(false);
        final failure = await pumpPage(
          tester,
          loading: loading,
          rows: 14,
          rowHeight: 90,
          size: size,
          textScale: scale,
        );
        await tabUntilFocusWithin(tester, find.byKey(_buttonKey));
        await tester.pumpAndSettle();

        for (final words in ['First failure.', 'Second failure.']) {
          failure.value = words;
          await tester.pumpAndSettle();

          final viewport = viewportOf(tester);
          final banner = tester.getRect(find.byKey(_failureKey));
          expect(find.text(words), findsOneWidget);
          expect(banner.bottom, greaterThan(viewport.top));
          expect(banner.top, lessThan(viewport.bottom));
          expectButtonWhole(tester);
          expect(focusIsWithin(find.byKey(_buttonKey)), isTrue);

          // Retried, then failed again: the same.
          loading.value = true;
          failure.value = null;
          await tester.pumpAndSettle();
          loading.value = false;
        }
      });
    }

    /// The button focused at the end of a page, and a failure arriving that
    /// pushes it below the view, with the reveal [elapsed] into its run.
    Future<ScrollPosition> startReveal(
      WidgetTester tester, {
      Duration elapsed = const Duration(milliseconds: 4),
    }) async {
      final loading = ValueNotifier(false);
      final failure = await pumpPage(
        tester,
        loading: loading,
        rows: 14,
        rowHeight: 90,
      );
      await tabUntilFocusWithin(tester, find.byKey(_buttonKey));
      await tester.pumpAndSettle();
      final position = positionOf(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expectButtonWhole(tester);

      failure.value = "Couldn't load more.";
      await tester.pump();
      await tester.pump(elapsed);
      expect(
        tester.getRect(find.byKey(_buttonKey)).bottom,
        greaterThan(viewportOf(tester).bottom),
        reason: 'sanity: the reveal has not yet brought the button back',
      );
      return position;
    }

    testWidgets('a tap early in the reveal does not leave the button off '
        'screen', (tester) async {
      // A bare tap in the scroll view holds the position on pointer-down,
      // and the hold ends the reveal's animation where it stands: the
      // focused button below the view, with nothing left to bring it back.
      await startReveal(tester);

      await tester.tapAt(const Offset(195, 300));
      await tester.pumpAndSettle();

      expectButtonWhole(tester);
      expect(focusIsWithin(find.byKey(_buttonKey)), isTrue);
    });

    testWidgets('a drag during the reveal is left where the user takes it', (
      tester,
    ) async {
      final position = await startReveal(tester);

      final drag = await tester.startGesture(const Offset(195, 300));
      await drag.moveBy(const Offset(0, 120));
      await tester.pump();
      await drag.moveBy(const Offset(0, 120));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      final left = position.pixels;
      expect(
        left,
        lessThan(position.maxScrollExtent - 200),
        reason: 'sanity: the drag took the page up, away from the end',
      );

      await tester.pump(const Duration(seconds: 1));
      expect(position.pixels, left);
    });

    testWidgets('with the whole footer fitting, the banner is shown whole', (
      tester,
    ) async {
      final loading = ValueNotifier(false);
      final failure = await pumpPage(
        tester,
        loading: loading,
        rows: 14,
        rowHeight: 90,
      );
      await tabUntilFocusWithin(tester, find.byKey(_buttonKey));
      await tester.pumpAndSettle();

      failure.value = "Couldn't load more.";
      await tester.pumpAndSettle();

      final viewport = viewportOf(tester);
      final banner = tester.getRect(find.byKey(_failureKey));
      expect(banner.top, greaterThanOrEqualTo(viewport.top));
      expect(banner.bottom, lessThanOrEqualTo(viewport.bottom));
      expectButtonWhole(tester);
    });

    testWidgets('under reduced motion the page is in place a frame after the '
        'failure', (tester) async {
      final loading = ValueNotifier(false);
      final failure = await pumpPage(
        tester,
        loading: loading,
        rows: 14,
        rowHeight: 90,
        reduceMotion: true,
      );
      await tabUntilFocusWithin(tester, find.byKey(_buttonKey));
      await tester.pumpAndSettle();

      failure.value = "Couldn't load more.";
      await tester.pump();
      await tester.pump();

      expectButtonWhole(tester);
    });

    testWidgets('with no scroll view, a failure throws nothing', (
      tester,
    ) async {
      final failure = ValueNotifier<String?>(null);
      addTearDown(failure.dispose);
      await tester.pumpWidget(
        hostAtSize(
          tester,
          Scaffold(
            body: ValueListenableBuilder<String?>(
              valueListenable: failure,
              builder: (context, words, _) => Align(
                alignment: Alignment.topCenter,
                child: BgeLoadMoreFooter(
                  label: 'Load more',
                  loadingLabel: 'Loading more…',
                  loading: false,
                  failure: words,
                  failureKey: _failureKey,
                  buttonKey: _buttonKey,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      failure.value = "Couldn't load more.";
      await tester.pumpAndSettle();

      expect(find.byKey(_failureKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
