import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:plugins/src/consent/widgets/optional_permissions.dart';
import 'package:plugins/src/consent/widgets/staged_update_section.dart';
import 'package:plugins/src/units/widgets/switch_on_section.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart' show unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';
import '../support/plugin_units.dart';

void main() {
  const slug = 'alice.s3-storage';

  late FakePluginUnitRemote remote;
  late ConsentServer server;

  final accept = find.byKey(PluginStagedUpdateSection.acceptKey);
  final retry = find.byKey(PluginStagedUpdateSection.retryKey);
  final switchOff = find.byKey(PluginUnitScreen.switchOffKey);
  final heading = find.text('Waiting update');
  final dialog = find.byType(AlertDialog);
  Finder choice(String permission) =>
      find.byKey(PluginStagedUpdateSection.choiceKey(permission));
  const requiresOnly =
      "Version 2.0.0 is waiting for a server admin. You've already agreed to "
      'what it requires.';
  const optionalOnly =
      'Version 2.0.0 is waiting for a server admin. It adds optional '
      'permissions. The plugin works without them. You can allow any you want '
      'now.';
  const lastingNote = 'An early yes can only be changed after the update.';
  const chooseFirst = 'Turn on a permission first.';
  const answerUnderOptional =
      'The update requires this. Answer it under “Optional permissions”.';
  const answerUnderReview =
      'The update requires this. Answer it under “Permissions to review”.';
  const leave =
      'You can leave this. BoardGameGeek keeps running on what you agreed, '
      'and you can decide after the update.';
  const agreed =
      "Version 2.0.0 is waiting for a server admin. You've already agreed to "
      'what it asks.';
  const waiting = 'Version 2.0.0 is waiting for a server admin.';

  PluginRequestedPermission own(
    String permission, {
    bool required = true,
    PluginConsentDecision decision = PluginConsentDecision.granted,
    RiskLevel risk = RiskLevel.low,
    bool stagedOnly = false,
    bool staleRisk = false,
    bool grantable = true,
  }) => requested(
    permission,
    scope: PluginConsentScope.household,
    required: required,
    decision: decision,
    risk: risk,
    stagedOnly: stagedOnly,
    staleRisk: staleRisk,
    grantable: grantable,
  );

  PluginRequestedPermission added(
    String permission, {
    bool required = true,
    PluginConsentDecision decision = PluginConsentDecision.pending,
    RiskLevel risk = RiskLevel.low,
    bool staleRisk = false,
    bool grantable = true,
  }) => own(
    permission,
    required: required,
    decision: decision,
    risk: risk,
    staleRisk: staleRisk,
    grantable: grantable,
    stagedOnly: true,
  );

  setUp(() {
    server = ConsentServer([own('low')])
      ..update = [own('low'), added('more'), added('extra', required: false)];
    remote = FakePluginUnitRemote();
    server.attachUnit(remote);
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    PluginUnit unit = household,
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool whole = true,
    bool settle = true,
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
          slug: slug,
          onOpenSettings: (_, _, _) {},
        ),
      ),
    );
    if (!settle) return;
    await tester.pumpAndSettle();
    if (whole) await useWholePage(tester);
  }

  /// As `useWholePage`, where a spinner keeps the page from settling.
  Future<void> tall(WidgetTester tester) async {
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      6000 * tester.view.devicePixelRatio,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> press(WidgetTester tester, Finder control) async {
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) =>
      find.descendant(of: dialog, matching: find.text(text));

  for (final unit in [household, user]) {
    testWidgets('a ${unit.runtimeType} sees what a waiting update adds, and '
        'nothing it asks for now', (tester) async {
      await pumpScreen(tester, unit: unit);

      headingNode(tester, 'Waiting update', level: 2);
      expect(
        find.text(
          'Version 2.0.0 is waiting for a server admin. You can agree now to '
          'what it adds.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reason for more'), findsOneWidget);
      expect(find.text('Reason for extra'), findsOneWidget);
      // Once, among the permissions the running version asks for.
      expect(find.text('Reason for low'), findsOneWidget);
      expect(find.text(leave), findsOneWidget);
    });
  }

  testWidgets("accepting a staged update names the staged version's "
      'checksum', (tester) async {
    await pumpScreen(tester);

    await press(tester, accept);

    final (shown, answers) = remote.answered.single;
    expect(shown.manifestSha256, 'sha-2');
    expect(
      {for (final answer in answers) answer.slug: answer.granted},
      {'more': true},
    );
    expect(
      find.text('1 permission is allowed for the update.'),
      findsOneWidget,
    );
    // The optional one stays to be chosen.
    expect(find.text(requiresOnly), findsOneWidget);
    expect(find.text(agreed), findsNothing);
    expect(choice('extra'), findsOneWidget);
  });

  testWidgets('a waiting update names the feature each permission is for', (
    tester,
  ) async {
    server
      ..features = [featureState('sync'), featureState('search')]
      ..update = [
        own('low'),
        requested(
          'more',
          scope: PluginConsentScope.household,
          stagedOnly: true,
          feature: 'sync',
        ),
        requested(
          'extra',
          scope: PluginConsentScope.household,
          required: false,
          stagedOnly: true,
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

  testWidgets('offers no decline', (tester) async {
    await pumpScreen(tester);

    expect(accept, findsOneWidget);
    expect(find.text('Decline'), findsNothing);
    expect(find.text("Don't allow"), findsNothing);
  });

  testWidgets('an update that went away meanwhile is not an error', (
    tester,
  ) async {
    await pumpScreen(tester);
    remote.onReview = (_) async {
      server.update = null;
      throw unreachable();
    };

    await press(tester, accept);

    expect(heading, findsNothing);
    expect(
      find.text(
        "That update isn't waiting any more. This page shows what the plugin "
        'asks now.',
      ),
      findsOneWidget,
    );
    expect(switchOff, findsOneWidget);
    expect(find.byKey(PluginUnitScreen.errorKey), findsNothing);
  });

  testWidgets('a permission agreed to early is asked for again once its risk '
      'goes up', (tester) async {
    server.update = [
      own('low'),
      added(
        'more',
        risk: RiskLevel.high,
        staleRisk: true,
      ),
    ];

    await pumpScreen(tester);

    expect(
      find.text('Its risk has gone up since it was allowed'),
      findsOneWidget,
    );
    await press(tester, accept);
    expect(remote.answered.single.$2.single.shownRisk, RiskLevel.high);
  });

  testWidgets('a switched-off plugin shows no staged update', (tester) async {
    server.state = PluginUnitState.off;

    await pumpScreen(tester);

    expect(heading, findsNothing);
    expect(accept, findsNothing);
    expect(
      remote.calls,
      isNot(contains('fetchConsent($slug, staged)')),
    );
  });

  testWidgets('a Critical permission asks first, naming what the update '
      'adds', (tester) async {
    server.update = [
      own('low'),
      added('danger', risk: RiskLevel.critical),
    ];
    await pumpScreen(tester);

    await press(tester, accept);
    expect(inDialog('Reason for danger'), findsOneWidget);
    expect(inDialog('Reason for low'), findsNothing);
    await press(tester, inDialog('Cancel'));
    expect(remote.answered, isEmpty);

    await press(tester, accept);
    await press(tester, inDialog('Allow'));
    expect(remote.answered.single.$2.single.slug, 'danger');
  });

  testWidgets('what can be agreed to nowhere here says why, and is never '
      'called agreed', (tester) async {
    server.update = [
      own('low'),
      added('stuck', grantable: false),
      added('new', risk: RiskLevel.unknown),
    ];

    await pumpScreen(tester);

    expect(find.text('Reason for stuck'), findsOneWidget);
    expect(
      find.text(
        "It can't be allowed here. A server admin or a plugin update has to "
        'fix it.',
      ),
      findsOneWidget,
    );
    expect(
      find.text("This version of the app can't answer this. Update the app."),
      findsOneWidget,
    );
    expect(find.text(waiting), findsOneWidget);
    expect(find.text(agreed), findsNothing);
    expect(accept, findsNothing);
    expect(find.text(leave), findsNothing);
  });

  testWidgets('an update that adds nothing says nothing is agreed while the '
      'running version waits for an answer', (tester) async {
    server = ConsentServer([
      own('low', decision: PluginConsentDecision.pending),
    ])..state = PluginUnitState.reviewPending;
    server
      ..update = server.permissions
      ..attachUnit(remote);

    await pumpScreen(tester);

    expect(find.text(waiting), findsOneWidget);
    expect(find.text(agreed), findsNothing);
    expect(accept, findsNothing);
  });

  testWidgets('a waiting update that could not be read says so, keeps Switch '
      'off, and is read again', (tester) async {
    remote.onFetchStaged = () async => throw unreachable();
    await pumpScreen(tester);

    expect(
      find.text(
        'Version 2.0.0 is waiting for a server admin. What it asks '
        "couldn't be read.",
      ),
      findsOneWidget,
    );
    expect(switchOff, findsOneWidget);

    server.attachUnit(remote);
    await press(tester, retry);

    expect(retry, findsNothing);
    expect(find.text('Reason for more'), findsOneWidget);
  });

  testWidgets('offline, Accept is disabled and says why', (tester) async {
    await pumpScreen(tester, offline: ValueNotifier(true));

    expect(tester.widget<ButtonStyleButton>(accept).enabled, isFalse);
    expect(find.text(onlineOnlyCopy), findsWidgets);
  });

  testWidgets('Accept on its way says so, and holds the rest', (tester) async {
    await pumpScreen(tester);
    final answer = Completer<void>();
    remote.onReview = (_) => answer.future;

    await tester.tap(accept);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Accepting…'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(switchOff).enabled, isFalse);
    await tester.tap(accept);
    await tester.pump();
    expect(remote.answered, hasLength(1));
    answer.complete();
    await tester.pumpAndSettle();
  });

  group('optional permissions the update adds', () {
    bool isOn(WidgetTester tester, String permission) =>
        tester.widget<SwitchListTile>(choice(permission)).value;

    Map<String, bool> sent() => {
      for (final answer in remote.answered.last.$2) answer.slug: answer.granted,
    };

    /// Covers the page with another and comes back, which reads it again.
    Future<void> leaveAndReturn(WidgetTester tester) async {
      final navigator = tester.state<NavigatorState>(find.byType(Navigator))
        ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      await useWholePage(tester);
    }

    testWidgets('each has a switch that starts off, one whose risk rose '
        'too', (tester) async {
      server.update = [
        own('low'),
        added('more'),
        added('extra', required: false),
        added('risen', required: false, risk: RiskLevel.high, staleRisk: true),
        added(
          'refused',
          required: false,
          decision: PluginConsentDecision.denied,
        ),
      ];

      await pumpScreen(tester);

      for (final permission in ['extra', 'risen', 'refused']) {
        expect(isOn(tester, permission), isFalse, reason: permission);
      }
      expect(choice('more'), findsNothing);
      expect(find.text(lastingNote), findsOneWidget);
      // Only the required one waits for an answer.
      expect(find.text('Waiting for an answer'), findsOneWidget);
      expect(find.text('Not allowed'), findsOneWidget);
      expect(
        find.text('Its risk has gone up since it was allowed'),
        findsOneWidget,
      );
    });

    testWidgets('Accept sends the required ones and those switched on, and '
        'nothing for the rest', (tester) async {
      server.update = [
        own('low'),
        added('more'),
        added('extra', required: false),
        added('other', required: false),
      ];
      await pumpScreen(tester);

      await press(tester, choice('extra'));
      expect(remote.answered, isEmpty);
      await press(tester, accept);

      expect(sent(), {'more': true, 'extra': true});
    });

    testWidgets('the Critical question names only what is sent', (
      tester,
    ) async {
      server.update = [
        own('low'),
        added('danger', risk: RiskLevel.critical),
        added('left', required: false, risk: RiskLevel.critical),
        added('taken', required: false, risk: RiskLevel.critical),
      ];
      await pumpScreen(tester);
      await press(tester, choice('taken'));

      await press(tester, accept);

      expect(inDialog('Reason for danger'), findsOneWidget);
      expect(inDialog('Reason for taken'), findsOneWidget);
      expect(inDialog('Reason for left'), findsNothing);
    });

    testWidgets('one agreed to shows as allowed, with no switch', (
      tester,
    ) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));

      await press(tester, accept);

      expect(choice('extra'), findsNothing);
      expect(find.text('Reason for extra'), findsOneWidget);
      expect(find.text('Allowed'), findsWidgets);
      expect(find.text(lastingNote), findsNothing);
      expect(find.text(agreed), findsOneWidget);
      expect(accept, findsNothing);
    });

    testWidgets('a choice is kept through another read and a stale answer', (
      tester,
    ) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));

      await leaveAndReturn(tester);
      expect(isOn(tester, 'extra'), isTrue);

      remote.onReview = (_) async {
        server.updateSha = 'sha-3';
        throw const PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.consentStale),
          statusCode: 409,
        );
      };
      await press(tester, accept);
      expect(isOn(tester, 'extra'), isTrue);
    });

    testWidgets('a choice goes once it can no longer be made, and does not '
        'come back switched on', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));

      server.change(
        'extra',
        (permission) => permission.copyWith(grantable: false),
      );
      await leaveAndReturn(tester);
      expect(choice('extra'), findsNothing);
      server.change(
        'extra',
        (permission) => permission.copyWith(grantable: true),
      );
      await leaveAndReturn(tester);

      expect(isOn(tester, 'extra'), isFalse);
    });

    for (final (name, sha) in [('the same', 'sha-2'), ('another', 'sha-3')]) {
      testWidgets('a choice goes once its risk is higher, with $name update '
          'waiting', (tester) async {
        await pumpScreen(tester);
        await press(tester, choice('extra'));

        server
          ..updateSha = sha
          ..change('extra', (p) => p.copyWith(riskLevel: RiskLevel.high));
        await leaveAndReturn(tester);
        expect(isOn(tester, 'extra'), isFalse);

        await press(tester, accept);
        expect(sent(), {'more': true});
      });
    }

    testWidgets('a choice made at a higher risk is kept at a lower one', (
      tester,
    ) async {
      server.change('extra', (p) => p.copyWith(riskLevel: RiskLevel.high));
      await pumpScreen(tester);
      await press(tester, choice('extra'));

      server.change('extra', (p) => p.copyWith(riskLevel: RiskLevel.low));
      await leaveAndReturn(tester);

      expect(isOn(tester, 'extra'), isTrue);
    });

    testWidgets('a choice goes with the update', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      final waiting = server.update;

      server.update = null;
      await leaveAndReturn(tester);
      server.update = waiting;
      await leaveAndReturn(tester);

      expect(isOn(tester, 'extra'), isFalse);
    });

    testWidgets('a choice goes when the plugin is switched off', (
      tester,
    ) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));

      server.state = PluginUnitState.off;
      await leaveAndReturn(tester);
      server.state = PluginUnitState.on;
      await leaveAndReturn(tester);

      expect(isOn(tester, 'extra'), isFalse);
    });

    testWidgets('a choice goes once it is granted, so one whose risk then '
        'rises starts off', (tester) async {
      await pumpScreen(tester);
      await press(tester, choice('extra'));
      await press(tester, accept);

      server.change(
        'extra',
        (permission) => permission.copyWith(
          decision: PluginConsentDecision.pending,
          staleRisk: true,
          riskLevel: RiskLevel.high,
        ),
      );
      await leaveAndReturn(tester);

      expect(isOn(tester, 'extra'), isFalse);
    });

    testWidgets('alone, they say the plugin works without them, and Accept '
        'waits for one', (tester) async {
      final handle = tester.ensureSemantics();
      server.update = [own('low'), added('extra', required: false)];
      await pumpScreen(tester);

      expect(find.text(optionalOnly), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(accept).enabled, isFalse);
      expect(
        tester.getSemantics(accept),
        isSemantics(hint: chooseFirst, isEnabled: false),
      );

      await press(tester, choice('extra'));
      expect(tester.widget<ButtonStyleButton>(accept).enabled, isTrue);
      expect(tester.getSemantics(accept).hint, isEmpty);
      await press(tester, accept);

      expect(sent(), {'extra': true});
      handle.dispose();
    });

    testWidgets('the riskiest are first, as on the form that switches a '
        'plugin on', (tester) async {
      server.update = [
        own('low'),
        added('quiet'),
        added('loud', risk: RiskLevel.high),
        added('mild', required: false),
        added('sharp', required: false, risk: RiskLevel.high),
      ];
      await pumpScreen(tester);

      double top(String permission) =>
          tester.getTopLeft(find.text('Reason for $permission')).dy;
      expect(top('loud'), lessThan(top('quiet')));
      expect(top('sharp'), lessThan(top('mild')));
    });
  });

  testWidgets('what is said of the switches follows them, and what is answered '
      'elsewhere follows Accept', (tester) async {
    server =
        ConsentServer([
            own('low'),
            own('up', required: false, decision: PluginConsentDecision.denied),
          ])
          ..update = [
            own('low'),
            own('up', decision: PluginConsentDecision.denied),
            added('more'),
            added('extra', required: false, risk: RiskLevel.high),
            // Below the switch, having the lower risk and no switch of its own.
            added(
              'held',
              required: false,
              decision: PluginConsentDecision.granted,
            ),
          ]
          ..attachUnit(remote);

    await pumpScreen(tester);

    double top(Finder finder) => tester.getTopLeft(finder).dy;
    final inOrder = [
      top(find.text('Reason for more')),
      top(choice('extra')),
      top(find.text(lastingNote)),
      top(find.text('Reason for held')),
      top(accept),
      top(find.text(leave)),
      top(find.text(answerUnderOptional)),
    ];
    expect(inOrder, [...inOrder]..sort());
  });

  group('what the update requires and the running version asks for too', () {
    /// A plugin that runs without `up` and `held`, which its update requires.
    void raise({
      PluginConsentDecision decision = PluginConsentDecision.denied,
    }) {
      server =
          ConsentServer([
              own('low'),
              own('up', required: false, decision: decision),
            ])
            ..update = [own('low'), own('up', decision: decision)]
            ..attachUnit(remote);
    }

    testWidgets('says to answer an optional one under the optional '
        'permissions', (tester) async {
      raise();

      await pumpScreen(tester);

      expect(find.text(answerUnderOptional), findsOneWidget);
      expect(find.text(waiting), findsOneWidget);
      expect(find.text(agreed), findsNothing);
      expect(accept, findsNothing);
      expect(choice('up'), findsNothing);
      // It is answered where it says.
      expect(
        find.byKey(OptionalPermissionsSection.switchKey('up')),
        findsOneWidget,
      );
    });

    testWidgets('says to answer a required one in the review', (tester) async {
      server = ConsentServer([
        own('low', decision: PluginConsentDecision.pending),
      ])..state = PluginUnitState.reviewPending;
      server.update = server.permissions;
      server.attachUnit(remote);

      await pumpScreen(tester);

      expect(find.text(answerUnderReview), findsOneWidget);
      expect(find.text(agreed), findsNothing);
    });

    testWidgets('says why one that cannot be allowed cannot', (tester) async {
      server =
          ConsentServer([
              own('up', required: false, grantable: false),
            ])
            ..update = [
              own(
                'up',
                grantable: false,
                decision: PluginConsentDecision.pending,
              ),
            ]
            ..attachUnit(remote);

      await pumpScreen(tester);

      expect(find.text(answerUnderOptional), findsNothing);
      // Once in the section, and once under the optional permissions.
      expect(
        find.text(
          "It can't be allowed here. A server admin or a plugin update has to "
          'fix it.',
        ),
        findsNWidgets(2),
      );
    });

    testWidgets('one already allowed is not listed', (tester) async {
      raise(decision: PluginConsentDecision.granted);

      await pumpScreen(tester);

      expect(find.text(answerUnderOptional), findsNothing);
      expect(find.text(agreed), findsOneWidget);
    });
  });

  testWidgets('a unit that decides none of the update is not said to have '
      'agreed', (tester) async {
    server.update = [requested('net:bgg', decidable: false)];

    await pumpScreen(tester);

    expect(find.text(waiting), findsOneWidget);
    expect(find.text(agreed), findsNothing);
  });

  group('while the update is being read', () {
    /// A staged read that answers when the test says.
    Completer<PluginConsentSurface> hold() {
      final read = Completer<PluginConsentSurface>();
      remote.onFetchStaged = () => read.future;
      return read;
    }

    Future<void> pumpHeld(WidgetTester tester) async {
      await pumpScreen(tester, settle: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tall(tester);
    }

    testWidgets('the page shows, Switch off works, and nothing stays '
        'busy', (tester) async {
      hold();

      await pumpHeld(tester);

      expect(find.byKey(PluginUnitScreen.loadingKey), findsNothing);
      expect(heading, findsOneWidget);
      expect(find.text(waiting), findsOneWidget);
      expect(find.text('Loading permissions…'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(switchOff).enabled, isTrue);

      await tester.tap(switchOff);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(inDialog('Switch off'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('BoardGameGeek is switched off.'), findsOneWidget);
      expect(find.byKey(SwitchOnSection.switchOnKey), findsOneWidget);
    });

    testWidgets('a failed one read again is not said a second time', (
      tester,
    ) async {
      remote.onFetchStaged = () async => throw unreachable();
      await pumpScreen(tester);
      final banner = tester.state(find.byType(BgeInlineBanner));
      hold();

      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // The same banner, which has spoken, and not one that arrives again.
      expect(tester.state(find.byType(BgeInlineBanner)), same(banner));
    });

    testWidgets('focus goes from Accept to its report once that is in', (
      tester,
    ) async {
      await pumpScreen(tester);
      final read = hold();
      Focus.of(
        tester.element(
          find.descendant(of: accept, matching: find.byType(Text)).first,
        ),
        createDependency: false,
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      bool headingFocused() => Focus.of(
        tester.element(heading),
        createDependency: false,
      ).hasPrimaryFocus;
      expect(headingFocused(), isTrue);

      read.complete(server.updateSurface);
      await tester.pumpAndSettle();

      expect(
        Focus.of(
          tester.element(find.text('Dismiss')),
          createDependency: false,
        ).hasFocus,
        isTrue,
      );
    });
  });

  group('keyboard focus', () {
    FocusNode focusOf(WidgetTester tester, Finder inside) => Focus.of(
      tester.element(inside),
      createDependency: false,
    );

    Finder labelOf(Finder button) =>
        find.descendant(of: button, matching: find.byType(Text)).first;

    testWidgets('goes from Accept to the report of it', (tester) async {
      await pumpScreen(tester);
      focusOf(tester, labelOf(accept)).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(focusOf(tester, find.text('Dismiss')).hasFocus, isTrue);
    });

    testWidgets('goes from Try again to what it read', (tester) async {
      remote.onFetchStaged = () async => throw unreachable();
      await pumpScreen(tester);
      focusOf(tester, labelOf(retry)).requestFocus();
      await tester.pump();

      server.attachUnit(remote);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(focusOf(tester, heading).hasFocus, isTrue);
    });
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) screen([
      void Function()? seed,
    ]) => (tester, theme) {
      seed?.call();
      return pumpScreen(tester, theme: theme, whole: false);
    };

    auditScreen(
      'an update to agree to',
      pump: screen(
        () => server.update = [
          own('low'),
          added('more', risk: RiskLevel.high, staleRisk: true),
          added('stuck', required: false, grantable: false),
        ],
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(accept, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'an update with only optional permissions',
      pump: screen(
        () => server.update = [own('low'), added('extra', required: false)],
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(choice('extra'), findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'an update being read',
      pump: (tester, theme) {
        remote.onFetchStaged = () => Completer<PluginConsentSurface>().future;
        return pumpScreen(tester, theme: theme, settle: false);
      },
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tall(tester);
        expect(find.text('Loading permissions…'), findsOneWidget);
      },
    );

    auditScreen(
      'an update that could not be read',
      pump: screen(
        () => remote.onFetchStaged = () => Future.error(unreachable()),
      ),
      arrange: (tester) async {
        await useWholePage(tester);
        expect(retry, findsOneWidget);
        expectWholePage(tester);
      },
    );
  });
}
