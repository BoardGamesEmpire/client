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
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart';

void main() {
  late FakePluginRemote remote;
  late FakeCallerAccessRepository access;

  /// The plugin as the server has it, which a test's writes change.
  late InstalledPlugin server;

  setUp(() {
    server = plugin('bgg', enabled: false);
    remote = FakePluginRemote()
      ..onFetchOne = ((_) async => server)
      ..onSetEnabled = (_, {required enabled}) async {
        server = plugin('bgg', enabled: enabled);
      };
    access = FakeCallerAccessRepository(pluginAccess());
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginDetailScreen(remote: remote, access: access, slug: 'bgg'),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  final switchButton = find.byKey(PluginDetailScreen.switchKey);
  final outcome = find.byKey(PluginDetailScreen.outcomeKey);

  Finder banner(String text) =>
      find.descendant(of: outcome, matching: find.textContaining(text));

  FocusNode headingNodeOf(WidgetTester tester) => Focus.of(
    tester.element(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('BoardGameGeek'),
      ),
    ),
    createDependency: false,
  );

  FocusNode buttonNode(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).focusNode!;

  Future<void> focusSwitch(WidgetTester tester) async {
    await tester.ensureVisible(switchButton);
    buttonNode(tester, switchButton).requestFocus();
    await tester.pumpAndSettle();
  }

  /// Presses the switch, and answers the dialog when [confirm] is given.
  Future<void> pressSwitch(WidgetTester tester, {String? confirm}) async {
    await tester.ensureVisible(switchButton);
    await tester.pumpAndSettle();
    await tester.tap(switchButton);
    await tester.pumpAndSettle();
    if (confirm == null) return;
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, confirm),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('says what the plugin is, its version and its checksum', (
    tester,
  ) async {
    await pumpScreen(tester);

    headingNode(tester, 'BoardGameGeek', level: 2);
    expect(find.text('Game data from BoardGameGeek'), findsOneWidget);
    expect(find.text('Version 1.2.0'), findsOneWidget);
    expect(find.text('Downloaded from plugins.example.com'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, 'abc123'), findsOneWidget);
    expect(remote.calls, ['fetchOne(bgg)']);
  });

  for (final (name, provenance, line) in [
    (
      'a registry',
      const PluginProvenance(
        sha256: 'abc',
        url: 'https://cdn.example.com/bgg.tgz',
        registrySlug: 'official',
      ),
      'From official',
    ),
    ('an upload', const PluginProvenance(sha256: 'abc'), 'Uploaded'),
    (
      'a link with no host',
      const PluginProvenance(sha256: 'abc', url: 'bgg.tgz'),
      'Downloaded from bgg.tgz',
    ),
  ]) {
    testWidgets('says it came from $name', (tester) async {
      server = plugin('bgg', provenance: provenance);

      await pumpScreen(tester);

      expect(find.text(line), findsOneWidget);
    });
  }

  testWidgets('a switched-on server plugin has nothing more to say', (
    tester,
  ) async {
    server = plugin('bgg');

    await pumpScreen(tester);

    expect(find.text('Switched on'), findsOneWidget);
    expect(find.textContaining('Restart required'), findsNothing);
    expect(find.textContaining('needs settings'), findsNothing);
    expect(find.textContaining('review this plugin'), findsNothing);
    expect(find.textContaining('waiting for approval'), findsNothing);
    expect(find.textContaining('Each household'), findsNothing);
    expect(find.text('What it adds'), findsNothing);
  });

  testWidgets('says what waits on the server, and what the app cannot do yet', (
    tester,
  ) async {
    server = plugin(
      'bgg',
      scope: PluginScope.household,
      state: PluginUnitState.reviewPending,
      needsServerSettings: true,
      pendingVersion: '1.3.0',
      restartRequired: true,
      roles: [PluginProcessRole.api],
    );

    await pumpScreen(tester);

    const settings =
        "This plugin needs settings before it can run. The app can't change a "
        "plugin's settings yet.";
    const review =
        "A server admin needs to review this plugin's permissions again. The "
        "app can't do that yet.";
    const pending =
        "Version 1.3.0 is waiting for approval. The app can't approve updates "
        'yet.';
    for (final line in [
      'Waiting for a review',
      "Restart required: the server's API process",
      settings,
      review,
      pending,
      'Each household also switches this plugin on for itself.',
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
  });

  testWidgets('a household plugin that is off says nothing about households', (
    tester,
  ) async {
    server = plugin('bgg', scope: PluginScope.household, enabled: false);

    await pumpScreen(tester);

    expect(find.textContaining('Each household'), findsNothing);
  });

  testWidgets('lists what the plugin adds', (tester) async {
    server = plugin(
      'bgg',
      features: [
        const PluginFeature(
          name: 'search',
          displayName: 'Game search',
          description: 'Finds games on BoardGameGeek',
        ),
      ],
    );

    await pumpScreen(tester);

    headingNode(tester, 'What it adds', level: 2);
    expect(find.text('Game search'), findsOneWidget);
    expect(find.text('Finds games on BoardGameGeek'), findsOneWidget);
  });

  testWidgets('offers no switch without manage on every plugin', (
    tester,
  ) async {
    access.current = pluginAccess(manage: AccessExtent.some);

    await pumpScreen(tester);

    expect(switchButton, findsNothing);
    expect(find.text('Server switch'), findsNothing);
  });

  testWidgets('switches on without asking first', (tester) async {
    await pumpScreen(tester);
    const installedOff = 'BoardGameGeek is installed and switched off.';
    expect(find.text(installedOff), findsOneWidget);

    await pressSwitch(tester);

    expect(find.text(installedOff), findsNothing);

    expect(find.byType(AlertDialog), findsNothing);
    expect(remote.calls, [
      'fetchOne(bgg)',
      'setEnabled(bgg, true)',
      'fetchOne(bgg)',
    ]);
    expect(banner('BoardGameGeek is switched on.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Switch off'), findsOneWidget);
  });

  testWidgets('asks before switching off, and switches off once confirmed, '
      'saying what needs a restart', (tester) async {
    server = plugin('bgg');
    remote.onSetEnabled = (_, {required enabled}) async {
      server = plugin(
        'bgg',
        enabled: false,
        restartRequired: true,
        roles: [PluginProcessRole.coordinator],
      );
    };
    await pumpScreen(tester);

    await pressSwitch(tester);
    expect(find.text('Switch off BoardGameGeek?'), findsOneWidget);
    expect(
      find.text(
        'It stops for every household and user on this server. Their choices '
        'are kept.',
      ),
      findsOneWidget,
    );
    expect(remote.calls, ['fetchOne(bgg)']);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Switch off'),
      ),
    );
    await tester.pumpAndSettle();

    expect(remote.calls, contains('setEnabled(bgg, false)'));
    expect(banner('BoardGameGeek is switched off.'), findsOneWidget);
    expect(
      banner("Restart required: the server's coordinator process"),
      findsOneWidget,
    );
  });

  testWidgets('switches nothing off when the dialog is cancelled', (
    tester,
  ) async {
    server = plugin('bgg');
    await pumpScreen(tester);

    await pressSwitch(tester, confirm: 'Cancel');

    expect(remote.calls, ['fetchOne(bgg)']);
    expect(outcome, findsNothing);
  });

  testWidgets('a lost answer reads again and says what the server now says', (
    tester,
  ) async {
    remote.onSetEnabled = (_, {required enabled}) async {
      server = plugin('bgg');
      throw unreachable();
    };
    await pumpScreen(tester);

    await pressSwitch(tester);

    expect(banner('BoardGameGeek is switched on.'), findsOneWidget);
  });

  for (final (enabled, message) in [
    (false, "We couldn't switch BoardGameGeek on. It's still switched off."),
    (true, "We couldn't switch BoardGameGeek off. It's still switched on."),
  ]) {
    testWidgets('a switch that left it ${enabled ? 'on' : 'off'} says it '
        'failed, as a warning', (tester) async {
      server = plugin('bgg', enabled: enabled);
      remote.onSetEnabled = (_, {required enabled}) async =>
          throw unreachable();
      await pumpScreen(tester);

      await pressSwitch(tester, confirm: enabled ? 'Switch off' : null);

      expect(banner(message), findsOneWidget);
      expect(
        tester
            .widget<BgeInlineBanner>(
              find.descendant(
                of: outcome,
                matching: find.byType(BgeInlineBanner),
              ),
            )
            .tone,
        BgeBannerTone.warning,
      );
    });
  }

  testWidgets('a refused switch says so and asks access again', (tester) async {
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();
    await pumpScreen(tester);

    await pressSwitch(tester);

    expect(banner("Your role can't change plugins."), findsOneWidget);
    expect(access.refreshCount, 1);
  });

  // The refusal changed nothing, so its banner doesn't read as if a restart
  // would finish the job. The status section still says one is due.
  testWidgets('a refused switch says nothing in its banner of a restart that '
      'was due already', (tester) async {
    server = plugin(
      'bgg',
      enabled: false,
      restartRequired: true,
      roles: [PluginProcessRole.api],
    );
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();
    await pumpScreen(tester);

    await pressSwitch(tester);

    expect(banner("Your role can't change plugins."), findsOneWidget);
    expect(banner('Restart required'), findsNothing);
    expect(
      find.text("Restart required: the server's API process"),
      findsOneWidget,
    );
  });

  for (final (name, error) in <(String, PluginRemoteException)>[
    ('404', const PluginNotFoundException('gone', statusCode: 404)),
    ('410', const PluginUninstalledException('gone', statusCode: 410)),
  ]) {
    testWidgets('a plugin answered $name is no longer installed', (
      tester,
    ) async {
      remote.onFetchOne = (_) async => throw error;

      await pumpScreen(tester);

      expect(find.byKey(PluginDetailScreen.goneKey), findsOneWidget);
      expect(find.text('This plugin is no longer installed'), findsOneWidget);
    });
  }

  testWidgets('a failed read is tried again', (tester) async {
    remote.onFetchOne = (_) async => throw unreachable();
    await pumpScreen(tester);
    expect(find.byKey(PluginDetailScreen.errorKey), findsOneWidget);

    remote.onFetchOne = (_) async => server;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(switchButton, findsOneWidget);
  });

  testWidgets('reads again when it comes back into view', (tester) async {
    await pumpScreen(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final pushed = navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('elsewhere')),
      ),
    );
    await tester.pumpAndSettle();

    server = plugin('bgg');
    navigator.pop();
    await pushed;
    await tester.pumpAndSettle();

    expect(find.text('Switched on'), findsOneWidget);
  });

  testWidgets('focus stays on the button through a switch', (tester) async {
    final write = Completer<void>();
    remote.onSetEnabled = (_, {required enabled}) => write.future;
    await pumpScreen(tester);
    await focusSwitch(tester);
    final node = FocusManager.instance.primaryFocus;

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text('Switching on…'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, node);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    server = plugin('bgg');
    write.complete();
    await tester.pumpAndSettle();

    expect(find.widgetWithText(OutlinedButton, 'Switch off'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, node);
    expect(
      remote.calls.where((call) => call.startsWith('setEnabled')),
      hasLength(1),
    );
  });

  testWidgets('focus on a switch that access takes goes to the refusal', (
    tester,
  ) async {
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();
    await pumpScreen(tester);
    await focusSwitch(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    access.current = pluginAccess(manage: AccessExtent.none);
    await tester.pumpAndSettle();

    expect(switchButton, findsNothing);
    expect(
      FocusManager.instance.primaryFocus,
      buttonNode(tester, find.widgetWithText(TextButton, 'Dismiss')),
    );
  });

  testWidgets(
    'focus on a switch that access takes, with no banner, goes to the '
    'heading',
    (
      tester,
    ) async {
      await pumpScreen(tester);
      await focusSwitch(tester);

      access.current = pluginAccess(manage: AccessExtent.none);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
    },
  );

  testWidgets('focus on a switch answered 404 goes to the heading', (
    tester,
  ) async {
    remote.onSetEnabled = (_, {required enabled}) async =>
        throw const PluginNotFoundException('gone', statusCode: 404);
    await pumpScreen(tester);
    await focusSwitch(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byKey(PluginDetailScreen.goneKey), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Plugins'),
          ),
        ),
        createDependency: false,
      ),
    );
  });

  testWidgets('dismissing the banner gives focus back to the switch', (
    tester,
  ) async {
    await pumpScreen(tester);
    await pressSwitch(tester);
    final dismiss = find.widgetWithText(TextButton, 'Dismiss');
    buttonNode(tester, dismiss).requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(outcome, findsNothing);
    expect(
      FocusManager.instance.primaryFocus,
      buttonNode(tester, switchButton),
    );
  });

  testWidgets('offline, the switch is disabled and says why', (tester) async {
    final offline = ValueNotifier(true);
    addTearDown(offline.dispose);

    await pumpScreen(tester, offline: offline);

    expect(tester.widget<ButtonStyleButton>(switchButton).enabled, isFalse);
    expect(find.text(onlineOnlyCopy), findsOneWidget);
  });

  testWidgets('an answer that lands after the page closes changes nothing', (
    tester,
  ) async {
    final write = Completer<void>();
    remote.onSetEnabled = (_, {required enabled}) => write.future;
    await pumpScreen(tester);
    await tester.ensureVisible(switchButton);
    await tester.tap(switchButton);
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    write.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(remote.calls, ['fetchOne(bgg)', 'setEnabled(bgg, true)']);
  });

  group('accessibility audit', () {
    /// Every section there is, for a switched-on plugin.
    InstalledPlugin everything() => plugin(
      'bgg',
      scope: PluginScope.household,
      state: PluginUnitState.reviewPending,
      needsServerSettings: true,
      pendingVersion: '1.3.0',
      restartRequired: true,
      roles: [PluginProcessRole.api, PluginProcessRole.coordinator],
      features: [
        const PluginFeature(
          name: 'search',
          displayName: 'Game search',
          description: 'Finds games on BoardGameGeek',
        ),
      ],
      provenance: const PluginProvenance(
        sha256:
            'a3f5c2b1d4e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2',
        url: 'https://plugins.example.com/bgg.tgz',
      ),
    );

    /// The screen of [server]. [seed] scripts the fake before the first read
    /// goes out, and [offline] holds the connection down through a notifier of
    /// the cell's own, which goes with it.
    Future<void> Function(WidgetTester, ThemeData) screen({
      void Function()? seed,
      bool offline = false,
      bool settle = true,
    }) => (tester, theme) {
      (seed ?? () => server = everything())();
      final notifier = offline ? ValueNotifier(true) : null;
      if (notifier != null) addTearDown(notifier.dispose);
      return pumpScreen(
        tester,
        theme: theme,
        offline: notifier,
        settle: settle,
      );
    };

    auditScreen(
      'loading',
      pump: screen(
        seed: () =>
            remote.onFetchOne = (_) => Completer<InstalledPlugin>().future,
        settle: false,
      ),
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(PluginDetailScreen.loadingKey), findsOneWidget);
      },
    );

    for (final (name, error, key) in <(String, PluginRemoteException, Key)>[
      ('failed, with retry', unreachable(), PluginDetailScreen.errorKey),
      ('access denied', forbidden(), PluginDetailScreen.deniedKey),
      (
        'no longer installed',
        const PluginNotFoundException('gone', statusCode: 404),
        PluginDetailScreen.goneKey,
      ),
    ]) {
      auditScreen(
        name,
        pump: screen(
          seed: () => remote.onFetchOne = (_) => Future.error(error),
        ),
        arrange: (tester) async => expect(find.byKey(key), findsOneWidget),
      );
    }

    auditScreen(
      'every section, whole',
      pump: screen(),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(switchButton, findsOneWidget);
        expect(find.text('Game search'), findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'offline',
      pump: screen(offline: true),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(find.text(onlineOnlyCopy), findsOneWidget);
      },
    );

    auditScreen(
      'a switch on its way',
      pump: screen(
        seed: () {
          remote.onSetEnabled = (_, {required enabled}) =>
              Completer<void>().future;
        },
      ),
      settle: false,
      arrange: (tester) async {
        await useWholePage(tester);
        await tester.tap(switchButton);
        await tester.pump();
        expect(find.text('Switching on…'), findsOneWidget);
      },
    );

    auditScreen(
      'the switched-off banner, with its restart line',
      pump: screen(
        seed: () {
          server = plugin('bgg');
          remote.onSetEnabled = (_, {required enabled}) async {
            server = plugin(
              'bgg',
              enabled: false,
              restartRequired: true,
              roles: [PluginProcessRole.api],
            );
          };
        },
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        await pressSwitch(tester, confirm: 'Switch off');
        expect(outcome, findsOneWidget);
      },
    );

    auditScreen(
      'the switch-off dialog',
      pump: screen(seed: () => server = plugin('bgg')),
      arrange: (tester) async {
        // Below the fold at 320dp × 2.0, where the page builds it only once
        // scrolled to.
        await tester.scrollUntilVisible(
          switchButton,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await pressSwitch(tester);
        expect(find.byType(AlertDialog), findsOneWidget);
      },
    );
  });
}
