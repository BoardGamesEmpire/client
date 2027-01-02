import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart';
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';
import '../support/plugin_settings.dart';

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

  /// The plugins whose settings were opened, by slug and name.
  final opened = <(String, String)>[];

  Future<void> pumpScreen(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    PluginUnitRemoteDataSource? units,
    bool settle = true,
  }) async {
    // For a test that then makes the view taller, which the binding would
    // leave to the next one.
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginDetailScreen(
          remote: remote,
          access: access,
          slug: 'bgg',
          units: units,
          onOpenSettings: units == null
              ? null
              : (_, slug, name) => opened.add((slug, name)),
        ),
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

    const settings = 'This plugin needs settings before it can run.';
    const pending =
        "Version 1.3.0 is waiting for approval. The app can't approve updates "
        'yet.';
    for (final line in [
      'Waiting for a review',
      "Restart required: the server's API process",
      settings,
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

  group('the Settings row', () {
    late FakePluginUnitRemote units;
    final row = find.byKey(PluginDetailScreen.settingsKey);

    Iterable<String> settingsReads() =>
        units.calls.where((call) => call.startsWith('fetchSettings'));

    setUp(() {
      server = plugin('bgg');
      units = FakePluginUnitRemote()..onFetch = (() async => pluginSettings());
      ConsentServer([]).attach(units);
      opened.clear();
    });

    testWidgets('opens the settings, with the name for their page', (
      tester,
    ) async {
      await pumpScreen(tester, units: units);

      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);

      expect(opened, [('bgg', 'BoardGameGeek')]);
    });

    testWidgets('a plugin with no settings offers no Settings row', (
      tester,
    ) async {
      units.onFetch = () async => null;

      await pumpScreen(tester, units: units);

      expect(settingsReads(), ['fetchSettings(bgg)']);
      expect(row, findsNothing);
    });

    testWidgets('a read that failed still offers it', (tester) async {
      units.onFetch = () async => throw const PluginTransientException('down');

      await pumpScreen(tester, units: units);

      expect(row, findsOneWidget);
    });

    for (final (name, next, offered) in [
      ('the same plugin', plugin('bgg'), findsNothing),
      (
        'another version',
        plugin('bgg').copyWith(
          version: '99.0.0',
          provenance: const PluginProvenance(sha256: 'another'),
        ),
        findsOneWidget,
      ),
    ]) {
      testWidgets('a read that failed after one that found no settings, of '
          '$name', (tester) async {
        units.onFetch = () async => null;
        await pumpScreen(tester, units: units);
        expect(row, findsNothing);

        server = next;
        units.onFetch = () async =>
            throw const PluginTransientException('down');
        tester
            .element(find.byKey(PluginDetailScreen.switchKey))
            .read<PluginDetailBloc>()
            .add(const PluginDetailLoadRequested());
        await tester.pumpAndSettle();

        expect(row, offered);
      });
    }

    testWidgets('the Settings row appears once access is known, when the page '
        'opened before it was', (tester) async {
      access.current = const CallerAccess.unknown();
      await pumpScreen(tester, units: units);
      expect(row, findsNothing);
      expect(settingsReads(), isEmpty);

      access.current = pluginAccess();
      await tester.pumpAndSettle();

      expect(row, findsOneWidget);
      expect(settingsReads(), ['fetchSettings(bgg)']);
    });

    testWidgets('a caller who only reads plugins has no row, and no read', (
      tester,
    ) async {
      access.current = pluginAccess(manage: AccessExtent.none);

      await pumpScreen(tester, units: units);

      expect(row, findsNothing);
      expect(settingsReads(), isEmpty);
    });

    testWidgets('a plugin switched on without its settings says so above the '
        'Settings row', (tester) async {
      server = plugin(
        'bgg',
        state: PluginUnitState.needsConfiguration,
        needsServerSettings: true,
      );

      await pumpScreen(tester, units: units);

      final note = find.text(
        'This plugin needs settings before it can run.',
      );
      expect(note, findsOneWidget);
      expect(tester.getTopLeft(note).dy, lessThan(tester.getTopLeft(row).dy));
    });

    testWidgets('focus on the row moves on when access takes it away', (
      tester,
    ) async {
      await pumpScreen(tester, units: units);
      Focus.of(
        tester.element(
          find.descendant(of: row, matching: find.text('Settings')),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();

      access.current = pluginAccess(manage: AccessExtent.none);
      await tester.pumpAndSettle();

      expect(row, findsNothing);
      expect(headingNodeOf(tester).hasPrimaryFocus, isTrue);
    });

    auditScreen(
      'the page with a Settings row',
      pump: (tester, theme) => pumpScreen(tester, theme: theme, units: units),
      arrange: useWholePage,
    );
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
    // One under the switch, and one under the choice of execution mode.
    expect(find.text(onlineOnlyCopy), findsNWidgets(2));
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

  group('how it runs (#1267)', () {
    const separate = PluginExecutionMode.separateProcess;
    const inside = PluginExecutionMode.inProcess;
    const ownProcess = 'Runs in its own process';
    const inServer = 'Runs inside the server';
    const otherWay = 'The author asked for the other way.';
    const adminChose = 'A server admin chose this.';
    const serverChoice = "Execution mode: Server's choice";

    /// The plugin with [mode] chosen, as the server would answer it.
    InstalledPlugin chosen(PluginExecutionMode? mode) =>
        plugin('bgg', overrideMode: mode, effectiveMode: mode ?? separate);

    setUp(() {
      server = chosen(null);
      remote.onSetExecutionMode = (_, mode) async => server = chosen(mode);
    });

    final modeButton = find.byKey(PluginDetailScreen.modeKey);
    Finder item(PluginExecutionMode? mode) =>
        find.byKey(PluginDetailScreen.modeItemKey(mode));

    Future<void> openMenu(WidgetTester tester) async {
      await tester.ensureVisible(modeButton);
      await tester.pumpAndSettle();
      await tester.tap(modeButton);
      await tester.pumpAndSettle();
    }

    /// Picks [mode] from the menu, and answers the dialog when [confirm] is
    /// given.
    Future<void> pick(
      WidgetTester tester,
      PluginExecutionMode? mode, {
      String? confirm,
    }) async {
      await openMenu(tester);
      await tester.tap(item(mode));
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

    BgeBannerTone tone(WidgetTester tester) => tester
        .widget<BgeInlineBanner>(
          find.descendant(of: outcome, matching: find.byType(BgeInlineBanner)),
        )
        .tone;

    for (final (name, effective, override, requested, lines) in [
      ('its own process', separate, null, null, [ownProcess]),
      ('inside the server', inside, null, null, [inServer]),
      ('as the author asked', separate, null, separate, [ownProcess]),
      (
        'its own process though the author asked otherwise',
        separate,
        null,
        inside,
        [ownProcess, otherWay],
      ),
      (
        'inside the server by an admin, against the author',
        inside,
        inside,
        separate,
        [inServer, otherWay, adminChose],
      ),
      (
        'its own process by an admin',
        separate,
        separate,
        null,
        [ownProcess, adminChose],
      ),
      (
        'a way this app does not know',
        PluginExecutionMode.unknown,
        null,
        inside,
        ["The app doesn't know how this plugin runs."],
      ),
    ]) {
      testWidgets('says it runs in $name', (tester) async {
        server = plugin(
          'bgg',
          effectiveMode: effective,
          overrideMode: override,
          requestedMode: requested,
        );

        await pumpScreen(tester);
        await useWholePage(tester);

        headingNode(tester, 'How it runs', level: 2);
        for (final line in [
          ownProcess,
          inServer,
          otherWay,
          adminChose,
          "The app doesn't know how this plugin runs.",
        ]) {
          expect(
            find.text(line),
            lines.contains(line) ? findsOneWidget : findsNothing,
            reason: line,
          );
        }
      });
    }

    testWidgets('names a choice this app does not know as another way, and '
        'can clear it', (tester) async {
      server = plugin('bgg', overrideMode: PluginExecutionMode.unknown);
      await pumpScreen(tester);
      await tester.ensureVisible(modeButton);

      expect(find.text('Execution mode: Another way'), findsOneWidget);

      await pick(tester, null);

      expect(remote.calls, contains('setExecutionMode(bgg, null)'));
      expect(find.text(serverChoice), findsOneWidget);
    });

    testWidgets('offers no choice without manage on every plugin', (
      tester,
    ) async {
      access.current = pluginAccess(manage: AccessExtent.some);

      await pumpScreen(tester);
      await useWholePage(tester);

      expect(find.text(ownProcess), findsOneWidget);
      expect(modeButton, findsNothing);
    });

    testWidgets('offers the three choices', (tester) async {
      await pumpScreen(tester);

      await openMenu(tester);

      for (final (mode, words) in [
        (null, "Server's choice"),
        (separate, 'Run in its own process'),
        (inside, 'Run inside the server'),
      ]) {
        expect(
          find.descendant(of: item(mode), matching: find.text(words)),
          findsOneWidget,
        );
      }
    });

    testWidgets('asks before moving a plugin inside the server, and writes '
        'once confirmed', (tester) async {
      await pumpScreen(tester);

      await pick(tester, inside);
      expect(
        find.text('Run BoardGameGeek inside the server?'),
        findsOneWidget,
      );
      expect(
        find.text(
          "It will share the server's process, its environment and its "
          'network.',
        ),
        findsOneWidget,
      );
      expect(remote.calls, ['fetchOne(bgg)']);

      await tester.tap(
        find.widgetWithText(TextButton, 'Run inside the server'),
      );
      await tester.pumpAndSettle();

      expect(remote.calls, contains('setExecutionMode(bgg, inProcess)'));
      expect(
        banner('BoardGameGeek is set to run inside the server.'),
        findsOneWidget,
      );
      expect(tone(tester), BgeBannerTone.success);
      expect(
        find.text('Execution mode: Run inside the server'),
        findsOneWidget,
      );
      expect(find.text(inServer), findsOneWidget);
    });

    for (final answer in ['Cancel', 'Run inside the server']) {
      testWidgets('answering the dialog with $answer leaves focus on the '
          'menu', (tester) async {
        await pumpScreen(tester);
        await tester.ensureVisible(modeButton);
        final node = buttonNode(tester, modeButton)..requestFocus();
        await tester.pumpAndSettle();

        await pick(tester, inside, confirm: answer);

        expect(FocusManager.instance.primaryFocus, node);
      });
    }

    testWidgets('writes nothing when the dialog is cancelled', (tester) async {
      await pumpScreen(tester);

      await pick(tester, inside, confirm: 'Cancel');

      expect(remote.calls, ['fetchOne(bgg)']);
      expect(find.text(serverChoice), findsOneWidget);
      expect(outcome, findsNothing);
    });

    testWidgets('asks nothing before a choice that leaves it in its own '
        'process', (tester) async {
      await pumpScreen(tester);

      await pick(tester, separate);

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        banner('BoardGameGeek is set to run in its own process.'),
        findsOneWidget,
      );
    });

    testWidgets('asks nothing of a plugin that runs inside the server '
        'already', (tester) async {
      server = plugin('bgg', effectiveMode: inside);
      await pumpScreen(tester);

      await pick(tester, inside);

      expect(find.byType(AlertDialog), findsNothing);
      expect(remote.calls, contains('setExecutionMode(bgg, inProcess)'));
    });

    testWidgets('says the server chooses again once a choice is cleared', (
      tester,
    ) async {
      server = chosen(inside);
      await pumpScreen(tester);

      await pick(tester, null);

      expect(
        banner('The server now chooses how BoardGameGeek runs.'),
        findsOneWidget,
      );
      expect(find.text(serverChoice), findsOneWidget);
    });

    testWidgets('a choice that needs a restart says of which process', (
      tester,
    ) async {
      remote.onSetExecutionMode = (_, mode) async {
        server = plugin(
          'bgg',
          overrideMode: mode,
          restartRequired: true,
          roles: [PluginProcessRole.coordinator],
        );
      };
      await pumpScreen(tester);

      await pick(tester, separate);
      await useWholePage(tester);

      const restart = "Restart required: the server's coordinator process";
      expect(find.text(restart), findsOneWidget);
      expect(banner(restart), findsOneWidget);
    });

    testWidgets('a kind of plugin that cannot run that way says so, and the '
        'menu stays as it was', (tester) async {
      server = plugin('bgg', effectiveMode: inside);
      remote.onSetExecutionMode = (_, _) async =>
          throw const PluginRefusedException(
            PluginRefusal(code: PluginRefusalCode.executionModeUnsupported),
          );
      await pumpScreen(tester);

      await pick(tester, separate);

      expect(
        banner("Plugins of this kind can't run in their own process."),
        findsOneWidget,
      );
      expect(tone(tester), BgeBannerTone.error);
      expect(find.text(serverChoice), findsOneWidget);
    });

    testWidgets('a lost answer reads again and says what the server now '
        'says', (tester) async {
      remote.onSetExecutionMode = (_, mode) async {
        server = chosen(mode);
        throw unreachable();
      };
      await pumpScreen(tester);

      await pick(tester, separate);

      expect(
        banner('BoardGameGeek is set to run in its own process.'),
        findsOneWidget,
      );
    });

    for (final (override, asked, message) in [
      (
        null,
        separate,
        "We couldn't change how BoardGameGeek runs. It's set to the "
            "server's choice.",
      ),
      (
        separate,
        null,
        "We couldn't change how BoardGameGeek runs. It's set to run in its "
            'own process.',
      ),
      (
        inside,
        null,
        "We couldn't change how BoardGameGeek runs. It's set to run inside "
            'the server.',
      ),
    ]) {
      testWidgets('a choice that left it at $override says it failed, as a '
          'warning', (tester) async {
        server = chosen(override);
        remote.onSetExecutionMode = (_, _) async => throw unreachable();
        await pumpScreen(tester);

        await pick(tester, asked);

        expect(banner(message), findsOneWidget);
        expect(tone(tester), BgeBannerTone.warning);
      });
    }

    testWidgets('a refused choice says so, asks access again and leaves the '
        'menu as it was', (tester) async {
      remote.onSetExecutionMode = (_, _) async => throw forbidden();
      await pumpScreen(tester);

      await pick(tester, separate);

      expect(banner("Your role can't change plugins."), findsOneWidget);
      expect(access.refreshCount, 1);
      expect(find.text(serverChoice), findsOneWidget);
    });

    for (final (name, error) in <(String, PluginRemoteException)>[
      ('404', const PluginNotFoundException('gone', statusCode: 404)),
      ('410', const PluginUninstalledException('gone', statusCode: 410)),
    ]) {
      testWidgets('a choice answered $name shows the plugin is no longer '
          'installed', (tester) async {
        remote.onSetExecutionMode = (_, _) async => throw error;
        await pumpScreen(tester);

        await pick(tester, separate);

        expect(find.byKey(PluginDetailScreen.goneKey), findsOneWidget);
      });
    }

    testWidgets('while a choice is on its way the menu says so and keeps '
        'focus, shows the mode last read, and the switch waits', (
      tester,
    ) async {
      final write = Completer<void>();
      remote.onSetExecutionMode = (_, _) => write.future;
      await pumpScreen(tester);
      await tester.ensureVisible(modeButton);
      final node = buttonNode(tester, modeButton)..requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Changing how it runs…'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, node);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byType(MenuItemButton), findsNothing);

      server = chosen(separate);
      write.complete();
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, node);
      expect(
        remote.calls.where((call) => call.startsWith('setExecutionMode')),
        ['setExecutionMode(bgg, separateProcess)'],
      );
    });

    testWidgets('a choice on its way leaves the switch named for what it '
        'does, and unavailable', (tester) async {
      final write = Completer<void>();
      remote.onSetExecutionMode = (_, _) => write.future;
      await pumpScreen(tester);
      await useWholePage(tester);

      await tester.tap(modeButton);
      await tester.pumpAndSettle();
      await tester.tap(item(separate));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Switching off…'), findsNothing);
      expect(tester.widget<ButtonStyleButton>(switchButton).enabled, isFalse);
      expect(find.text('Changing how it runs…'), findsOneWidget);

      server = chosen(separate);
      write.complete();
      await tester.pumpAndSettle();

      expect(tester.widget<ButtonStyleButton>(switchButton).enabled, isTrue);
      expect(
        find.text('Execution mode: Run in its own process'),
        findsOneWidget,
      );
    });

    testWidgets('a switch on its way leaves the menu showing the mode, and '
        'unavailable', (tester) async {
      final write = Completer<void>();
      remote.onSetEnabled = (_, {required enabled}) => write.future;
      server = plugin('bgg', enabled: false);
      await pumpScreen(tester);
      await useWholePage(tester);

      await tester.tap(switchButton);
      await tester.pump();

      expect(find.text('Switching on…'), findsOneWidget);
      expect(find.text(serverChoice), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(modeButton).enabled, isFalse);

      server = plugin('bgg');
      write.complete();
      await tester.pumpAndSettle();

      expect(tester.widget<ButtonStyleButton>(modeButton).enabled, isTrue);
    });

    testWidgets('offline, the menu is disabled and says why', (tester) async {
      final offline = ValueNotifier(true);
      addTearDown(offline.dispose);

      await pumpScreen(tester, offline: offline);
      await useWholePage(tester);

      expect(tester.widget<ButtonStyleButton>(modeButton).enabled, isFalse);
      // One under each of the two controls' sections.
      expect(find.text(onlineOnlyCopy), findsNWidgets(2));
    });

    for (final (name, error) in <(String, PluginRemoteException)>[
      (
        'a kind that cannot run that way',
        const PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.executionModeUnsupported),
        ),
      ),
      ('a refusal of the role', forbidden()),
    ]) {
      testWidgets('$name says nothing of a restart that was due already', (
        tester,
      ) async {
        server = plugin(
          'bgg',
          effectiveMode: inside,
          restartRequired: true,
          roles: [PluginProcessRole.coordinator],
        );
        remote.onSetExecutionMode = (_, _) async => throw error;
        await pumpScreen(tester);

        await pick(tester, separate);

        expect(outcome, findsOneWidget);
        expect(banner('Restart required'), findsNothing);
      });
    }

    /// Where keyboard focus is kept for [node]: on it, or parked for it
    /// while it can't take focus.
    void expectPlace(FocusNode node) =>
        expect(BgeFocusPark.hasFocusOf(node), isTrue);

    for (final withBanner in [false, true]) {
      testWidgets('focus on the menu stays there while the switch writes, '
          '${withBanner ? 'with' : 'without'} a banner to hand it to', (
        tester,
      ) async {
        server = plugin('bgg', enabled: false);
        final write = Completer<void>();
        remote
          ..onSetExecutionMode = (_, mode) async {
            server = plugin('bgg', enabled: false, overrideMode: mode);
          }
          ..onSetEnabled = (_, {required enabled}) => write.future;
        await pumpScreen(tester);
        await useWholePage(tester);
        if (withBanner) await pick(tester, separate);
        expect(outcome, withBanner ? findsOneWidget : findsNothing);
        final node = buttonNode(tester, modeButton)..requestFocus();
        await tester.pumpAndSettle();

        await tester.tap(switchButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Switching on…'), findsOneWidget);
        expectPlace(node);

        server = plugin('bgg');
        write.complete();
        await tester.pumpAndSettle();

        expect(FocusManager.instance.primaryFocus, node);
      });
    }

    /// Picks running in its own process as a screen reader does, which
    /// leaves input focus where it was.
    Future<void> pickWithoutFocus(WidgetTester tester) async {
      tester
          .element(modeButton)
          .read<PluginDetailBloc>()
          .add(const PluginDetailModeRequested(separate));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('focus on the switch stays there while a choice of mode is '
        'written', (tester) async {
      final write = Completer<void>();
      remote.onSetExecutionMode = (_, _) => write.future;
      await pumpScreen(tester);
      await useWholePage(tester);
      await focusSwitch(tester);
      final node = buttonNode(tester, switchButton);

      await pickWithoutFocus(tester);

      expect(find.text('Changing how it runs…'), findsOneWidget);
      expectPlace(node);

      server = chosen(separate);
      write.complete();
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, node);
    });

    testWidgets('focus kept for the switch goes to the heading when the '
        'write finds the plugin gone', (tester) async {
      final write = Completer<void>();
      remote.onSetExecutionMode = (_, _) => write.future;
      await pumpScreen(tester);
      await useWholePage(tester);
      await focusSwitch(tester);

      await pickWithoutFocus(tester);
      write.completeError(
        const PluginNotFoundException('gone', statusCode: 404),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(PluginDetailScreen.goneKey), findsOneWidget);
      // With no plugin, the app bar is titled for the list.
      expect(
        FocusManager.instance.primaryFocus,
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text('Plugins'),
            ),
          ),
        ),
      );
    });

    /// Opens the menu by the keyboard, which puts focus on an item.
    Future<FocusNode> openByKey(WidgetTester tester) async {
      await tester.ensureVisible(modeButton);
      final node = buttonNode(tester, modeButton)..requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(node));
      return node;
    }

    testWidgets('focus in the menu as the connection drops is kept at the '
        'menu button', (tester) async {
      final offline = ValueNotifier(false);
      addTearDown(offline.dispose);
      await pumpScreen(tester, offline: offline);
      await useWholePage(tester);
      final node = await openByKey(tester);

      offline.value = true;
      await tester.pumpAndSettle();

      expect(find.byType(MenuItemButton), findsNothing);
      expectPlace(node);

      offline.value = false;
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, node);
    });

    testWidgets('focus in the menu that access takes goes to the heading', (
      tester,
    ) async {
      await pumpScreen(tester);
      await openByKey(tester);

      access.current = pluginAccess(manage: AccessExtent.none);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
    });

    testWidgets('focus on a menu that access takes goes to the heading', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.ensureVisible(modeButton);
      buttonNode(tester, modeButton).requestFocus();
      await tester.pumpAndSettle();

      access.current = pluginAccess(manage: AccessExtent.none);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, headingNodeOf(tester));
    });
  });

  group('what it asks of the server (#237)', () {
    late FakePluginUnitRemote units;
    late ConsentServer consent;

    final accept = find.byKey(const Key('plugin_consent.accept'));
    final choice = find.byKey(const Key('plugin_consent.switch.choice'));
    final modeButton = find.byKey(PluginDetailScreen.modeKey);
    final answer = find.byKey(PluginDetailScreen.consentOutcomeKey);

    setUp(() {
      server = plugin('bgg', state: PluginUnitState.reviewPending);
      consent = ConsentServer([
        requested('asked'),
        requested('choice', required: false),
      ])..state = PluginUnitState.reviewPending;
      units = FakePluginUnitRemote()..onFetch = (() async => null);
      consent.attach(units);
    });

    /// The screen, whole: what it asks for is a long page, and a finder skips
    /// what is below the fold.
    Future<void> pumpPage(WidgetTester tester) async {
      await pumpScreen(tester, units: units);
      await useWholePage(tester);
    }

    Iterable<String> consentReads() =>
        units.calls.where((call) => call.startsWith('fetchConsent'));

    Future<void> press(WidgetTester tester, Finder control) async {
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    Finder answered(String text) =>
        find.descendant(of: answer, matching: find.text(text));

    testWidgets('a server review says the plugin can be switched off instead, '
        'above the switch', (tester) async {
      await pumpPage(tester);

      final note = find.textContaining('you can switch the plugin off instead');
      expect(note, findsOneWidget);
      expect(find.text('Decline'), findsNothing);
      expect(
        tester.getTopLeft(note).dy,
        lessThan(tester.getTopLeft(switchButton).dy),
      );
    });

    testWidgets('one that is switched off already does not', (tester) async {
      server = plugin('bgg', enabled: false);

      await pumpPage(tester);

      expect(accept, findsOneWidget);
      expect(find.textContaining('switch the plugin off'), findsNothing);
    });

    testWidgets('accepting says what came of it, reads the plugin again and '
        'hands focus to the banner', (tester) async {
      await pumpPage(tester);
      await tester.ensureVisible(accept);
      buttonNode(tester, accept).requestFocus();
      await tester.pumpAndSettle();
      units.onReview = (answers) async {
        consent.record(answers);
        server = plugin('bgg');
      };
      remote.calls.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(accept, findsNothing);
      expect(answered('“Reason for asked” is allowed.'), findsOneWidget);
      expect(remote.calls, ['fetchOne(bgg)']);
      expect(find.text('Switched on'), findsOneWidget);
      final dismiss = find.descendant(
        of: answer,
        matching: find.byType(TextButton),
      );
      expect(buttonNode(tester, dismiss).hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(answer, findsNothing);
      expect(buttonNode(tester, switchButton).hasPrimaryFocus, isTrue);
    });

    for (final (name, fail, words) in [
      (
        'out of date',
        PluginRefusalCode.consentStale,
        'This plugin changed while you were reading. Check it and choose '
            'again.',
      ),
      (
        'for a permission that became ungrantable',
        PluginRefusalCode.consentUngrantable,
        "A permission can't be allowed here. A server admin or a plugin "
            'update has to fix it.',
      ),
    ]) {
      testWidgets('an answer $name says so', (tester) async {
        units.onToggle = (_) async => throw PluginRefusedException(
          PluginRefusal(code: fail),
          statusCode: 409,
        );
        await pumpPage(tester);

        await press(tester, choice);

        expect(answered(words), findsOneWidget);
      });
    }

    testWidgets('a lost answer that was not recorded says so', (tester) async {
      units.onToggle = (_) async => throw unreachable();
      await pumpPage(tester);

      await press(tester, choice);

      expect(answer, findsOneWidget);
      expect(
        answered(
          "Your answer wasn't saved. This page shows what the server has now.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('an answer the role may not give says so and asks access '
        'again', (tester) async {
      units.onToggle = (_) async => throw forbidden();
      await pumpPage(tester);
      final before = access.refreshCount;

      await press(tester, choice);

      expect(answered("Your role can't change plugins."), findsOneWidget);
      expect(access.refreshCount, before + 1);
    });

    testWidgets('an answer to a plugin that is gone shows that it is', (
      tester,
    ) async {
      const gone = PluginNotFoundException('gone', statusCode: 404);
      units.onToggle = (_) async {
        remote.onFetchOne = (_) async => throw gone;
        throw gone;
      };
      await pumpPage(tester);

      await press(tester, choice);

      expect(find.byKey(PluginDetailScreen.goneKey), findsOneWidget);
    });

    testWidgets('an answer on its way disables the switch and the mode, which '
        'keep focus', (tester) async {
      final sent = Completer<void>();
      units.onToggle = (_) => sent.future;
      await pumpPage(tester);
      await focusSwitch(tester);

      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pump();
      await tester.pump();

      expect(tester.widget<ButtonStyleButton>(switchButton).onPressed, isNull);
      expect(tester.widget<ButtonStyleButton>(modeButton).onPressed, isNull);

      sent.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<ButtonStyleButton>(switchButton).onPressed,
        isNotNull,
      );
      expect(buttonNode(tester, switchButton).hasPrimaryFocus, isTrue);
    });

    testWidgets('a switch on its way disables the answers, and has the '
        'permissions read again once it settles', (tester) async {
      server = plugin('bgg', enabled: false);
      consent
        ..state = PluginUnitState.off
        ..served = false
        ..features = [featureState('sync')];
      final sent = Completer<void>();
      remote.onSetEnabled = (_, {required enabled}) async {
        await sent.future;
        server = plugin('bgg');
        consent
          ..state = PluginUnitState.on
          ..served = true;
      };
      await pumpPage(tester);
      expect(find.text('Off: the plugin is switched off'), findsOneWidget);
      units.calls.clear();

      await tester.ensureVisible(switchButton);
      await tester.pumpAndSettle();
      await tester.tap(switchButton);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<ButtonStyleButton>(accept).onPressed, isNull);
      expect(tester.widget<SwitchListTile>(choice).onChanged, isNull);
      expect(consentReads(), isEmpty);

      sent.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<ButtonStyleButton>(accept).onPressed, isNotNull);
      expect(consentReads(), hasLength(1));
      expect(find.text('On'), findsOneWidget);
    });

    testWidgets('an answer that takes its control hands focus to its own '
        'banner, not the one for the switch', (tester) async {
      await pumpPage(tester);
      await pressSwitch(tester, confirm: 'Switch off');
      await tester.ensureVisible(accept);
      buttonNode(tester, accept).requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(outcome, findsOneWidget);
      final dismiss = find.descendant(
        of: answer,
        matching: find.byType(TextButton),
      );
      expect(buttonNode(tester, dismiss).hasPrimaryFocus, isTrue);
    });

    testWidgets('each banner is dismissed on its own', (tester) async {
      await pumpPage(tester);
      await press(tester, choice);
      await pressSwitch(tester, confirm: 'Switch off');
      expect(outcome, findsOneWidget);
      expect(answer, findsOneWidget);

      await press(
        tester,
        find.descendant(of: outcome, matching: find.text('Dismiss')),
      );

      expect(outcome, findsNothing);
      expect(answer, findsOneWidget);
    });

    testWidgets('permissions that could not be read leave the rest of the '
        'page, and are read again on request', (tester) async {
      server = plugin(
        'bgg',
        features: [
          const PluginFeature(
            name: 'sync',
            displayName: 'Sync',
            description: 'Keeps games up to date',
          ),
        ],
      );
      units.onFetchConsent = () async => throw unreachable();
      await pumpPage(tester);
      final retry = find.byKey(const Key('plugin_consent.retry'));
      expect(switchButton, findsOneWidget);
      expect(find.text('Keeps games up to date'), findsOneWidget);

      consent.attach(units);
      await tester.ensureVisible(retry);
      buttonNode(tester, retry).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(accept, findsOneWidget);
      expect(buttonNode(tester, switchButton).hasPrimaryFocus, isTrue);
    });

    testWidgets('trying a failed page again reads them again too', (
      tester,
    ) async {
      remote.onFetchOne = (_) async => throw unreachable();
      units.onFetchConsent = () async => throw unreachable();
      await pumpPage(tester);

      remote.onFetchOne = (_) async => server;
      consent.attach(units);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(accept, findsOneWidget);
    });

    group('the two reads', () {
      int reads(String route) =>
          units.calls.where((call) => call.startsWith(route)).length;

      /// Runs the page well past every answer, however often it asks.
      Future<void> runOn(WidgetTester tester) async {
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        await useWholePage(tester);
      }

      /// Answers each read after as long as is given, with [fails] or else
      /// what the server holds.
      void answering({
        required int plugin,
        required int permissions,
        PluginRemoteException? pluginFails,
        PluginRemoteException? permissionsFail,
      }) {
        Future<T> after<T>(
          int milliseconds,
          PluginRemoteException? error,
          T Function() answer,
        ) async {
          await Future<void>.delayed(Duration(milliseconds: milliseconds));
          if (error != null) throw error;
          return answer();
        }

        remote.onFetchOne = (_) => after(plugin, pluginFails, () => server);
        units
          ..onFetchConsent = (() =>
              after(permissions, permissionsFail, () => consent.surface))
          ..onFetchFeatures = () =>
              after(permissions, permissionsFail, () => consent.unitFeatures);
      }

      for (final (name, error, key) in <(String, PluginRemoteException, Key)>[
        (
          '404',
          const PluginNotFoundException('gone', statusCode: 404),
          PluginDetailScreen.goneKey,
        ),
        (
          '410',
          const PluginUninstalledException('gone', statusCode: 410),
          PluginDetailScreen.goneKey,
        ),
        ('403', forbidden(), PluginDetailScreen.deniedKey),
        ('no connection', unreachable(), PluginDetailScreen.errorKey),
      ]) {
        for (final (order, plugin, permissions) in [
          ('the plugin first', 50, 60),
          ('both at once', 50, 50),
          ('the permissions first', 60, 50),
        ]) {
          testWidgets('opening on a $name, $order, reads each once', (
            tester,
          ) async {
            answering(
              plugin: plugin,
              permissions: permissions,
              pluginFails: error,
              permissionsFail: error,
            );

            await pumpScreen(tester, units: units, settle: false);
            await runOn(tester);

            expect(find.byKey(key), findsOneWidget);
            expect(remote.calls, hasLength(1));
            expect(reads('fetchConsent'), 1);
            expect(reads('fetchFeatures'), 1);
          });
        }
      }

      for (final (name, error) in <(String, PluginRemoteException)>[
        ('404', const PluginNotFoundException('gone', statusCode: 404)),
        ('403', forbidden()),
      ]) {
        testWidgets('a $name for the permissions alone has the plugin read at '
            'most once more, its settings failing too', (tester) async {
          answering(plugin: 50, permissions: 60, permissionsFail: error);
          units.onFetch = () async => throw error;

          await pumpScreen(tester, units: units, settle: false);
          await runOn(tester);

          expect(switchButton, findsOneWidget);
          expect(remote.calls, hasLength(2));
          expect(reads('fetchConsent'), 1);
        });

        testWidgets('a $name for the plugin alone reads each once', (
          tester,
        ) async {
          answering(plugin: 50, permissions: 60, pluginFails: error);

          await pumpScreen(tester, units: units, settle: false);
          await runOn(tester);

          expect(remote.calls, hasLength(1));
          expect(reads('fetchConsent'), 1);
        });
      }

      testWidgets('Try again reads each once more', (tester) async {
        answering(
          plugin: 50,
          permissions: 60,
          pluginFails: unreachable(),
          permissionsFail: unreachable(),
        );
        await pumpScreen(tester, units: units, settle: false);
        await runOn(tester);

        answering(plugin: 50, permissions: 60);
        await tester.tap(find.text('Try again'));
        await runOn(tester);

        expect(switchButton, findsOneWidget);
        expect(find.text('Permissions to review'), findsOneWidget);
        expect(remote.calls, hasLength(2));
        expect(reads('fetchConsent'), 2);
      });

      testWidgets('access that rises after a refusal reads each once more', (
        tester,
      ) async {
        access.current = pluginAccess(read: AccessExtent.none);
        answering(
          plugin: 50,
          permissions: 60,
          pluginFails: forbidden(),
          permissionsFail: forbidden(),
        );
        await pumpScreen(tester, units: units, settle: false);
        await runOn(tester);
        expect(find.byKey(PluginDetailScreen.deniedKey), findsOneWidget);

        answering(plugin: 50, permissions: 60);
        access.current = pluginAccess();
        await runOn(tester);

        expect(find.text('Permissions to review'), findsOneWidget);
        expect(remote.calls, hasLength(2));
        expect(reads('fetchConsent'), 2);
      });

      testWidgets('a page that loses access reads them again when it has it '
          'back', (tester) async {
        await pumpPage(tester);
        remote.onFetchOne = (_) async => throw forbidden();
        await press(tester, choice);
        expect(find.byKey(PluginDetailScreen.deniedKey), findsOneWidget);
        access.current = pluginAccess(read: AccessExtent.none);
        await tester.pumpAndSettle();

        remote.onFetchOne = (_) async => server;
        consent.record([
          const PluginConsentAnswer(
            slug: 'asked',
            granted: true,
            shownRisk: RiskLevel.low,
          ),
        ]);
        access.current = pluginAccess();
        await tester.pumpAndSettle();

        expect(switchButton, findsOneWidget);
        expect(accept, findsNothing);
      });
    });

    testWidgets('a manifest the server cannot read is said once, and not put '
        'down to the connection', (tester) async {
      server = plugin('bgg', manifestUnreadable: true);
      units
        ..onFetchConsent = (() async =>
            throw const PluginTransientException('broken', statusCode: 500))
        ..onFetchFeatures = () async =>
            throw const PluginTransientException('broken', statusCode: 500);

      await pumpPage(tester);

      expect(
        find.text("The server can't read this plugin's manifest."),
        findsOneWidget,
      );
      expect(find.textContaining('Check your connection'), findsNothing);
      expect(find.byKey(const Key('plugin_consent.retry')), findsNothing);
    });

    testWidgets('a plugin that is not running has no feature on', (
      tester,
    ) async {
      server = plugin('bgg', notRunning: [notRunningIn(PluginProcessRole.api)]);
      consent
        ..permissions = []
        ..features = [featureState('sync')];

      await pumpPage(tester);

      expect(find.text("Off: the plugin isn't running"), findsOneWidget);
      expect(find.text('On'), findsNothing);
    });

    for (final (name, notRunning, words) in [
      (
        'is not said to be on without a doubt',
        <PluginNotRunning>[],
        'On, but it may not work until the server restarts',
      ),
      (
        'is off where the plugin is known not to run',
        [notRunningIn(PluginProcessRole.api)],
        "Off: the plugin isn't running",
      ),
    ]) {
      testWidgets('a feature of a plugin that waits for a restart $name', (
        tester,
      ) async {
        server = plugin('bgg', restartRequired: true, notRunning: notRunning);
        consent
          ..permissions = []
          ..features = [featureState('sync')];

        await pumpPage(tester);

        expect(find.text(words), findsOneWidget);
        expect(find.text('On'), findsNothing);
      });
    }

    testWidgets('a Critical permission confirmed after a read failed under '
        'the dialog is sent, and reported', (tester) async {
      consent.permissions = [requested('asked', risk: RiskLevel.critical)];
      await pumpPage(tester);
      // The page reads again behind the dialog, as when it has just come back
      // into view.
      final late = Completer<PluginConsentSurface>();
      units.onFetchConsent = () => late.future;
      tester
          .element(accept)
          .read<PluginConsentBloc>()
          .add(const PluginConsentLoadRequested());
      await tester.pump();
      await press(tester, accept);
      expect(find.byType(AlertDialog), findsOneWidget);

      late.completeError(unreachable());
      await tester.pumpAndSettle();
      expect(accept, findsNothing);
      consent.attach(units);
      final sent = Completer<void>();
      units.onReview = (answers) async {
        await sent.future;
        consent.record(answers);
      };
      await tester.tap(find.widgetWithText(TextButton, 'Allow'));
      // Not settled, as the page says that it is reading.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      bool takesPress(Finder control) =>
          tester.widget<ButtonStyleButton>(control).enabled;
      final modeButton = find.byKey(PluginDetailScreen.modeKey);
      expect(takesPress(switchButton), isFalse);
      expect(takesPress(modeButton), isFalse);

      sent.complete();
      await tester.pumpAndSettle();

      expect(takesPress(switchButton), isTrue);
      expect(takesPress(modeButton), isTrue);
      expect(units.calls, contains('reviewConsent(asked)'));
      expect(answered('“Reason for asked” is allowed.'), findsOneWidget);
    });

    testWidgets('a caller who only reads plugins sees them with no control', (
      tester,
    ) async {
      access.current = pluginAccess(manage: AccessExtent.none);

      await pumpPage(tester);

      expect(find.text('asked'), findsOneWidget);
      expect(find.text('choice'), findsOneWidget);
      expect(accept, findsNothing);
      expect(choice, findsNothing);
      expect(find.textContaining('switch the plugin off'), findsNothing);
    });

    testWidgets('focus on an answer that access takes goes to the heading', (
      tester,
    ) async {
      await pumpPage(tester);
      await tester.ensureVisible(choice);
      tester.widget<SwitchListTile>(choice).focusNode!.requestFocus();
      await tester.pumpAndSettle();

      access.current = pluginAccess(manage: AccessExtent.none);
      await tester.pumpAndSettle();

      expect(headingNodeOf(tester).hasPrimaryFocus, isTrue);
    });

    testWidgets('they are read again when the page comes back into view', (
      tester,
    ) async {
      await pumpPage(tester);
      units.calls.clear();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator))
        ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();

      navigator.pop();
      await tester.pumpAndSettle();

      expect(consentReads(), hasLength(1));
    });

    testWidgets('an answer that lands after the page closes changes nothing', (
      tester,
    ) async {
      final sent = Completer<void>();
      units.onToggle = (_) => sent.future;
      await pumpPage(tester);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pump();
      remote.calls.clear();

      await tester.pumpWidget(const SizedBox());
      sent.complete();
      await tester.pumpAndSettle();

      expect(remote.calls, isEmpty);
    });

    for (final offline in [false, true]) {
      auditScreen(
        'the page with every kind of permission${offline ? ', offline' : ''}',
        pump: (tester, theme) {
          consent
            ..permissions = [
              requested('asked', reason: 'Reads the games in your collection'),
              requested('broken', grantable: false, risk: RiskLevel.critical),
              requested('raised', required: false, staleRisk: true),
              requested('choice', required: false),
              requested('allowed', decision: PluginConsentDecision.granted),
            ]
            ..features = [
              featureState('sync', active: false, blocking: ['asked']),
              featureState('search', perUnit: ['choice']),
            ];
          final notifier = ValueNotifier(offline);
          addTearDown(notifier.dispose);
          return pumpScreen(
            tester,
            theme: theme,
            offline: notifier,
            units: units,
          );
        },
        arrange: (tester) async {
          await useWholePage(tester);
          expect(accept, findsOneWidget);
          expect(choice, findsOneWidget);
        },
      );
    }

    auditScreen(
      'the page with a banner for the switch and one for an answer',
      pump: (tester, theme) => pumpScreen(tester, theme: theme, units: units),
      arrange: (tester) async {
        await useWholePage(tester);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        await pressSwitch(tester, confirm: 'Switch off');
        expect(outcome, findsOneWidget);
        expect(answer, findsOneWidget);
      },
    );
  });

  group('not running (#1267)', () {
    InstalledPlugin stuck(List<PluginProcessRole> roles) => plugin(
      'bgg',
      notRunning: [for (final role in roles) notRunningIn(role)],
    );

    for (final (role, title) in [
      (PluginProcessRole.api, "Not running in the server's API process"),
      (
        PluginProcessRole.coordinator,
        "Not running in the server's coordinator process",
      ),
      (PluginProcessRole.unknown, 'Not running'),
    ]) {
      testWidgets('says so first, naming the ${role.name} process', (
        tester,
      ) async {
        server = stuck([role]);

        await pumpScreen(tester);

        expect(find.text(title), findsOneWidget);
        expect(
          find.text('Run the server on Node.js 25 or later.'),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(title)).dy,
          lessThan(
            tester.getTopLeft(find.text('Game data from BoardGameGeek')).dy,
          ),
        );
      });
    }

    testWidgets('names each process that is not running it', (tester) async {
      server = stuck([PluginProcessRole.api, PluginProcessRole.coordinator]);

      await pumpScreen(tester);

      expect(find.textContaining('Not running in'), findsNWidgets(2));
    });

    testWidgets('a running plugin has no such note', (tester) async {
      server = plugin('bgg');

      await pumpScreen(tester);

      expect(find.textContaining('Not running'), findsNothing);
      expect(find.byIcon(Icons.warning_amber_outlined), findsNothing);
    });

    testWidgets('a screen reader hears the state and the reason as one', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      server = stuck([PluginProcessRole.coordinator]);

      await pumpScreen(tester);

      expect(
        tester.getSemantics(find.textContaining('Not running in')).label,
        "Not running in the server's coordinator process\n"
        'Run the server on Node.js 25 or later.',
      );
      handle.dispose();
    });
  });

  group('accessibility audit', () {
    /// Every section there is, for a switched-on plugin.
    InstalledPlugin everything() => plugin(
      'bgg',
      overrideMode: PluginExecutionMode.separateProcess,
      requestedMode: PluginExecutionMode.inProcess,
      notRunning: [
        notRunningIn(PluginProcessRole.api),
        notRunningIn(PluginProcessRole.coordinator),
      ],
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
        expect(find.textContaining('Not running in'), findsNWidgets(2));
        expect(find.byKey(PluginDetailScreen.modeKey), findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'offline',
      pump: screen(offline: true),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(find.text(onlineOnlyCopy), findsNWidgets(2));
      },
    );

    auditScreen(
      'the execution mode menu',
      pump: screen(),
      arrange: (tester) async {
        await useWholePage(tester);
        await tester.tap(find.byKey(PluginDetailScreen.modeKey));
        await tester.pumpAndSettle();
        expect(find.byType(MenuItemButton), findsNWidgets(3));
      },
    );

    for (final (name, then) in [
      ('the dialog that asks before running inside the server', 'dialog'),
      ('a choice of mode on its way', 'write'),
      ('the banner of a choice of mode', 'banner'),
    ]) {
      auditScreen(
        name,
        pump: screen(
          seed: () {
            server = plugin('bgg');
            remote.onSetExecutionMode = (_, mode) => then == 'write'
                ? Completer<void>().future
                : Future(() {
                    server = plugin(
                      'bgg',
                      overrideMode: mode,
                      effectiveMode: mode!,
                    );
                  });
          },
        ),
        settle: then != 'write',
        arrange: (tester) async {
          await useWholePage(tester);
          await tester.tap(find.byKey(PluginDetailScreen.modeKey));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(
              PluginDetailScreen.modeItemKey(PluginExecutionMode.inProcess),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          if (then == 'dialog') return;
          await tester.tap(
            find.widgetWithText(TextButton, 'Run inside the server'),
          );
          if (then == 'write') {
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
            expect(find.text('Changing how it runs…'), findsOneWidget);
          } else {
            await tester.pumpAndSettle();
            expect(outcome, findsOneWidget);
          }
        },
      );
    }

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
