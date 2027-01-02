import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:plugins/src/consent/widgets/optional_permissions.dart';
import 'package:plugins/src/consent/widgets/review_section.dart';
import 'package:plugins/src/settings/widgets/plugin_secret_section.dart';
import 'package:plugins/src/settings/widgets/setting_field_view.dart';
import 'package:plugins/src/units/widgets/switch_on_section.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart' show forbidden, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';
import '../support/plugin_settings.dart';
import '../support/plugin_units.dart';

void main() {
  const slug = 'alice.bgg';
  const reads = [
    'fetchFeatures($slug)',
    'fetchConsent($slug)',
    'fetchSettings($slug)',
  ];

  late FakePluginUnitRemote remote;
  late ConsentServer server;
  late List<(String, String)> settingsOpened;

  final switchOn = find.byKey(SwitchOnSection.switchOnKey);
  final switchOff = find.byKey(PluginUnitScreen.switchOffKey);
  final blocked = find.byKey(SwitchOnSection.blockedKey);
  final settingsRow = find.byKey(PluginUnitScreen.settingsKey);
  final accept = find.byKey(PluginReviewSection.acceptKey);
  final decline = find.byKey(PluginReviewSection.declineKey);
  final dialog = find.byType(AlertDialog);
  Finder choice(String permission) =>
      find.byKey(SwitchOnSection.choiceKey(permission));
  Finder field(String pointer) => find.descendant(
    of: find.byKey(SettingFieldView.keyOf(pointer)),
    matching: find.byType(EditableText),
  );
  final token = find.descendant(
    of: find.byKey(PluginSecretSection.keyOf('token')),
    matching: find.byType(EditableText),
  );

  /// A permission of the household's or the user's own.
  PluginRequestedPermission own(
    String permission, {
    bool required = true,
    RiskLevel risk = RiskLevel.low,
    PluginConsentDecision decision = PluginConsentDecision.pending,
    bool grantable = true,
    bool staleRisk = false,
  }) => requested(
    permission,
    scope: PluginConsentScope.household,
    required: required,
    risk: risk,
    decision: decision,
    grantable: grantable,
    staleRisk: staleRisk,
  );

  setUp(() {
    server = ConsentServer([
      own('low'),
      own('high', risk: RiskLevel.high),
      own('extra', required: false),
      own('other', required: false, risk: RiskLevel.medium),
    ])..state = PluginUnitState.off;
    remote = FakePluginUnitRemote();
    server
      ..attachUnit(remote)
      ..declinable(remote);
    settingsOpened = [];
  });

  /// Settings with a field and a secret, neither filled in.
  PluginSettings someSettings() => pluginSettings(
    properties: {
      'city': {'type': 'string', 'title': 'City'},
    },
    secrets: [pluginSecret('token', label: 'API token', isSet: false)],
    documentRequired: true,
  );

  Future<void> pumpScreen(
    WidgetTester tester, {
    PluginUnit unit = household,
    String ofSlug = slug,
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool settle = true,
    bool whole = true,
  }) async {
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginUnitScreen(
          remote: remote,
          unit: unit,
          slug: ofSlug,
          onOpenSettings: (_, slug, name) => settingsOpened.add((slug, name)),
        ),
      ),
    );
    if (!settle) return;
    await tester.pumpAndSettle();
    if (whole) await useWholePage(tester);
  }

  Future<void> press(WidgetTester tester, Finder control) async {
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) =>
      find.descendant(of: dialog, matching: find.text(text));

  PluginRefusedException refused(
    PluginRefusalCode code, {
    List<PluginSettingsIssue> issues = const [],
  }) => PluginRefusedException(
    PluginRefusal(code: code, settingsIssues: issues),
    statusCode: 409,
  );

  /// What the last switch-on or answer sent, as slug to allowed.
  Map<String, bool> sent() => {
    for (final answer in remote.answered.last.$2) answer.slug: answer.granted,
  };

  /// Covers the page with another and comes back.
  Future<void> leaveAndReturn(WidgetTester tester) async {
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
  }

  for (final (unit, intro, off) in [
    (
      household,
      'Switching the plugin on allows all of these for this household.',
      'It stops for this household. Your choices and settings are kept.',
    ),
    (
      user,
      'Switching the plugin on allows all of these for you.',
      'It stops for you. Your choices and settings are kept.',
    ),
  ]) {
    group('for a ${unit is PluginUserUnit ? 'user' : 'household'}', () {
      testWidgets('what it requires is only to be read, the riskiest first, '
          'and what it can do without is off', (tester) async {
        await pumpScreen(tester, unit: unit);

        expect(remote.calls, reads);
        headingNode(tester, 'BoardGameGeek', level: 2);
        expect(find.text('Game data from BoardGameGeek'), findsOneWidget);
        expect(find.text(intro), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Reason for high')).dy,
          lessThan(tester.getTopLeft(find.text('Reason for low')).dy),
        );
        expect(choice('high'), findsNothing);
        expect(tester.widget<SwitchListTile>(choice('extra')).value, isFalse);
        expect(tester.widget<SwitchListTile>(choice('other')).value, isFalse);
        expect(
          tester.getTopLeft(choice('other')).dy,
          lessThan(tester.getTopLeft(choice('extra')).dy),
        );
      });

      testWidgets('an optional permission left off is not sent', (
        tester,
      ) async {
        await pumpScreen(tester, unit: unit);
        await press(tester, choice('extra'));
        expect(remote.calls, reads);
        final shown = server.surface;

        await press(tester, switchOn);

        expect(sent(), {'low': true, 'high': true, 'extra': true});
        expect(remote.answered.last.$1, shown);
        expect(remote.switchedOn, [null]);
        expect(find.text('BoardGameGeek is switched on.'), findsOneWidget);
        expect(switchOff, findsOneWidget);
        expect(switchOn, findsNothing);
      });

      testWidgets('switching off asks first, and says for whom', (
        tester,
      ) async {
        server.state = PluginUnitState.on;
        await pumpScreen(tester, unit: unit);

        await press(tester, switchOff);
        expect(inDialog('Switch off BoardGameGeek?'), findsOneWidget);
        expect(inDialog(off), findsOneWidget);
        await press(tester, inDialog('Cancel'));
        expect(remote.calls, reads);

        await press(tester, switchOff);
        await press(tester, inDialog('Switch off'));

        expect(remote.calls, [...reads, 'switchOff($slug)', ...reads]);
        expect(find.text('BoardGameGeek is switched off.'), findsOneWidget);
        expect(switchOn, findsOneWidget);
      });

      testWidgets('a refused read says whom to ask', (tester) async {
        remote.onFetch = () async => throw forbidden();

        await pumpScreen(tester, unit: unit, whole: false);

        expect(find.byKey(PluginUnitScreen.deniedKey), findsOneWidget);
        expect(
          find.text(
            unit is PluginUserUnit
                ? 'Ask an admin of this server if you need them.'
                : 'Ask an owner or admin of this household if you need them.',
          ),
          findsOneWidget,
        );
        expect(remote.calls, reads);
      });
    });
  }

  group('switched off', () {
    testWidgets('an optional permission allowed before shows so, and is '
        'refused when it is turned off', (tester) async {
      server.permissions = [
        own('low'),
        own(
          'extra',
          required: false,
          decision: PluginConsentDecision.granted,
        ),
      ];
      await pumpScreen(tester);
      expect(tester.widget<SwitchListTile>(choice('extra')).value, isTrue);

      await press(tester, choice('extra'));
      await press(tester, switchOn);

      expect(sent(), {'low': true, 'extra': false});
    });

    group('an optional permission whose risk went up since it was allowed', () {
      setUp(() {
        server.permissions = [
          own('low'),
          own(
            'extra',
            required: false,
            risk: RiskLevel.high,
            staleRisk: true,
          ),
        ];
      });

      testWidgets('starts off and says so, and is refused when it is left '
          'off', (tester) async {
        await pumpScreen(tester);
        expect(tester.widget<SwitchListTile>(choice('extra')).value, isFalse);
        expect(
          find.text('Its risk has gone up since it was allowed'),
          findsOneWidget,
        );

        await press(tester, switchOn);

        expect(sent(), {'low': true, 'extra': false});
      });

      testWidgets('is allowed when it is turned on', (tester) async {
        await pumpScreen(tester);

        await press(tester, choice('extra'));
        await press(tester, switchOn);

        expect(sent(), {'low': true, 'extra': true});
      });
    });

    testWidgets('each permission names the feature it is for, required or '
        'not', (tester) async {
      server
        ..features = [featureState('sync'), featureState('search')]
        ..permissions = [
          requested(
            'needed',
            scope: PluginConsentScope.household,
            feature: 'sync',
          ),
          requested(
            'extra',
            scope: PluginConsentScope.household,
            required: false,
            feature: 'search',
          ),
        ];

      await pumpScreen(tester);

      for (final name in ['sync', 'search']) {
        expect(
          find.text('For the feature “Feature $name”'),
          findsOneWidget,
          reason: name,
        );
      }
    });

    testWidgets('an optional permission switched on here goes off once its '
        'risk is higher, and one switched off stays off', (tester) async {
      server.permissions = [
        own('low'),
        own('extra', required: false),
        own(
          'had',
          required: false,
          decision: PluginConsentDecision.granted,
        ),
      ];
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      await press(tester, choice('had'));

      for (final permission in ['extra', 'had']) {
        server.change(
          permission,
          (p) => p.copyWith(riskLevel: RiskLevel.high),
        );
      }
      await leaveAndReturn(tester);
      await useWholePage(tester);

      for (final permission in ['extra', 'had']) {
        expect(
          tester.widget<SwitchListTile>(choice(permission)).value,
          isFalse,
          reason: permission,
        );
      }
      await press(tester, switchOn);
      expect(sent(), {'low': true, 'had': false});
    });

    testWidgets('a permission that only a server admin decides says so, and '
        'is not answered', (tester) async {
      server
        ..permissions = [
          own('low'),
          requested('admin:req', decidable: false),
          requested('admin:opt', required: false, decidable: false),
          requested(
            'admin:has',
            decidable: false,
            decision: PluginConsentDecision.granted,
          ),
        ]
        ..kinds = {
          'admin:req': PluginConsentKind.outstandingElsewhere,
          'admin:opt': PluginConsentKind.outstandingElsewhere,
        };

      await pumpScreen(tester);

      expect(find.text('Waiting for a server admin'), findsOneWidget);
      expect(
        find.text('Not allowed: a server admin decides'),
        findsOneWidget,
      );
      expect(find.text('Allowed by a server admin'), findsOneWidget);
      expect(choice('admin:opt'), findsNothing);
      await press(tester, switchOn);
      expect(sent(), {'low': true});
    });

    testWidgets('a Critical permission asks first', (tester) async {
      server.permissions = [own('db', risk: RiskLevel.critical)];
      await pumpScreen(tester);

      await press(tester, switchOn);
      expect(inDialog('Reason for db'), findsOneWidget);
      await press(tester, inDialog('Cancel'));
      expect(remote.calls, reads);

      await press(tester, switchOn);
      await press(tester, inDialog('Allow'));

      expect(sent(), {'db': true});
    });

    testWidgets('with the server switch off it is offered, with what that '
        'means', (tester) async {
      server.serverEnabled = false;

      await pumpScreen(tester);

      expect(
        find.text("It won't run until a server admin switches it on."),
        findsOneWidget,
      );
      expect(switchOn, findsOneWidget);
    });

    testWidgets('a required permission nobody can grant offers no '
        'switch', (tester) async {
      server.permissions = [
        own('low', grantable: false),
        own('extra', required: false),
      ];

      await pumpScreen(tester);

      expect(switchOn, findsNothing);
      expect(choice('extra'), findsNothing);
      expect(
        tester.widget<Text>(blocked).data,
        "You can't switch it on: a permission it requires can't be allowed "
        'here. A server admin has to fix that.',
      );
    });

    testWidgets('one that cannot run here offers no switch and no '
        'settings', (tester) async {
      server
        ..dormancy = PluginDormancy.unavailable
        ..settings = someSettings();

      await pumpScreen(tester);

      expect(switchOn, findsNothing);
      expect(field('/city'), findsNothing);
      expect(
        tester.widget<Text>(blocked).data,
        contains('A server admin has to fix that.'),
      );
    });

    for (final (code, words) in [
      (
        PluginRefusalCode.settingsUnusable,
        "This version's settings can't be used. A server admin has to fix "
            'that.',
      ),
      (
        PluginRefusalCode.unitScope,
        "It can't run here: it works for the whole server only now. A server "
            'admin decides about it.',
      ),
    ]) {
      testWidgets('settings refused with ${code.name} offer no switch and say '
          'why', (tester) async {
        remote.onFetch = () async => throw refused(code);

        await pumpScreen(tester);

        expect(switchOn, findsNothing);
        expect(tester.widget<Text>(blocked).data, words);
        expect(find.text('Reason for low'), findsOneWidget);
      });
    }

    testWidgets('one that asks nothing of a user offers them no '
        'switch', (tester) async {
      server.permissions = [requested('admin', decidable: false)];

      await pumpScreen(tester, unit: user);

      expect(switchOn, findsNothing);
      expect(
        tester.widget<Text>(blocked).data,
        "This plugin doesn't ask anything of you.",
      );
      expect(find.textContaining('has to fix'), findsNothing);
    });

    testWidgets('offline, Switch on is disabled and says why, and the choices '
        'are not', (tester) async {
      await pumpScreen(tester, offline: ValueNotifier(true));

      await press(tester, choice('extra'));
      expect(tester.widget<SwitchListTile>(choice('extra')).value, isTrue);
      expect(find.text(onlineOnlyCopy), findsOneWidget);
      await tester.tap(switchOn);
      await tester.pumpAndSettle();

      expect(remote.calls, reads);
    });

    testWidgets('its settings go with the switch', (tester) async {
      server.settings = someSettings();
      await pumpScreen(tester);

      await tester.enterText(field('/city'), 'Essen');
      await tester.enterText(token, 'hunter2');
      await press(tester, switchOn);

      final write = remote.switchedOn.single!;
      expect(write.config, {'city': 'Essen'});
      expect(write.secrets, {'token': 'hunter2'});
      expect(settingsRow, findsOneWidget);
    });

    group('a setting with a default, and nothing stored,', () {
      setUp(
        () => server.settings = pluginSettings(
          properties: {
            'city': {'type': 'string', 'title': 'City', 'default': 'Bonn'},
          },
        ),
      );

      String shown(WidgetTester tester) =>
          tester.widget<EditableText>(field('/city')).controller.text;

      testWidgets('starts with it before the first switch-on', (tester) async {
        await pumpScreen(tester);

        expect(shown(tester), 'Bonn');
        await press(tester, switchOn);
        expect(remote.switchedOn.single!.config, {'city': 'Bonn'});
      });

      testWidgets('was cleared where the plugin has been on, and stays so', (
        tester,
      ) async {
        server.lastActAt = DateTime.utc(2026, 12);
        await pumpScreen(tester);

        expect(shown(tester), isEmpty);
        await press(tester, switchOn);
        expect(remote.switchedOn.single!.config, isEmpty);
      });

      testWidgets('gives it up once a read says that it has been on, and '
          'keeps what was typed', (tester) async {
        await pumpScreen(tester);
        server.lastActAt = DateTime.utc(2026, 12);

        await leaveAndReturn(tester);
        expect(shown(tester), isEmpty);

        await tester.enterText(field('/city'), 'Essen');
        await leaveAndReturn(tester);
        expect(shown(tester), 'Essen');
      });
    });

    testWidgets('a form its own checks refuse sends nothing, and asks '
        'nothing', (tester) async {
      server
        ..permissions = [own('db', risk: RiskLevel.critical)]
        ..settings = pluginSettings(
          properties: {
            'city': {'type': 'string', 'title': 'City'},
          },
          required: ['city'],
        );
      await pumpScreen(tester);

      await press(tester, switchOn);

      expect(dialog, findsNothing);
      expect(find.text('Enter a value.'), findsOneWidget);
      expect(remote.calls, reads);
    });

    testWidgets('while it is out the form is read-only, a choice does not '
        'move, and the button says so', (tester) async {
      server.settings = someSettings();
      await pumpScreen(tester);
      final answer = Completer<void>();
      remote.onSwitchOn = (_) => answer.future;

      await tester.ensureVisible(switchOn);
      await tester.tap(switchOn);
      await tester.pump();
      await tester.pump();

      expect(find.text('Switching on…'), findsOneWidget);
      expect(tester.widget<EditableText>(field('/city')).readOnly, isTrue);
      await tester.tap(choice('extra'));
      await tester.pump();
      expect(tester.widget<SwitchListTile>(choice('extra')).value, isFalse);

      server.state = PluginUnitState.on;
      answer.complete();
      await tester.pumpAndSettle();
    });
  });

  group('a switch-on that did not apply', () {
    /// Chooses an optional permission and fills in the form, then presses
    /// Switch on.
    Future<void> fillInAndSwitchOn(WidgetTester tester) async {
      await press(tester, choice('extra'));
      await tester.enterText(field('/city'), 'Essen');
      await tester.enterText(token, 'hunter2');
      await press(tester, switchOn);
    }

    void expectKept(WidgetTester tester) {
      expect(tester.widget<SwitchListTile>(choice('extra')).value, isTrue);
      expect(
        tester.widget<EditableText>(field('/city')).controller.text,
        'Essen',
      );
      expect(
        tester.widget<EditableText>(token).controller.text,
        'hunter2',
      );
    }

    setUp(() => server.settings = someSettings());

    testWidgets('a stale answer keeps the choices still asked for, shows what '
        'it asks now, and is not sent again', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async {
        server
          ..sha = 'sha-2'
          ..permissions = [
            own('low', risk: RiskLevel.medium),
            own('extra', required: false),
            own('new', required: false),
          ];
        throw refused(PluginRefusalCode.consentStale);
      };
      await press(tester, choice('other'));

      await fillInAndSwitchOn(tester);

      expect(
        find.text(
          'This plugin changed while you were reading. Check it and choose '
          'again.',
        ),
        findsOneWidget,
      );
      expectKept(tester);
      expect(choice('other'), findsNothing);
      expect(tester.widget<SwitchListTile>(choice('new')).value, isFalse);
      expect(
        remote.calls.where((call) => call.startsWith('switchOn')),
        hasLength(1),
      );

      server.attachUnit(remote);
      await press(tester, switchOn);
      expect(sent(), {'low': true, 'extra': true});
      expect(remote.answered.last.$2.first.shownRisk, RiskLevel.medium);
    });

    testWidgets('settings typed before a refused switch-on are kept, and its '
        'issues are on the form', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async => throw refused(
        PluginRefusalCode.unitSettingsRequired,
        issues: const [
          PluginSettingsIssue(
            keyword: 'format',
            path: '/city',
            message: 'No such city.',
          ),
        ],
      );

      await fillInAndSwitchOn(tester);

      expectKept(tester);
      expect(find.text('No such city.'), findsOneWidget);
      expect(
        find.text('This plugin needs settings before you can switch it on.'),
        findsOneWidget,
      );
      expect(
        tester.widget<EditableText>(field('/city')).focusNode.hasFocus,
        isTrue,
      );

      // What it was about is being put right.
      await tester.enterText(field('/city'), 'Ulm');
      await tester.pumpAndSettle();
      expect(find.byKey(PluginUnitScreen.outcomeKey), findsNothing);
    });

    testWidgets('a refusal that asks for settings and names none shows the '
        'form, for a plugin with nothing in its way', (tester) async {
      server.settings = null;
      await pumpScreen(tester);
      expect(find.text('Settings'), findsNothing);
      remote.onSwitchOn = (_) async {
        server.settings = someSettings();
        throw refused(PluginRefusalCode.unitSettingsRequired);
      };

      await press(tester, switchOn);

      expect(field('/city'), findsOneWidget);
      expect(
        find.text('This plugin needs settings before you can switch it on.'),
        findsOneWidget,
      );
      expect(
        Focus.of(
          tester.element(find.text('Settings')),
          createDependency: false,
        ).hasFocus,
        isTrue,
      );
    });

    testWidgets('a switch-on refused for settings nobody can use says whose '
        'they are to fix, until they can be read', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async {
        remote.onFetch = () async =>
            throw refused(PluginRefusalCode.settingsUnusable);
        throw refused(PluginRefusalCode.settingsUnusable);
      };

      await fillInAndSwitchOn(tester);

      final report = find.descendant(
        of: find.byKey(PluginUnitScreen.outcomeKey),
        matching: find.text(
          "This version's settings can't be used. A server admin has to fix "
          'that.',
        ),
      );
      expect(report, findsOneWidget);
      await leaveAndReturn(tester);
      expect(report, findsOneWidget);

      remote.onFetch = () async => server.settings;
      await leaveAndReturn(tester);

      expect(find.byKey(PluginUnitScreen.outcomeKey), findsNothing);
      expectKept(tester);
    });

    testWidgets("a switch-on refused for the server's settings keeps what was "
        'chosen', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async =>
          throw refused(PluginRefusalCode.serverSettingsRequired);

      await fillInAndSwitchOn(tester);

      expect(
        find.text("A server admin has to fix this plugin's settings first."),
        findsOneWidget,
      );
      expectKept(tester);
      expect(switchOn, findsOneWidget);
    });

    testWidgets("it keeps it too while the server's settings keep the form "
        'off the page', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async {
        server.dormancy = PluginDormancy.unavailable;
        throw refused(PluginRefusalCode.serverSettingsRequired);
      };
      await fillInAndSwitchOn(tester);
      expect(blocked, findsOneWidget);

      server.dormancy = null;
      await leaveAndReturn(tester);

      expectKept(tester);
      expect(find.byKey(PluginUnitScreen.outcomeKey), findsNothing);
    });

    for (final (name, fail) in <(String, void Function(Exception))>[
      ('the consent', (e) => remote.onFetchConsent = () async => throw e),
      ('the features', (e) => remote.onFetchFeatures = () async => throw e),
      ('the settings', (e) => remote.onFetch = () async => throw e),
    ]) {
      testWidgets('a lost one is kept through a failed read of $name after '
          'it', (tester) async {
        await pumpScreen(tester);
        remote.onSwitchOn = (_) async {
          fail(unreachable());
          throw unreachable();
        };

        await fillInAndSwitchOn(tester);
        expect(find.byKey(PluginUnitScreen.errorKey), findsOneWidget);

        server.attachUnit(remote);
        remote.calls.clear();
        await press(tester, find.text('Try again'));

        expect(remote.calls, reads);
        expectKept(tester);
        expect(
          find.text(
            "We couldn't switch BoardGameGeek on. It's still switched "
            'off.',
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('and through settings that changed meanwhile', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async {
        server.settings = pluginSettings(
          properties: {
            'city': {'type': 'string', 'title': 'Town'},
            'zip': {'type': 'string', 'title': 'Postcode'},
          },
          secrets: [pluginSecret('token', label: 'API token', isSet: false)],
        );
        throw refused(PluginRefusalCode.pluginChanged);
      };

      await fillInAndSwitchOn(tester);

      expect(find.text('Town'), findsOneWidget);
      expect(field('/zip'), findsOneWidget);
      expectKept(tester);
    });

    testWidgets('coming back to the page keeps it', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      await tester.enterText(field('/city'), 'Essen');
      await tester.enterText(token, 'hunter2');
      remote.calls.clear();

      await leaveAndReturn(tester);

      expect(remote.calls, reads);
      expectKept(tester);
    });

    testWidgets('a choice that left the form does not come back with its '
        'permission', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      await press(tester, choice('other'));
      final all = server.permissions;

      server.permissions = [
        for (final permission in all)
          if (permission.slug != 'other') permission,
      ];
      await leaveAndReturn(tester);
      expect(choice('other'), findsNothing);

      server.permissions = all;
      await leaveAndReturn(tester);

      expect(tester.widget<SwitchListTile>(choice('other')).value, isFalse);
      expect(tester.widget<SwitchListTile>(choice('extra')).value, isTrue);
    });

    testWidgets('a lost answer to a switch-on reads back as on', (
      tester,
    ) async {
      server.settings = null;
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      remote.onSwitchOn = (answers) async {
        server
          ..record(answers)
          ..state = PluginUnitState.on;
        throw unreachable();
      };

      await press(tester, switchOn);

      expect(find.text('BoardGameGeek is switched on.'), findsOneWidget);
      expect(switchOff, findsOneWidget);
    });

    const unsaved =
        'BoardGameGeek is switched on here, but what you chose or entered '
        "wasn't saved. You can change the optional permissions on this page "
        'and the settings under Settings.';
    const unsure =
        "BoardGameGeek is switched on here, but we couldn't confirm that what "
        'you chose or entered was saved. Check the optional permissions on '
        'this page and the settings under Settings.';

    /// Somebody else switches it on, with settings of their own.
    void switchedOnElsewhere() {
      server
        ..state = PluginUnitState.on
        ..settings = pluginSettings(
          properties: {
            'city': {'type': 'string', 'title': 'City'},
          },
          config: {'city': 'Bonn'},
          secrets: [pluginSecret('token', label: 'API token')],
          documentRequired: true,
        );
    }

    testWidgets('refused over settings while somebody else switched it on, it '
        'says that nothing was saved, and what was wrong', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async {
        switchedOnElsewhere();
        throw refused(
          PluginRefusalCode.settingsInvalid,
          issues: const [
            PluginSettingsIssue(
              keyword: 'format',
              path: '/city',
              message: 'No such city.',
            ),
            PluginSettingsIssue(
              keyword: 'length',
              path: 'secrets.token',
              message: 'Too short.',
            ),
            PluginSettingsIssue(
              keyword: 'more-issues',
              path: '',
              message: 'And 2 more.',
            ),
          ],
        );
      };

      await fillInAndSwitchOn(tester);

      expect(
        find.text(
          '$unsaved\nCity: No such city.\nAPI token: Too short.\nAnd 2 more.',
        ),
        findsOneWidget,
      );
      expect(switchOff, findsOneWidget);
      expect(find.text('BoardGameGeek is switched on.'), findsNothing);
    });

    testWidgets('a lost one that sent a secret cannot be confirmed', (
      tester,
    ) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (answers) async {
        switchedOnElsewhere();
        server
          ..record(answers)
          ..settings = server.settings!.copyWith(config: {'city': 'Essen'});
        throw unreachable();
      };

      await fillInAndSwitchOn(tester);

      expect(find.text(unsure), findsOneWidget);
    });

    testWidgets('it points only to what the plugin has', (tester) async {
      server
        ..settings = null
        ..permissions = [
          own('low'),
          own(
            'extra',
            required: false,
            decision: PluginConsentDecision.granted,
          ),
        ];
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      remote.onSwitchOn = (_) async {
        server.state = PluginUnitState.on;
        throw refused(PluginRefusalCode.consentStale);
      };

      await press(tester, switchOn);

      expect(sent(), {'low': true, 'extra': false});
      expect(
        find.text(
          'BoardGameGeek is switched on here, but what you chose or entered '
          "wasn't saved. You can change the optional permissions on this "
          'page.',
        ),
        findsOneWidget,
      );
    });

    for (final (what, draft) in <(String, Future<void> Function(WidgetTester))>[
      ('chosen', (tester) => press(tester, choice('extra'))),
      ('typed', (tester) => tester.enterText(field('/city'), 'Essen')),
      ('entered', (tester) => tester.enterText(token, 'hunter2')),
    ]) {
      testWidgets('a read that finds it on says that what was $what was not '
          'saved', (tester) async {
        await pumpScreen(tester);
        await draft(tester);
        remote.calls.clear();
        switchedOnElsewhere();

        await leaveAndReturn(tester);

        expect(remote.calls, reads);
        expect(find.text(unsaved), findsOneWidget);
        expect(switchOff, findsOneWidget);

        // Said once, and not again by the next read.
        await press(tester, find.text('Dismiss'));
        await leaveAndReturn(tester);
        expect(find.byKey(PluginUnitScreen.outcomeKey), findsNothing);
      });
    }

    testWidgets('a read that finds it on says nothing of a form nobody '
        'touched, or put back as it was', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      await press(tester, choice('extra'));
      await tester.enterText(field('/city'), 'Essen');
      await tester.enterText(field('/city'), '');
      switchedOnElsewhere();

      await leaveAndReturn(tester);

      expect(switchOff, findsOneWidget);
      expect(find.byKey(PluginUnitScreen.outcomeKey), findsNothing);
    });

    testWidgets('a read that finds it on with what was chosen says only that '
        'it is on', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      switchedOnElsewhere();
      server.change(
        'extra',
        (permission) =>
            permission.copyWith(decision: PluginConsentDecision.granted),
      );

      await leaveAndReturn(tester);

      expect(find.text('BoardGameGeek is switched on.'), findsOneWidget);
    });

    testWidgets('a refusal still on screen gives way to it', (tester) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async =>
          throw refused(PluginRefusalCode.unitSettingsRequired);
      await fillInAndSwitchOn(tester);
      switchedOnElsewhere();

      await leaveAndReturn(tester);

      expect(find.text(unsaved), findsOneWidget);
    });

    for (final touched in [true, false]) {
      testWidgets('confirming a critical permission on a plugin that went on '
          'meanwhile sends nothing, and says '
          '${touched ? 'what was lost' : 'so'}', (tester) async {
        server
          ..settings = null
          ..permissions = [
            own('db', risk: RiskLevel.critical),
            own('extra', required: false),
          ];
        await pumpScreen(tester);
        if (touched) await press(tester, choice('extra'));
        // A read the page asked for is still out when the question opens.
        final read = Completer<void>();
        remote
          ..onFetchConsent = (() => read.future.then((_) => server.surface))
          ..onFetchFeatures = (() =>
              read.future.then((_) => server.unitFeatures))
          ..onFetch = (() => read.future.then((_) => server.settings));
        await leaveAndReturn(tester);
        await press(tester, switchOn);
        expect(dialog, findsOneWidget);

        switchedOnElsewhere();
        server.record([
          PluginConsentAnswer.to(server.permissions.first, granted: true),
        ]);
        read.complete();
        await tester.pumpAndSettle();
        await press(tester, inDialog('Allow'));

        expect(
          remote.calls.where((call) => call.contains('switchOn')),
          isEmpty,
        );
        expect(
          find.text(touched ? unsaved : 'BoardGameGeek is switched on.'),
          findsOneWidget,
        );
      });
    }

    testWidgets('what was lost is said once, when a critical permission is '
        'confirmed after it', (tester) async {
      server
        ..settings = null
        ..permissions = [
          own('db', risk: RiskLevel.critical),
          own('extra', required: false),
        ];
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      remote.onSwitchOn = (_) async => throw unreachable();
      await press(tester, switchOn);
      await press(tester, inDialog('Allow'));
      final read = Completer<void>();
      remote
        ..onFetchConsent = (() => read.future.then((_) => server.surface))
        ..onFetchFeatures = (() =>
            read.future.then((_) => server.unitFeatures));
      await leaveAndReturn(tester);
      await press(tester, switchOn);
      switchedOnElsewhere();
      server.settings = null;
      read.complete();
      await tester.pumpAndSettle();
      final bloc = tester
          .element(find.byKey(PluginUnitScreen.outcomeKey))
          .read<PluginConsentBloc>();
      final said = bloc.state as PluginConsentReady;
      expect(
        said.outcome,
        const PluginConsentSwitchedUnsaved(unconfirmed: true),
      );

      await press(tester, inDialog('Allow'));

      expect(bloc.state, said);
    });

    testWidgets('once it has been on, the form starts again', (tester) async {
      await pumpScreen(tester);
      await fillInAndSwitchOn(tester);
      expect(switchOff, findsOneWidget);
      server.permissions = [own('low'), own('extra', required: false)];

      await press(tester, switchOff);
      await press(tester, inDialog('Switch off'));

      expect(tester.widget<SwitchListTile>(choice('extra')).value, isFalse);
      expect(
        tester.widget<EditableText>(field('/city')).controller.text,
        isEmpty,
      );
      expect(tester.widget<EditableText>(token).controller.text, isEmpty);
    });
  });

  group('switched on', () {
    setUp(() => server.state = PluginUnitState.on);

    for (final (state, dormancy, serverEnabled, words) in [
      (PluginUnitState.on, null, true, 'Switched on'),
      (PluginUnitState.reviewPending, null, true, 'Waiting for a review'),
      (
        PluginUnitState.needsConfiguration,
        PluginDormancy.needsConfiguration,
        true,
        'Needs settings',
      ),
      (
        PluginUnitState.unavailable,
        PluginDormancy.unavailable,
        true,
        "It can't run here until a server admin fixes it",
      ),
      (
        PluginUnitState.unavailable,
        null,
        false,
        'Switched off for the whole server',
      ),
    ]) {
      testWidgets('says “$words”, and can be switched off', (tester) async {
        server
          ..state = state
          ..dormancy = dormancy
          ..serverEnabled = serverEnabled;

        await pumpScreen(tester);

        expect(find.text(words), findsOneWidget);
        expect(switchOff, findsOneWidget);
      });
    }

    testWidgets('a review is accepted in one press', (tester) async {
      server.state = PluginUnitState.reviewPending;
      await pumpScreen(tester);

      await press(tester, accept);

      expect(sent(), {'low': true, 'high': true});
      expect(accept, findsNothing);
      expect(switchOff, findsOneWidget);
    });

    testWidgets('declining says it switches the plugin off before '
        'sending', (tester) async {
      server.state = PluginUnitState.reviewPending;
      await pumpScreen(tester);

      await press(tester, decline);
      expect(
        inDialog('Declining switches BoardGameGeek off here.'),
        findsOneWidget,
      );
      await press(tester, inDialog('Cancel'));
      expect(remote.calls, reads);

      await press(tester, decline);
      await press(tester, inDialog('Decline'));

      expect(sent(), {'low': false, 'high': false});
      expect(find.text('BoardGameGeek is switched off.'), findsOneWidget);
      expect(switchOn, findsOneWidget);
    });

    testWidgets('a decline on its way says so, and holds the rest', (
      tester,
    ) async {
      server.state = PluginUnitState.reviewPending;
      await pumpScreen(tester);
      final answer = Completer<void>();
      remote.onReview = (_) => answer.future;

      await press(tester, decline);
      await tester.tap(inDialog('Decline'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Declining…'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(accept).enabled, isFalse);
      expect(tester.widget<ButtonStyleButton>(switchOff).enabled, isFalse);
      answer.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a review that waits for a server admin has no Accept and no '
        'Decline, and Switch off stays', (tester) async {
      server
        ..state = PluginUnitState.reviewPending
        ..permissions = [
          requested('admin', decidable: false),
          own('gone', grantable: false),
        ]
        ..kinds = {'admin': PluginConsentKind.outstandingElsewhere};

      await pumpScreen(tester);

      expect(find.text('Waiting for a server admin'), findsNWidgets(2));
      expect(accept, findsNothing);
      expect(decline, findsNothing);
      expect(switchOff, findsOneWidget);
    });

    testWidgets('an optional permission is a switch that writes', (
      tester,
    ) async {
      await pumpScreen(tester);

      await press(
        tester,
        find.byKey(OptionalPermissionsSection.switchKey('extra')),
      );

      expect(remote.calls, contains('toggleConsent(extra, true)'));
      expect(find.text('“Reason for extra” is allowed.'), findsOneWidget);
    });

    testWidgets('a feature a server admin keeps off says who decides', (
      tester,
    ) async {
      server
        ..permissions = [
          own('low', decision: PluginConsentDecision.granted),
          requested('admin', required: false, decidable: false),
        ]
        ..kinds = {'admin': PluginConsentKind.outstandingElsewhere}
        ..features = [
          featureState('sync', active: false, blocking: ['admin']),
        ];

      await pumpScreen(tester);

      expect(
        find.text('Off: a server admin decides about “Reason for admin”'),
        findsOneWidget,
      );
      expect(
        find.text('Not allowed: a server admin decides'),
        findsOneWidget,
      );
    });

    testWidgets('its settings are behind a row, only where it has '
        'any', (tester) async {
      await pumpScreen(tester);
      expect(settingsRow, findsNothing);

      server.settings = someSettings();
      await leaveAndReturn(tester);
      await press(tester, settingsRow);

      expect(settingsOpened, [(slug, 'BoardGameGeek')]);
    });

    testWidgets("settings that fail to read don't take Switch off "
        'away', (tester) async {
      remote.onFetch = () async => throw unreachable();

      await pumpScreen(tester);

      expect(settingsRow, findsOneWidget);
      await press(tester, switchOff);
      remote.onFetch = () async => null;
      await press(tester, inDialog('Switch off'));
      expect(switchOn, findsOneWidget);
    });

    testWidgets('settings nobody can use have no row, and say whose they are '
        'to fix', (tester) async {
      remote.onFetch = () async =>
          throw refused(PluginRefusalCode.settingsUnusable);

      await pumpScreen(tester);

      expect(settingsRow, findsNothing);
      expect(
        find.text(
          "This version's settings can't be used. A server admin has to fix "
          'that.',
        ),
        findsOneWidget,
      );
      expect(switchOff, findsOneWidget);
    });

    for (final unit in [household, user]) {
      testWidgets('a plugin the server cannot read can only be switched off, '
          'after the usual question, for ${unit.runtimeType}', (tester) async {
        final unreadable = refused(PluginRefusalCode.manifestUnreadable);
        remote
          ..onFetchConsent = (() async => throw unreadable)
          ..onFetchFeatures = (() async => throw unreadable)
          ..onFetch = (() async => throw unreadable);
        await pumpScreen(tester, unit: unit);

        expect(remote.calls, reads);
        expect(find.text(slug), findsNWidgets(2));
        expect(
          find.textContaining("The server can't read this plugin"),
          findsOneWidget,
        );
        for (final control in [switchOn, accept, decline, settingsRow]) {
          expect(control, findsNothing);
        }
        expect(find.text('Try again'), findsNothing);

        await press(tester, switchOff);
        expect(inDialog('Switch off $slug?'), findsOneWidget);
        await press(tester, inDialog('Switch off'));

        expect(remote.calls, [...reads, 'switchOff($slug)', ...reads]);
        expect(find.text('$slug is switched off.'), findsOneWidget);
        expect(switchOff, findsNothing);

        // A server admin repaired it.
        server
          ..attachUnit(remote)
          ..state = PluginUnitState.off;
        await leaveAndReturn(tester);
        expect(switchOn, findsOneWidget);
      });
    }

    testWidgets('a household plugin that became server-only can still be '
        'switched off', (tester) async {
      remote
        ..onFetchFeatures = (() async =>
            throw refused(PluginRefusalCode.unitScope))
        ..onFetch = (() async => throw refused(PluginRefusalCode.unitScope));
      await pumpScreen(tester);
      expect(remote.calls, reads);
      expect(find.textContaining("It can't run here"), findsOneWidget);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(accept, findsNothing);

      await press(tester, switchOff);
      await press(tester, inDialog('Switch off'));

      expect(find.text('BoardGameGeek is switched off.'), findsOneWidget);
      expect(find.text('Switched off'), findsOneWidget);
      expect(switchOff, findsNothing);
      expect(switchOn, findsNothing);
    });

    testWidgets('offline, nothing that writes can be pressed', (tester) async {
      server.state = PluginUnitState.reviewPending;

      await pumpScreen(tester, offline: ValueNotifier(true));

      for (final control in [accept, decline, switchOff]) {
        expect(tester.widget<ButtonStyleButton>(control).enabled, isFalse);
      }
    });
  });

  for (final (error, key) in <(PluginRemoteException, Key)>[
    (
      const PluginNotFoundException('gone', statusCode: 404),
      PluginUnitScreen.goneKey,
    ),
    (
      const PluginUninstalledException('gone', statusCode: 410),
      PluginUnitScreen.goneKey,
    ),
    (forbidden(), PluginUnitScreen.deniedKey),
    (unreachable(), PluginUnitScreen.errorKey),
  ]) {
    testWidgets('opened on ${error.statusCode ?? 'no answer'}, it reads '
        'once', (tester) async {
      remote
        ..onFetchConsent = (() async => throw error)
        ..onFetchFeatures = (() async => throw error)
        ..onFetch = (() async => throw error);

      await pumpScreen(tester, whole: false);
      await tester.pump(const Duration(seconds: 5));

      expect(find.byKey(key), findsOneWidget);
      expect(remote.calls, reads.take(1));
    });
  }

  testWidgets("one plugin's page gives way to another's, with nothing typed "
      'carried over', (tester) async {
    server.settings = someSettings();
    await pumpScreen(tester);
    await tester.enterText(field('/city'), 'Essen');
    await press(tester, choice('extra'));

    await pumpScreen(tester, ofSlug: 'bob.bgg');

    expect(remote.calls, contains('fetchConsent(bob.bgg)'));
    expect(tester.widget<SwitchListTile>(choice('extra')).value, isFalse);
    expect(
      tester.widget<EditableText>(field('/city')).controller.text,
      isEmpty,
    );
  });

  group('keyboard focus', () {
    void focusOn(WidgetTester tester, Finder button) => Focus.of(
      tester.element(
        find.descendant(of: button, matching: find.byType(Text)).first,
      ),
      createDependency: false,
    ).requestFocus();

    bool dismissFocused(WidgetTester tester) => Focus.of(
      tester.element(find.text('Dismiss')),
      createDependency: false,
    ).hasFocus;

    testWidgets('goes from Switch on to the report of it', (tester) async {
      await pumpScreen(tester);
      focusOn(tester, switchOn);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(switchOff, findsOneWidget);
      expect(dismissFocused(tester), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: switchOff, matching: find.text('Switch off')),
          ),
          createDependency: false,
        ).hasFocus,
        isTrue,
      );
    });

    testWidgets('comes back to Switch on when that did not apply', (
      tester,
    ) async {
      await pumpScreen(tester);
      remote.onSwitchOn = (_) async => throw unreachable();
      focusOn(tester, switchOn);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        Focus.of(
          tester.element(
            find.descendant(of: switchOn, matching: find.text('Switch on')),
          ),
          createDependency: false,
        ).hasFocus,
        isTrue,
      );
    });

    testWidgets('goes from Decline to the report of it', (tester) async {
      server.state = PluginUnitState.reviewPending;
      await pumpScreen(tester);
      focusOn(tester, decline);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await press(tester, inDialog('Decline'));

      expect(dismissFocused(tester), isTrue);
    });
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) screen({
      void Function()? seed,
      PluginUnit unit = household,
      bool settle = true,
    }) => (tester, theme) {
      seed?.call();
      return pumpScreen(
        tester,
        theme: theme,
        unit: unit,
        settle: settle,
        whole: false,
      );
    };

    void everyKind() => server
      ..permissions = [
        own('low'),
        own('high', risk: RiskLevel.high),
        own('extra', required: false),
        own('stuck', required: false, grantable: false),
        requested('admin', required: false, decidable: false),
      ]
      ..kinds = {'admin': PluginConsentKind.outstandingElsewhere}
      ..settings = someSettings()
      ..features = [
        featureState('sync', active: false, blocking: ['admin']),
      ];

    auditScreen(
      'loading',
      pump: screen(
        seed: () =>
            remote.onFetchConsent = () =>
                Completer<PluginConsentSurface>().future,
        settle: false,
      ),
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(PluginUnitScreen.loadingKey), findsOneWidget);
      },
    );

    for (final (name, error, key) in <(String, Object, Key)>[
      ('denied', forbidden(), PluginUnitScreen.deniedKey),
      (
        'gone',
        const PluginNotFoundException('gone', statusCode: 404),
        PluginUnitScreen.goneKey,
      ),
      ('failed, with retry', unreachable(), PluginUnitScreen.errorKey),
    ]) {
      auditScreen(
        name,
        pump: screen(
          seed: () => remote.onFetchConsent = () => Future.error(error),
        ),
        arrange: (tester) async => expect(find.byKey(key), findsOneWidget),
      );
    }

    for (final unit in [household, user]) {
      auditScreen(
        'switched off, for ${unit.runtimeType}',
        pump: screen(
          unit: unit,
          seed: () {
            everyKind();
            server.serverEnabled = false;
          },
        ),
        arrange: (tester) async {
          await useWholePage(tester);
          expect(switchOn, findsOneWidget);
          expectWholePage(tester);
        },
      );
    }

    auditScreen(
      'on, with what was typed not saved',
      pump: screen(seed: everyKind),
      arrange: (tester) async {
        await useWholePage(tester);
        await press(tester, choice('extra'));
        remote.onSwitchOn = (_) async {
          server.state = PluginUnitState.on;
          throw refused(
            PluginRefusalCode.settingsInvalid,
            issues: const [
              PluginSettingsIssue(
                keyword: 'format',
                path: '/city',
                message: 'No such city.',
              ),
            ],
          );
        };
        await press(tester, switchOn);
        expect(find.textContaining('City: No such city.'), findsOneWidget);
        // The banner takes its room from the page.
        await useWholePage(tester, height: 8000);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'a plugin the server cannot read',
      pump: screen(
        seed: () =>
            remote.onFetchConsent = () =>
                Future.error(refused(PluginRefusalCode.manifestUnreadable)),
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(switchOff, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'switched off, with no switch',
      pump: screen(
        seed: () => server.permissions = [own('low', grantable: false)],
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(blocked, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'refused for its settings',
      pump: screen(
        seed: () {
          everyKind();
          remote.onSwitchOn = (_) => Future.error(
            refused(
              PluginRefusalCode.unitSettingsRequired,
              issues: const [
                PluginSettingsIssue(
                  keyword: 'format',
                  path: '/city',
                  message: 'No such city.',
                ),
              ],
            ),
          );
        },
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        await press(tester, switchOn);
        expect(find.text('No such city.'), findsOneWidget);
      },
    );

    auditScreen(
      'switched on, with a review',
      pump: screen(
        seed: () {
          everyKind();
          server.state = PluginUnitState.reviewPending;
        },
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(decline, findsOneWidget);
        expect(settingsRow, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'out of scope',
      pump: screen(
        seed: () =>
            remote.onFetchFeatures = () =>
                Future.error(refused(PluginRefusalCode.unitScope)),
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(switchOff, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'the question before a decline',
      pump: screen(seed: () => server.state = PluginUnitState.reviewPending),
      arrange: (tester) async {
        await press(tester, decline);
        expect(dialog, findsOneWidget);
      },
    );
  });
}
