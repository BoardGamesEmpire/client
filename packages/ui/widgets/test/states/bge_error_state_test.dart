import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Hosts [state] the way both call sites do: inside a vertically centred
/// [BgePage], under the app theme.
Widget _host(Widget state) => MaterialApp(
  theme: BgeTheme.light(),
  home: BgePage(centerVertically: true, child: state),
);

BgeErrorState _state({
  VoidCallback? onRetry,
  List<Widget> secondaryActions = const [],
}) => BgeErrorState(
  icon: Icons.cloud_off_outlined,
  title: "Can't reach Home BGE",
  body: 'Check your connection and try again.',
  retryLabel: 'Try again',
  onRetry: onRetry ?? () {},
  secondaryActions: secondaryActions,
);

/// Every live region on screen, by id, with its label.
Map<int, String> _liveRegions(WidgetTester tester) {
  final regions = <int, String>{};
  void collect(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.flagsCollection.isLiveRegion) regions[node.id] = data.label;
    node.visitChildren((child) {
      collect(child);
      return true;
    });
  }

  tester.binding.rootPipelineOwner.visitChildren((owner) {
    final root = owner.semanticsOwner?.rootSemanticsNode;
    if (root != null) collect(root);
  });
  return regions;
}

void main() {
  group('BgeErrorState', () {
    testWidgets('shows the title, body and retry, and retry fires onRetry', (
      tester,
    ) async {
      var retried = 0;
      await tester.pumpWidget(_host(_state(onRetry: () => retried++)));

      expect(find.text("Can't reach Home BGE"), findsOneWidget);
      expect(find.text('Check your connection and try again.'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    });

    testWidgets('announces the title and body as one live region', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_state()));

      final title = tester.getSemantics(find.text("Can't reach Home BGE"));
      expect(
        title,
        isSemantics(
          isLiveRegion: true,
          label: "Can't reach Home BGE\nCheck your connection and try again.",
        ),
      );
      expect(
        tester.getSemantics(find.text('Check your connection and try again.')),
        same(title),
        reason: 'one announcement, not a title followed by a fragment',
      );
      handle.dispose();
    });

    testWidgets('focuses retry when it appears', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_state()));
      await tester.pump();

      expect(
        tester.getSemantics(find.text('Try again')),
        isSemantics(label: 'Try again', isButton: true, isFocused: true),
      );
      handle.dispose();
    });

    testWidgets('with autofocus off, it takes no focus as it appears', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          BgeErrorState(
            icon: Icons.cloud_off_outlined,
            title: "Can't reach Home BGE",
            body: 'Check your connection and try again.',
            retryLabel: 'Try again',
            onRetry: () {},
            autofocus: false,
          ),
        ),
      );
      await tester.pump();

      expect(
        Focus.of(tester.element(find.text('Try again'))).hasFocus,
        isFalse,
      );
    });

    testWidgets('places secondary actions below retry', (tester) async {
      await tester.pumpWidget(
        _host(
          _state(
            secondaryActions: [
              OutlinedButton(
                onPressed: () {},
                child: const Text('Delete local data'),
              ),
            ],
          ),
        ),
      );

      final retry = tester.getRect(find.text('Try again'));
      final secondary = tester.getRect(find.text('Delete local data'));
      expect(secondary.top, greaterThan(retry.bottom));
    });

    testWidgets('sizes retry to its label rather than stretching it', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_state()));

      final retry = tester.getSize(find.byType(FilledButton)).width;
      final state = tester.getSize(find.byType(BgeErrorState)).width;
      expect(retry, lessThan(state));
    });

    testWidgets('while retrying, keeps the button, disabled and renamed', (
      tester,
    ) async {
      const key = Key('retry');
      var retried = 0;
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          BgeErrorState(
            icon: Icons.error_outline,
            title: "Can't reach Home BGE",
            body: 'Check your connection and try again.',
            retryLabel: 'Try again',
            retryProgressLabel: 'Trying again…',
            retrying: true,
            onRetry: () => retried++,
            retryKey: key,
          ),
        ),
      );

      expect(find.byKey(key), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(
        tester.getSemantics(find.text('Trying again…')),
        isSemantics(
          label: 'Trying again…',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          isLiveRegion: false,
        ),
      );
      expect(
        _liveRegions(tester).values,
        contains('Trying again…'),
      );

      await tester.tap(find.byKey(key), warnIfMissed: false);
      expect(retried, 0);
      handle.dispose();
    });

    group('Try again while its retry runs (#854)', () {
      const key = Key('retry');
      late ValueNotifier<bool> retrying;
      late int retried;

      setUp(() {
        retrying = ValueNotifier(false);
        retried = 0;
      });
      tearDown(() => retrying.dispose());

      /// The state after a button to tab past. A retry starts running.
      Widget page() => _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () {}, child: const Text('Before')),
            ValueListenableBuilder<bool>(
              valueListenable: retrying,
              builder: (context, isRetrying, _) => BgeErrorState(
                icon: Icons.error_outline,
                title: "Can't reach Home BGE",
                body: 'Check your connection and try again.',
                retryLabel: 'Try again',
                retryProgressLabel: 'Trying again…',
                retrying: isRetrying,
                onRetry: () {
                  retried++;
                  retrying.value = true;
                },
                retryKey: key,
              ),
            ),
          ],
        ),
      );

      /// Focuses Before, then tabs to Try again, and returns its node.
      Future<FocusNode> tabToRetry(WidgetTester tester) async {
        await tester.pumpWidget(page());
        await tester.pump();
        Focus.of(tester.element(find.text('Before'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final node = FocusManager.instance.primaryFocus!;
        expect(
          node.context?.findAncestorWidgetOfExactType<BgeErrorState>(),
          isNotNull,
        );
        return node;
      }

      testWidgets('Try again pressed by keyboard keeps focus while retrying '
          'and after a retry that fails again', (tester) async {
        final handle = tester.ensureSemantics();
        final node = await tabToRetry(tester);
        final id = tester.getSemantics(find.byKey(key)).id;

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();

        expect(retried, 1);
        expect(node.hasPrimaryFocus, isTrue);
        final busy = tester.getSemantics(find.byKey(key));
        expect(busy.id, id);
        expect(
          busy,
          isSemantics(
            label: 'Trying again…',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            isFocused: true,
            isLiveRegion: false,
          ),
        );

        // The retry fails again.
        retrying.value = false;
        await tester.pump();
        await tester.pump();

        expect(node.hasPrimaryFocus, isTrue);
        final rest = tester.getSemantics(find.byKey(key));
        expect(rest.id, id);
        expect(
          rest,
          isSemantics(
            label: 'Try again',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocused: true,
            isLiveRegion: false,
          ),
        );
        handle.dispose();
      });

      testWidgets('a press while retrying does nothing', (tester) async {
        final node = await tabToRetry(tester);
        retrying.value = true;
        await tester.pump();

        expect(node.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.tap(find.byKey(key));
        await tester.pump();

        expect(retried, 0);
        expect(node.hasPrimaryFocus, isTrue);
      });

      // Enabled, the button keeps its primary fill: a spinner in the
      // default primary would not show on it.
      testWidgets('at rest, the failure is the only live region, so Try '
          'again is not said over it', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(page());
        await tester.pump();

        expect(_liveRegions(tester).values, [
          "Can't reach Home BGE\nCheck your connection and try again.",
        ]);
        handle.dispose();
      });

      testWidgets('each retry is said by a live region new to it, and a '
          'retry that ends says nothing', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(page());
        await tester.pump();
        final failure = _liveRegions(tester).keys.single;

        int retryRegion() {
          final regions = _liveRegions(tester)..remove(failure);
          expect(regions.values, ['Trying again…']);
          return regions.keys.single;
        }

        retrying.value = true;
        await tester.pump();
        final first = retryRegion();

        retrying.value = false;
        await tester.pump();
        expect(_liveRegions(tester).keys, [failure]);

        // A node already read would not be read again on the web, which
        // skips a live region's label it has said.
        retrying.value = true;
        await tester.pump();
        expect(retryRegion(), isNot(first));
        handle.dispose();
      });

      testWidgets('the spinner draws in the label colour, not the fill', (
        tester,
      ) async {
        await tester.pumpWidget(page());
        retrying.value = true;
        await tester.pump();

        final spinner = tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .color;
        final label = tester
            .widget<RichText>(
              find.descendant(
                of: find.text('Trying again…'),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style
            ?.color;
        final fill = tester
            .widget<Material>(
              find.descendant(
                of: find.byKey(key),
                matching: find.byType(Material),
              ),
            )
            .color;
        expect(label, isNotNull);
        expect(spinner, label);
        expect(spinner, isNot(fill));
      });
    });

    testWidgets('retryKey identifies the retry button', (tester) async {
      const key = Key('retry');
      var retried = 0;
      await tester.pumpWidget(
        _host(
          BgeErrorState(
            icon: Icons.error_outline,
            title: 'Startup failed',
            body: 'Your data has not been changed.',
            retryLabel: 'Try again',
            onRetry: () => retried++,
            retryKey: key,
          ),
        ),
      );

      await tester.tap(find.byKey(key));
      expect(retried, 1);
    });

    testWidgets('a screen reader hears the announcement and retry, and '
        'nothing from the icon', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_state()));

      final labels = <String>[];
      void collect(SemanticsNode node) {
        final label = node.getSemanticsData().label;
        if (label.isNotEmpty) labels.add(label);
        node.visitChildren((child) {
          collect(child);
          return true;
        });
      }

      tester.binding.rootPipelineOwner.visitChildren((owner) {
        final root = owner.semanticsOwner?.rootSemanticsNode;
        if (root != null) collect(root);
      });
      expect(labels, [
        "Can't reach Home BGE\nCheck your connection and try again.",
        'Try again',
      ]);
      handle.dispose();
    });

    // Every platform, because desktop is where this can fail. Material pads
    // tap targets on mobile by default but shrink-wraps them on macOS,
    // Windows and Linux, so there only the theme makes 48dp hold.
    testWidgets(
      'retry and secondary actions keep the 48dp tap target the theme '
      'provides',
      (tester) async {
        await tester.pumpWidget(
          _host(
            _state(
              secondaryActions: [
                OutlinedButton(onPressed: () {}, child: const Text('Reset')),
              ],
            ),
          ),
        );

        for (final button in [FilledButton, OutlinedButton]) {
          final size = tester.getSize(find.byType(button));
          expect(size.height, greaterThanOrEqualTo(48), reason: '$button');
          expect(size.width, greaterThanOrEqualTo(48), reason: '$button');
        }
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets('does not overflow at 320dp and 2.0 text scale', (
      tester,
    ) async {
      await tester.pumpWidget(
        hostAtSize(
          tester,
          BgePage(
            centerVertically: true,
            child: _state(
              secondaryActions: [
                OutlinedButton(
                  onPressed: () {},
                  child: const Text('Delete local data'),
                ),
              ],
            ),
          ),
          size: const Size(320, 640),
          textScale: 2,
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });
}
