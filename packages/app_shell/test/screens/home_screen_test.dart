import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Home with no sections.
Widget _app({ThemeData? theme}) => MaterialApp(
  theme: theme,
  localizationsDelegates: ShellLocalizations.localizationsDelegates,
  supportedLocales: ShellLocalizations.supportedLocales,
  home: const HomeScreen(),
);

const _events = Key('events_section');
const _stats = Key('stats_section');
const _newest = Key('newest_section');
const _toPlay = Key('to_play_section');

const String _eventsId = HomeSectionIds.upcomingEvents;
const String _statsId = HomeSectionIds.stats;
const String _newestId = HomeSectionIds.newestGames;
const String _toPlayId = HomeSectionIds.somethingToPlay;

/// What the app calls each section.
const _labels = <String, String>{
  _eventsId: 'Upcoming events',
  _statsId: 'Your stats',
  _newestId: 'Recently added',
  _toPlayId: 'Something to play',
};

/// The section [id], under the app's name for it.
HomeSection _named({required String id, required Widget child}) =>
    HomeSection(id: id, label: _labels[id]!, child: child);

/// A section of a fixed height, which the layout gives its width.
Widget _section(Key key) => SizedBox(key: key, height: 100);

/// Home at [width], with whichever sections it's given, in the order given
/// (#613, #1369).
Future<void> _pumpSections(
  WidgetTester tester, {
  double width = 400,
  List<HomeSection>? sections = const [],
  bool everySectionHidden = false,
  VoidCallback? onCustomize,
  Widget? notice,
  double textScale = 1,
}) {
  useViewSize(tester, Size(width, 800));
  return tester.pumpWidget(
    MaterialApp(
      theme: BgeTheme.light(),
      localizationsDelegates: ShellLocalizations.localizationsDelegates,
      supportedLocales: ShellLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: HomeScreen(
        notice: notice,
        sections: sections,
        everySectionHidden: everySectionHidden,
        onCustomize: onCustomize,
      ),
    ),
  );
}

/// Whether a screen reader is offered the welcome line. With sections given,
/// the line stays mounted beside them and is shown only while none of them
/// draws (#1107), so being in the widget tree doesn't mean it shows. Needs
/// `tester.ensureSemantics()`.
bool _welcomeShown(WidgetTester tester) {
  final context = tester.element(find.byType(HomeScreen));
  final title = ShellLocalizations.of(context).homeEmptyStateTitle;
  // The semantics tree itself, not `find.bySemanticsLabel`: that asks each
  // widget's render object for the node it last had, which a hidden line
  // keeps.
  return find.semantics.byLabel(title).evaluate().isNotEmpty;
}

/// Counts how many times it has been mounted, and can take focus on a node of
/// its own, as a section's own controls do. It draws [child], or a section of
/// a fixed height without one.
class _CountsMounts extends StatefulWidget {
  const _CountsMounts({
    required this.onMount,
    this.autofocus = false,
    this.child,
  });

  final VoidCallback onMount;
  final bool autofocus;
  final Widget? child;

  @override
  State<_CountsMounts> createState() => _CountsMountsState();
}

class _CountsMountsState extends State<_CountsMounts> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: widget.autofocus,
    child: widget.child ?? const SizedBox(height: 100),
  );
}

/// What a section draws, which a test changes: a button for each name in the
/// list, room with no control in it for an empty one, and nothing for null.
typedef _Draws = ValueNotifier<List<String>?>;

/// Home's four sections, each drawing what [draws] says, in the order given.
List<HomeSection> _sectionsOf(Map<String, _Draws> draws) => [
  for (final MapEntry(key: id, value: drawn) in draws.entries)
    _named(
      id: id,
      child: ValueListenableBuilder(
        valueListenable: drawn,
        builder: (context, buttons, _) => switch (buttons) {
          null => const SizedBox.shrink(),
          [] => const SizedBox(height: 100),
          _ => Row(
            children: [
              for (final name in buttons)
                TextButton(onPressed: () {}, child: Text(name)),
            ],
          ),
        },
      ),
    ),
];

/// The focus node of the button that [inButton] finds something inside.
FocusNode _nodeOf(WidgetTester tester, Finder inButton) =>
    Focus.of(tester.element(inButton));

/// Puts focus on the button [name], as Tab to it does.
Future<void> _focusOn(WidgetTester tester, String name) async {
  _nodeOf(tester, find.text(name)).requestFocus();
  await tester.pump();
}

void _expectFocusOn(WidgetTester tester, String name) => expect(
  _nodeOf(tester, find.text(name)).hasPrimaryFocus,
  isTrue,
  reason: 'focus is on ${FocusManager.instance.primaryFocus}',
);

final Finder _customizeIcon = find.descendant(
  of: find.byKey(HomeScreen.customizeButtonKey),
  matching: find.byType(Icon),
);

void _expectFocusOnCustomize(WidgetTester tester) => expect(
  _nodeOf(tester, _customizeIcon).hasPrimaryFocus,
  isTrue,
  reason: 'focus is on ${FocusManager.instance.primaryFocus}',
);

void main() {
  group('sections (#613)', () {
    testWidgets('draws the sections in the order given (#1369)', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _toPlayId, child: _section(_toPlay)),
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _newestId, child: _section(_newest)),
          _named(id: _statsId, child: _section(_stats)),
        ],
      );

      final tops = [
        _toPlay,
        _events,
        _newest,
        _stats,
      ].map((key) => tester.getTopLeft(find.byKey(key)).dy).toList();

      expect(tops, orderedEquals(tops.toList()..sort()));
      expect(tops.toSet(), hasLength(4));
    });

    testWidgets('at 1200 wide, events and stats each take the full width, '
        'events first', (tester) async {
      await _pumpSections(
        tester,
        width: 1200,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: _section(_stats)),
          _named(id: _newestId, child: _section(_newest)),
        ],
      );

      final events = tester.getRect(find.byKey(_events));
      final stats = tester.getRect(find.byKey(_stats));
      final newest = tester.getRect(find.byKey(_newest));
      expect(stats.top, greaterThan(events.bottom));
      for (final section in [events, stats]) {
        expect(section.left, newest.left);
        expect(section.width, newest.width);
      }
    });

    testWidgets('sections not given draw nothing and leave no gap', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        sections: [_named(id: _newestId, child: _section(_newest))],
      );

      final newest = tester.getRect(find.byKey(_newest));
      final sections = tester.getRect(find.byKey(HomeScreen.sectionsKey));
      expect(newest.top, sections.top);
      expect(newest.bottom, sections.bottom);
    });

    testWidgets('shows the notice above the sections', (tester) async {
      const notice = Key('notice');
      await _pumpSections(
        tester,
        notice: const SizedBox(key: notice, height: 40),
        sections: [
          _named(id: _eventsId, child: _section(_events)),
        ],
      );

      expect(
        tester.getBottomLeft(find.byKey(notice)).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byKey(_events)).dy),
      );
    });

    testWidgets('sections start at the top of the page, not its middle', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        sections: [_named(id: _eventsId, child: _section(_events))],
      );

      // The app bar plus the page's padding, not half of a tall window.
      expect(tester.getTopLeft(find.byKey(_events)).dy, lessThan(200));
    });

    testWidgets('the sections take the wider of the page measures', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        width: 2000,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
        ],
      );

      final context = tester.element(find.byKey(_events));
      expect(
        tester.getSize(find.byKey(_events)).width,
        BgeTokens.of(context).paneMaxWidth,
      );
    });

    testWidgets('with no sections, shows the welcome line and no sections', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpSections(tester);
      expect(_welcomeShown(tester), isTrue);
      expect(find.byKey(HomeScreen.sectionsKey), findsNothing);

      await _pumpSections(
        tester,
        sections: [_named(id: _toPlayId, child: _section(_toPlay))],
      );
      expect(_welcomeShown(tester), isFalse);
      expect(find.byKey(HomeScreen.sectionsKey), findsOneWidget);
      semantics.dispose();
    });

    testWidgets("a resized window keeps every section's state", (tester) async {
      final mounts = <String, int>{};
      void count(String name) => mounts[name] = (mounts[name] ?? 0) + 1;

      Future<void> pumpAt(double width) => _pumpSections(
        tester,
        width: width,
        sections: [
          _named(
            id: _eventsId,
            child: _CountsMounts(onMount: () => count('events')),
          ),
          _named(
            id: _statsId,
            child: _CountsMounts(onMount: () => count('stats')),
          ),
          _named(
            id: _newestId,
            child: _CountsMounts(onMount: () => count('newest')),
          ),
          _named(
            id: _toPlayId,
            child: _CountsMounts(onMount: () => count('toPlay')),
          ),
        ],
      );

      await pumpAt(1000);
      await pumpAt(500);
      await pumpAt(1000);

      expect(mounts, {'events': 1, 'stats': 1, 'newest': 1, 'toPlay': 1});
    });

    testWidgets('a resized window keeps focus on a section', (tester) async {
      Future<void> pumpAt(double width) => _pumpSections(
        tester,
        width: width,
        sections: [
          _named(
            id: _eventsId,
            child: _CountsMounts(onMount: () {}, autofocus: true),
          ),
          _named(id: _statsId, child: _section(_stats)),
        ],
      );

      await pumpAt(1000);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus;
      expect(
        focused?.context?.findAncestorWidgetOfExactType<_CountsMounts>(),
        isNotNull,
      );

      await pumpAt(500);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(focused));

      await pumpAt(1000);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(focused));
    });

    for (final (emptied, kept) in [('stats', 'events'), ('events', 'stats')]) {
      testWidgets(
        "the $emptied section leaving keeps the $kept section's state",
        (tester) async {
          final mounts = <String, int>{};
          void count(String name) => mounts[name] = (mounts[name] ?? 0) + 1;
          Widget probe(String name) =>
              _CountsMounts(onMount: () => count(name));

          await _pumpSections(
            tester,
            sections: [
              _named(id: _eventsId, child: probe('events')),
              _named(id: _statsId, child: probe('stats')),
              _named(id: _newestId, child: probe('newest')),
              _named(id: _toPlayId, child: probe('toPlay')),
            ],
          );
          await _pumpSections(
            tester,
            sections: [
              if (emptied != 'events')
                _named(id: _eventsId, child: probe('events')),
              if (emptied != 'stats')
                _named(id: _statsId, child: probe('stats')),
              _named(id: _newestId, child: probe('newest')),
              _named(id: _toPlayId, child: probe('toPlay')),
            ],
          );

          // Mounted once each: none was given another's element, nor a new one.
          expect(mounts, {'events': 1, 'stats': 1, 'newest': 1, 'toPlay': 1});
          expect(find.byType(_CountsMounts), findsNWidgets(3));
        },
      );
    }

    testWidgets("a shelf leaving can't give its state to the other, of the "
        'same type', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          _named(
            id: _newestId,
            child: _CountsMounts(onMount: () {}),
          ),
          _named(
            id: _toPlayId,
            child: _CountsMounts(onMount: () {}),
          ),
        ],
      );
      final toPlay = tester.state(find.byType(_CountsMounts).last);

      await _pumpSections(
        tester,
        sections: [
          _named(
            id: _toPlayId,
            child: _CountsMounts(onMount: () {}),
          ),
        ],
      );

      expect(tester.state(find.byType(_CountsMounts)), same(toPlay));
    });

    for (final width in [320.0, 1000.0]) {
      testWidgets('holds at ${width.toInt()}dp and 2.0 text', (tester) async {
        Widget text(String label) =>
            Text('$label with a long enough name to wrap over several lines');

        await _pumpSections(
          tester,
          width: width,
          textScale: 2,
          sections: [
            _named(id: _eventsId, child: text('Events')),
            _named(id: _statsId, child: text('Stats')),
            _named(id: _newestId, child: text('Newest')),
            _named(id: _toPlayId, child: text('Something')),
          ],
        );

        expect(tester.takeException(), isNull);
      });
    }
  });

  group('a section that draws nothing takes no gap (#674)', () {
    const nothing = SizedBox.shrink();
    double xl(WidgetTester tester) =>
        BgeTokens.of(tester.element(find.byKey(HomeScreen.sectionsKey)))
            .spaceXl;
    Rect rect(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));
    // The space from the bottom of [above] to the top of [below].
    double gap(WidgetTester tester, Key above, Key below) =>
        rect(tester, below).top - rect(tester, above).bottom;

    testWidgets('drawn sections are one xl gap apart', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: _section(_stats)),
          _named(id: _newestId, child: _section(_newest)),
          _named(id: _toPlayId, child: _section(_toPlay)),
        ],
      );

      final pairs = [(_events, _stats), (_stats, _newest), (_newest, _toPlay)];
      for (final (previous, next) in pairs) {
        expect(
          gap(tester, previous, next),
          xl(tester),
          reason: '$previous to $next',
        );
      }
    });

    testWidgets('a blank stats card leaves one gap between events and the '
        'shelf', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: nothing),
          _named(id: _newestId, child: _section(_newest)),
          _named(id: _toPlayId, child: _section(_toPlay)),
        ],
      );

      expect(gap(tester, _events, _newest), xl(tester));
    });

    testWidgets('a refused shelf leaves one gap between stats and something '
        'to play', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: _section(_stats)),
          _named(id: _newestId, child: nothing),
          _named(id: _toPlayId, child: _section(_toPlay)),
        ],
      );

      expect(gap(tester, _stats, _toPlay), xl(tester));
    });

    testWidgets('a last section that draws nothing leaves no gap at the end', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: _section(_stats)),
          _named(id: _newestId, child: _section(_newest)),
          _named(id: _toPlayId, child: nothing),
        ],
      );

      expect(
        rect(tester, HomeScreen.sectionsKey).bottom,
        rect(tester, _newest).bottom,
      );
    });

    testWidgets('a first section that draws nothing leaves no gap at the top', (
      tester,
    ) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: nothing),
          _named(id: _statsId, child: _section(_stats)),
          _named(id: _newestId, child: _section(_newest)),
        ],
      );

      expect(
        rect(tester, _stats).top,
        rect(tester, HomeScreen.sectionsKey).top,
      );
    });

    testWidgets('a section that starts drawing gains its gap in the same '
        'frame, and keeps its state', (tester) async {
      final drawing = ValueNotifier(false);
      addTearDown(drawing.dispose);
      var mounts = 0;

      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(
            id: _statsId,
            child: _CountsMounts(
              onMount: () => mounts++,
              child: ValueListenableBuilder(
                valueListenable: drawing,
                builder: (context, drawn, _) =>
                    drawn ? _section(_stats) : nothing,
              ),
            ),
          ),
          _named(id: _newestId, child: _section(_newest)),
        ],
      );
      expect(gap(tester, _events, _newest), xl(tester));

      drawing.value = true;
      await tester.pump();
      expect(gap(tester, _events, _stats), xl(tester));
      expect(gap(tester, _stats, _newest), xl(tester));

      drawing.value = false;
      await tester.pump();
      expect(gap(tester, _events, _newest), xl(tester));
      expect(mounts, 1);
    });

    testWidgets('paints its sections', (tester) async {
      const colour = Color(0xFF00FF00);
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: nothing),
          _named(
            id: _newestId,
            child: const ColoredBox(
              color: colour,
              child: SizedBox(height: 100),
            ),
          ),
        ],
      );

      expect(
        tester.renderObject(find.byKey(HomeScreen.sectionsKey)),
        paints..rect(color: colour),
      );
    });

    testWidgets("a tap reaches a section's control", (tester) async {
      var tapped = 0;
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: nothing),
          _named(
            id: _newestId,
            child: TextButton(
              onPressed: () => tapped++,
              child: const Text('See all'),
            ),
          ),
        ],
      );

      await tester.tap(find.text('See all'));
      expect(tapped, 1);
    });

    testWidgets('intrinsic and dry layout agree with layout', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: nothing),
          _named(id: _newestId, child: _section(_newest)),
        ],
      );

      final box = tester.renderObject<RenderBox>(
        find.byKey(HomeScreen.sectionsKey),
      );
      final width = box.size.width;
      expect(box.size.height, 200 + xl(tester));
      expect(box.getMinIntrinsicHeight(width), box.size.height);
      expect(box.getMaxIntrinsicHeight(width), box.size.height);
      expect(
        box.getDryLayout(BoxConstraints(maxWidth: width)).height,
        box.size.height,
      );
    });

    testWidgets('dry and laid-out baselines agree', (tester) async {
      await _pumpSections(
        tester,
        // A section that can't be dry laid out, as the shelves can't: the
        // dry baseline must stop at the text and never ask it.
        sections: [
          _named(id: _eventsId, child: _section(_events)),
          _named(id: _statsId, child: nothing),
          _named(id: _newestId, child: const Text('Recently added')),
          _named(
            id: _toPlayId,
            child: LayoutBuilder(
              builder: (context, constraints) => const SizedBox(height: 100),
            ),
          ),
        ],
      );

      final box = tester.renderObject<RenderBox>(
        find.byKey(HomeScreen.sectionsKey),
      );
      final text = tester.renderObject<RenderBox>(find.text('Recently added'));
      const alphabetic = TextBaseline.alphabetic;
      // Only a parent laying a box out may ask for its baseline; this lifts
      // that check as the framework's own intrinsic checks do.
      final double? baseline;
      final double textBaseline;
      RenderObject.debugCheckingIntrinsics = true;
      try {
        baseline = box.getDistanceToBaseline(alphabetic);
        textBaseline = text.getDistanceToBaseline(alphabetic)!;
      } finally {
        RenderObject.debugCheckingIntrinsics = false;
      }
      // The first section with a baseline is the text, one gap below events.
      expect(baseline, 100 + xl(tester) + textBaseline);
      expect(
        box.getDryBaseline(
          BoxConstraints(maxWidth: box.size.width),
          alphabetic,
        ),
        baseline,
      );
    });
  });

  group('every section drawing nothing shows the welcome line (#1107)', () {
    const nothing = SizedBox.shrink();
    // What holds the sections and, in their place, the welcome line.
    RenderBox content(WidgetTester tester) =>
        tester.renderObject(find.byKey(HomeScreen.sectionsKey)).parent!
            as RenderBox;

    testWidgets('shows the welcome line when no section draws', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpSections(
        tester,
        sections: [
          _named(id: _statsId, child: nothing),
          _named(id: _newestId, child: nothing),
          _named(id: _toPlayId, child: nothing),
        ],
      );

      expect(_welcomeShown(tester), isTrue);
      expect(content(tester), paints..paragraph());
      expect(tester.getSize(find.byKey(HomeScreen.sectionsKey)).height, 0);
      // A pointer on the line reaches it, as a text selection's would.
      final title = find.text(
        ShellLocalizations.of(
          tester.element(find.byType(HomeScreen)),
        ).homeEmptyStateTitle,
      );
      final hit = tester.hitTestOnBinding(tester.getCenter(title));
      expect(
        hit.path.map((entry) => entry.target),
        contains(tester.renderObject(title)),
      );
      semantics.dispose();
    });

    testWidgets('hides the welcome line while a section draws', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpSections(
        tester,
        sections: [
          _named(id: _statsId, child: nothing),
          _named(id: _newestId, child: _section(_newest)),
          _named(id: _toPlayId, child: nothing),
        ],
      );

      expect(_welcomeShown(tester), isFalse);
      expect(content(tester), isNot(paints..paragraph()));
      expect(content(tester).size.height, 100);
      semantics.dispose();
    });

    testWidgets('a section that starts drawing replaces the welcome line in '
        'the same frame, and keeps its state', (tester) async {
      final semantics = tester.ensureSemantics();
      final drawing = ValueNotifier(false);
      addTearDown(drawing.dispose);
      var mounts = 0;

      await _pumpSections(
        tester,
        sections: [
          _named(
            id: _statsId,
            child: _CountsMounts(
              onMount: () => mounts++,
              child: ValueListenableBuilder(
                valueListenable: drawing,
                builder: (context, drawn, _) =>
                    drawn ? _section(_stats) : nothing,
              ),
            ),
          ),
          _named(id: _newestId, child: nothing),
        ],
      );
      expect(_welcomeShown(tester), isTrue);

      drawing.value = true;
      await tester.pump();
      expect(_welcomeShown(tester), isFalse);
      expect(content(tester), isNot(paints..paragraph()));
      expect(
        tester.getRect(find.byKey(_stats)),
        tester.getRect(find.byKey(HomeScreen.sectionsKey)),
      );

      drawing.value = false;
      await tester.pump();
      expect(_welcomeShown(tester), isTrue);
      expect(mounts, 1);
      semantics.dispose();
    });

    testWidgets("a tap reaches a section's control over the welcome line's "
        'place', (tester) async {
      var tapped = 0;
      await _pumpSections(
        tester,
        sections: [
          _named(id: _statsId, child: nothing),
          _named(
            id: _newestId,
            child: TextButton(
              onPressed: () => tapped++,
              child: const Text('See all'),
            ),
          ),
        ],
      );

      await tester.tap(find.text('See all'));
      expect(tapped, 1);
    });

    for (final blank in [true, false]) {
      testWidgets('intrinsic and dry layout agree with layout, '
          '${blank ? 'showing' : 'hiding'} the welcome line', (tester) async {
        await _pumpSections(
          tester,
          sections: [
            _named(id: _statsId, child: nothing),
            _named(
              id: _newestId,
              child: blank ? nothing : _section(_newest),
            ),
          ],
        );

        final box = content(tester);
        final width = box.size.width;
        expect(box.size.height, greaterThan(0));
        expect(box.getMinIntrinsicHeight(width), box.size.height);
        expect(box.getMaxIntrinsicHeight(width), box.size.height);
        expect(
          box.getDryLayout(BoxConstraints.tightFor(width: width)).height,
          box.size.height,
        );
      });

      testWidgets('dry and laid-out baselines agree, '
          '${blank ? 'showing' : 'hiding'} the welcome line', (tester) async {
        await _pumpSections(
          tester,
          sections: [
            _named(id: _statsId, child: nothing),
            _named(
              id: _newestId,
              child: blank ? nothing : const Text('Recently added'),
            ),
          ],
        );

        final box = content(tester);
        const alphabetic = TextBaseline.alphabetic;
        // Only a parent laying a box out may ask for its baseline; this lifts
        // that check as the framework's own intrinsic checks do.
        final double? baseline;
        RenderObject.debugCheckingIntrinsics = true;
        try {
          baseline = box.getDistanceToBaseline(alphabetic);
        } finally {
          RenderObject.debugCheckingIntrinsics = false;
        }
        expect(baseline, isNotNull);
        expect(
          box.getDryBaseline(
            BoxConstraints.tightFor(width: box.size.width),
            alphabetic,
          ),
          baseline,
        );
      });
    }
  });

  group('customizable layout (#1369)', () {
    const emptiedTitle = 'Your home page is empty';
    const emptiedBody = "You've hidden every section.";
    const welcomeTitle = 'Welcome to Board Games Empire';

    testWidgets('sections null draws neither sections nor the welcome line', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpSections(tester, sections: null);

      expect(find.byKey(HomeScreen.sectionsKey), findsNothing);
      expect(find.text(welcomeTitle, skipOffstage: false), findsNothing);
      expect(find.text(emptiedTitle, skipOffstage: false), findsNothing);
      expect(find.text('Home'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('sections null still shows the notice', (tester) async {
      const notice = Key('notice');
      await _pumpSections(
        tester,
        sections: null,
        notice: const SizedBox(key: notice, height: 40),
      );

      expect(find.byKey(notice), findsOneWidget);
    });

    testWidgets('every section hidden shows the emptied line and its '
        'Customize button, which calls onCustomize', (tester) async {
      final semantics = tester.ensureSemantics();
      var customized = 0;
      await _pumpSections(
        tester,
        everySectionHidden: true,
        onCustomize: () => customized++,
      );

      expect(find.text(emptiedTitle), findsOneWidget);
      expect(find.text(emptiedBody), findsOneWidget);
      expect(_welcomeShown(tester), isFalse);
      expect(find.text(welcomeTitle, skipOffstage: false), findsNothing);
      expect(find.byKey(HomeScreen.sectionsKey), findsNothing);

      await tester.tap(find.byKey(HomeScreen.emptiedCustomizeKey));
      expect(customized, 1);
      expect(
        find.descendant(
          of: find.byKey(HomeScreen.emptiedCustomizeKey),
          matching: find.text('Customize'),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('every section hidden and no onCustomize shows the emptied '
        'line without a button', (tester) async {
      await _pumpSections(tester, everySectionHidden: true);

      expect(find.text(emptiedTitle), findsOneWidget);
      expect(find.byKey(HomeScreen.emptiedCustomizeKey), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('no sections and not every one hidden shows the welcome line', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpSections(tester, onCustomize: () {});

      expect(_welcomeShown(tester), isTrue);
      expect(find.text(emptiedTitle), findsNothing);
      semantics.dispose();
    });

    testWidgets("reordering keeps each section's state", (tester) async {
      final mounts = <String, int>{};
      void count(String name) => mounts[name] = (mounts[name] ?? 0) + 1;
      HomeSection probe(String id) => _named(
        id: id,
        child: _CountsMounts(
          onMount: () => count(id),
          child: SizedBox(key: ValueKey('probe.$id'), height: 100),
        ),
      );

      await _pumpSections(
        tester,
        sections: [probe(_eventsId), probe(_statsId), probe(_newestId)],
      );
      final stats = tester.state(
        find.ancestor(
          of: find.byKey(const ValueKey('probe.$_statsId')),
          matching: find.byType(_CountsMounts),
        ),
      );

      await _pumpSections(
        tester,
        sections: [probe(_newestId), probe(_statsId), probe(_eventsId)],
      );

      expect(mounts, {_eventsId: 1, _statsId: 1, _newestId: 1});
      expect(
        tester.state(
          find.ancestor(
            of: find.byKey(const ValueKey('probe.$_statsId')),
            matching: find.byType(_CountsMounts),
          ),
        ),
        same(stats),
      );
      final tops = [
        _newestId,
        _statsId,
        _eventsId,
      ].map((id) => tester.getTopLeft(find.byKey(ValueKey('probe.$id'))).dy);
      expect(tops, orderedEquals(tops.toList()..sort()));
    });

    testWidgets('onCustomize puts a Customize home page action before the '
        'header action', (tester) async {
      const action = Key('header_action');
      var customized = 0;
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          localizationsDelegates: ShellLocalizations.localizationsDelegates,
          supportedLocales: ShellLocalizations.supportedLocales,
          home: HomeScreen(
            onCustomize: () => customized++,
            headerAction: const SizedBox(key: action, width: 48, height: 48),
          ),
        ),
      );
      final semantics = tester.ensureSemantics();

      final customize = find.descendant(
        of: find.byType(AppBar),
        matching: find.byKey(HomeScreen.customizeButtonKey),
      );
      expect(customize, findsOneWidget);
      expect(
        tester.getRect(customize).right,
        lessThanOrEqualTo(tester.getRect(find.byKey(action)).left),
      );
      expect(find.bySemanticsLabel('Customize home page'), findsOneWidget);
      expect(find.byTooltip('Customize home page'), findsOneWidget);

      await tester.tap(customize);
      expect(customized, 1);
      semantics.dispose();
    });

    testWidgets('no Customize action without onCustomize', (tester) async {
      await tester.pumpWidget(_app());

      expect(find.byKey(HomeScreen.customizeButtonKey), findsNothing);
    });
  });

  group('a section that goes with focus inside (#1505)', () {
    const statsGone = 'Your stats is no longer shown';
    const toPlayGone = 'Something to play is no longer shown';

    late Map<String, _Draws> draws;

    setUp(() {
      draws = {
        _eventsId: ValueNotifier(const ['Events A', 'Events B']),
        _statsId: ValueNotifier(const ['Stats A', 'Stats B']),
        _newestId: ValueNotifier(const ['Newest A', 'Newest B']),
        _toPlayId: ValueNotifier(const ['To play A', 'To play B']),
      };
      for (final drawn in draws.values) {
        addTearDown(drawn.dispose);
      }
    });

    Future<void> pumpHome(
      WidgetTester tester, {
      Iterable<String>? order,
      bool canCustomize = true,
      bool everySectionHidden = false,
    }) => _pumpSections(
      tester,
      sections: _sectionsOf({
        for (final id in order ?? draws.keys) id: draws[id]!,
      }),
      everySectionHidden: everySectionHidden,
      onCustomize: canCustomize ? () {} : null,
    );

    testWidgets('a section that stops drawing with focus inside hands it to '
        'the next section', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpHome(tester);
      // The framework would go back to these, the last control first.
      await _focusOn(tester, 'To play A');
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'Stats B');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Newest A');
      expect(find.text(statsGone), findsOneWidget);
      // Read out: a live region of its own, which takes in no section.
      expect(
        tester.getSemantics(find.byKey(HomeScreen.statusKey)),
        isSemantics(label: statsGone, isLiveRegion: true),
      );
      semantics.dispose();
    });

    testWidgets('the next section draws no control: focus goes on to the one '
        'after it', (tester) async {
      draws[_newestId]!.value = const [];
      await pumpHome(tester);
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'To play A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('the last section goes: focus goes to the nearest one before '
        'it', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'To play A');

      draws[_toPlayId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Newest A');
      expect(find.text(toPlayGone), findsOneWidget);
    });

    testWidgets('no section has a control: focus goes to Customize home page', (
      tester,
    ) async {
      draws[_eventsId]!.value = const [];
      draws[_newestId]!.value = const [];
      draws[_toPlayId]!.value = null;
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOnCustomize(tester);
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('nothing takes focus and there is no Customize: nothing '
        'throws, and the message is said', (tester) async {
      draws[_eventsId]!.value = const [];
      draws[_newestId]!.value = const [];
      draws[_toPlayId]!.value = null;
      await pumpHome(tester, canCustomize: false);
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a section taken out of the list with focus inside is handled '
        'the same', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'Stats A');

      await pumpHome(tester, order: [_eventsId, _newestId, _toPlayId]);
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Newest A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a section taken out as others come: focus goes to the one in '
        'its place', (tester) async {
      await pumpHome(tester, order: [_eventsId, _statsId]);
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'Stats A');

      // Both are new to the page in the frame that takes the other away.
      await pumpHome(tester, order: [_eventsId, _toPlayId, _newestId]);
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'To play A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a section taken out after the page was rearranged: focus '
        'goes on from where it last was', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      await pumpHome(
        tester,
        order: [_toPlayId, _statsId, _eventsId, _newestId],
      );
      _expectFocusOn(tester, 'Stats A');

      await pumpHome(tester, order: [_toPlayId, _eventsId, _newestId]);
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Events A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a section that hides with its control still there is handled '
        'the same', (tester) async {
      final hidden = ValueNotifier(false);
      addTearDown(hidden.dispose);
      await _pumpSections(
        tester,
        sections: [
          _named(
            id: _statsId,
            child: ValueListenableBuilder(
              valueListenable: hidden,
              builder: (context, hidden, child) =>
                  Offstage(offstage: hidden, child: child),
              child: TextButton(onPressed: () {}, child: const Text('Kept')),
            ),
          ),
          ..._sectionsOf({_newestId: draws[_newestId]!}),
        ],
      );
      await _focusOn(tester, 'Kept');

      hidden.value = true;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Newest A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a section that is hidden with its control still there is '
        'passed over', (tester) async {
      await _pumpSections(
        tester,
        sections: [
          ..._sectionsOf({_statsId: draws[_statsId]!}),
          _named(
            id: _newestId,
            child: Offstage(
              child: TextButton(onPressed: () {}, child: const Text('Kept')),
            ),
          ),
          ..._sectionsOf({_toPlayId: draws[_toPlayId]!}),
        ],
      );
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'To play A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('the only section, with focus, is taken out of the list: focus '
        'goes to Customize and the message is said', (tester) async {
      await pumpHome(tester, order: [_statsId]);
      await _focusOn(tester, 'Stats A');

      await pumpHome(tester, order: [], everySectionHidden: true);
      await tester.pumpAndSettle();

      _expectFocusOnCustomize(tester);
      expect(find.text(statsGone), findsOneWidget);
      expect(find.text('Your home page is empty'), findsOneWidget);
    });

    testWidgets('the only section, with focus, stops drawing: the same, and '
        'the welcome line shows', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpHome(tester, order: [_statsId]);
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOnCustomize(tester);
      expect(find.text(statsGone), findsOneWidget);
      expect(_welcomeShown(tester), isTrue);
      semantics.dispose();
    });

    testWidgets('the message goes once focus moves on', (tester) async {
      await pumpHome(tester);
      double top() => tester.getTopLeft(find.byKey(HomeScreen.sectionsKey)).dy;
      final before = top();
      await _focusOn(tester, 'Stats A');
      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();
      expect(find.text(statsGone), findsOneWidget);
      expect(top(), greaterThan(before));

      await _focusOn(tester, 'To play A');
      await tester.pumpAndSettle();

      expect(find.text(statsGone), findsNothing);
      // It takes no room while there is nothing to say.
      expect(top(), before);
      _expectFocusOn(tester, 'To play A');
    });

    testWidgets('focus moved on in the frame before the message shows: it is '
        'still said', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      draws[_statsId]!.value = null;
      await tester.pump();
      _expectFocusOn(tester, 'Newest A');
      expect(find.byKey(HomeScreen.statusKey), findsNothing);

      _nodeOf(tester, find.text('To play A')).requestFocus();
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'To play A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('focus lost to a loading state before the section goes still '
        'counts', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');

      // The control goes before its section does.
      draws[_statsId]!.value = const [];
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(find.byKey(HomeScreen.statusKey), findsNothing);

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Newest A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('focus that went back to another section before the section '
        'goes stays there, and nothing is said', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Events A');
      await _focusOn(tester, 'Stats A');

      // The framework sends the lost focus back to where it was before.
      draws[_statsId]!.value = const [];
      await tester.pumpAndSettle();
      _expectFocusOn(tester, 'Events A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Events A');
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('focus moved to the header first: the section goes, focus '
        'stays and nothing is said', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      _nodeOf(tester, _customizeIcon).requestFocus();
      await tester.pump();

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOnCustomize(tester);
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('focus moved to the header and then lost there: nothing is '
        'handed on', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      _nodeOf(tester, _customizeIcon).requestFocus();
      await tester.pump();
      // Left on nothing by something other than the section.
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('a section that goes without focus says nothing', (
      tester,
    ) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Events A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Events A');
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('a section that moves but stays keeps its focus and says '
        'nothing', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats B');

      await pumpHome(
        tester,
        order: [_toPlayId, _newestId, _eventsId, _statsId],
      );
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Stats B');
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('the same section going twice is said twice', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();
      expect(find.text(statsGone), findsOneWidget);

      draws[_statsId]!.value = const ['Stats A'];
      await tester.pumpAndSettle();
      await _focusOn(tester, 'Stats A');
      await tester.pumpAndSettle();
      expect(find.byKey(HomeScreen.statusKey), findsNothing);

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();
      _expectFocusOn(tester, 'Newest A');
      expect(find.text(statsGone), findsOneWidget);
    });

    testWidgets('a second section going while the first is still being said: '
        'the line is emptied, then says the second', (tester) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();
      _expectFocusOn(tester, 'Newest A');

      draws[_newestId]!.value = null;
      final said = <String?>[];
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(Duration.zero);
        final line = find.byKey(HomeScreen.statusKey);
        said.add(
          line.evaluate().isEmpty ? null : tester.widget<Text>(line).data,
        );
      }

      _expectFocusOn(tester, 'To play A');
      expect(said.skipWhile((text) => text == statsGone), [
        null,
        'Recently added is no longer shown',
        'Recently added is no longer shown',
      ]);
    });

    testWidgets('the first control is the first Tab stop: not a heading that '
        'takes focus only when sent there', (tester) async {
      final heading = FocusNode(skipTraversal: true);
      addTearDown(heading.dispose);
      await _pumpSections(
        tester,
        sections: [
          ..._sectionsOf({_statsId: draws[_statsId]!}),
          _named(
            id: _newestId,
            child: Directionality(
              textDirection: TextDirection.rtl,
              // Built from the bottom up, so the order they are built in
              // isn't the one they are read in.
              child: Column(
                verticalDirection: VerticalDirection.up,
                children: [
                  TextButton(onPressed: () {}, child: const Text('Below')),
                  Row(
                    children: [
                      TextButton(onPressed: () {}, child: const Text('Right')),
                      TextButton(onPressed: () {}, child: const Text('Left')),
                    ],
                  ),
                  Focus(focusNode: heading, child: const Text('Heading')),
                ],
              ),
            ),
          ),
        ],
      );
      await _focusOn(tester, 'Stats A');

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      _expectFocusOn(tester, 'Right');
    });

    testWidgets("another user's page coming says nothing of this one's", (
      tester,
    ) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');

      // Their layout isn't known yet, and then has no stats.
      await _pumpSections(tester, sections: null, onCustomize: () {});
      await tester.pumpAndSettle();
      await pumpHome(tester, order: [_eventsId, _newestId]);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(find.byKey(HomeScreen.statusKey), findsNothing);
    });

    testWidgets('a section going under a page over Home says nothing', (
      tester,
    ) async {
      await pumpHome(tester);
      await _focusOn(tester, 'Stats A');
      Navigator.of(tester.element(find.byType(HomeScreen)))
          .push<void>(
            MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('Over')),
            ),
          )
          .ignore();
      await tester.pumpAndSettle();
      expect(find.text('Over'), findsOneWidget);

      draws[_statsId]!.value = null;
      await tester.pumpAndSettle();

      expect(find.text(statsGone, skipOffstage: false), findsNothing);
      expect(
        ModalRoute.of(tester.element(find.text('Over')))!.isCurrent,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  });

  // The sections themselves are composed in `BgeApp`, and each is audited in
  // its own package, beside its tests (`test/home/` in events, collection and
  // catalog); this group audits the page round them (#50). The menu has its
  // own audit, in `menu_drawer_test.dart`.
  group('accessibility audit', () {
    // No sections: the welcome line.
    auditScreen('empty', build: (theme) => _app(theme: theme));
    // Every section given draws nothing: the welcome line in their place
    // (#1107).
    auditScreen(
      'every section blank',
      build: (theme) => MaterialApp(
        theme: theme,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
        home: HomeScreen(
          sections: [
            _named(id: _newestId, child: const SizedBox.shrink()),
            _named(id: _toPlayId, child: const SizedBox.shrink()),
          ],
        ),
      ),
    );
    // Every section hidden: the emptied line and its Customize button
    // (#1369), with the header's Customize action.
    auditScreen(
      'every section hidden',
      build: (theme) => MaterialApp(
        theme: theme,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
        home: HomeScreen(
          everySectionHidden: true,
          onCustomize: () {},
        ),
      ),
    );
    // A section went with focus inside it, and the page says so (#1505).
    late Map<String, _Draws> draws;
    setUp(() {
      draws = {
        _statsId: ValueNotifier(const ['Stats A']),
        _toPlayId: ValueNotifier(const ['To play A']),
      };
      for (final drawn in draws.values) {
        addTearDown(drawn.dispose);
      }
    });
    auditScreen(
      'a section gone',
      build: (theme) => MaterialApp(
        theme: theme,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
        home: HomeScreen(sections: _sectionsOf(draws), onCustomize: () {}),
      ),
      arrange: (tester) async {
        await _focusOn(tester, 'Stats A');
        draws[_statsId]!.value = null;
        await tester.pumpAndSettle();
        expect(find.byKey(HomeScreen.statusKey), findsOneWidget);
      },
    );
  });

  group('header action (#475)', () {
    const action = Key('header_action');

    testWidgets('shows the header action at the end of the app bar', (
      tester,
    ) async {
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          localizationsDelegates: ShellLocalizations.localizationsDelegates,
          supportedLocales: ShellLocalizations.supportedLocales,
          home: const HomeScreen(
            headerAction: SizedBox(key: action, width: 48, height: 48),
          ),
        ),
      );

      final bar = tester.getRect(find.byType(AppBar));
      final rect = tester.getRect(
        find.descendant(of: find.byType(AppBar), matching: find.byKey(action)),
      );
      expect(rect.size, const Size(48, 48));
      expect(rect.right, greaterThan(bar.right - 16));
    });

    testWidgets('shows nothing there without one', (tester) async {
      await tester.pumpWidget(_app());

      expect(find.byKey(action), findsNothing);
    });
  });

  group('the welcome line and text selection (#1156)', () {
    const title = 'Welcome to Board Games Empire';
    const body = 'Open the menu to get started.';

    /// Home under the app's selection region on macOS, with a stats section
    /// [height] tall, and Home's own strings.
    Widget home(ValueListenable<double> height) => Builder(
      builder: (context) => Localizations.override(
        context: context,
        delegates: ShellLocalizations.localizationsDelegates,
        child: HomeScreen(
          sections: [
            _named(
              id: _statsId,
              child: ValueListenableBuilder(
                valueListenable: height,
                builder: (context, height, _) => SizedBox(
                  height: height,
                  child: height > 0 ? const Text('Stats here') : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    ValueNotifier<double> heightOf(double height) {
      final notifier = ValueNotifier(height);
      addTearDown(notifier.dispose);
      return notifier;
    }

    Future<void> selectAcrossTitle(WidgetTester tester) {
      final rect = tester.getRect(find.text(title));
      return mouseDrag(
        tester,
        rect.centerLeft + const Offset(1, 0),
        rect.centerRight - const Offset(1, 0),
      );
    }

    testWidgets('a section that draws throws nothing under the region', (
      tester,
    ) async {
      await tester.pumpWidget(
        hostUnderSelectionRegion(tester, home(heightOf(100))),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
    });

    testWidgets('a section going blank and back throws nothing', (
      tester,
    ) async {
      final height = heightOf(100);
      await tester.pumpWidget(hostUnderSelectionRegion(tester, home(height)));
      await tester.pump();
      expect(tester.takeException(), isNull);

      height.value = 0;
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(title), findsOneWidget);

      height.value = 100;
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('copying the page while a section draws leaves the welcome '
        'line out', (tester) async {
      final copies = captureClipboardCopies();
      await tester.pumpWidget(
        hostUnderSelectionRegion(tester, home(heightOf(100))),
      );
      await tester.pump();

      final page = tester.getRect(find.byType(HomeScreen));
      await mouseDrag(
        tester,
        page.topLeft + const Offset(1, 1),
        page.bottomRight - const Offset(1, 1),
      );
      await sendCopyShortcut(tester);

      expect(copies.single, contains('Stats here'));
      expect(copies.single, isNot(contains(title)));
      expect(copies.single, isNot(contains(body)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the welcome line is selectable while it shows', (
      tester,
    ) async {
      final copies = captureClipboardCopies();
      await tester.pumpWidget(
        hostUnderSelectionRegion(tester, home(heightOf(0))),
      );
      await tester.pump();

      await selectAcrossTitle(tester);
      await sendCopyShortcut(tester);

      expect(copies.single, isNotEmpty);
      expect(title, contains(copies.single));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a section starting to draw while the welcome line is '
        'selected throws nothing', (tester) async {
      final copies = captureClipboardCopies();
      final height = heightOf(0);
      await tester.pumpWidget(hostUnderSelectionRegion(tester, home(height)));
      await tester.pump();
      await selectAcrossTitle(tester);

      height.value = 100;
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);

      await sendCopyShortcut(tester);
      expect(copies.join(), isNot(contains('Welcome')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a selection on the welcome line is cleared when a section '
        'draws, and is not back when the line returns', (tester) async {
      final height = heightOf(0);
      await tester.pumpWidget(hostUnderSelectionRegion(tester, home(height)));
      await tester.pump();
      // The title's paragraph, found whether or not the line shows.
      RenderParagraph titleParagraph() => tester.renderObject(
        find.byWidgetPredicate(
          (widget) => widget is RichText && widget.text.toPlainText() == title,
          skipOffstage: false,
        ),
      );

      await selectAcrossTitle(tester);
      expect(titleParagraph().selections, isNotEmpty);

      height.value = 100;
      await tester.pump();
      final stats = tester.getRect(find.text('Stats here'));
      await mouseDrag(
        tester,
        stats.centerLeft + const Offset(1, 0),
        stats.centerRight - const Offset(1, 0),
      );

      height.value = 0;
      await tester.pump();
      await tester.pump();

      expect(titleParagraph().selections, isEmpty);
      expect(tester.takeException(), isNull);
    });

    // Passes without the gate too: it guards the gate's dispose, which must
    // leave the region working once Home goes.
    testWidgets('Home leaving while the welcome line shows leaves the region '
        'working', (tester) async {
      final copies = captureClipboardCopies();
      await tester.pumpWidget(
        hostUnderSelectionRegion(tester, home(heightOf(0))),
      );
      await tester.pump();
      expect(find.text(title), findsOneWidget);

      // Centred: a bare Text is stretched over the whole screen, with its
      // line at the top, where a drag across the middle misses it.
      await tester.pumpWidget(
        hostUnderSelectionRegion(
          tester,
          const Center(child: Text('Elsewhere')),
        ),
      );
      await tester.pump();

      final rect = tester.getRect(find.text('Elsewhere'));
      await mouseDrag(
        tester,
        rect.centerLeft + const Offset(1, 0),
        rect.centerRight - const Offset(1, 0),
      );
      await sendCopyShortcut(tester);

      expect(copies.single, contains('Elsewhere'));
      expect(tester.takeException(), isNull);
    });
  });
}
