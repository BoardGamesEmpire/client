import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_plugin_remote.dart' show forbidden, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_units.dart';

void main() {
  late FakePluginUnitRemote remote;
  late List<String> opened;

  /// One row for each line a plugin can stand under.
  final everyState = [
    unitRow('alice.on', displayName: 'Running'),
    unitRow('alice.off', displayName: 'Stopped', enabled: false),
    unitRow(
      'alice.review',
      displayName: 'Asking',
      state: PluginUnitState.reviewPending,
      outstanding: [
        lacking(PluginConsentKind.neverAsked),
        lacking(PluginConsentKind.outstandingElsewhere, slug: 'game:write'),
      ],
    ),
    unitRow(
      'alice.waiting',
      displayName: 'Waiting',
      state: PluginUnitState.reviewPending,
      outstanding: [
        lacking(PluginConsentKind.outstandingElsewhere),
        lacking(PluginConsentKind.ungrantable, slug: 'game:write'),
      ],
    ),
    unitRow(
      'alice.settings',
      displayName: 'Unset',
      state: PluginUnitState.needsConfiguration,
      dormancy: PluginDormancy.needsConfiguration,
    ),
    unitRow(
      'alice.stuck',
      displayName: 'Stuck',
      state: PluginUnitState.unavailable,
      dormancy: PluginDormancy.unavailable,
    ),
    // Everything that could be said of it is true at once, and the first
    // cause is the one to say.
    unitRow(
      'alice.server-off',
      displayName: null,
      description: null,
      state: PluginUnitState.unavailable,
      dormancy: PluginDormancy.unavailable,
      serverEnabled: false,
      manifestUnreadable: true,
    ),
    unitRow(
      'alice.broken',
      displayName: null,
      description: null,
      state: PluginUnitState.unavailable,
      dormancy: PluginDormancy.unavailable,
      manifestUnreadable: true,
    ),
  ];

  setUp(() {
    remote = FakePluginUnitRemote();
    opened = [];
  });

  void listing(List<PluginUnitRow> rows) =>
      remote.onFetchPage = (_) async => unitPage(rows);

  Future<void> pumpScreen(
    WidgetTester tester, {
    PluginUnit unit = household,
    ThemeData? theme,
    bool settle = true,
  }) async {
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        home: PluginUnitListScreen(
          remote: remote,
          unit: unit,
          onOpen: (_, slug) => opened.add(slug),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Finder row(String slug) =>
      find.byKey(PluginUnitListScreen.rowKey('id-$slug'));

  Finder inRow(String slug, String text) =>
      find.descendant(of: row(slug), matching: find.text(text));

  Future<void> choose(WidgetTester tester, PluginUnitListFilter filter) async {
    await tester.tap(find.byKey(PluginUnitListScreen.filterKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PluginUnitListScreen.filterItemKey(filter)));
    await tester.pumpAndSettle();
  }

  testWidgets('a row says the name, description, category and where it '
      'stands', (tester) async {
    listing(everyState);

    await pumpScreen(tester);
    await useWholePage(tester);

    expect(inRow('alice.on', 'Running'), findsOneWidget);
    expect(inRow('alice.on', 'Game data from BoardGameGeek'), findsOneWidget);
    expect(inRow('alice.on', 'DataGateway'), findsOneWidget);
    for (final (slug, line) in [
      ('alice.on', 'Switched on'),
      ('alice.off', 'Switched off'),
      ('alice.review', 'Waiting for a review'),
      ('alice.waiting', 'Waiting for a server admin'),
      ('alice.settings', 'Needs settings'),
      ('alice.stuck', "It can't run here until a server admin fixes it"),
      ('alice.server-off', 'Switched off for the whole server'),
      ('alice.broken', "The server can't read this plugin"),
    ]) {
      expect(inRow(slug, line), findsOneWidget, reason: slug);
    }
  });

  testWidgets('a plugin the server cannot read goes by its slug, says so once, '
      'and opens only while it is on, to be switched off', (tester) async {
    listing([
      everyState.last,
      unitRow(
        'bob.broken',
        displayName: null,
        description: null,
        enabled: false,
        dormancy: PluginDormancy.unavailable,
        manifestUnreadable: true,
      ),
    ]);

    await pumpScreen(tester);

    expect(inRow('bob.broken', 'Switched off'), findsOneWidget);
    for (final slug in ['alice.broken', 'bob.broken']) {
      expect(
        inRow(slug, "The server can't read this plugin"),
        findsOneWidget,
        reason: slug,
      );
      await tester.tap(inRow(slug, slug));
      await tester.pumpAndSettle();
    }
    expect(opened, ['alice.broken']);
  });

  testWidgets('a tap on a row opens its plugin', (tester) async {
    listing([unitRow('alice.bgg')]);
    await pumpScreen(tester);

    await tester.tap(find.text('BoardGameGeek'));
    await tester.pumpAndSettle();

    expect(opened, ['alice.bgg']);
  });

  testWidgets('a screen reader hears the row and where it stands as one', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    listing([unitRow('alice.bgg')]);

    await pumpScreen(tester);

    final node = tester.getSemantics(find.text('BoardGameGeek'));
    expect(node.label, contains('BoardGameGeek'));
    expect(node.label, contains('Switched on'));
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    handle.dispose();
  });

  testWidgets('a filter narrows the list, and the count that is read out with '
      'it', (tester) async {
    listing(everyState);
    await pumpScreen(tester);
    await useWholePage(tester);

    int? counted() => tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .semanticChildCount;
    expect(find.text('Show: All'), findsOneWidget);
    expect(counted(), everyState.length);

    await choose(tester, PluginUnitListFilter.off);

    expect(find.text('Show: Switched off'), findsOneWidget);
    expect(row('alice.off'), findsOneWidget);
    expect(row('alice.on'), findsNothing);
    expect(counted(), 1);
    expect(remote.calls, hasLength(1));
  });

  for (final (filter, text) in [
    (PluginUnitListFilter.on, 'No plugins are switched on'),
    (PluginUnitListFilter.off, 'No plugins are switched off'),
    (PluginUnitListFilter.needsAttention, 'No plugin needs attention'),
  ]) {
    testWidgets('with nothing under ${filter.name}, it says so, and the '
        'filter stays', (tester) async {
      listing(const []);
      await pumpScreen(tester);

      await choose(tester, filter);

      expect(find.byKey(PluginUnitListScreen.emptyKey), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      expect(find.byKey(PluginUnitListScreen.filterKey), findsOneWidget);
    });
  }

  for (final (unit, title, body) in [
    (
      household,
      'Household plugins',
      'Once a server admin installs a plugin that works for households, '
          "it's listed here.",
    ),
    (
      user,
      'Your plugins',
      "Once a plugin on this server asks something of you, it's listed here.",
    ),
  ]) {
    testWidgets('an empty list says what would be in it: $title', (
      tester,
    ) async {
      listing(const []);
      await pumpScreen(tester, unit: unit);

      expect(find.text(title), findsOneWidget);
      expect(find.text('No plugins yet'), findsOneWidget);
      expect(find.text(body), findsOneWidget);
    });
  }

  for (final (unit, body) in [
    (household, 'Ask an owner or admin of this household if you need them.'),
    (user, 'Ask an admin of this server if you need them.'),
  ]) {
    testWidgets('a refused read says whom to ask, and is made once: $body', (
      tester,
    ) async {
      remote.onFetchPage = (_) async => throw forbidden();

      await pumpScreen(tester, unit: unit);

      expect(find.byKey(PluginUnitListScreen.deniedKey), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.byKey(PluginUnitListScreen.filterKey), findsNothing);
      expect(remote.calls, hasLength(1));
    });
  }

  testWidgets('a failed read is tried again', (tester) async {
    remote.onFetchPage = (_) async => throw unreachable();
    await pumpScreen(tester);
    expect(find.byKey(PluginUnitListScreen.errorKey), findsOneWidget);

    listing([unitRow('alice.bgg')]);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(row('alice.bgg'), findsOneWidget);
  });

  testWidgets('reads again when it comes back into view', (tester) async {
    listing([unitRow('alice.bgg', enabled: false)]);
    await pumpScreen(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final pushed = navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('the plugin')),
      ),
    );
    await tester.pumpAndSettle();

    listing([unitRow('alice.bgg')]);
    navigator.pop();
    await pushed;
    await tester.pumpAndSettle();

    expect(inRow('alice.bgg', 'Switched on'), findsOneWidget);
  });

  testWidgets("one household's list gives way to another's", (tester) async {
    listing([unitRow('alice.bgg')]);
    await pumpScreen(tester);

    listing([unitRow('alice.other', displayName: 'Another')]);
    await pumpScreen(tester, unit: const PluginHouseholdUnit('household-2'));

    expect(row('alice.bgg'), findsNothing);
    expect(row('alice.other'), findsOneWidget);
  });

  testWidgets('focus on a row a read takes away goes to the heading', (
    tester,
  ) async {
    listing([unitRow('alice.bgg')]);
    await pumpScreen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final rowNode = Focus.of(
      tester.element(find.text('BoardGameGeek')),
      createDependency: false,
    );
    expect(rowNode.hasFocus, isTrue);

    listing(const []);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final pushed = navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold()),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await pushed;
    await tester.pumpAndSettle();

    expect(
      FocusManager.instance.primaryFocus,
      Focus.of(
        tester.element(find.text('Household plugins')),
        createDependency: false,
      ),
    );
  });

  group('accessibility audit', () {
    /// The screen, with [seed] scripting the fake before the first read goes
    /// out.
    Future<void> Function(WidgetTester, ThemeData) screen({
      void Function()? seed,
      PluginUnit unit = household,
      bool settle = true,
    }) => (tester, theme) {
      (seed ?? () => listing(everyState))();
      return pumpScreen(tester, theme: theme, unit: unit, settle: settle);
    };

    auditScreen(
      'loading',
      pump: screen(
        seed: () =>
            remote.onFetchPage = (_) =>
                Completer<PaginatedResult<PluginUnitRow>>().future,
        settle: false,
      ),
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(PluginUnitListScreen.loadingKey), findsOneWidget);
      },
    );

    for (final unit in [household, user]) {
      auditScreen(
        'empty, for ${unit.runtimeType}',
        pump: screen(seed: () => listing(const []), unit: unit),
        arrange: (tester) async {
          expect(find.byKey(PluginUnitListScreen.emptyKey), findsOneWidget);
        },
      );
    }

    auditScreen(
      'failed, with retry',
      pump: screen(
        seed: () => remote.onFetchPage = (_) => Future.error(unreachable()),
      ),
      arrange: (tester) async {
        expect(find.byKey(PluginUnitListScreen.errorKey), findsOneWidget);
      },
    );

    auditScreen(
      'access denied',
      pump: screen(
        seed: () => remote.onFetchPage = (_) => Future.error(forbidden()),
      ),
      arrange: (tester) async {
        expect(find.byKey(PluginUnitListScreen.deniedKey), findsOneWidget);
      },
    );

    auditScreen(
      'the filter, open',
      pump: screen(),
      arrange: (tester) async {
        await tester.tap(find.byKey(PluginUnitListScreen.filterKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            PluginUnitListScreen.filterItemKey(
              PluginUnitListFilter.needsAttention,
            ),
          ),
          findsOneWidget,
        );
      },
    );

    // Every line, in a view tall enough to hold the rows whole (#50).
    auditScreen(
      'ready, every line',
      pump: screen(),
      arrange: (tester) async {
        await useWholePage(tester);
        for (final each in everyState) {
          expect(row(each.slug), findsOneWidget, reason: each.slug);
        }
        expectWholePage(tester);
      },
    );
  });
}
