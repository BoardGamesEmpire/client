import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const String _events = HomeSectionIds.upcomingEvents;
const String _stats = HomeSectionIds.stats;
const String _newest = HomeSectionIds.newestGames;
const String _toPlay = HomeSectionIds.somethingToPlay;
const List<String> _known = HomeSectionIds.defaultOrder;
const _pluginX = 'plugin.x.news';
const _pluginY = 'plugin.y.news';

final HomeSectionAccess _all = HomeSectionAccess(_known.toSet());

const Map<String, String> _labels = {
  _events: 'Events',
  _stats: 'Stats',
  _newest: 'Newest',
  _toPlay: 'To play',
};

String? _labelOf(BuildContext context, HomeLayoutEntry entry) =>
    _labels[entry.id];

bool _hasSettings(HomeLayoutEntry entry) =>
    entry.id == _newest || entry.id == _toPlay;

/// Stands in for the shelf settings form: a pop-up holding focus, which the
/// test closes with an answer.
class _Forms {
  /// The entries a form was opened for.
  final List<HomeLayoutEntry> opened = [];
  late BuildContext _popup;

  Future<HomeShelfSettings?> open(BuildContext context, HomeLayoutEntry entry) {
    opened.add(entry);
    return showBgePopup<HomeShelfSettings>(
      context,
      semanticLabel: 'Form',
      builder: (popup) {
        _popup = popup;
        return TextButton(
          autofocus: true,
          onPressed: () {},
          child: const Text('In the form'),
        );
      },
    );
  }

  /// Closes the form with [settings], or, given none, dismisses it.
  Future<void> close(WidgetTester tester, [HomeShelfSettings? settings]) async {
    Navigator.of(_popup).pop(settings);
    await tester.pumpAndSettle();
  }
}

/// A layout store the test drives: [emit] is what `watch` says, and each
/// `write` or `clear` is recorded at once, then waits for the next of
/// [holds] if any, then throws if [failNext] is set, then stores and emits,
/// as drift's does after the write lands.
class _FakeHomeLayouts implements HomeLayoutRepository {
  final _controller = StreamController<HomeLayout?>.broadcast();
  final List<HomeLayout> writes = [];
  int clears = 0;
  final List<Completer<void>> holds = [];
  bool failNext = false;

  /// How long after a write lands its word comes, as drift's watch query
  /// runs again only once the write has finished. None: at once.
  Duration? emitAfter;

  /// What another writer on the same store puts there just after the next
  /// write lands, said before that write returns.
  List<HomeLayout?> thenOthers = [];

  /// How many times the screen has asked to watch.
  int watches = 0;

  void emit(HomeLayout? layout) => _controller.add(layout);

  /// The store's read fails.
  void fail() => _controller.addError(StateError('database is locked'));

  @override
  Stream<HomeLayout?> watch() {
    watches++;
    return _controller.stream;
  }

  Future<void> _land(HomeLayout? layout) async {
    if (holds.isNotEmpty) await holds.removeAt(0).future;
    if (failNext) {
      failNext = false;
      throw StateError('disk full');
    }
    final after = emitAfter;
    if (after == null) {
      emit(layout);
    } else {
      Timer(after, () => emit(layout));
    }
    if (thenOthers.isEmpty) return;
    thenOthers.forEach(emit);
    thenOthers = [];
    // Returns once every word is heard, as a write whose return is slower
    // than the other writer's word.
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> write(HomeLayout layout) {
    writes.add(layout);
    return _land(layout.entries.isEmpty ? null : layout);
  }

  @override
  Future<void> clear() {
    clears++;
    return _land(null);
  }

  Future<void> close() => _controller.close();
}

Widget _screen(
  HomeLayoutRepository repository, {
  HomeSectionAccess? access,
  _Forms? forms,
}) => HomeCustomizeScreen(
  repository: repository,
  known: _known,
  access: access ?? _all,
  labelOf: _labelOf,
  hasSettings: _hasSettings,
  openSettings: (forms ?? _Forms()).open,
);

Widget _app(Widget home, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: ShellLocalizations.localizationsDelegates,
  supportedLocales: ShellLocalizations.supportedLocales,
  home: home,
);

/// The screen over [fake], which has said [stored] once the pump returns.
Future<_FakeHomeLayouts> _pump(
  WidgetTester tester, {
  HomeLayout? stored,
  bool emit = true,
  HomeSectionAccess? access,
  _FakeHomeLayouts? fake,
  _Forms? forms,
}) async {
  final layouts = fake ?? _FakeHomeLayouts();
  addTearDown(layouts.close);
  useViewSize(tester, const Size(400, 1600));
  await tester.pumpWidget(_app(_screen(layouts, access: access, forms: forms)));
  if (emit) {
    layouts.emit(stored);
    await tester.pump();
  }
  return layouts;
}

Key _button(String id, HomeCustomizeButton button) =>
    HomeCustomizeScreen.buttonKey(id, button);

/// Focuses [key]'s button from the keyboard and presses it with Enter, then
/// lets the frame and the status line's next frame through.
Future<void> _press(WidgetTester tester, Key key) async {
  Focus.of(
    tester.element(
      find.descendant(of: find.byKey(key), matching: find.byType(Icon)),
    ),
  ).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.pump();
}

Future<void> _pressUseDefault(WidgetTester tester) async {
  Focus.of(
    tester.element(
      find.descendant(
        of: find.byKey(HomeCustomizeScreen.useDefaultKey),
        matching: find.byType(Text),
      ),
    ),
  ).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.pump();
}

/// Whether primary focus is on [key]'s widget or inside it.
bool _hasFocus(WidgetTester tester, Key key) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final target = tester.element(find.byKey(key));
  if (identical(focused, target)) return true;
  var found = false;
  focused.visitAncestorElements((element) {
    if (identical(element, target)) found = true;
    return !found;
  });
  return found;
}

String _status(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(HomeCustomizeScreen.statusKey)).data!;

/// The rows' ids, top to bottom, in the group headed [heading].
List<String> _group(WidgetTester tester, String heading) {
  final headings = [
    'On your home page',
    'Hidden',
    'Not available',
  ].where((text) => find.text(text).evaluate().isNotEmpty).toList();
  final top = tester.getRect(find.text(heading)).bottom;
  final next = headings.indexOf(heading) + 1;
  final bottom = next < headings.length
      ? tester.getRect(find.text(headings[next])).top
      : double.infinity;
  final rows = <(double, String)>[];
  for (final id in [..._known, _pluginX, _pluginY]) {
    final finder = find.byKey(HomeCustomizeScreen.rowKey(id));
    if (finder.evaluate().isEmpty) continue;
    final y = tester.getRect(finder).top;
    if (y >= top && y < bottom) rows.add((y, id));
  }
  rows.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, id) in rows) id];
}

void main() {
  testWidgets('before the first emission: a loading state, no rows and no '
      'buttons', (tester) async {
    await _pump(tester, emit: false);

    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(find.text('Customize home page'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.useDefaultKey), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.rowKey(_events)), findsNothing);
  });

  testWidgets('rows render in the three groups, in order, each with its '
      'buttons', (tester) async {
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_pluginX),
        HomeLayoutEntry(_newest),
        HomeLayoutEntry(_events),
      ]),
      access: const HomeSectionAccess({_events, _stats, _toPlay}),
    );

    expect(find.byType(BgeLoadingState), findsNothing);
    expect(_group(tester, 'On your home page'), [_toPlay, _events]);
    expect(_group(tester, 'Hidden'), [_stats]);
    expect(_group(tester, 'Not available'), [_pluginX, _newest]);
    expect(
      tester.getRect(find.text('On your home page')).top,
      lessThan(tester.getRect(find.text('Hidden')).top),
    );
    expect(
      tester.getRect(find.text('Hidden')).top,
      lessThan(tester.getRect(find.text('Not available')).top),
    );

    for (final id in [_toPlay, _events]) {
      for (final button in [
        HomeCustomizeButton.moveUp,
        HomeCustomizeButton.moveDown,
        HomeCustomizeButton.hide,
      ]) {
        expect(find.byKey(_button(id, button)), findsOneWidget);
      }
      expect(find.byKey(_button(id, HomeCustomizeButton.add)), findsNothing);
    }
    expect(find.byKey(_button(_stats, HomeCustomizeButton.add)), findsOne);
    expect(find.byKey(_button(_stats, HomeCustomizeButton.hide)), findsNothing);
    expect(find.byKey(_button(_pluginX, HomeCustomizeButton.remove)), findsOne);
    expect(find.byKey(_button(_newest, HomeCustomizeButton.remove)), findsOne);
    expect(find.text('Unknown section (plugin.x.news)'), findsOneWidget);
    expect(find.text("You've customized your home page"), findsOneWidget);
  });

  testWidgets('each button is named with its section', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events, hidden: true),
        HomeLayoutEntry(_pluginX),
      ]),
    );

    for (final label in [
      'Move Stats up',
      'Move Stats down',
      'Hide Stats',
      'Add Events',
      'Remove Unknown section (plugin.x.news)',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    semantics.dispose();
  });

  testWidgets('with no saved layout, the rows are the default order, and the '
      'page says so', (tester) async {
    await _pump(tester);

    expect(_group(tester, 'On your home page'), _known);
    expect(find.text('Hidden'), findsNothing);
    expect(find.text('Not available'), findsNothing);
    expect(find.text('Using the default home page'), findsOneWidget);
  });

  testWidgets('move down writes the swapped layout, keeps focus on that '
      "row's Move down, and says where it went", (tester) async {
    final layouts = await _pump(tester);
    final down = _button(_events, HomeCustomizeButton.moveDown);

    await _press(tester, down);

    expect(layouts.writes.single.entries, const [
      HomeLayoutEntry(_stats),
      HomeLayoutEntry(_events),
      HomeLayoutEntry(_newest),
      HomeLayoutEntry(_toPlay),
    ]);
    expect(_group(tester, 'On your home page'), [
      _stats,
      _events,
      _newest,
      _toPlay,
    ]);
    expect(_hasFocus(tester, down), isTrue);
    expect(_status(tester), 'Events moved to 2 of 4');
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, down), isTrue);
  });

  testWidgets("move up keeps focus on that row's Move up", (tester) async {
    await _pump(tester);
    final up = _button(_toPlay, HomeCustomizeButton.moveUp);

    await _press(tester, up);

    expect(_group(tester, 'On your home page'), [
      _events,
      _stats,
      _toPlay,
      _newest,
    ]);
    expect(_hasFocus(tester, up), isTrue);
    expect(_status(tester), 'To play moved to 3 of 4');
  });

  testWidgets('move up on the first row writes nothing, keeps focus and says '
      'it is already first; a second press says it again', (tester) async {
    final layouts = await _pump(tester);
    final up = _button(_events, HomeCustomizeButton.moveUp);

    await _press(tester, up);
    expect(layouts.writes, isEmpty);
    expect(layouts.clears, 0);
    expect(_hasFocus(tester, up), isTrue);
    expect(_status(tester), 'Events is already first');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_status(tester), isEmpty);
    await tester.pump();
    expect(_status(tester), 'Events is already first');
    expect(_hasFocus(tester, up), isTrue);
    expect(layouts.writes, isEmpty);
  });

  testWidgets('move down on the last row says it is already last', (
    tester,
  ) async {
    final layouts = await _pump(tester);
    final down = _button(_toPlay, HomeCustomizeButton.moveDown);

    await _press(tester, down);

    expect(layouts.writes, isEmpty);
    expect(_hasFocus(tester, down), isTrue);
    expect(_status(tester), 'To play is already last');
  });

  testWidgets('hide writes hidden, moves the row to Hidden with focus on its '
      'Add; Add brings it back to its place with focus on its Hide', (
    tester,
  ) async {
    final layouts = await _pump(tester);

    await _press(tester, _button(_stats, HomeCustomizeButton.hide));
    expect(layouts.writes.last.entries, const [
      HomeLayoutEntry(_events),
      HomeLayoutEntry(_stats, hidden: true),
      HomeLayoutEntry(_newest),
      HomeLayoutEntry(_toPlay),
    ]);
    expect(_group(tester, 'Hidden'), [_stats]);
    expect(_group(tester, 'On your home page'), [_events, _newest, _toPlay]);
    expect(_hasFocus(tester, _button(_stats, HomeCustomizeButton.add)), isTrue);
    expect(_status(tester), 'Stats hidden');

    await _press(tester, _button(_stats, HomeCustomizeButton.add));
    expect(layouts.writes.last.entries, [
      for (final id in _known) HomeLayoutEntry(id),
    ]);
    expect(_group(tester, 'On your home page'), _known);
    expect(find.text('Hidden'), findsNothing);
    expect(
      _hasFocus(tester, _button(_stats, HomeCustomizeButton.hide)),
      isTrue,
    );
    expect(_status(tester), 'Stats added back');
  });

  testWidgets('remove drops an unknown entry, and focus goes to Use the '
      'default', (tester) async {
    final layouts = await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_pluginX),
      ]),
    );

    await _press(tester, _button(_pluginX, HomeCustomizeButton.remove));

    expect(layouts.writes.single.entries, const [
      HomeLayoutEntry(_events),
      HomeLayoutEntry(_stats),
      HomeLayoutEntry(_newest),
      HomeLayoutEntry(_toPlay),
    ]);
    expect(find.byKey(HomeCustomizeScreen.rowKey(_pluginX)), findsNothing);
    expect(find.text('Not available'), findsNothing);
    expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
    expect(_status(tester), 'Unknown section (plugin.x.news) removed');
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
  });

  testWidgets('remove gives focus to the next Not available row, else the '
      'one before', (tester) async {
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_pluginX),
        HomeLayoutEntry(_pluginY),
        HomeLayoutEntry(_events),
      ]),
    );
    final removeX = _button(_pluginX, HomeCustomizeButton.remove);
    final removeY = _button(_pluginY, HomeCustomizeButton.remove);
    expect(find.byKey(removeX), findsOneWidget);
    expect(find.byKey(removeY), findsOneWidget);
    expect(find.text('Unknown section (plugin.x.news)'), findsOneWidget);
    expect(find.text('Unknown section (plugin.y.news)'), findsOneWidget);

    await _press(tester, removeX);
    expect(_hasFocus(tester, removeY), isTrue);
  });

  testWidgets('remove on the last Not available row gives focus to the one '
      'before', (tester) async {
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_pluginX),
        HomeLayoutEntry(_pluginY),
      ]),
    );

    await _press(tester, _button(_pluginY, HomeCustomizeButton.remove));
    expect(
      _hasFocus(tester, _button(_pluginX, HomeCustomizeButton.remove)),
      isTrue,
    );
  });

  for (final everyHidden in [false, true]) {
    testWidgets('Use the default clears the layout, says so and keeps focus'
        '${everyHidden ? ', with every section hidden' : ''}', (tester) async {
      final layouts = await _pump(
        tester,
        stored: HomeLayout([
          for (final id in _known.reversed)
            HomeLayoutEntry(id, hidden: everyHidden),
        ]),
      );

      await _pressUseDefault(tester);

      expect(layouts.clears, 1);
      expect(layouts.writes, isEmpty);
      expect(_status(tester), 'Using the default home page');
      expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
      expect(_group(tester, 'On your home page'), _known);
      await tester.pumpAndSettle();
      expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
      expect(_group(tester, 'On your home page'), _known);
    });
  }

  testWidgets('with every section hidden, Add on one keeps focus on its '
      'Hide', (tester) async {
    await _pump(
      tester,
      stored: HomeLayout([
        for (final id in _known) HomeLayoutEntry(id, hidden: true),
      ]),
    );
    expect(find.text('On your home page'), findsNothing);

    await _press(tester, _button(_newest, HomeCustomizeButton.add));
    expect(
      _hasFocus(tester, _button(_newest, HomeCustomizeButton.hide)),
      isTrue,
    );
  });

  testWidgets('hiding the last shown section gives focus to its Add', (
    tester,
  ) async {
    await _pump(
      tester,
      stored: HomeLayout([
        for (final id in _known) HomeLayoutEntry(id, hidden: id != _stats),
      ]),
    );

    await _press(tester, _button(_stats, HomeCustomizeButton.hide));
    expect(find.text('On your home page'), findsNothing);
    expect(_hasFocus(tester, _button(_stats, HomeCustomizeButton.add)), isTrue);
  });

  testWidgets('with no saved layout, Use the default writes nothing and says '
      'it is already the default', (tester) async {
    final layouts = await _pump(tester);

    await _pressUseDefault(tester);

    expect(layouts.clears, 0);
    expect(layouts.writes, isEmpty);
    expect(_status(tester), 'Already using the default home page');
    expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
  });

  testWidgets('two quick presses both land, in order, and an emission from '
      'the first does not move the rows meanwhile', (tester) async {
    final layouts = _FakeHomeLayouts();
    final first = Completer<void>();
    final second = Completer<void>();
    layouts.holds.addAll([first, second]);
    await _pump(tester, fake: layouts);
    final down = _button(_events, HomeCustomizeButton.moveDown);

    await _press(tester, down);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    const twice = [_stats, _newest, _events, _toPlay];
    expect(_group(tester, 'On your home page'), twice);
    // The second waits on the first.
    expect(layouts.writes, hasLength(1));

    first.complete();
    await tester.pump();
    await tester.pump();
    // The first write landed and was emitted; the rows keep both presses.
    expect(layouts.writes, hasLength(2));
    expect(_group(tester, 'On your home page'), twice);

    second.complete();
    await tester.pump();
    await tester.pump();
    expect(layouts.writes.map((layout) => layout.entries.map((e) => e.id)), [
      [_stats, _events, _newest, _toPlay],
      twice,
    ]);
    expect(_group(tester, 'On your home page'), twice);
    expect(_hasFocus(tester, down), isTrue);
    expect(_status(tester), 'Events moved to 3 of 4');
  });

  testWidgets("the rows don't go back to an older layout when the store's "
      'word comes after the write has finished', (tester) async {
    final layouts = _FakeHomeLayouts()
      ..emitAfter = const Duration(milliseconds: 50);
    await _pump(tester, fake: layouts);
    const moved = [_stats, _events, _newest, _toPlay];

    await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
    expect(layouts.writes, hasLength(1));
    expect(_group(tester, 'On your home page'), moved);

    await tester.pump(const Duration(milliseconds: 20));
    expect(_group(tester, 'On your home page'), moved);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_group(tester, 'On your home page'), moved);
    expect(find.text("You've customized your home page"), findsOneWidget);
  });

  testWidgets("another writer's layout, said after this screen's write "
      'landed and before it returned, is shown once the queue drains', (
    tester,
  ) async {
    final layouts = _FakeHomeLayouts();
    await _pump(tester, fake: layouts);
    final theirs = HomeLayout(const [
      HomeLayoutEntry(_toPlay),
      HomeLayoutEntry(_stats),
    ]);
    layouts.thenOthers = [theirs];

    await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(_group(tester, 'On your home page'), [
      _toPlay,
      _stats,
      _events,
      _newest,
    ]);
  });

  testWidgets('sections coming and going after a change has landed, before '
      "the store's word of it, keep the change", (tester) async {
    final layouts = _FakeHomeLayouts()
      ..emitAfter = const Duration(milliseconds: 50);
    await _pump(tester, fake: layouts);

    await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
    expect(_group(tester, 'On your home page'), [
      _stats,
      _events,
      _newest,
      _toPlay,
    ]);

    await tester.pumpWidget(
      _app(
        _screen(
          layouts,
          access: const HomeSectionAccess({_events, _stats, _newest}),
        ),
      ),
    );
    expect(_group(tester, 'On your home page'), [_stats, _events, _newest]);
    await tester.pump(const Duration(milliseconds: 60));
    expect(_group(tester, 'On your home page'), [_stats, _events, _newest]);
  });

  testWidgets('a write that throws puts the rows back once the queue drains, '
      "and says the change wasn't saved", (tester) async {
    final layouts = _FakeHomeLayouts();
    final hold = Completer<void>();
    layouts
      ..holds.add(hold)
      ..failNext = true;
    await _pump(tester, fake: layouts);
    final down = _button(_events, HomeCustomizeButton.moveDown);

    await _press(tester, down);
    expect(_group(tester, 'On your home page').first, _stats);

    hold.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(_group(tester, 'On your home page'), _known);
    expect(_status(tester), "That change wasn't saved.");
    expect(_hasFocus(tester, down), isTrue);
  });

  testWidgets('a write that throws then one that lands: the last decides, so '
      "nothing says the change wasn't saved and the rows stay", (tester) async {
    final layouts = _FakeHomeLayouts()
      ..emitAfter = const Duration(milliseconds: 50)
      ..failNext = true;
    final first = Completer<void>();
    final second = Completer<void>();
    layouts.holds.addAll([first, second]);
    await _pump(tester, fake: layouts);
    final down = _button(_events, HomeCustomizeButton.moveDown);
    const twice = [_stats, _newest, _events, _toPlay];

    await _press(tester, down);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(_group(tester, 'On your home page'), twice);

    first.complete();
    await tester.pump();
    await tester.pump();
    expect(_group(tester, 'On your home page'), twice);

    second.complete();
    await tester.pump();
    await tester.pump();
    expect(_group(tester, 'On your home page'), twice);
    await tester.pump(const Duration(milliseconds: 60));
    expect(_group(tester, 'On your home page'), twice);
    expect(layouts.writes.last.entries.map((e) => e.id), twice);
    expect(_status(tester), 'Events moved to 3 of 4');
    expect(_hasFocus(tester, down), isTrue);
  });

  testWidgets('a hide that fails leaves focus on the row, not on nothing', (
    tester,
  ) async {
    final layouts = _FakeHomeLayouts();
    final hold = Completer<void>();
    layouts
      ..holds.add(hold)
      ..failNext = true;
    await _pump(tester, fake: layouts);

    await _press(tester, _button(_stats, HomeCustomizeButton.hide));
    expect(_hasFocus(tester, _button(_stats, HomeCustomizeButton.add)), isTrue);

    hold.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(_group(tester, 'On your home page'), _known);
    expect(
      _hasFocus(tester, _button(_stats, HomeCustomizeButton.hide)),
      isTrue,
    );
    expect(_status(tester), "That change wasn't saved.");
  });

  testWidgets('a clear that throws puts the rows back and says the change '
      "wasn't saved", (tester) async {
    final layouts = _FakeHomeLayouts()..failNext = true;
    final stored = HomeLayout([
      for (final id in _known.reversed) HomeLayoutEntry(id),
    ]);
    await _pump(tester, fake: layouts, stored: stored);

    await _pressUseDefault(tester);
    await tester.pump();
    await tester.pump();

    expect(layouts.clears, 1);
    expect(_group(tester, 'On your home page'), _known.reversed.toList());
    expect(find.text("You've customized your home page"), findsOneWidget);
    expect(_status(tester), "That change wasn't saved.");
    expect(_hasFocus(tester, HomeCustomizeScreen.useDefaultKey), isTrue);
  });

  testWidgets('leaving while a held write then throws raises nothing', (
    tester,
  ) async {
    final layouts = _FakeHomeLayouts();
    addTearDown(layouts.close);
    final hold = Completer<void>();
    layouts
      ..holds.add(hold)
      ..failNext = true;
    useViewSize(tester, const Size(400, 1600));
    await tester.pumpWidget(_app(const Scaffold(body: Text('Home'))));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push<void>(MaterialPageRoute(builder: (_) => _screen(layouts)));
    await tester.pump();
    layouts.emit(null);
    await tester.pumpAndSettle();

    await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(HomeCustomizeScreen), findsNothing);

    hold.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new repository goes back to loading, then shows its own '
      'layout once it emits', (tester) async {
    final a = await _pump(
      tester,
      stored: HomeLayout(const [HomeLayoutEntry(_toPlay)]),
    );
    expect(_group(tester, 'On your home page').first, _toPlay);

    final b = _FakeHomeLayouts();
    addTearDown(b.close);
    await tester.pumpWidget(_app(_screen(b)));
    expect(find.byType(BgeLoadingState), findsOneWidget);
    expect(find.byKey(HomeCustomizeScreen.rowKey(_toPlay)), findsNothing);

    // A late word from the old repository changes nothing.
    a.emit(HomeLayout(const [HomeLayoutEntry(_newest)]));
    await tester.pump();
    expect(find.byType(BgeLoadingState), findsOneWidget);

    b.emit(HomeLayout(const [HomeLayoutEntry(_stats)]));
    await tester.pump();
    expect(_group(tester, 'On your home page'), [
      _stats,
      _events,
      _newest,
      _toPlay,
    ]);
  });

  testWidgets('a read that fails offers nothing to change, and Try again '
      'reads the layout anew', (tester) async {
    final layouts = await _pump(tester, emit: false);
    layouts.fail();
    await tester.pump();

    expect(find.byType(BgeErrorState), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.useDefaultKey), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.rowKey(_events)), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(HomeCustomizeScreen.retryKey));
    await tester.pump();
    expect(layouts.watches, 2);
    expect(find.byType(BgeLoadingState), findsOneWidget);

    layouts.emit(HomeLayout(const [HomeLayoutEntry(_toPlay)]));
    await tester.pump();
    expect(find.byType(BgeErrorState), findsNothing);
    expect(_group(tester, 'On your home page'), [
      _toPlay,
      _events,
      _stats,
      _newest,
    ]);
    expect(layouts.writes, isEmpty);
    expect(layouts.clears, 0);
  });

  testWidgets('a read that fails after the rows are shown takes them away, '
      'and focus on a row goes to Try again', (tester) async {
    final layouts = await _pump(tester);
    final down = _button(_events, HomeCustomizeButton.moveDown);
    Focus.of(
      tester.element(
        find.descendant(of: find.byKey(down), matching: find.byType(Icon)),
      ),
    ).requestFocus();
    await tester.pump();

    layouts.fail();
    await tester.pump();
    await tester.pump();

    expect(find.byType(BgeErrorState), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(
      _hasFocus(tester, HomeCustomizeScreen.retryKey),
      isTrue,
      reason: 'focus is on Try again, not on nothing',
    );
    expect(layouts.writes, isEmpty);
  });

  testWidgets('with more sections than the view holds, Hide hands focus to '
      "a row the list hadn't drawn yet", (tester) async {
    final known = [for (var i = 0; i < 30; i++) 'plugin.p$i.news'];
    final layouts = _FakeHomeLayouts();
    addTearDown(layouts.close);
    useViewSize(tester, const Size(400, 600));
    await tester.pumpWidget(
      _app(
        HomeCustomizeScreen(
          repository: layouts,
          known: known,
          access: HomeSectionAccess(known.toSet()),
          labelOf: (_, entry) => entry.id,
          hasSettings: _hasSettings,
          openSettings: _Forms().open,
        ),
      ),
    );
    layouts.emit(null);
    await tester.pump();
    final first = known.first;

    await _press(tester, _button(first, HomeCustomizeButton.hide));

    expect(
      _hasFocus(tester, _button(first, HomeCustomizeButton.add)),
      isTrue,
    );
    expect(
      tester.getRect(find.byKey(HomeCustomizeScreen.rowKey(first))).top,
      lessThan(600),
    );
  });

  testWidgets('with more sections than the view holds, Add hands focus to '
      'its row far above, and shows it', (tester) async {
    final known = [for (var i = 0; i < 30; i++) 'plugin.p$i.news'];
    final layouts = _FakeHomeLayouts();
    addTearDown(layouts.close);
    useViewSize(tester, const Size(400, 600));
    await tester.pumpWidget(
      _app(
        HomeCustomizeScreen(
          repository: layouts,
          known: known,
          access: HomeSectionAccess(known.toSet()),
          labelOf: (_, entry) => entry.id,
          hasSettings: _hasSettings,
          openSettings: _Forms().open,
        ),
      ),
    );
    final first = known.first;
    layouts.emit(
      HomeLayout([
        for (final id in known) HomeLayoutEntry(id, hidden: id == first),
      ]),
    );
    await tester.pump();
    final add = _button(first, HomeCustomizeButton.add);
    await tester.scrollUntilVisible(find.byKey(add), 300);
    await tester.pump();

    await _press(tester, add);

    expect(
      _hasFocus(tester, _button(first, HomeCustomizeButton.hide)),
      isTrue,
    );
    final top = tester.getRect(find.byKey(HomeCustomizeScreen.rowKey(first)));
    expect(top.top, greaterThanOrEqualTo(0));
    expect(top.top, lessThan(600));
  });

  group("a shelf's settings (#1480)", () {
    const settings = HomeCustomizeButton.settings;

    /// The screen with the form's stand-in, over [stored].
    Future<(_FakeHomeLayouts, _Forms)> pump(
      WidgetTester tester, {
      HomeLayout? stored,
      _FakeHomeLayouts? fake,
      HomeSectionAccess? access,
    }) async {
      final forms = _Forms();
      final layouts = await _pump(
        tester,
        stored: stored,
        fake: fake,
        forms: forms,
        access: access,
      );
      return (layouts, forms);
    }

    /// Opens the settings of the section [id] from the keyboard.
    Future<void> openForm(WidgetTester tester, String id) async {
      await _press(tester, _button(id, settings));
      await tester.pumpAndSettle();
      expect(find.text('In the form'), findsOneWidget);
    }

    testWidgets('only the shelves have the button, shown and hidden, and '
        'never one that is not available', (tester) async {
      final semantics = tester.ensureSemantics();
      final stored = HomeLayout(const [
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_stats, hidden: true),
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_toPlay),
        HomeLayoutEntry(_pluginX),
      ]);
      final (layouts, _) = await pump(tester, stored: stored);

      for (final id in [_newest, _toPlay]) {
        expect(find.byKey(_button(id, settings)), findsOneWidget);
      }
      for (final id in [_events, _stats, _pluginX]) {
        expect(find.byKey(_button(id, settings)), findsNothing);
      }
      expect(find.bySemanticsLabel('Settings for To play'), findsOneWidget);
      expect(find.bySemanticsLabel('Settings for Newest'), findsOneWidget);

      await tester.pumpWidget(
        _app(
          _screen(
            layouts,
            access: const HomeSectionAccess({_events, _stats, _newest}),
          ),
        ),
      );
      expect(_group(tester, 'Not available'), [_toPlay, _pluginX]);
      expect(find.byKey(_button(_toPlay, settings)), findsNothing);
      semantics.dispose();
    });

    testWidgets("saving writes that entry's settings and no other, says so "
        'and keeps focus on the button', (tester) async {
      final (layouts, forms) = await pump(
        tester,
        stored: HomeLayout(const [
          HomeLayoutEntry(_newest, settings: '{"count":20}'),
          HomeLayoutEntry(_toPlay),
          HomeLayoutEntry(_events, hidden: true),
          HomeLayoutEntry(_stats),
        ]),
      );

      await openForm(tester, _toPlay);
      expect(forms.opened, [const HomeLayoutEntry(_toPlay)]);
      expect(_hasFocus(tester, _button(_toPlay, settings)), isFalse);
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(layouts.writes.single.entries, const [
        HomeLayoutEntry(_newest, settings: '{"count":20}'),
        HomeLayoutEntry(_toPlay, settings: '{"count":15}'),
        HomeLayoutEntry(_events, hidden: true),
        HomeLayoutEntry(_stats),
      ]);
      expect(_status(tester), 'To play shows 15 games');
      expect(_hasFocus(tester, _button(_toPlay, settings)), isTrue);
    });

    // A tap, a screen reader's included, moves no focus to the button, so
    // there is none for the framework to give back.
    testWidgets('opened by a tap, focus is on the button after it closes', (
      tester,
    ) async {
      final (_, forms) = await pump(tester);

      await tester.tap(find.byKey(_button(_toPlay, settings)));
      await tester.pumpAndSettle();
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(_hasFocus(tester, _button(_toPlay, settings)), isTrue);
    });

    testWidgets('a hidden shelf is set in its place, and stays hidden', (
      tester,
    ) async {
      final (layouts, forms) = await pump(
        tester,
        stored: HomeLayout([
          for (final id in _known) HomeLayoutEntry(id, hidden: id == _newest),
        ]),
      );

      await openForm(tester, _newest);
      await forms.close(tester, const HomeShelfSettings(count: 5));

      expect(
        layouts.writes.single.entries[_known.indexOf(_newest)],
        const HomeLayoutEntry(
          _newest,
          hidden: true,
          settings: '{"count":5}',
        ),
      );
      expect(_hasFocus(tester, _button(_newest, settings)), isTrue);
    });

    testWidgets('dismissing writes and says nothing, and gives focus back', (
      tester,
    ) async {
      final (layouts, forms) = await pump(tester);
      await _press(tester, _button(_events, HomeCustomizeButton.moveUp));
      expect(_status(tester), isNotEmpty);

      await openForm(tester, _toPlay);
      await forms.close(tester);

      expect(layouts.writes, isEmpty);
      // Emptied as the form opened, or a screen reader would hear the last
      // action's word again as the page comes back.
      expect(_status(tester), isEmpty);
      expect(_hasFocus(tester, _button(_toPlay, settings)), isTrue);
    });

    // Equal as read, whatever the text says.
    for (final (stored, saved) in [
      (null, 10),
      ('{"count":7}', 10),
      ('{"x":1,"count":15}', 15),
    ]) {
      testWidgets('saving $saved over $stored writes nothing', (tester) async {
        final (layouts, forms) = await pump(
          tester,
          stored: HomeLayout([HomeLayoutEntry(_toPlay, settings: stored)]),
        );

        await openForm(tester, _toPlay);
        await forms.close(tester, HomeShelfSettings(count: saved));

        expect(layouts.writes, isEmpty);
        expect(_status(tester), 'To play shows $saved games');
        expect(_hasFocus(tester, _button(_toPlay, settings)), isTrue);
      });
    }

    testWidgets('a save keeps the keys this version does not know, as '
        'another writer left them while the form was open', (tester) async {
      final (layouts, forms) = await pump(
        tester,
        stored: HomeLayout(const [
          HomeLayoutEntry(_toPlay, settings: '{"x":1,"count":5}'),
        ]),
      );

      await openForm(tester, _toPlay);
      layouts.emit(
        HomeLayout(const [
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_toPlay, settings: '{"x":2,"y":[3],"count":5}'),
        ]),
      );
      await tester.pump();
      await forms.close(tester, const HomeShelfSettings(count: 20));

      expect(layouts.writes.single.entries, const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_toPlay, settings: '{"x":2,"y":[3],"count":20}'),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_newest),
      ]);
    });

    testWidgets('a write that fails puts the old settings back and says it '
        "wasn't saved", (tester) async {
      final layouts = _FakeHomeLayouts()..failNext = true;
      final (_, forms) = await pump(
        tester,
        fake: layouts,
        stored: HomeLayout(const [
          HomeLayoutEntry(_toPlay, settings: '{"count":5}'),
        ]),
      );

      await openForm(tester, _toPlay);
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(layouts.writes, hasLength(1));
      expect(_status(tester), "That change wasn't saved.");
      expect(_hasFocus(tester, _button(_toPlay, settings)), isTrue);
      await openForm(tester, _toPlay);
      expect(forms.opened.last.settings, '{"count":5}');
    });

    testWidgets("another user's store swapped in while the form is open gets "
        'no write from it', (tester) async {
      final (first, forms) = await pump(tester);
      final second = _FakeHomeLayouts();
      addTearDown(second.close);

      await openForm(tester, _toPlay);
      await tester.pumpWidget(_app(_screen(second, forms: forms)));
      second.emit(null);
      await tester.pump();
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(first.writes, isEmpty);
      expect(second.writes, isEmpty);
      expect(_status(tester), isEmpty);
    });

    for (final (what, stored) in [
      ('gone', HomeLayout(const [HomeLayoutEntry(_events)])),
      (
        'listed as not available',
        HomeLayout(const [HomeLayoutEntry(_events), HomeLayoutEntry(_toPlay)]),
      ),
    ]) {
      testWidgets('a shelf $what by the time its form is saved gets no write, '
          'and focus goes to a control still there', (tester) async {
        final (layouts, forms) = await pump(tester);

        await openForm(tester, _toPlay);
        layouts.emit(stored);
        await tester.pumpWidget(
          _app(
            _screen(
              layouts,
              forms: forms,
              access: const HomeSectionAccess({_events, _stats, _newest}),
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(_button(_toPlay, settings)), findsNothing);
        await forms.close(tester, const HomeShelfSettings(count: 15));

        expect(layouts.writes, isEmpty);
        expect(_status(tester), "That change wasn't saved.");
        expect(
          _hasFocus(
            tester,
            what == 'gone'
                ? HomeCustomizeScreen.useDefaultKey
                : _button(_toPlay, HomeCustomizeButton.remove),
          ),
          isTrue,
        );
      });
    }

    testWidgets('a read that fails while the form is open gets no write', (
      tester,
    ) async {
      final (layouts, forms) = await pump(tester);

      await openForm(tester, _toPlay);
      layouts.fail();
      await tester.pump();
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(layouts.writes, isEmpty);
      expect(find.byType(BgeErrorState), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving the screen with the form open writes nothing', (
      tester,
    ) async {
      final (layouts, forms) = await pump(tester);

      await openForm(tester, _toPlay);
      await tester.pumpWidget(_app(const Scaffold(body: Text('Home'))));
      await forms.close(tester, const HomeShelfSettings(count: 15));

      expect(layouts.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('two presses in one frame open one form', (tester) async {
      final (_, forms) = await pump(tester);
      final button = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(_button(_toPlay, settings)),
          matching: find.byType(IconButton),
        ),
      );

      button.onPressed!();
      button.onPressed!();
      await tester.pumpAndSettle();

      expect(forms.opened, hasLength(1));
    });

    testWidgets('focus stays on the button as another writer hides the '
        'shelf', (tester) async {
      final (layouts, _) = await pump(tester);
      final button = _button(_toPlay, settings);
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(button),
            matching: find.byType(Icon),
          ),
        ),
      ).requestFocus();
      await tester.pump();

      layouts.emit(
        HomeLayout([
          for (final id in _known) HomeLayoutEntry(id, hidden: id == _toPlay),
        ]),
      );
      await tester.pumpAndSettle();

      expect(_group(tester, 'Hidden'), [_toPlay]);
      expect(_hasFocus(tester, button), isTrue);
    });
  });

  testWidgets('each row is an item of the list, counted across the groups', (
    tester,
  ) async {
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events, hidden: true),
        HomeLayoutEntry(_pluginX),
      ]),
    );

    expect(tester.getSemantics(find.text('Stats')).indexInParent, 0);
    expect(tester.getSemantics(find.text('Newest')).indexInParent, 1);
    expect(tester.getSemantics(find.text('To play')).indexInParent, 2);
    expect(tester.getSemantics(find.text('Events')).indexInParent, 3);
    expect(
      tester
          .getSemantics(find.text('Unknown section ($_pluginX)'))
          .indexInParent,
      4,
    );
  });

  testWidgets('keyboard only: Tab reaches every button in row order', (
    tester,
  ) async {
    await _pump(
      tester,
      stored: HomeLayout(const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_newest, hidden: true),
        HomeLayoutEntry(_pluginX),
      ]),
      access: const HomeSectionAccess({_stats, _events, _newest}),
    );

    final expected = <Key>[
      HomeCustomizeScreen.useDefaultKey,
      for (final id in [_stats, _events])
        for (final button in [
          HomeCustomizeButton.moveUp,
          HomeCustomizeButton.moveDown,
          HomeCustomizeButton.hide,
        ])
          _button(id, button),
      _button(_newest, HomeCustomizeButton.add),
      _button(_newest, HomeCustomizeButton.settings),
      _button(_pluginX, HomeCustomizeButton.remove),
    ];
    final reached = <Key>[];
    for (var i = 0; i < expected.length + 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (final key in expected) {
        if (_hasFocus(tester, key)) {
          if (!reached.contains(key)) reached.add(key);
          break;
        }
      }
    }
    expect(reached, expected);
  });

  testWidgets("at 320dp and 2.0 text, a row's name is on one line above its "
      'buttons', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final layouts = _FakeHomeLayouts();
    addTearDown(layouts.close);
    await tester.pumpWidget(_app(_screen(layouts)));
    layouts.emit(null);
    await tester.pump();

    final name = find.descendant(
      of: find.byKey(HomeCustomizeScreen.rowKey(_stats)),
      matching: find.text('Stats'),
    );
    final paragraph = tester.renderObject<RenderParagraph>(name);
    expect(
      paragraph.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width + 0.5),
    );
    for (final button in [
      HomeCustomizeButton.moveUp,
      HomeCustomizeButton.moveDown,
      HomeCustomizeButton.hide,
    ]) {
      expect(
        tester.getRect(find.byKey(_button(_stats, button))).top,
        greaterThanOrEqualTo(tester.getRect(name).bottom),
      );
    }
    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    auditScreen(
      'loading',
      settle: false,
      build: (theme) => _app(
        _screen(_NeverEmits()),
        theme: theme,
      ),
    );
    auditScreen(
      'read failed',
      build: (theme) => _app(_screen(_ReadFails()), theme: theme),
    );
    auditScreen(
      'every group',
      build: (theme) => _app(
        _screen(
          _Emits(
            HomeLayout(const [
              HomeLayoutEntry(_stats),
              HomeLayoutEntry(_events, hidden: true),
              HomeLayoutEntry(_pluginX),
              HomeLayoutEntry(_newest),
            ]),
          ),
          access: const HomeSectionAccess({_stats, _events, _toPlay}),
        ),
        theme: theme,
      ),
    );
    auditScreen(
      'every section hidden',
      build: (theme) => _app(
        _screen(
          _Emits(
            HomeLayout([
              for (final id in _known) HomeLayoutEntry(id, hidden: true),
            ]),
          ),
        ),
        theme: theme,
      ),
    );
  });
}

/// A store that never answers.
class _NeverEmits implements HomeLayoutRepository {
  @override
  Stream<HomeLayout?> watch() => const Stream.empty();

  @override
  Future<void> write(HomeLayout layout) async {}

  @override
  Future<void> clear() async {}
}

/// A store whose read fails.
class _ReadFails implements HomeLayoutRepository {
  @override
  Stream<HomeLayout?> watch() => Stream.error(StateError('database is locked'));

  @override
  Future<void> write(HomeLayout layout) async {}

  @override
  Future<void> clear() async {}
}

/// A store that says [layout] once.
class _Emits implements HomeLayoutRepository {
  _Emits(this.layout);

  final HomeLayout? layout;

  @override
  Stream<HomeLayout?> watch() => Stream.value(layout);

  @override
  Future<void> write(HomeLayout layout) async {}

  @override
  Future<void> clear() async {}
}
