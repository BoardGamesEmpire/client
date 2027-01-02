import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:app_shell/src/home/sync/home_layout_hydrator.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// The ids of shelves the user added (#1481), in layouts and as minted.
final List<String> _shelves = [
  for (var i = 0; i < 12; i++) '${HomeSectionIds.addedShelfPrefix}$i',
];
final String _shelfA = _shelves[0];
final String _shelfB = _shelves[1];
final String _shelfC = _shelves[2];
final String _minted = _shelves.last;

/// [_all], for a session that can add shelves of random games.
final HomeSectionAccess _withShelves = HomeSectionAccess(
  _known.toSet(),
  shelfSources: const {
    HomeShelfSource.serverRandom,
    HomeShelfSource.collectionRandom,
  },
);

const String _random = '{"count":10,"shows":"server_random"}';

/// An added shelf of random games, called [title] if it has one.
HomeLayoutEntry _shelf(String id, {String? title, bool hidden = false}) =>
    HomeLayoutEntry(
      id,
      hidden: hidden,
      settings: HomeShelfSettings(
        source: HomeShelfSource.serverRandom,
        title: title,
      ).writeOver(null),
    );

/// The four built-in sections, shown.
final List<HomeLayoutEntry> _builtIn = [
  for (final id in _known) HomeLayoutEntry(id),
];

const Map<String, String> _labels = {
  _events: 'Events',
  _stats: 'Stats',
  _newest: 'Newest',
  _toPlay: 'To play',
};

String? _labelOf(BuildContext context, HomeLayoutEntry entry) =>
    _labels[entry.id] ?? _shelfLabel(HomeShelfSettings.parse(entry.settings));

String? _shelfLabel(HomeShelfSettings settings) => switch (settings.source) {
  null => null,
  final source => settings.title ?? _sourceLabels[source] ?? source.wire,
};

const Map<HomeShelfSource, String> _sourceLabels = {
  HomeShelfSource.serverRandom: 'Random games',
  HomeShelfSource.collectionRandom: 'Random from mine',
};

bool _hasSettings(HomeLayoutEntry entry) =>
    entry.id == _newest ||
    entry.id == _toPlay ||
    HomeSectionIds.isAddedShelf(entry.id);

/// Stands in for the shelf settings form: a pop-up holding focus, which the
/// test closes with an answer.
class _Forms {
  /// The entries a form was opened for.
  final List<HomeLayoutEntry> opened = [];

  /// How many times the form for a new shelf was opened.
  int added = 0;
  late BuildContext _popup;

  Future<HomeShelfSettings?> open(BuildContext context, HomeLayoutEntry entry) {
    opened.add(entry);
    return _show(context);
  }

  Future<HomeShelfSettings?> add(BuildContext context) {
    added++;
    return _show(context);
  }

  Future<HomeShelfSettings?> _show(BuildContext context) {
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

/// A home page the test drives. Another writer on this device stores a layout
/// with [emit], and another device's takes its place with [adopt].
///
/// Each `save` is recorded at once, then waits for the next of [holds] if
/// any, then throws if [failNext] is set. One made to a layout since replaced
/// is refused. Any other is stored and said, as drift's is after the write
/// lands.
class _FakeHomeLayouts implements HomeLayoutEditing {
  _FakeHomeLayouts({this.stored = const HomeLayouts(everRead: true)});

  final _controller = StreamController<HomeLayouts>.broadcast();
  final _failures = StreamController<void>.broadcast();

  /// What is stored, heard by the screen or not.
  HomeLayouts stored;

  /// Every layout the screen asked to save, refused ones included, and how
  /// many times it asked for the default.
  final List<HomeLayout> writes = [];
  int clears = 0;
  final List<Completer<void>> holds = [];
  bool failNext = false;

  /// How long after a write lands its word comes, as drift's watch query
  /// runs again only once the write has finished. None: at once.
  Duration? emitAfter;

  /// Whether a write returns only once its word has been heard.
  bool returnsLast = false;

  /// What another writer on the same store puts there just after the next
  /// write lands, said before that write returns.
  List<HomeLayout?> thenOthers = [];

  /// How many times the screen has asked to watch, and to read the server.
  int watches = 0;
  int refreshes = 0;

  void emit(HomeLayout? own) => say(
    HomeLayouts(
      own: own,
      serverDefault: stored.serverDefault,
      everRead: stored.everRead,
      adoption: stored.adoption,
      dropped: stored.dropped,
    ),
  );

  /// Another device's layout replaces this one's, which the user's change is
  /// [dropped] for or not. Said at once unless [heard] is false.
  void adopt(HomeLayout? own, {bool dropped = false, bool heard = true}) {
    stored = HomeLayouts(
      own: own,
      serverDefault: stored.serverDefault,
      everRead: true,
      adoption: stored.adoption + 1,
      dropped: stored.dropped + (dropped ? 1 : 0),
    );
    if (heard) say(stored);
  }

  void say(HomeLayouts layouts) {
    stored = layouts;
    _controller.add(layouts);
  }

  /// The store's read fails.
  void fail() => _controller.addError(StateError('database is locked'));

  /// The newest save, taken before, couldn't be stored after all.
  void failTaken() => _failures.add(null);

  @override
  Stream<HomeLayouts> watch() {
    watches++;
    return _controller.stream;
  }

  @override
  void refresh() => refreshes++;

  @override
  Stream<void> get failures => _failures.stream;

  @override
  Future<bool> save(HomeLayout? layout, {required int adoption}) async {
    if (layout == null) {
      clears++;
    } else {
      writes.add(layout);
    }
    if (holds.isNotEmpty) await holds.removeAt(0).future;
    if (failNext) {
      failNext = false;
      throw StateError('disk full');
    }
    if (adoption != stored.adoption) return false;
    final after = emitAfter;
    if (after == null) {
      emit(layout);
    } else {
      stored = HomeLayouts(
        own: layout,
        serverDefault: stored.serverDefault,
        everRead: stored.everRead,
        adoption: stored.adoption,
        dropped: stored.dropped,
      );
      final word = stored;
      Timer(after, () => _controller.add(word));
    }
    if (thenOthers.isEmpty && !returnsLast) return true;
    thenOthers.forEach(emit);
    thenOthers = [];
    // Returns once every word is heard, as a write whose return is slower
    // than the other writer's word.
    await Future<void>.delayed(Duration.zero);
    return true;
  }

  Future<void> close() async {
    await _controller.close();
    await _failures.close();
  }
}

Widget _screen(
  HomeLayoutEditing editing, {
  HomeSectionAccess? access,
  _Forms? forms,
  bool canAdd = false,
  HomeCustomizeFor audience = HomeCustomizeFor.self,
  HomeLayoutHydrationStatus? read,
}) => HomeCustomizeScreen(
  audience: audience,
  hydration: read?.watch,
  editing: editing,
  known: _known,
  access: access ?? _all,
  labelOf: _labelOf,
  hasSettings: _hasSettings,
  openSettings: (forms ?? _Forms()).open,
  addShelf: canAdd ? (forms ?? _Forms()).add : null,
  newShelfId: () => _minted,
);

/// Why a control that needs the server is disabled while there is no
/// connection.
const String _needsConnection = 'You need to be online to do this.';

/// [home] in an app that is offline whenever [offline] says so.
Widget _app(
  Widget home, {
  ThemeData? theme,
  ValueListenable<bool>? offline,
}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: ShellLocalizations.localizationsDelegates,
  supportedLocales: ShellLocalizations.supportedLocales,
  builder: offline == null
      ? null
      : (context, app) => ValueListenableBuilder<bool>(
          valueListenable: offline,
          child: app,
          builder: (context, isOffline, app) => BgeConnectivityScope(
            offline: isOffline,
            noticeShowing: isOffline,
            onlineOnlyReason: _needsConnection,
            child: app!,
          ),
        ),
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
  bool canAdd = false,
  double height = 1600,
  HomeCustomizeFor audience = HomeCustomizeFor.self,
  ValueListenable<bool>? offline,
}) async {
  final layouts = fake ?? _FakeHomeLayouts();
  addTearDown(layouts.close);
  useViewSize(tester, Size(400, height));
  await tester.pumpWidget(
    _app(
      _screen(
        layouts,
        access: access,
        forms: forms,
        canAdd: canAdd,
        audience: audience,
      ),
      offline: offline,
    ),
  );
  if (emit) {
    layouts.emit(stored);
    await tester.pump();
  }
  return layouts;
}

Key _button(String id, HomeCustomizeButton button) =>
    HomeCustomizeScreen.buttonKey(id, button);

/// Focuses [key]'s button, as the keyboard would.
Future<void> _focusOn(WidgetTester tester, Key key) async {
  Focus.of(
    tester.element(
      find.descendant(of: find.byKey(key), matching: find.byType(Icon)),
    ),
  ).requestFocus();
  await tester.pump();
}

/// Focuses [key]'s button from the keyboard and presses it with Enter, then
/// lets the frame and the status line's next frame through.
Future<void> _press(WidgetTester tester, Key key) async {
  await _focusOn(tester, key);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.pump();
}

Future<void> _pressUseDefault(WidgetTester tester) =>
    _pressText(tester, HomeCustomizeScreen.useDefaultKey);

/// As [_press], for a button named by its text.
Future<void> _pressText(WidgetTester tester, Key key) async {
  Focus.of(
    tester.element(
      find.descendant(
        of: find.byKey(key),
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

/// Whether focus is kept in the place of [key]'s button, which is disabled
/// and can't hold it.
bool _keptFor(WidgetTester tester, Key key) {
  final content = find.descendant(
    of: find.byKey(key),
    matching: find.byWidgetPredicate(
      (widget) => widget is Icon || widget is Text,
    ),
  );
  return !_hasPrimaryFocus(tester, content) &&
      BgeFocusPark.hasFocusOf(Focus.of(tester.element(content)));
}

bool _hasPrimaryFocus(WidgetTester tester, Finder content) =>
    Focus.of(tester.element(content)).hasPrimaryFocus;

String _status(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(HomeCustomizeScreen.statusKey)).data!;

/// The rows' ids, top to bottom, in the group headed [heading].
List<String> _group(WidgetTester tester, String heading) {
  final headings = [
    'On your home page',
    'On the default home page',
    'Hidden',
    'Not available',
  ].where((text) => find.text(text).evaluate().isNotEmpty).toList();
  final top = tester.getRect(find.text(heading)).bottom;
  final next = headings.indexOf(heading) + 1;
  final bottom = next < headings.length
      ? tester.getRect(find.text(headings[next])).top
      : double.infinity;
  final rows = <(double, String)>[];
  for (final id in [..._known, _pluginX, _pluginY, ..._shelves]) {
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
    expect(find.bySemanticsLabel('Loading your home page'), findsOneWidget);
    expect(find.text('Customize home page'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.useDefaultKey), findsNothing);
    expect(find.byKey(HomeCustomizeScreen.rowKey(_events)), findsNothing);
  });

  group('on a device that has never read the server', () {
    final theirs = HomeLayout(const [
      HomeLayoutEntry(_toPlay),
      HomeLayoutEntry(_stats, hidden: true),
    ]);

    /// The page over a store that has said it holds nothing, with the
    /// session's read on its way.
    Future<(_FakeHomeLayouts, HomeLayoutHydrationStatus)> open(
      WidgetTester tester,
    ) async {
      final layouts = _FakeHomeLayouts(stored: const HomeLayouts());
      addTearDown(layouts.close);
      final read = HomeLayoutHydrationStatus()..started();
      addTearDown(read.close);
      useViewSize(tester, const Size(400, 1600));
      await tester.pumpWidget(_app(_screen(layouts, read: read)));
      layouts.say(const HomeLayouts());
      await tester.pump();
      return (layouts, read);
    }

    void expectWaiting(WidgetTester tester) {
      expect(find.byType(BgeLoadingState), findsOneWidget);
      expect(find.byKey(HomeCustomizeScreen.rowKey(_events)), findsNothing);
    }

    testWidgets("offers nothing until the read lands, then the server's "
        'default', (tester) async {
      final (layouts, read) = await open(tester);
      expectWaiting(tester);

      // The store's word of what it brought follows.
      read.finished(HomeLayoutHydrateOutcome.stored);
      await tester.pump();
      await tester.pump();
      expectWaiting(tester);

      layouts.say(HomeLayouts(serverDefault: theirs, everRead: true));
      await tester.pump();
      expect(_group(tester, 'On your home page').first, _toPlay);
      expect(_group(tester, 'Hidden'), [_stats]);
    });

    testWidgets("offers the app's order once the read fails", (tester) async {
      final (layouts, read) = await open(tester);

      read.finished(HomeLayoutHydrateOutcome.failed);
      await tester.pump();
      await tester.pump();
      expect(_group(tester, 'On your home page'), _known);

      await _press(tester, _button(_stats, HomeCustomizeButton.hide));
      expect(layouts.writes, hasLength(1));
    });

    testWidgets("offers the app's order after 2 seconds, and what the read "
        'then brings', (tester) async {
      final (layouts, _) = await open(tester);

      await tester.pump(const Duration(milliseconds: 1999));
      expectWaiting(tester);
      await tester.pump(const Duration(milliseconds: 1));
      expect(_group(tester, 'On your home page'), _known);

      layouts.say(HomeLayouts(serverDefault: theirs, everRead: true));
      await tester.pump();
      expect(_group(tester, 'Hidden'), [_stats]);
    });

    testWidgets("offers the user's own layout at once", (tester) async {
      final (layouts, _) = await open(tester);

      layouts.emit(theirs);
      await tester.pump();
      expect(_group(tester, 'Hidden'), [_stats]);
    });

    testWidgets('a store that never answers while it waits still gets its '
        'word in after', (tester) async {
      final layouts = _FakeHomeLayouts(stored: const HomeLayouts());
      addTearDown(layouts.close);
      final read = HomeLayoutHydrationStatus()..started();
      addTearDown(read.close);
      useViewSize(tester, const Size(400, 1600));
      await tester.pumpWidget(_app(_screen(layouts, read: read)));
      await tester.pump(const Duration(seconds: 3));
      expectWaiting(tester);

      layouts.say(const HomeLayouts());
      await tester.pump();
      expect(_group(tester, 'On your home page'), _known);
    });

    testWidgets('a read that can no longer be followed is not waited for', (
      tester,
    ) async {
      final layouts = _FakeHomeLayouts(stored: const HomeLayouts());
      addTearDown(layouts.close);
      useViewSize(tester, const Size(400, 1600));
      await tester.pumpWidget(
        _app(
          HomeCustomizeScreen(
            editing: layouts,
            hydration: () => Stream.error(StateError('closed')),
            known: _known,
            access: _all,
            labelOf: _labelOf,
            hasSettings: _hasSettings,
            openSettings: _Forms().open,
          ),
        ),
      );
      layouts.say(const HomeLayouts());
      await tester.pump();
      await tester.pump();

      expect(_group(tester, 'On your home page'), _known);
      expect(tester.takeException(), isNull);
    });

    testWidgets('left while it waits, nothing reaches it', (tester) async {
      final (_, read) = await open(tester);
      await tester.pumpWidget(const SizedBox());

      read.finished(HomeLayoutHydrateOutcome.failed);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });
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
    expect(find.text('Use the default'), findsOneWidget);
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

  testWidgets('another store goes back to loading, then shows its own '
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

    // A late word from the old store changes nothing.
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
    expect(find.text("Couldn't read your home page layout"), findsOneWidget);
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
          editing: layouts,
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
          editing: layouts,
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

  group('shelves the user adds (#1481)', () {
    const addKey = HomeCustomizeScreen.addShelfKey;
    const useDefaultKey = HomeCustomizeScreen.useDefaultKey;
    const settings = HomeCustomizeButton.settings;
    const remove = HomeCustomizeButton.remove;
    const randomGames = HomeShelfSettings(source: HomeShelfSource.serverRandom);
    const limit = 'You can add up to 10 shelves. Remove one to add another.';

    /// The screen for a session that can add shelves, over [stored].
    Future<(_FakeHomeLayouts, _Forms)> pump(
      WidgetTester tester, {
      List<HomeLayoutEntry>? stored,
      _FakeHomeLayouts? fake,
      HomeSectionAccess? access,
      bool canAdd = true,
    }) async {
      final forms = _Forms();
      final layouts = await _pump(
        tester,
        stored: stored == null ? null : HomeLayout(stored),
        fake: fake,
        access: access ?? _withShelves,
        forms: forms,
        canAdd: canAdd,
      );
      return (layouts, forms);
    }

    Future<void> openAddForm(WidgetTester tester) async {
      await _pressText(tester, addKey);
      await tester.pumpAndSettle();
      expect(find.text('In the form'), findsOneWidget);
    }

    /// The name the row of the section [id] shows.
    String nameOf(WidgetTester tester, String id) => tester
        .widget<Text>(
          find
              .descendant(
                of: find.byKey(HomeCustomizeScreen.rowKey(id)),
                matching: find.byType(Text),
              )
              .first,
        )
        .data!;

    List<HomeLayoutEntry> tenShelves({bool lastHidden = false}) => [
      ..._builtIn,
      for (var i = 0; i < 10; i++)
        _shelf(_shelves[i], title: 'Shelf $i', hidden: lastHidden && i == 9),
    ];

    testWidgets('with nothing a shelf could show, there is no Add a shelf', (
      tester,
    ) async {
      await pump(tester, access: _all, canAdd: false);

      expect(find.byKey(addKey), findsNothing);
      expect(find.byKey(useDefaultKey), findsOneWidget);
    });

    testWidgets('adding, on the default: the built-in sections are written '
        'first, then the shelf, shown; it says so and focuses its settings', (
      tester,
    ) async {
      final (layouts, forms) = await pump(tester);

      await openAddForm(tester);
      await forms.close(tester, randomGames);

      expect(layouts.writes.single.entries, [
        ..._builtIn,
        HomeLayoutEntry(_minted, settings: _random),
      ]);
      expect(_group(tester, 'On your home page'), [..._known, _minted]);
      expect(_status(tester), 'Random games added');
      expect(_hasFocus(tester, _button(_minted, settings)), isTrue);
      expect(find.text("You've customized your home page"), findsOneWidget);
    });

    testWidgets('adding to a saved layout puts the shelf after everything in '
        'it', (tester) async {
      final stored = [
        const HomeLayoutEntry(_toPlay, settings: '{"count":5}'),
        const HomeLayoutEntry(_stats, hidden: true),
        const HomeLayoutEntry(_newest),
        const HomeLayoutEntry(_events),
        const HomeLayoutEntry(_pluginX),
      ];
      final (layouts, forms) = await pump(tester, stored: stored);

      await openAddForm(tester);
      await forms.close(tester, randomGames);

      expect(layouts.writes.single.entries, [
        ...stored,
        HomeLayoutEntry(_minted, settings: _random),
      ]);
    });

    testWidgets('dismissing the form writes and says nothing, and gives focus '
        'back', (tester) async {
      final (layouts, forms) = await pump(tester);
      await _press(tester, _button(_events, HomeCustomizeButton.moveUp));
      expect(_status(tester), isNotEmpty);

      // By a tap, which gives the button no focus for the framework to give
      // back.
      await tester.tap(find.byKey(addKey));
      await tester.pumpAndSettle();
      await forms.close(tester);

      expect(layouts.writes, isEmpty);
      expect(_status(tester), isEmpty);
      expect(_hasFocus(tester, addKey), isTrue);
    });

    testWidgets('two presses in one frame open one form', (tester) async {
      final (_, forms) = await pump(tester);
      final button = tester.widget<OutlinedButton>(find.byKey(addKey));

      button.onPressed!();
      button.onPressed!();
      await tester.pumpAndSettle();

      expect(forms.added, 1);
    });

    testWidgets('with 10 added, one hidden, Add a shelf opens nothing and says '
        'the limit; with one removed it opens', (tester) async {
      final (layouts, forms) = await pump(
        tester,
        stored: tenShelves(lastHidden: true),
      );

      await _pressText(tester, addKey);
      await tester.pumpAndSettle();
      expect(forms.added, 0);
      expect(layouts.writes, isEmpty);
      expect(_status(tester), limit);
      expect(_hasFocus(tester, addKey), isTrue);
      expect(
        tester.widget<OutlinedButton>(find.byKey(addKey)).enabled,
        isTrue,
      );

      await _press(tester, _button(_shelfA, remove));
      await openAddForm(tester);
      expect(forms.added, 1);
    });

    testWidgets('another writer adding the tenth while the form is open: '
        'saving adds nothing and says the limit', (tester) async {
      final (layouts, forms) = await pump(
        tester,
        stored: tenShelves().take(13).toList(),
      );

      await openAddForm(tester);
      layouts.emit(HomeLayout(tenShelves()));
      await tester.pump();
      await forms.close(tester, randomGames);

      expect(layouts.writes, isEmpty);
      expect(_status(tester), limit);
      expect(_hasFocus(tester, addKey), isTrue);
    });

    testWidgets('a shelf whose source went while the form was open is not '
        'added, and the screen says so', (tester) async {
      final (layouts, forms) = await pump(tester);

      await openAddForm(tester);
      await tester.pumpWidget(
        _app(_screen(layouts, forms: forms, access: _all)),
      );
      await forms.close(tester, randomGames);

      expect(layouts.writes, isEmpty);
      expect(_status(tester), "That change wasn't saved.");
      expect(_hasFocus(tester, useDefaultKey), isTrue);
    });

    testWidgets('editing a shelf to a source that went while the form was open '
        'writes nothing, says so, and keeps focus on its settings', (
      tester,
    ) async {
      final (layouts, forms) = await pump(
        tester,
        stored: [..._builtIn, _shelf(_shelfA)],
      );

      await _press(tester, _button(_shelfA, settings));
      await tester.pumpAndSettle();
      expect(find.text('In the form'), findsOneWidget);

      final onlyServerRandom = HomeSectionAccess(
        _known.toSet(),
        shelfSources: const {HomeShelfSource.serverRandom},
      );
      await tester.pumpWidget(
        _app(
          _screen(
            layouts,
            forms: forms,
            access: onlyServerRandom,
            canAdd: true,
          ),
        ),
      );
      await forms.close(
        tester,
        const HomeShelfSettings(source: HomeShelfSource.collectionRandom),
      );

      expect(layouts.writes, isEmpty);
      expect(_status(tester), "That change wasn't saved.");
      expect(
        _hasFocus(tester, _button(_shelfA, HomeCustomizeButton.settings)),
        isTrue,
      );
    });

    testWidgets("another user's store swapped in while the add form is open "
        'gets no write from it', (tester) async {
      final (first, forms) = await pump(tester);
      final second = _FakeHomeLayouts();
      addTearDown(second.close);

      await openAddForm(tester);
      await tester.pumpWidget(
        _app(
          _screen(second, forms: forms, access: _withShelves, canAdd: true),
        ),
      );
      second.emit(null);
      await tester.pump();
      await forms.close(tester, randomGames);

      expect(first.writes, isEmpty);
      expect(second.writes, isEmpty);
      expect(_status(tester), isEmpty);
    });

    testWidgets('leaving with the add form open writes nothing', (
      tester,
    ) async {
      final (layouts, forms) = await pump(tester);

      await openAddForm(tester);
      await tester.pumpWidget(_app(const Scaffold(body: Text('Home'))));
      await forms.close(tester, randomGames);

      expect(layouts.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an add that fails takes the shelf away again, and says it '
        "wasn't saved", (tester) async {
      final (layouts, forms) = await pump(
        tester,
        fake: _FakeHomeLayouts()..failNext = true,
      );

      await openAddForm(tester);
      await forms.close(tester, randomGames);

      expect(layouts.writes, hasLength(1));
      expect(_group(tester, 'On your home page'), _known);
      expect(_status(tester), "That change wasn't saved.");
      expect(_hasFocus(tester, useDefaultKey), isTrue);
    });

    testWidgets('added rows, shown and hidden, have Settings and Remove; '
        'built-in ones have no Remove', (tester) async {
      await pump(
        tester,
        stored: [
          const HomeLayoutEntry(_events),
          const HomeLayoutEntry(_stats, hidden: true),
          const HomeLayoutEntry(_newest, hidden: true),
          const HomeLayoutEntry(_toPlay),
          _shelf(_shelfA),
          _shelf(_shelfB, title: 'Mine', hidden: true),
        ],
      );

      expect(_group(tester, 'On your home page'), [_events, _toPlay, _shelfA]);
      expect(_group(tester, 'Hidden'), [_stats, _newest, _shelfB]);
      for (final id in [_shelfA, _shelfB]) {
        expect(find.byKey(_button(id, settings)), findsOneWidget);
        expect(find.byKey(_button(id, remove)), findsOneWidget);
      }
      for (final id in _known) {
        expect(find.byKey(_button(id, remove)), findsNothing);
      }
    });

    group('Remove hands focus', () {
      /// Every built-in section but [keep] in the group the shelf isn't in.
      List<HomeLayoutEntry> onlyNeighbour(
        List<HomeLayoutEntry> group, {
        required bool hidden,
      }) => [
        ...group,
        for (final id in _known)
          if (!group.any((entry) => entry.id == id))
            HomeLayoutEntry(id, hidden: !hidden),
      ];

      for (final hidden in [false, true]) {
        final where = hidden ? 'Hidden' : 'On your home page';

        testWidgets('to the next row under $where: its Settings', (
          tester,
        ) async {
          final (layouts, _) = await pump(
            tester,
            stored: onlyNeighbour([
              HomeLayoutEntry(_stats, hidden: hidden),
              _shelf(_shelfA, title: 'A', hidden: hidden),
              _shelf(_shelfB, title: 'B', hidden: hidden),
            ], hidden: hidden),
          );

          await _press(tester, _button(_shelfA, remove));

          expect(_group(tester, where), [_stats, _shelfB]);
          expect(
            layouts.writes.single.entries.map((entry) => entry.id),
            isNot(contains(_shelfA)),
          );
          expect(_status(tester), 'A removed');
          expect(_hasFocus(tester, _button(_shelfB, settings)), isTrue);
        });

        testWidgets('to the row before, under $where, from the last one', (
          tester,
        ) async {
          await pump(
            tester,
            stored: onlyNeighbour([
              _shelf(_shelfA, title: 'A', hidden: hidden),
              _shelf(_shelfB, title: 'B', hidden: hidden),
            ], hidden: hidden),
          );

          await _press(tester, _button(_shelfB, remove));

          expect(_hasFocus(tester, _button(_shelfA, settings)), isTrue);
        });

        testWidgets('under $where, to a row with no Settings: its '
            '${hidden ? 'Add' : 'Hide'}', (tester) async {
          await pump(
            tester,
            stored: onlyNeighbour([
              HomeLayoutEntry(_stats, hidden: hidden),
              _shelf(_shelfA, hidden: hidden),
            ], hidden: hidden),
          );

          await _press(tester, _button(_shelfA, remove));

          expect(_group(tester, where), [_stats]);
          expect(
            _hasFocus(
              tester,
              _button(
                _stats,
                hidden ? HomeCustomizeButton.add : HomeCustomizeButton.hide,
              ),
            ),
            isTrue,
          );
        });

        for (final canAdd in [true, false]) {
          testWidgets('from the only row under $where to '
              '${canAdd ? 'Add a shelf' : 'Use the default'}', (tester) async {
            await pump(
              tester,
              stored: onlyNeighbour([
                _shelf(_shelfA, hidden: hidden),
              ], hidden: hidden),
              canAdd: canAdd,
            );
            expect(_group(tester, where), [_shelfA]);

            await _press(tester, _button(_shelfA, remove));
            await tester.pumpAndSettle();

            expect(find.text(where), findsNothing);
            expect(
              _hasFocus(tester, canAdd ? addKey : useDefaultKey),
              isTrue,
            );
          });
        }
      }
    });

    testWidgets('a shelf whose source this version does not know is under Not '
        'available with Remove alone, which keeps its focus rule', (
      tester,
    ) async {
      final newer = HomeLayoutEntry(
        _shelfA,
        settings: '{"shows":"wishlist","title":"Wishes"}',
      );
      final (layouts, _) = await pump(
        tester,
        stored: [
          ..._builtIn,
          newer,
          const HomeLayoutEntry(_pluginX),
        ],
      );
      expect(_group(tester, 'Not available'), [_shelfA, _pluginX]);
      expect(find.byKey(_button(_shelfA, settings)), findsNothing);

      // Moving another row keeps it as it was.
      await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
      expect(layouts.writes.single.entries, contains(newer));

      await _press(tester, _button(_shelfA, remove));
      expect(_hasFocus(tester, _button(_pluginX, remove)), isTrue);
      expect(_status(tester), 'Unknown section ($_shelfA) removed');

      await _press(tester, _button(_pluginX, remove));
      expect(_hasFocus(tester, useDefaultKey), isTrue);
    });

    for (final (what, chosen, name) in [
      (
        'title',
        const HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          title: 'Ours',
          players: 4,
          maxMinutes: 60,
        ),
        'Ours',
      ),
      ('source', randomGames, 'Random games'),
      (
        'players',
        const HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          players: 2,
          maxMinutes: 60,
        ),
        'Random from mine',
      ),
      (
        'minutes',
        const HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          players: 4,
          maxMinutes: 90,
        ),
        'Random from mine',
      ),
    ]) {
      testWidgets('editing only the $what writes it over the entry, and says '
          'the shelf is updated by its new name', (tester) async {
        final (layouts, forms) = await pump(
          tester,
          stored: [
            HomeLayoutEntry(
              _shelfA,
              settings:
                  '{"z":1,"count":10,"shows":"collection_random",'
                  '"players":4,"maxMinutes":60}',
            ),
            ..._builtIn,
          ],
        );

        await _press(tester, _button(_shelfA, settings));
        await tester.pumpAndSettle();
        await forms.close(tester, chosen);

        final written = layouts.writes.single.entries.first;
        expect(written.id, _shelfA);
        expect(HomeShelfSettings.parse(written.settings), chosen);
        expect(written.settings, contains('"z":1'));
        expect(_status(tester), '$name updated');
        expect(nameOf(tester, _shelfA), name);
        expect(_hasFocus(tester, _button(_shelfA, settings)), isTrue);
      });
    }

    for (final saved in [true, false]) {
      testWidgets('another writer removing the shelf while its form is open, '
          '${saved ? 'then Save' : 'then dismissed'}: no write, and focus goes '
          'to Use the default', (tester) async {
        final (layouts, forms) = await pump(
          tester,
          stored: [..._builtIn, _shelf(_shelfA)],
        );

        await _press(tester, _button(_shelfA, settings));
        await tester.pumpAndSettle();
        layouts.emit(HomeLayout(_builtIn));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(HomeCustomizeScreen.rowKey(_shelfA)), findsNothing);
        await forms.close(
          tester,
          saved
              ? const HomeShelfSettings(
                  count: 5,
                  source: HomeShelfSource.serverRandom,
                )
              : null,
        );

        expect(layouts.writes, isEmpty);
        expect(_status(tester), saved ? "That change wasn't saved." : '');
        expect(_hasFocus(tester, useDefaultKey), isTrue);
      });
    }

    group('rows with one name', () {
      testWidgets('are numbered, in their buttons too, and removing the second '
          "keeps the first's id", (tester) async {
        final semantics = tester.ensureSemantics();
        final (layouts, _) = await pump(
          tester,
          stored: [..._builtIn, _shelf(_shelfA), _shelf(_shelfB)],
        );

        expect(nameOf(tester, _shelfA), 'Random games');
        expect(nameOf(tester, _shelfB), 'Random games (2)');
        for (final label in [
          'Move Random games up',
          'Move Random games (2) up',
          'Hide Random games (2)',
          'Settings for Random games (2)',
          'Remove Random games',
          'Remove Random games (2)',
        ]) {
          expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
        }

        await tester.tap(find.bySemanticsLabel('Remove Random games (2)'));
        await tester.pumpAndSettle();
        expect(layouts.writes.single.entries, [..._builtIn, _shelf(_shelfA)]);
        expect(_status(tester), 'Random games (2) removed');
        expect(nameOf(tester, _shelfA), 'Random games');
        semantics.dispose();
      });

      testWidgets('whichever group they are in, a built-in one included', (
        tester,
      ) async {
        await pump(
          tester,
          stored: [
            _shelf(_shelfA, title: 'Stats', hidden: true),
            ..._builtIn,
            HomeLayoutEntry(
              _shelfB,
              settings: '{"shows":"households_random","title":"Stats"}',
            ),
          ],
        );
        expect(_group(tester, 'Not available'), [_shelfB]);

        // In the layout's order, not the groups'.
        expect(nameOf(tester, _shelfA), 'Stats');
        expect(nameOf(tester, _stats), 'Stats (2)');
        expect(nameOf(tester, _shelfB), 'Stats (3)');
      });

      testWidgets('keep their numbers as they move, hide and leave', (
        tester,
      ) async {
        final (_, forms) = await pump(
          tester,
          stored: [
            ..._builtIn,
            _shelf(_shelfA),
            _shelf(_shelfB),
            _shelf(_shelfC),
          ],
        );
        void expectNames() {
          expect(nameOf(tester, _shelfB), 'Random games (2)');
          expect(nameOf(tester, _shelfC), 'Random games (3)');
        }

        await _press(tester, _button(_shelfB, HomeCustomizeButton.moveUp));
        expect(_status(tester), startsWith('Random games (2) moved'));
        expect(nameOf(tester, _shelfA), 'Random games');
        expectNames();

        await _press(tester, _button(_shelfA, HomeCustomizeButton.hide));
        expect(nameOf(tester, _shelfA), 'Random games');
        expectNames();

        await _press(tester, _button(_shelfA, remove));
        expectNames();

        // The number that left is free again.
        await openAddForm(tester);
        await forms.close(tester, randomGames);
        expect(nameOf(tester, _minted), 'Random games');
        expect(_status(tester), 'Random games added');
        expectNames();
      });

      testWidgets('a shelf added under a name in use is said by its number, '
          'and one renamed gives its number up', (tester) async {
        final (_, forms) = await pump(
          tester,
          stored: [..._builtIn, _shelf(_shelfA)],
        );

        await openAddForm(tester);
        await forms.close(tester, randomGames);
        expect(_status(tester), 'Random games (2) added');

        await _press(tester, _button(_minted, settings));
        await tester.pumpAndSettle();
        await forms.close(
          tester,
          const HomeShelfSettings(
            source: HomeShelfSource.serverRandom,
            title: 'Stats',
          ),
        );
        expect(_status(tester), 'Stats (2) updated');
        expect(nameOf(tester, _stats), 'Stats');
        expect(nameOf(tester, _shelfA), 'Random games');
      });

      testWidgets('a title that looks like a number is still told apart', (
        tester,
      ) async {
        await pump(
          tester,
          stored: [
            ..._builtIn,
            _shelf(_shelfA, title: 'Random games (2)'),
            _shelf(_shelfB),
            _shelf(_shelfC),
          ],
        );

        expect(nameOf(tester, _shelfA), 'Random games (2)');
        expect(nameOf(tester, _shelfB), 'Random games');
        expect(nameOf(tester, _shelfC), 'Random games (3)');
      });
    });

    group('Use the default', () {
      const confirmKey = HomeCustomizeScreen.confirmDefaultKey;
      const cancelKey = HomeCustomizeScreen.cancelDefaultKey;
      const title = 'Use the default home page?';

      for (final (count, body) in [
        (1, 'This deletes the shelf you added, on all your devices.'),
        (3, 'This deletes the 3 shelves you added, on all your devices.'),
      ]) {
        testWidgets('asks before it deletes $count, hidden and not available '
            'ones included, and Cancel changes nothing', (tester) async {
          final (layouts, _) = await pump(
            tester,
            stored: [
              ..._builtIn,
              _shelf(_shelfA, hidden: true),
              if (count == 3) ...[
                _shelf(_shelfB),
                HomeLayoutEntry(_shelfC, settings: '{"shows":"wishlist"}'),
              ],
            ],
          );
          await _press(tester, _button(_events, HomeCustomizeButton.moveUp));

          await tester.tap(find.byKey(useDefaultKey));
          await tester.pumpAndSettle();
          expect(find.text(title), findsOneWidget);
          expect(find.text(body), findsOneWidget);
          expect(layouts.clears, 0);

          await tester.tap(find.byKey(cancelKey));
          await tester.pumpAndSettle();
          expect(find.text(title), findsNothing);
          expect(layouts.clears, 0);
          expect(layouts.writes, isEmpty);
          expect(_status(tester), isEmpty);
          expect(
            find.byKey(HomeCustomizeScreen.rowKey(_shelfA)),
            findsOneWidget,
          );
          expect(_hasFocus(tester, useDefaultKey), isTrue);
        });
      }

      testWidgets('confirmed, clears the layout, says so and keeps focus', (
        tester,
      ) async {
        final (layouts, _) = await pump(
          tester,
          stored: [_shelf(_shelfA), ..._builtIn],
        );

        await _pressUseDefault(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(confirmKey));
        await tester.pumpAndSettle();

        expect(layouts.clears, 1);
        expect(layouts.writes, isEmpty);
        expect(_group(tester, 'On your home page'), _known);
        expect(_status(tester), 'Using the default home page');
        expect(_hasFocus(tester, useDefaultKey), isTrue);
      });

      testWidgets('asks nothing with no added shelf in the layout', (
        tester,
      ) async {
        final (layouts, _) = await pump(
          tester,
          stored: _builtIn.reversed.toList(),
        );

        await _pressUseDefault(tester);

        expect(find.text(title), findsNothing);
        expect(layouts.clears, 1);
      });

      testWidgets("another user's store swapped in under the question is not "
          'cleared', (tester) async {
        final (first, forms) = await pump(
          tester,
          stored: [..._builtIn, _shelf(_shelfA)],
        );
        final second = _FakeHomeLayouts();
        addTearDown(second.close);

        await _pressUseDefault(tester);
        await tester.pumpAndSettle();
        await tester.pumpWidget(
          _app(
            _screen(second, forms: forms, access: _withShelves, canAdd: true),
          ),
        );
        second.emit(HomeLayout([_shelf(_shelfB)]));
        await tester.pump();
        await tester.tap(find.byKey(confirmKey));
        await tester.pumpAndSettle();

        expect(first.clears, 0);
        expect(second.clears, 0);
        expect(
          find.byKey(HomeCustomizeScreen.rowKey(_shelfB)),
          findsOneWidget,
        );
      });

      testWidgets('the question fits at 320dp and 2.0 text', (tester) async {
        await pump(tester, stored: [..._builtIn, _shelf(_shelfA)]);
        useViewSize(tester, const Size(320, 640));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();

        await _pressUseDefault(tester);
        await tester.pumpAndSettle();

        expect(find.byKey(confirmKey).hitTestable(), findsOneWidget);
        expect(find.byKey(cancelKey).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('keyboard only: Tab goes from Add a shelf to Use the default, '
        "and an added row's buttons end with Settings and Remove", (
      tester,
    ) async {
      await pump(
        tester,
        stored: [_shelf(_shelfA), ..._builtIn],
      );
      final expected = [
        addKey,
        useDefaultKey,
        for (final button in [
          HomeCustomizeButton.moveUp,
          HomeCustomizeButton.moveDown,
          HomeCustomizeButton.hide,
          settings,
          remove,
        ])
          _button(_shelfA, button),
      ];
      await _pressText(tester, addKey);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      for (final (i, key) in expected.indexed) {
        if (i > 0) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(_hasFocus(tester, key), isTrue, reason: '$key');
      }
    });
  });

  group('kept in step with the server (#1371)', () {
    const changedElsewhere =
        "That change wasn't saved, because your home page was changed on "
        'another device.';
    const mine = [_stats, _events, _newest, _toPlay];
    final theirs = HomeLayout(const [
      HomeLayoutEntry(_toPlay),
      HomeLayoutEntry(_newest),
      HomeLayoutEntry(_stats),
      HomeLayoutEntry(_events),
    ]);
    const theirRows = [_toPlay, _newest, _stats, _events];

    /// Lets a word be heard, its rows drawn and the status line said.
    Future<void> hear(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
    }

    /// That nothing is said again as the store repeats what it holds.
    Future<void> expectSaidOnce(
      WidgetTester tester,
      _FakeHomeLayouts layouts,
    ) async {
      final first = _group(tester, 'On your home page').first;
      await _press(tester, _button(first, HomeCustomizeButton.moveUp));
      final said = _status(tester);
      expect(said, endsWith('is already first'));
      layouts.say(layouts.stored);
      await hear(tester);
      expect(_status(tester), said);
    }

    testWidgets('opening asks the server again, once', (tester) async {
      final layouts = await _pump(tester);
      expect(layouts.refreshes, 1);

      await tester.pumpWidget(_app(_screen(layouts, access: _withShelves)));
      expect(layouts.refreshes, 1);

      final other = _FakeHomeLayouts();
      addTearDown(other.close);
      await tester.pumpWidget(_app(_screen(other)));
      expect(other.refreshes, 1);
      expect(layouts.refreshes, 1);
    });

    testWidgets('following a default with a shelf: the first change saves the '
        'whole default, under the same ids', (tester) async {
      final standard = [
        const HomeLayoutEntry(_toPlay, settings: '{"count":5}'),
        _shelf(_shelfA, title: 'Ours'),
        const HomeLayoutEntry(_stats, hidden: true),
        const HomeLayoutEntry(_pluginX),
        const HomeLayoutEntry(_events),
      ];
      final layouts = await _pump(
        tester,
        fake: _FakeHomeLayouts(
          stored: HomeLayouts(
            serverDefault: HomeLayout(standard),
            everRead: true,
          ),
        ),
        access: _withShelves,
      );
      expect(_group(tester, 'On your home page'), [
        _toPlay,
        _shelfA,
        _events,
        _newest,
      ]);
      expect(_group(tester, 'Hidden'), [_stats]);
      expect(find.text('Using the default home page'), findsOneWidget);

      await _press(tester, _button(_events, HomeCustomizeButton.hide));

      expect(layouts.writes.single.entries, [
        ...standard.take(4),
        const HomeLayoutEntry(_events, hidden: true),
        const HomeLayoutEntry(_newest),
      ]);
      expect(find.text("You've customized your home page"), findsOneWidget);
    });

    testWidgets('a layout from another device replaces the rows, and says '
        'nothing with no change lost; a change made to it is saved', (
      tester,
    ) async {
      final layouts = await _pump(tester, stored: HomeLayout(_builtIn));

      layouts.adopt(theirs);
      await hear(tester);

      expect(_group(tester, 'On your home page'), theirRows);
      expect(_status(tester), isEmpty);

      await _press(tester, _button(_toPlay, HomeCustomizeButton.moveDown));
      await hear(tester);
      const changed = [_newest, _toPlay, _stats, _events];
      expect(_group(tester, 'On your home page'), changed);
      expect(layouts.stored.own!.entries.map((entry) => entry.id), changed);
      expect(_status(tester), 'To play moved to 2 of 4');
    });

    for (final (order, heard) in [
      ('before the answer', true),
      ('after the answer', false),
    ]) {
      testWidgets('a refused save puts the rows back and says why, once, the '
          'other layout heard $order', (tester) async {
        final layouts = _FakeHomeLayouts();
        final hold = Completer<void>();
        layouts.holds.add(hold);
        await _pump(tester, fake: layouts);

        final down = _button(_events, HomeCustomizeButton.moveDown);
        await _press(tester, down);
        layouts.adopt(theirs, heard: heard);
        await hear(tester);
        expect(_group(tester, 'On your home page'), mine);

        hold.complete();
        await hear(tester);
        if (!heard) {
          // No older rows in between, and nothing said of them.
          expect(_group(tester, 'On your home page'), mine);
          expect(_status(tester), 'Events moved to 2 of 4');
          layouts.say(layouts.stored);
          await hear(tester);
        }

        expect(layouts.stored.own, theirs);
        expect(_group(tester, 'On your home page'), theirRows);
        expect(_status(tester), changedElsewhere);
        expect(_hasFocus(tester, down), isTrue);
        await expectSaidOnce(tester, layouts);
      });
    }

    testWidgets('a change dropped after it was kept on this device puts the '
        'rows back and says why, once for each', (tester) async {
      final layouts = await _pump(tester);
      await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
      await hear(tester);
      expect(layouts.stored.own!.entries.map((entry) => entry.id), mine);

      layouts.adopt(theirs, dropped: true);
      await hear(tester);

      expect(_group(tester, 'On your home page'), theirRows);
      expect(_status(tester), changedElsewhere);
      await expectSaidOnce(tester, layouts);

      layouts.adopt(HomeLayout(_builtIn), dropped: true);
      await hear(tester);
      expect(_group(tester, 'On your home page'), _known);
      expect(_status(tester), changedElsewhere);
    });

    testWidgets('a change dropped while a later one was on its way, which is '
        'then refused, is said once', (tester) async {
      final layouts = await _pump(tester);
      final down = _button(_events, HomeCustomizeButton.moveDown);
      await _press(tester, down);
      await hear(tester);

      final hold = Completer<void>();
      layouts.holds.add(hold);
      await _press(tester, down);
      layouts.adopt(theirs, dropped: true);
      await hear(tester);
      expect(_status(tester), 'Events moved to 3 of 4');
      hold.complete();
      await hear(tester);

      expect(_group(tester, 'On your home page'), theirRows);
      expect(_status(tester), changedElsewhere);
      await expectSaidOnce(tester, layouts);
    });

    testWidgets('a change dropped before the screen opened is not said', (
      tester,
    ) async {
      final layouts = await _pump(
        tester,
        fake: _FakeHomeLayouts(
          stored: const HomeLayouts(everRead: true, adoption: 2, dropped: 2),
        ),
      );
      await hear(tester);
      expect(_status(tester), isEmpty);

      await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
      await hear(tester);
      expect(_status(tester), 'Events moved to 2 of 4');
      expect(layouts.stored.own!.entries.map((entry) => entry.id), mine);
    });

    testWidgets('two presses queued, the first refused: the second is not '
        'saved over the other device', (tester) async {
      final layouts = _FakeHomeLayouts();
      final hold = Completer<void>();
      layouts.holds.add(hold);
      await _pump(tester, fake: layouts);

      await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await hear(tester);
      layouts.adopt(theirs);
      await hear(tester);
      hold.complete();
      await hear(tester);

      expect(layouts.writes, hasLength(2));
      expect(layouts.stored.own, theirs);
      expect(_group(tester, 'On your home page'), theirRows);
      expect(_status(tester), changedElsewhere);
      await expectSaidOnce(tester, layouts);
    });

    testWidgets("a shelf's form is open as another device's layout arrives: "
        'its save goes over the new entry, and keeps the keys this version '
        'does not know', (tester) async {
      final forms = _Forms();
      final layouts = await _pump(
        tester,
        stored: HomeLayout(const [
          HomeLayoutEntry(_toPlay, settings: '{"x":1,"count":5}'),
        ]),
        forms: forms,
      );
      await _press(tester, _button(_toPlay, HomeCustomizeButton.settings));
      await tester.pumpAndSettle();

      layouts.adopt(
        HomeLayout(const [
          HomeLayoutEntry(_stats),
          HomeLayoutEntry(_toPlay, settings: '{"x":2,"y":[3],"count":5}'),
        ]),
      );
      await hear(tester);
      await forms.close(tester, const HomeShelfSettings(count: 20));

      expect(layouts.stored.own!.entries, const [
        HomeLayoutEntry(_stats),
        HomeLayoutEntry(_toPlay, settings: '{"x":2,"y":[3],"count":20}'),
        HomeLayoutEntry(_events),
        HomeLayoutEntry(_newest),
      ]);
      expect(_status(tester), 'To play shows 20 games');
    });

    testWidgets('a change taken and then not stored puts the rows back, and '
        "says it wasn't saved", (tester) async {
      final layouts = await _pump(tester);
      final down = _button(_events, HomeCustomizeButton.moveDown);
      await _press(tester, down);
      await hear(tester);

      layouts
        ..adopt(null)
        ..failTaken();
      await hear(tester);

      expect(_group(tester, 'On your home page'), _known);
      expect(find.text('Using the default home page'), findsOneWidget);
      expect(_status(tester), "That change wasn't saved.");
      expect(_hasFocus(tester, down), isTrue);
      await expectSaidOnce(tester, layouts);
    });

    testWidgets('a default that changed as the user went back to it is the '
        'one shown', (tester) async {
      final layouts = _FakeHomeLayouts()..returnsLast = true;
      final hold = Completer<void>();
      layouts.holds.add(hold);
      await _pump(tester, fake: layouts, stored: theirs);

      await _pressUseDefault(tester);
      expect(_group(tester, 'On your home page'), _known);
      // What the server now has, read while the change was on its way.
      layouts.stored = HomeLayouts(
        own: theirs,
        serverDefault: HomeLayout([
          for (final id in mine) HomeLayoutEntry(id),
        ]),
        everRead: true,
      );
      hold.complete();
      await tester.pump(const Duration(milliseconds: 1));
      await hear(tester);

      expect(layouts.stored.own, isNull);
      expect(_group(tester, 'On your home page'), mine);
      expect(_status(tester), 'Using the default home page');
    });

    // The store's word can come between a press and the frame it asks for.
    testWidgets('a removal heard of before its row has gone leaves focus to '
        'the next row', (tester) async {
      final layouts = _FakeHomeLayouts()
        ..emitAfter = const Duration(milliseconds: 1);
      await _pump(
        tester,
        fake: layouts,
        stored: HomeLayout([
          _shelf(_shelfA),
          _shelf(_shelfB),
          ..._builtIn,
        ]),
        access: _withShelves,
      );

      await _focusOn(tester, _button(_shelfA, HomeCustomizeButton.remove));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 5));
      await hear(tester);

      expect(find.byKey(HomeCustomizeScreen.rowKey(_shelfA)), findsNothing);
      expect(
        _hasFocus(tester, _button(_shelfB, HomeCustomizeButton.settings)),
        isTrue,
      );
    });

    testWidgets('a hide refused before its frame leaves focus on the row', (
      tester,
    ) async {
      final layouts = await _pump(tester, stored: HomeLayout(_builtIn));
      final hide = _button(_stats, HomeCustomizeButton.hide);

      await _focusOn(tester, hide);
      layouts.adopt(theirs, heard: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      layouts.say(layouts.stored);
      await hear(tester);

      expect(_group(tester, 'On your home page'), theirRows);
      expect(_status(tester), changedElsewhere);
      expect(_hasFocus(tester, hide), isTrue);
    });

    group('Use the default asks only about shelves the default does not '
        'hold:', () {
      const title = 'Use the default home page?';
      final standard = HomeLayout([..._builtIn, _shelf(_shelfA)]);

      Future<_FakeHomeLayouts> pump(
        WidgetTester tester,
        List<HomeLayoutEntry>? stored,
      ) => _pump(
        tester,
        fake: _FakeHomeLayouts(
          stored: HomeLayouts(serverDefault: standard, everRead: true),
        ),
        stored: stored == null ? null : HomeLayout(stored),
        access: _withShelves,
        canAdd: true,
      );

      testWidgets('one of two', (tester) async {
        final layouts = await pump(tester, [
          _shelf(_shelfA, title: 'Renamed', hidden: true),
          _shelf(_shelfB),
          ..._builtIn.reversed,
        ]);

        await _pressUseDefault(tester);
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        expect(
          find.text('This deletes the shelf you added, on all your devices.'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(HomeCustomizeScreen.confirmDefaultKey));
        await tester.pumpAndSettle();

        expect(layouts.clears, 1);
        expect(_group(tester, 'On your home page'), [..._known, _shelfA]);
        expect(find.byKey(HomeCustomizeScreen.rowKey(_shelfB)), findsNothing);
        expect(_status(tester), 'Using the default home page');
      });

      testWidgets('none, when it holds them all', (tester) async {
        final layouts = await pump(tester, [
          _shelf(_shelfA),
          ..._builtIn.reversed,
        ]);

        await _pressUseDefault(tester);

        expect(find.text(title), findsNothing);
        expect(layouts.clears, 1);
        expect(_group(tester, 'On your home page'), [..._known, _shelfA]);
      });

      testWidgets('none, for a user who follows it', (tester) async {
        final layouts = await pump(tester, null);
        expect(_group(tester, 'On your home page'), [..._known, _shelfA]);

        await _pressUseDefault(tester);

        expect(find.text(title), findsNothing);
        expect(layouts.clears, 0);
        expect(_status(tester), 'Already using the default home page');
      });

      testWidgets('again, for more that came from another device while it '
          'asked', (tester) async {
        final layouts = await pump(tester, [..._builtIn, _shelf(_shelfB)]);

        await _pressUseDefault(tester);
        await tester.pumpAndSettle();
        layouts.adopt(
          HomeLayout([..._builtIn, _shelf(_shelfB), _shelf(_shelfC)]),
        );
        await hear(tester);
        await tester.tap(find.byKey(HomeCustomizeScreen.confirmDefaultKey));
        await tester.pumpAndSettle();

        expect(layouts.clears, 0);
        expect(
          find.text(
            'This deletes the 2 shelves you added, on all your devices.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(HomeCustomizeScreen.confirmDefaultKey));
        await tester.pumpAndSettle();
        expect(find.text(title), findsNothing);
        expect(layouts.clears, 1);
      });
    });

    group('with 100 sections,', () {
      const full = 'Your home page can have up to 100 sections.';

      /// What makes [others] up to 100, none of which this app can draw.
      List<HomeLayoutEntry> hundred(List<HomeLayoutEntry> others) => [
        ...others,
        for (var i = others.length; i < 100; i++)
          HomeLayoutEntry('plugin.p.s$i'),
      ];

      /// 100 without [_toPlay], which is a 101st row.
      final withoutToPlay = hundred([
        const HomeLayoutEntry(_events),
        const HomeLayoutEntry(_stats),
        const HomeLayoutEntry(_newest),
        for (final id in _shelves.take(3)) _shelf(id),
      ]);

      testWidgets('every row builds, a row moves, and Tab goes on to the '
          'last', (tester) async {
        final stored = hundred([
          ..._builtIn,
          for (final id in _shelves.take(9)) _shelf(id),
        ]);
        final layouts = await _pump(
          tester,
          stored: HomeLayout(stored),
          access: _withShelves,
        );
        for (final entry in stored) {
          expect(
            find.byKey(HomeCustomizeScreen.rowKey(entry.id)),
            findsOneWidget,
          );
        }

        await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
        expect(layouts.writes.single.entries, [
          stored[1],
          stored[0],
          ...stored.skip(2),
        ]);

        final last = _button(stored.last.id, HomeCustomizeButton.remove);
        await _focusOn(
          tester,
          _button(stored[98].id, HomeCustomizeButton.remove),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(_hasFocus(tester, last), isTrue);
        expect(find.byKey(last).hitTestable(), findsOneWidget);
      });

      testWidgets('Add a shelf opens nothing and says the limit', (
        tester,
      ) async {
        final forms = _Forms();
        final layouts = await _pump(
          tester,
          stored: HomeLayout(hundred(_builtIn)),
          access: _withShelves,
          forms: forms,
          canAdd: true,
        );

        await _pressText(tester, HomeCustomizeScreen.addShelfKey);
        await tester.pumpAndSettle();

        expect(forms.added, 0);
        expect(layouts.writes, isEmpty);
        expect(_status(tester), full);
        expect(_hasFocus(tester, HomeCustomizeScreen.addShelfKey), isTrue);
      });

      testWidgets("another device's filling it while the form is open: saving "
          'adds nothing and says the limit', (tester) async {
        final forms = _Forms();
        final layouts = await _pump(
          tester,
          access: _withShelves,
          forms: forms,
          canAdd: true,
        );

        await _pressText(tester, HomeCustomizeScreen.addShelfKey);
        await tester.pumpAndSettle();
        layouts.adopt(HomeLayout(hundred(_builtIn)));
        await hear(tester);
        await forms.close(
          tester,
          const HomeShelfSettings(source: HomeShelfSource.serverRandom),
        );

        expect(layouts.writes, isEmpty);
        expect(_status(tester), full);
        expect(_hasFocus(tester, HomeCustomizeScreen.addShelfKey), isTrue);
      });

      testWidgets('a built-in section not among them is a row, and no press '
          'on it changes anything', (tester) async {
        final forms = _Forms();
        final layouts = await _pump(
          tester,
          stored: HomeLayout(withoutToPlay),
          access: _withShelves,
          forms: forms,
          height: 10000,
        );
        final rows = _group(tester, 'On your home page');
        expect(rows, [_events, _stats, _newest, ..._shelves.take(3), _toPlay]);

        for (final (id, button) in [
          (_toPlay, HomeCustomizeButton.moveUp),
          (_toPlay, HomeCustomizeButton.hide),
          // Down past it.
          (_shelfC, HomeCustomizeButton.moveDown),
        ]) {
          await _press(tester, _button(_events, HomeCustomizeButton.moveUp));
          expect(_status(tester), 'Events is already first');

          await _press(tester, _button(id, button));

          expect(layouts.writes, isEmpty, reason: '$id $button');
          expect(_status(tester), full, reason: '$id $button');
          expect(_group(tester, 'On your home page'), rows);
          expect(_hasFocus(tester, _button(id, button)), isTrue);
        }

        final settings = _button(_toPlay, HomeCustomizeButton.settings);
        await _press(tester, settings);
        await tester.pumpAndSettle();
        await forms.close(tester, const HomeShelfSettings(count: 20));
        expect(layouts.writes, isEmpty);
        expect(_status(tester), full);
        expect(_hasFocus(tester, settings), isTrue);
      });

      testWidgets('two changes to the others each save 100, and drop nothing '
          "this app can't draw", (tester) async {
        final layouts = await _pump(
          tester,
          stored: HomeLayout(withoutToPlay),
          access: _withShelves,
          height: 10000,
        );

        await _press(tester, _button(_events, HomeCustomizeButton.moveDown));
        await _press(tester, _button(_newest, HomeCustomizeButton.hide));

        expect(layouts.writes.map((layout) => layout.entries), [
          [withoutToPlay[1], withoutToPlay[0], ...withoutToPlay.skip(2)],
          [
            withoutToPlay[1],
            withoutToPlay[0],
            const HomeLayoutEntry(_newest, hidden: true),
            ...withoutToPlay.skip(3),
          ],
        ]);
        expect(_group(tester, 'On your home page').last, _toPlay);
      });

      testWidgets('removing one makes room for the section that had none', (
        tester,
      ) async {
        final layouts = await _pump(
          tester,
          stored: HomeLayout(withoutToPlay),
          access: _withShelves,
          height: 10000,
        );

        await _press(tester, _button(_shelfB, HomeCustomizeButton.remove));

        expect(layouts.writes.single.entries, [
          for (final entry in withoutToPlay)
            if (entry.id != _shelfB) entry,
          const HomeLayoutEntry(_toPlay),
        ]);
        await _press(tester, _button(_toPlay, HomeCustomizeButton.hide));
        expect(_status(tester), 'To play hidden');
        expect(_group(tester, 'Hidden'), [_toPlay]);
      });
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

  group('the home page everyone starts from, which an admin sets (#1371)', () {
    /// The words that are only for the user's own home page.
    final ofTheirOwn = RegExp(
      'your home page|customize home page|your devices|another device|'
      'us(e|ing) the default',
      caseSensitive: false,
    );

    /// Whether the screen says any of [ofTheirOwn], drawn or read out.
    bool saysTheirOwn() =>
        find.textContaining(ofTheirOwn).evaluate().isNotEmpty ||
        find.bySemanticsLabel(ofTheirOwn).evaluate().isNotEmpty;

    Future<_FakeHomeLayouts> pumpEveryone(
      WidgetTester tester, {
      HomeLayout? stored,
      bool emit = true,
      HomeSectionAccess? access,
      _Forms? forms,
      ValueListenable<bool>? offline,
    }) => _pump(
      tester,
      stored: stored,
      emit: emit,
      access: access ?? _withShelves,
      forms: forms,
      canAdd: true,
      audience: HomeCustomizeFor.everyone,
      offline: offline,
    );

    group('its words', () {
      testWidgets('with none saved on the server', (tester) async {
        await pumpEveryone(tester);

        for (final text in [
          'Default home page',
          'People see this home page until they customize their own.',
          "Using the app's own home page",
          "Use the app's own",
          'On the default home page',
        ]) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        expect(_group(tester, 'On the default home page'), _known);
        expect(saysTheirOwn(), isFalse);
      });

      testWidgets('with one saved', (tester) async {
        await pumpEveryone(
          tester,
          stored: HomeLayout(const [
            HomeLayoutEntry(_stats),
            HomeLayoutEntry(_events, hidden: true),
            HomeLayoutEntry(_pluginX),
          ]),
        );

        expect(
          find.text('This server has its own default home page'),
          findsOneWidget,
        );
        expect(_group(tester, 'Not available'), [_pluginX]);
        expect(saysTheirOwn(), isFalse);
      });

      testWidgets('while it is read, and when it could not be', (tester) async {
        final layouts = await pumpEveryone(tester, emit: false);
        expect(
          find.bySemanticsLabel('Loading the default home page'),
          findsOneWidget,
        );
        expect(find.text('Default home page'), findsOneWidget);
        expect(saysTheirOwn(), isFalse);

        layouts.fail();
        await tester.pump();
        expect(
          find.text("Couldn't read the default home page"),
          findsOneWidget,
        );
        expect(find.text('Default home page'), findsOneWidget);
        expect(saysTheirOwn(), isFalse);
      });

      testWidgets("going back to the app's own, and again", (tester) async {
        final layouts = await pumpEveryone(
          tester,
          stored: HomeLayout(const [HomeLayoutEntry(_stats)]),
        );

        await _pressUseDefault(tester);
        expect(layouts.clears, 1);
        expect(_status(tester), "Using the app's own home page");

        await _pressUseDefault(tester);
        expect(layouts.clears, 1);
        expect(_status(tester), "Already using the app's own home page");
        expect(saysTheirOwn(), isFalse);
      });

      for (final (count, body) in [
        (1, 'This deletes the shelf you added.'),
        (2, 'This deletes the 2 shelves you added.'),
      ]) {
        testWidgets('the question before it deletes $count', (tester) async {
          final layouts = await pumpEveryone(
            tester,
            stored: HomeLayout([
              ..._builtIn,
              for (final id in _shelves.take(count)) _shelf(id),
            ]),
          );

          await _pressUseDefault(tester);
          expect(find.text("Use the app's own home page?"), findsOneWidget);
          expect(find.text(body), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(HomeCustomizeScreen.confirmDefaultKey),
              matching: find.text("Use the app's own"),
            ),
            findsOneWidget,
          );
          expect(saysTheirOwn(), isFalse);

          await tester.tap(find.byKey(HomeCustomizeScreen.confirmDefaultKey));
          await tester.pumpAndSettle();
          expect(layouts.clears, 1);
          expect(saysTheirOwn(), isFalse);
        });
      }

      testWidgets("another admin's came first", (tester) async {
        final layouts = await pumpEveryone(tester);
        await _press(tester, _button(_events, HomeCustomizeButton.hide));

        layouts.adopt(
          HomeLayout(const [HomeLayoutEntry(_stats)]),
          dropped: true,
        );
        await tester.pump();
        await tester.pump();

        expect(
          _status(tester),
          "That change wasn't saved, because someone else changed the default "
          'home page.',
        );
        expect(saysTheirOwn(), isFalse);
      });

      testWidgets('a full one', (tester) async {
        await pumpEveryone(
          tester,
          stored: HomeLayout([
            for (var i = 0; i < HomeLayout.maxEntries; i++)
              HomeLayoutEntry('plugin.p.s$i'),
          ]),
        );

        await _pressText(tester, HomeCustomizeScreen.addShelfKey);
        expect(
          _status(tester),
          'The default home page can have up to 100 sections.',
        );
        expect(saysTheirOwn(), isFalse);
      });
    });

    testWidgets('a save that fails puts the rows back', (tester) async {
      final layouts = await pumpEveryone(tester);
      await _press(tester, _button(_events, HomeCustomizeButton.hide));
      expect(_group(tester, 'Hidden'), [_events]);

      // The server took the save, then refused it: the editor says the layout
      // to go back to, then that it failed.
      layouts
        ..adopt(null)
        ..failTaken();
      await tester.pump();
      await tester.pump();

      expect(_group(tester, 'On the default home page'), _known);
      expect(_status(tester), "That change wasn't saved.");
      expect(
        _hasFocus(tester, _button(_events, HomeCustomizeButton.hide)),
        isTrue,
      );
    });

    testWidgets('shelves are added, up to 10', (tester) async {
      final forms = _Forms();
      final layouts = await pumpEveryone(
        tester,
        stored: HomeLayout([
          ..._builtIn,
          for (final id in _shelves.take(9)) _shelf(id),
        ]),
        forms: forms,
      );

      await _pressText(tester, HomeCustomizeScreen.addShelfKey);
      await forms.close(
        tester,
        const HomeShelfSettings(source: HomeShelfSource.serverRandom),
      );
      expect(layouts.writes.single.entries.last.id, _minted);

      await _pressText(tester, HomeCustomizeScreen.addShelfKey);
      expect(forms.added, 1);
      expect(
        _status(tester),
        'You can add up to 10 shelves. Remove one to add another.',
      );
    });

    group('with no connection', () {
      /// One of each group, with every button a row can have.
      final oneOfEach = HomeLayout([
        const HomeLayoutEntry(_stats),
        _shelf(_shelfA),
        const HomeLayoutEntry(_newest, hidden: true),
        const HomeLayoutEntry(_pluginX),
      ]);
      const access = HomeSectionAccess(
        {_stats, _newest},
        shelfSources: {HomeShelfSource.serverRandom},
      );
      final rowButtons = [
        _button(_stats, HomeCustomizeButton.moveUp),
        _button(_stats, HomeCustomizeButton.moveDown),
        _button(_stats, HomeCustomizeButton.hide),
        _button(_shelfA, HomeCustomizeButton.settings),
        _button(_shelfA, HomeCustomizeButton.remove),
        _button(_newest, HomeCustomizeButton.add),
        _button(_newest, HomeCustomizeButton.settings),
        _button(_pluginX, HomeCustomizeButton.remove),
      ];
      const pageButtons = [
        HomeCustomizeScreen.addShelfKey,
        HomeCustomizeScreen.useDefaultKey,
      ];

      late ValueNotifier<bool> offline;
      setUp(() => offline = ValueNotifier(false));
      tearDown(() => offline.dispose());

      /// What a press of [key]'s button does, or null when it is disabled.
      VoidCallback? press(WidgetTester tester, Key key) {
        final button = find.descendant(
          of: find.byKey(key),
          matching: find.byType(IconButton),
        );
        return button.evaluate().isEmpty
            ? tester.widget<OutlinedButton>(find.byKey(key)).onPressed
            : tester.widget<IconButton>(button).onPressed;
      }

      Future<void> setOffline(WidgetTester tester, {required bool to}) async {
        offline.value = to;
        await tester.pump();
        await tester.pump();
      }

      testWidgets('every button is disabled and says why, and the page says '
          'it once', (tester) async {
        await pumpEveryone(
          tester,
          stored: oneOfEach,
          access: access,
          offline: offline,
        );
        for (final key in [...rowButtons, ...pageButtons]) {
          expect(press(tester, key), isNotNull, reason: '$key');
        }
        expect(find.text(_needsConnection), findsNothing);

        await setOffline(tester, to: true);

        for (final key in [...rowButtons, ...pageButtons]) {
          expect(press(tester, key), isNull, reason: '$key');
          expect(
            tester.getSemantics(
              find.descendant(
                of: find.byKey(key),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Icon || widget is Text,
                ),
              ),
            ),
            isSemantics(
              hint: _needsConnection,
              isButton: true,
              hasEnabledState: true,
              isEnabled: false,
            ),
            reason: '$key',
          );
        }
        expect(find.text(_needsConnection), findsOneWidget);
        expect(
          tester.getRect(find.text(_needsConnection)).top,
          greaterThanOrEqualTo(
            tester.getRect(find.byKey(HomeCustomizeScreen.statusKey)).bottom,
          ),
        );

        await setOffline(tester, to: false);
        for (final key in [...rowButtons, ...pageButtons]) {
          expect(press(tester, key), isNotNull, reason: '$key');
        }
        expect(find.text(_needsConnection), findsNothing);
      });

      for (final key in [
        _button(_stats, HomeCustomizeButton.hide),
        HomeCustomizeScreen.useDefaultKey,
      ]) {
        testWidgets('focus stays on $key as the connection goes and comes '
            'back', (tester) async {
          final layouts = await pumpEveryone(
            tester,
            // No shelf, which going back would ask about first.
            stored: HomeLayout(const [HomeLayoutEntry(_stats)]),
            offline: offline,
          );
          Focus.of(
            tester.element(
              find.descendant(
                of: find.byKey(key),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Icon || widget is Text,
                ),
              ),
            ),
          ).requestFocus();
          await tester.pump();

          await setOffline(tester, to: true);
          expect(_keptFor(tester, key), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect((layouts.writes.length, layouts.clears), (0, 0));

          await setOffline(tester, to: false);
          expect(_hasFocus(tester, key), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(layouts.writes.length + layouts.clears, 1);
        });
      }

      testWidgets("a failed save's row goes back with focus kept on it", (
        tester,
      ) async {
        final layouts = await pumpEveryone(tester, offline: offline);
        await _press(tester, _button(_events, HomeCustomizeButton.hide));
        expect(
          _hasFocus(tester, _button(_events, HomeCustomizeButton.add)),
          isTrue,
        );
        await setOffline(tester, to: true);

        layouts
          ..adopt(null)
          ..failTaken();
        await tester.pump();
        await tester.pump();

        final hide = _button(_events, HomeCustomizeButton.hide);
        expect(_status(tester), "That change wasn't saved.");
        expect(_keptFor(tester, hide), isTrue);
        await setOffline(tester, to: false);
        expect(_hasFocus(tester, hide), isTrue);
      });

      testWidgets('so does one on a button the row still has', (tester) async {
        final layouts = await pumpEveryone(tester, offline: offline);
        await _press(tester, _button(_newest, HomeCustomizeButton.hide));
        final settings = _button(_newest, HomeCustomizeButton.settings);
        await _focusOn(tester, settings);
        await setOffline(tester, to: true);
        expect(_keptFor(tester, settings), isTrue);

        // The row goes back to the other group, where it is built anew.
        layouts
          ..adopt(null)
          ..failTaken();
        await tester.pump();
        await tester.pump();

        expect(_keptFor(tester, settings), isTrue);
        await setOffline(tester, to: false);
        expect(_hasFocus(tester, settings), isTrue);
      });

      testWidgets('focus the user moves as the rows change stays there', (
        tester,
      ) async {
        final layouts = await pumpEveryone(tester);
        await _focusOn(tester, _button(_stats, HomeCustomizeButton.hide));
        // The rows are to be drawn again, and the user is quicker.
        layouts.adopt(HomeLayout(const [HomeLayoutEntry(_stats)]));
        await tester.idle();
        final moveUp = _button(_stats, HomeCustomizeButton.moveUp);
        await _focusOn(tester, moveUp);
        await tester.pump();

        expect(_hasFocus(tester, moveUp), isTrue);
      });

      testWidgets('a form open as it goes: its shelf is still saved, and has '
          'focus', (tester) async {
        final forms = _Forms();
        final layouts = await pumpEveryone(
          tester,
          forms: forms,
          offline: offline,
        );
        await _pressText(tester, HomeCustomizeScreen.addShelfKey);
        await setOffline(tester, to: true);
        await forms.close(
          tester,
          const HomeShelfSettings(source: HomeShelfSource.serverRandom),
        );

        // Whether it can be sent is the editor's to find out, and to say.
        expect(layouts.writes.single.entries.last.id, _minted);
        final settings = _button(_minted, HomeCustomizeButton.settings);
        expect(_keptFor(tester, settings), isTrue);
        await setOffline(tester, to: false);
        expect(_hasFocus(tester, settings), isTrue);
      });

      testWidgets("the user's own can still be changed", (tester) async {
        offline.value = true;
        final layouts = await _pump(
          tester,
          stored: oneOfEach,
          access: access,
          canAdd: true,
          offline: offline,
        );

        for (final key in [...rowButtons, ...pageButtons]) {
          expect(press(tester, key), isNotNull, reason: '$key');
        }
        expect(find.text(_needsConnection), findsNothing);
        await _press(tester, _button(_stats, HomeCustomizeButton.hide));
        expect(layouts.writes, hasLength(1));
      });
    });
  });

  group('accessibility audit', () {
    auditScreen(
      'loading',
      settle: false,
      build: (theme) => _app(
        _screen(_neverSays()),
        theme: theme,
      ),
    );
    auditScreen(
      'read failed',
      build: (theme) => _app(_screen(_readFails()), theme: theme),
    );
    auditScreen(
      'every group',
      build: (theme) => _app(
        _screen(
          _says(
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
      '10 added shelves',
      build: (theme) => _app(
        _screen(
          _says(
            HomeLayout([
              ..._builtIn,
              for (var i = 0; i < 8; i++) _shelf(_shelves[i], hidden: i > 5),
              _shelf(_shelves[8], title: 'Games for the whole family'),
              HomeLayoutEntry(_shelves[9], settings: '{"shows":"wishlist"}'),
            ]),
          ),
          access: _withShelves,
          canAdd: true,
        ),
        theme: theme,
      ),
    );
    auditScreen(
      '100 sections and a built-in one more',
      build: (theme) => _app(
        _screen(
          _says(
            HomeLayout([
              ..._builtIn.take(3),
              for (final id in _shelves.take(9)) _shelf(id),
              for (var i = 12; i < 100; i++) HomeLayoutEntry('plugin.p.s$i'),
            ]),
          ),
          access: _withShelves,
          canAdd: true,
        ),
        theme: theme,
      ),
    );
    auditScreen(
      'every section hidden',
      build: (theme) => _app(
        _screen(
          _says(
            HomeLayout([
              for (final id in _known) HomeLayoutEntry(id, hidden: true),
            ]),
          ),
        ),
        theme: theme,
      ),
    );
    for (final (state, offline) in [('online', false), ('offline', true)]) {
      auditScreen(
        "everyone's home page, $state",
        build: (theme) => _app(
          _screen(
            _says(
              HomeLayout([
                const HomeLayoutEntry(_stats),
                _shelf(_shelfA, title: 'Games for the whole family'),
                const HomeLayoutEntry(_events, hidden: true),
                const HomeLayoutEntry(_pluginX),
              ]),
            ),
            access: _withShelves,
            canAdd: true,
            audience: HomeCustomizeFor.everyone,
          ),
          theme: theme,
          offline: AlwaysStoppedAnimation(offline),
        ),
      );
    }
  });
}

/// A store that only ever says [words].
class _Says extends Fake implements HomeLayoutEditing {
  _Says(this.words);

  final Stream<HomeLayouts> words;

  @override
  Stream<HomeLayouts> watch() => words;

  @override
  void refresh() {}

  @override
  Stream<void> get failures => const Stream.empty();
}

/// A store that never answers.
_Says _neverSays() => _Says(const Stream.empty());

/// A store whose read fails.
_Says _readFails() => _Says(Stream.error(StateError('database is locked')));

/// A store that says the user's [own] layout once.
_Says _says(HomeLayout? own) =>
    _Says(Stream.value(HomeLayouts(own: own, everRead: true)));
