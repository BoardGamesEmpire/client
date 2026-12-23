import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_plugin_remote.dart';

void main() {
  late FakePluginRemote remote;
  late FakeCallerAccessRepository access;
  late List<String> opened;

  final bgg = plugin('bgg');
  final gone = plugin(
    'gone',
    displayName: 'Old plugin',
    uninstalledAt: DateTime.utc(2026, 12, 2),
  );

  /// One row for each line a plugin's state can read, and one that can't be
  /// read at all.
  final everyState = [
    plugin('on', displayName: 'Running'),
    plugin('off', displayName: 'Stopped', enabled: false),
    plugin(
      'stuck',
      displayName: 'Stuck',
      notRunning: [
        notRunningIn(
          PluginProcessRole.coordinator,
          message:
              'This plugin is switched on but not running in the coordinator: '
              'it runs in its own process, which needs Node.js 25 or later.',
        ),
      ],
    ),
    plugin(
      'review',
      displayName: 'Asking',
      state: PluginUnitState.reviewPending,
    ),
    plugin(
      'settings',
      displayName: 'Unset',
      state: PluginUnitState.needsConfiguration,
      restartRequired: true,
      roles: [PluginProcessRole.api, PluginProcessRole.coordinator],
    ),
    plugin(
      'broken',
      displayName: null,
      description: null,
      manifestUnreadable: true,
      state: PluginUnitState.unavailable,
    ),
    plugin(
      'gone',
      displayName: 'Old plugin',
      enabled: false,
      uninstalledAt: DateTime.utc(2026, 12, 2),
    ),
  ];

  setUp(() {
    remote = FakePluginRemote()..listing([bgg, gone]);
    access = FakeCallerAccessRepository(pluginAccess());
    opened = [];
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    void Function(BuildContext context)? onAdd,
    ThemeData? theme,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        home: PluginListScreen(
          remote: remote,
          access: access,
          onAdd: onAdd,
          onOpen: (_, slug) => opened.add(slug),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Finder row(String slug) => find.byKey(PluginListScreen.rowKey('id-$slug'));

  Finder inRow(String slug, String text) =>
      find.descendant(of: row(slug), matching: find.text(text));

  FocusNode headingNodeOf(WidgetTester tester) =>
      Focus.of(tester.element(find.text('Plugins')), createDependency: false);

  testWidgets('a row says the name, description, version and category', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(inRow('bgg', 'BoardGameGeek'), findsOneWidget);
    expect(inRow('bgg', 'Game data from BoardGameGeek'), findsOneWidget);
    expect(inRow('bgg', 'Version 1.2.0'), findsOneWidget);
    expect(inRow('bgg', 'DataGateway'), findsOneWidget);
    expect(inRow('bgg', 'Switched on'), findsOneWidget);
    expect(find.textContaining('Restart required'), findsNothing);
  });

  testWidgets('a row says where its plugin stands', (tester) async {
    remote.listing(everyState);
    await pumpScreen(tester);
    await tester.tap(find.byKey(PluginListScreen.uninstalledFilterKey));
    await tester.pumpAndSettle();
    await useWholePage(tester);

    for (final (slug, line) in [
      ('on', 'Switched on'),
      ('off', 'Switched off'),
      ('review', 'Waiting for a review'),
      ('settings', 'Needs settings'),
      (
        'broken',
        "Can't run: the server can't use its manifest or its settings",
      ),
      ('gone', 'Uninstalled'),
    ]) {
      expect(inRow(slug, line), findsOneWidget, reason: slug);
    }
  });

  for (final (roles, line) in [
    (
      [PluginProcessRole.api],
      "Restart required: the server's API process",
    ),
    (
      [PluginProcessRole.coordinator],
      "Restart required: the server's coordinator process",
    ),
    (
      [PluginProcessRole.coordinator, PluginProcessRole.api],
      "Restart required: the server's API process and coordinator process",
    ),
    (<PluginProcessRole>[], 'Restart required'),
    ([PluginProcessRole.unknown], 'Restart required'),
  ]) {
    testWidgets('a restart that waits on $roles is named', (tester) async {
      remote.listing([plugin('bgg', restartRequired: true, roles: roles)]);

      await pumpScreen(tester);

      expect(inRow('bgg', line), findsOneWidget);
    });
  }

  testWidgets('a plugin whose manifest cannot be read says so under its slug, '
      'and opens nothing', (tester) async {
    remote.listing([
      plugin(
        'broken',
        displayName: null,
        description: null,
        manifestUnreadable: true,
      ),
      bgg,
    ]);
    await pumpScreen(tester);

    expect(inRow('broken', 'broken'), findsOneWidget);
    expect(
      inRow('broken', "The server can't read this plugin's manifest."),
      findsOneWidget,
    );
    expect(row('bgg'), findsOneWidget);

    await tester.tap(inRow('broken', 'broken'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
  });

  testWidgets('a plugin that is not running says so, and why, in place of '
      'being switched on (#1267)', (tester) async {
    remote.listing([
      plugin(
        'bgg',
        notRunning: [notRunningIn(PluginProcessRole.coordinator)],
      ),
    ]);

    await pumpScreen(tester);

    expect(inRow('bgg', 'Not running'), findsOneWidget);
    expect(
      inRow('bgg', 'Run the server on Node.js 25 or later.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('bgg'),
        matching: find.byIcon(Icons.warning_amber_outlined),
      ),
      findsOneWidget,
    );
    expect(inRow('bgg', 'Switched on'), findsNothing);
  });

  testWidgets('a plugin not running in either process says the reason once', (
    tester,
  ) async {
    remote.listing([
      plugin(
        'bgg',
        notRunning: [
          notRunningIn(PluginProcessRole.api),
          notRunningIn(PluginProcessRole.coordinator),
        ],
      ),
    ]);

    await pumpScreen(tester);

    expect(inRow('bgg', 'Not running'), findsOneWidget);
    expect(
      inRow('bgg', 'Run the server on Node.js 25 or later.'),
      findsOneWidget,
    );
  });

  testWidgets('a plugin not running keeps the line that says what else it '
      'waits for', (tester) async {
    remote.listing([
      plugin(
        'bgg',
        state: PluginUnitState.needsConfiguration,
        notRunning: [notRunningIn(PluginProcessRole.coordinator)],
      ),
    ]);

    await pumpScreen(tester);

    expect(inRow('bgg', 'Not running'), findsOneWidget);
    expect(inRow('bgg', 'Needs settings'), findsOneWidget);
  });

  testWidgets('a running plugin says nothing of not running', (tester) async {
    await pumpScreen(tester);

    expect(find.text('Not running'), findsNothing);
    expect(find.byIcon(Icons.warning_amber_outlined), findsNothing);
  });

  testWidgets('a screen reader hears the row, its state and the reason as '
      'one', (tester) async {
    final handle = tester.ensureSemantics();
    remote.listing([
      plugin(
        'bgg',
        notRunning: [notRunningIn(PluginProcessRole.coordinator)],
      ),
    ]);

    await pumpScreen(tester);

    final node = tester.getSemantics(find.text('BoardGameGeek'));
    expect(node.label, contains('BoardGameGeek'));
    expect(
      node.label,
      contains('Not running\nRun the server on Node.js 25 or later.'),
    );
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    handle.dispose();
  });

  testWidgets('a tap on a row opens its plugin', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('BoardGameGeek'));
    await tester.pumpAndSettle();

    expect(opened, ['bgg']);
  });

  testWidgets('the filter adds the uninstalled plugins, which open nothing', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(row('gone'), findsNothing);

    await tester.tap(find.byKey(PluginListScreen.uninstalledFilterKey));
    await tester.pumpAndSettle();

    expect(row('gone'), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(
            find.byKey(PluginListScreen.uninstalledFilterKey),
          )
          .selected,
      isTrue,
    );
    await tester.tap(find.text('Old plugin'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(remote.calls, ['fetchPage(1, false)', 'fetchPage(1, true)']);
  });

  testWidgets('offers Add to a caller who manages every plugin', (
    tester,
  ) async {
    var added = 0;
    await pumpScreen(tester, onAdd: (_) => added++);

    await tester.tap(find.byKey(PluginListScreen.addKey));
    await tester.pumpAndSettle();

    expect(added, 1);
    expect(find.text('Add plugin'), findsOneWidget);
  });

  testWidgets('offers no Add with manage on some plugins', (tester) async {
    access.current = pluginAccess(manage: AccessExtent.some);

    await pumpScreen(tester, onAdd: (_) {});

    expect(find.byKey(PluginListScreen.addKey), findsNothing);
  });

  testWidgets('offers no Add where there is nowhere to add from', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.byKey(PluginListScreen.addKey), findsNothing);
  });

  testWidgets('an empty list says what a plugin is for to a user who may add '
      'one', (tester) async {
    remote.listing(const []);
    await pumpScreen(tester);

    expect(find.text('No plugins installed'), findsOneWidget);
    expect(
      find.text('Plugins add things like game data sources to this server.'),
      findsOneWidget,
    );

    access.current = pluginAccess(manage: AccessExtent.none);
    await tester.pumpAndSettle();

    expect(find.text('No plugins installed'), findsOneWidget);
    expect(find.textContaining('Plugins add things'), findsNothing);
  });

  testWidgets('a refused read says so, with nothing to act on', (tester) async {
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw forbidden();

    await pumpScreen(tester, onAdd: (_) {});

    expect(find.byKey(PluginListScreen.deniedKey), findsOneWidget);
    expect(find.text("You don't have access to plugins"), findsOneWidget);
    expect(access.refreshCount, 1);
  });

  testWidgets('access rising after a refusal brings the list', (tester) async {
    access.current = pluginAccess(
      read: AccessExtent.none,
      manage: AccessExtent.none,
    );
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw forbidden();
    await pumpScreen(tester, onAdd: (_) {});

    remote.listing([bgg]);
    access.current = pluginAccess();
    await tester.pumpAndSettle();

    expect(row('bgg'), findsOneWidget);
    expect(find.byKey(PluginListScreen.addKey), findsOneWidget);
  });

  testWidgets('a failed read is tried again', (tester) async {
    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw unreachable();
    await pumpScreen(tester);
    expect(find.byKey(PluginListScreen.errorKey), findsOneWidget);

    remote.listing([bgg]);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(row('bgg'), findsOneWidget);
  });

  testWidgets('reads again when it comes back into view', (tester) async {
    await pumpScreen(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final pushed = navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('the plugin')),
      ),
    );
    await tester.pumpAndSettle();

    remote.listing([plugin('bgg', enabled: false)]);
    navigator.pop();
    await pushed;
    await tester.pumpAndSettle();

    expect(inRow('bgg', 'Switched off'), findsOneWidget);
  });

  testWidgets('focus on a row a read takes away goes to the heading', (
    tester,
  ) async {
    await pumpScreen(tester);
    Focus.of(
      tester.element(find.text('BoardGameGeek')),
      createDependency: false,
    ).requestFocus();
    await tester.pumpAndSettle();

    remote.listing(const []);
    await tester.tap(find.byKey(PluginListScreen.uninstalledFilterKey));
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
  });

  testWidgets('focus on the filter goes to the heading when a refusal takes '
      'it', (tester) async {
    await pumpScreen(tester);
    Focus.of(
      tester.element(find.text('Show uninstalled plugins')),
      createDependency: false,
    ).requestFocus();
    await tester.pumpAndSettle();

    remote.onFetchPage = (_, {required includeUninstalled}) async =>
        throw forbidden();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.byKey(PluginListScreen.deniedKey), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
  });

  testWidgets('focus on Add goes to the heading when access takes it', (
    tester,
  ) async {
    await pumpScreen(tester, onAdd: (_) {});
    Focus.of(tester.element(find.text('Add plugin'))).requestFocus();
    await tester.pumpAndSettle();

    access.current = pluginAccess(manage: AccessExtent.none);
    await tester.pumpAndSettle();

    expect(find.byKey(PluginListScreen.addKey), findsNothing);
    expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
  });

  group('accessibility audit', () {
    /// The screen with Add offered. [seed] scripts the fake before the first
    /// read goes out.
    Future<void> Function(WidgetTester, ThemeData) screen({
      void Function()? seed,
      bool settle = true,
    }) => (tester, theme) {
      (seed ?? () => remote.listing(everyState))();
      return pumpScreen(tester, theme: theme, onAdd: (_) {}, settle: settle);
    };

    auditScreen(
      'loading',
      pump: screen(
        seed: () =>
            remote.onFetchPage = (_, {required includeUninstalled}) =>
                Completer<PaginatedResult<InstalledPlugin>>().future,
        settle: false,
      ),
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(PluginListScreen.loadingKey), findsOneWidget);
      },
    );

    auditScreen(
      'empty',
      pump: screen(seed: () => remote.listing(const [])),
      arrange: (tester) async {
        expect(find.byKey(PluginListScreen.emptyKey), findsOneWidget);
      },
    );

    auditScreen(
      'failed, with retry',
      pump: screen(
        seed: () =>
            remote.onFetchPage = (_, {required includeUninstalled}) =>
                Future.error(unreachable()),
      ),
      arrange: (tester) async {
        expect(find.byKey(PluginListScreen.errorKey), findsOneWidget);
      },
    );

    auditScreen(
      'access denied',
      pump: screen(
        seed: () =>
            remote.onFetchPage = (_, {required includeUninstalled}) =>
                Future.error(forbidden()),
      ),
      arrange: (tester) async {
        expect(find.byKey(PluginListScreen.deniedKey), findsOneWidget);
      },
    );

    // Every state line, in a view tall enough to hold the rows whole (#50).
    auditScreen(
      'ready, every state line',
      pump: screen(),
      arrange: (tester) async {
        await tester.tap(find.byKey(PluginListScreen.uninstalledFilterKey));
        await tester.pumpAndSettle();
        await useWholePage(tester);
        for (final each in everyState) {
          expect(row(each.slug), findsOneWidget, reason: each.slug);
        }
        expectWholePage(tester);
      },
    );
  });
}
