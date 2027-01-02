import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:plugins/src/consent/widgets/consent_unread.dart';
import 'package:plugins/src/consent/widgets/feature_states.dart';
import 'package:plugins/src/consent/widgets/optional_permissions.dart';
import 'package:plugins/src/consent/widgets/review_section.dart';
import 'package:plugins/src/consent/widgets/settled_permissions.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart' show unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';

void main() {
  late FakePluginUnitRemote remote;
  late ConsentServer server;

  setUp(() {
    server = ConsentServer([]);
    remote = FakePluginUnitRemote();
    server.attach(remote);
  });

  /// The sections as a page stacks them.
  Future<void> pumpSections(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool mayAnswer = true,
    bool enabled = true,
    VoidCallback? onDecline,
    String? declineNote,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: BlocProvider(
          create: (_) => PluginConsentBloc(
            remote: remote,
            unit: const PluginServerUnit(),
            slug: 'bgg',
          )..add(const PluginConsentLoadRequested()),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: BlocBuilder<PluginConsentBloc, PluginConsentState>(
                builder: (context, state) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PluginConsentUnread(state: state),
                    if (state is PluginConsentReady) ...[
                      PluginReviewSection(
                        state: state,
                        mayAnswer: mayAnswer,
                        enabled: enabled,
                        onDecline: onDecline,
                        declineNote: declineNote,
                      ),
                      OptionalPermissionsSection(
                        state: state,
                        mayAnswer: mayAnswer,
                        enabled: enabled,
                      ),
                      SettledPermissionsSection(state: state),
                      FeatureStatesSection(state: state),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  final accept = find.byKey(PluginReviewSection.acceptKey);
  final anyControl = find.byWidgetPredicate(
    (widget) => widget is ButtonStyleButton || widget is SwitchListTile,
  );
  Finder switchOf(String slug) =>
      find.byKey(OptionalPermissionsSection.switchKey(slug));
  Finder keep(String slug) =>
      find.byKey(OptionalPermissionsSection.keepKey(slug));
  Finder refuse(String slug) =>
      find.byKey(OptionalPermissionsSection.refuseKey(slug));

  Future<void> press(WidgetTester tester, Finder control) async {
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  Iterable<String> writes() =>
      remote.calls.where((call) => !call.startsWith('fetch'));

  group('a required permission', () {
    for (final (name, permission, kind, words, answerable) in [
      (
        'never asked',
        requested('p'),
        null,
        'Waiting for an answer',
        true,
      ),
      (
        'refused',
        requested('p', decision: PluginConsentDecision.denied),
        null,
        'Not allowed',
        true,
      ),
      (
        'whose risk went up',
        requested('p', staleRisk: true),
        null,
        'Its risk has gone up since it was allowed',
        true,
      ),
      (
        'the server cannot give',
        requested('p', grantable: false),
        null,
        "It can't be allowed here. A server admin or a plugin update has to "
            'fix it.',
        false,
      ),
      (
        'a server admin decides',
        requested('p', decidable: false),
        PluginConsentKind.outstandingElsewhere,
        'Waiting for a server admin',
        false,
      ),
      (
        'of a kind this app does not know',
        requested('p'),
        PluginConsentKind.unknown,
        'Waiting for an answer',
        false,
      ),
    ]) {
      testWidgets('$name says so, and is ${answerable ? '' : 'not '}for '
          'Accept', (tester) async {
        server
          ..permissions = [permission]
          ..kinds = {'p': ?kind};

        await pumpSections(tester);

        headingNode(tester, 'Permissions to review', level: 2);
        expect(find.text(words), findsOneWidget);
        expect(accept, answerable ? findsOneWidget : findsNothing);
        expect(anyControl, answerable ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('refused, which the server can no longer give, says both and '
        'has no Accept', (tester) async {
      server.permissions = [
        requested(
          'p',
          decision: PluginConsentDecision.denied,
          grantable: false,
        ),
      ];

      await pumpSections(tester);

      expect(find.text('Not allowed'), findsOneWidget);
      expect(find.textContaining("can't be allowed here"), findsOneWidget);
      expect(accept, findsNothing);
    });

    testWidgets('whose risk this app does not know is not for Accept', (
      tester,
    ) async {
      server.permissions = [requested('p', risk: RiskLevel.unknown)];

      await pumpSections(tester);

      expect(find.text('Unknown risk'), findsOneWidget);
      expect(accept, findsNothing);
    });

    testWidgets('one Accept allows each that can be, and leaves the rest', (
      tester,
    ) async {
      server.permissions = [
        requested('a'),
        requested('b', decision: PluginConsentDecision.denied),
        requested('c', grantable: false),
      ];
      await pumpSections(tester);

      await press(tester, accept);

      expect(writes(), ['reviewConsent(a, b)']);
      expect(accept, findsNothing);
      expect(find.text('Permissions to review'), findsOneWidget);
      expect(find.text('Allowed'), findsNWidgets(2));
    });
  });

  for (final required in [true, false]) {
    testWidgets('${required ? 'a required' : 'an optional'} permission shows '
        'the risk and the reason that are answered for, where the two reads '
        'differ', (tester) async {
      server.permissions = [requested('p', required: required)];
      // The features were read before the plugin changed.
      final before = server.unitFeatures;
      server.change(
        'p',
        (p) => p.copyWith(
          riskLevel: RiskLevel.critical,
          reason: 'A newer reason',
        ),
      );
      remote.onFetchFeatures = () async => before;

      await pumpSections(tester);

      expect(find.text('Critical risk'), findsOneWidget);
      expect(find.text('Low risk'), findsNothing);
      expect(find.text('A newer reason'), findsOneWidget);
      expect(find.text('Reason for p'), findsNothing);
    });
  }

  group('an optional permission', () {
    for (final (name, permission, words, on) in [
      (
        'never asked',
        requested('p', required: false),
        'Waiting for an answer',
        false,
      ),
      (
        'refused',
        requested(
          'p',
          required: false,
          decision: PluginConsentDecision.denied,
        ),
        'Not allowed',
        false,
      ),
      (
        'allowed',
        requested(
          'p',
          required: false,
          decision: PluginConsentDecision.granted,
        ),
        'Allowed',
        true,
      ),
    ]) {
      testWidgets('$name has a switch that says so', (tester) async {
        server.permissions = [permission];

        await pumpSections(tester);

        expect(find.text(words), findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchOf('p')).value, on);
        expect(anyControl, findsOneWidget);
      });
    }

    for (final (name, permission, kind, words) in [
      (
        'the server cannot give',
        requested('p', required: false, grantable: false),
        null,
        "It can't be allowed here. A server admin or a plugin update has to "
            'fix it.',
      ),
      (
        'a server admin decides',
        requested('p', required: false, decidable: false),
        PluginConsentKind.outstandingElsewhere,
        'Not allowed: a server admin decides',
      ),
      (
        'of a kind this app does not know',
        requested('p', required: false),
        PluginConsentKind.unknown,
        'Waiting for an answer',
      ),
    ]) {
      testWidgets('$name says so, with no control', (tester) async {
        server
          ..permissions = [permission]
          ..kinds = {'p': ?kind};

        await pumpSections(tester);

        expect(find.text(words), findsOneWidget);
        expect(anyControl, findsNothing);
      });
    }

    testWidgets('an optional permission whose risk went up waits for an answer '
        'though nothing is outstanding', (tester) async {
      server
        ..state = PluginUnitState.reviewPending
        ..permissions = [
          requested('calm', required: false),
          requested('raised', required: false, staleRisk: true),
        ];

      await pumpSections(tester);

      expect(server.standing.outstanding, isEmpty);
      expect(find.text('Permissions to review'), findsNothing);
      expect(
        find.text('Its risk has gone up since it was allowed'),
        findsOneWidget,
      );
      expect(switchOf('raised'), findsNothing);
      expect(
        tester.getTopLeft(keep('raised')).dy,
        lessThan(tester.getTopLeft(switchOf('calm')).dy),
      );
    });

    for (final granted in [true, false]) {
      testWidgets('${granted ? 'Keep allowing' : "Don't allow"} answers a '
          'risk that went up', (tester) async {
        server.permissions = [
          requested('p', required: false, staleRisk: true),
        ];
        await pumpSections(tester);

        await press(tester, granted ? keep('p') : refuse('p'));

        expect(writes(), ['toggleConsent(p, $granted)']);
        expect(tester.widget<SwitchListTile>(switchOf('p')).value, granted);
      });
    }

    testWidgets('a switch writes at once, and shows what the server last '
        'answered until it has', (tester) async {
      server.permissions = [requested('p', required: false)];
      final sent = Completer<void>();
      remote.onToggle = (answer) async {
        await sent.future;
        server.record([answer]);
      };
      await pumpSections(tester);

      await tester.tap(switchOf('p'));
      await tester.pump();
      await tester.pump();

      expect(tester.widget<SwitchListTile>(switchOf('p')).value, isFalse);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      sent.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(switchOf('p')).value, isTrue);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('a switch keeps focus through its own answer, and a second '
        'press then sends nothing', (tester) async {
      server.permissions = [requested('p', required: false)];
      final sent = Completer<void>();
      remote.onToggle = (answer) async {
        await sent.future;
        server.record([answer]);
      };
      await pumpSections(tester);
      final node = tester.widget<SwitchListTile>(switchOf('p')).focusNode!
        ..requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);

      sent.complete();
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      expect(writes(), ['toggleConsent(p, true)']);
    });
  });

  group('what only this version of the app cannot answer', () {
    const line = "This version of the app can't answer this. Update the app.";

    for (final required in [true, false]) {
      final name = required ? 'required' : 'optional';
      for (final (why, permission, kind) in [
        (
          'an unknown risk',
          requested('p', required: required, risk: RiskLevel.unknown),
          null,
        ),
        (
          'an unknown kind',
          requested('p', required: required),
          PluginConsentKind.unknown,
        ),
      ]) {
        testWidgets('$why says so, $name, to a caller who may answer', (
          tester,
        ) async {
          server
            ..permissions = [permission]
            ..kinds = {'p': ?kind};

          await pumpSections(tester);
          expect(find.text(line), findsOneWidget);
          expect(anyControl, findsNothing);

          await pumpSections(tester, mayAnswer: false);
          expect(find.text(line), findsNothing);
        });
      }

      for (final (why, permission, kind) in [
        (
          'the server cannot give',
          requested(
            'p',
            required: required,
            risk: RiskLevel.unknown,
            grantable: false,
          ),
          null,
        ),
        (
          'somebody else decides',
          requested(
            'p',
            required: required,
            risk: RiskLevel.unknown,
            decidable: false,
          ),
          PluginConsentKind.outstandingElsewhere,
        ),
      ]) {
        testWidgets('not for one $why, $name: an update would not help', (
          tester,
        ) async {
          server
            ..permissions = [permission]
            ..kinds = {'p': ?kind};

          await pumpSections(tester);

          expect(find.text('p'), findsOneWidget);
          expect(find.text(line), findsNothing);
        });
      }
    }
  });

  testWidgets('Accept keeps focus through its own answer, and says it is '
      'busy', (tester) async {
    server.permissions = [requested('a')];
    final sent = Completer<void>();
    remote.onReview = (_) => sent.future;
    await pumpSections(tester);
    final node = tester.widget<ButtonStyleButton>(accept).focusNode!
      ..requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(find.text('Accepting…'), findsOneWidget);
    expect(node.hasPrimaryFocus, isTrue);

    // Not recorded, so it is still to answer.
    sent.complete();
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsOneWidget);
    expect(node.hasPrimaryFocus, isTrue);
  });

  testWidgets('a server review offers no decline', (tester) async {
    server.permissions = [requested('a')];

    await pumpSections(tester, declineNote: 'Switch it off instead.');

    expect(find.byKey(PluginReviewSection.declineKey), findsNothing);
    expect(find.text('Switch it off instead.'), findsOneWidget);
  });

  testWidgets('a server review with nothing to accept offers nothing in its '
      'place', (tester) async {
    server.permissions = [
      requested('a', grantable: false),
      requested('b', risk: RiskLevel.unknown),
    ];

    await pumpSections(tester, declineNote: 'Switch it off instead.');

    expect(find.text('Permissions to review'), findsOneWidget);
    expect(accept, findsNothing);
    expect(find.text('Switch it off instead.'), findsNothing);
  });

  testWidgets('a unit that can decline a review has the button for it', (
    tester,
  ) async {
    server.permissions = [requested('a')];
    var declined = 0;
    await pumpSections(
      tester,
      onDecline: () => declined++,
      declineNote: 'Switch it off instead.',
    );

    await press(tester, find.text('Decline'));

    expect(declined, 1);
    expect(find.text('Switch it off instead.'), findsNothing);
  });

  testWidgets('with nothing that can be answered there is no Decline', (
    tester,
  ) async {
    server
      ..permissions = [
        requested('a', grantable: false),
        requested('b', decidable: false),
      ]
      ..kinds = {'b': PluginConsentKind.outstandingElsewhere};

    await pumpSections(tester, onDecline: () {});

    expect(find.text('Permissions to review'), findsOneWidget);
    expect(anyControl, findsNothing);
  });

  testWidgets('accepting a Critical permission asks first and names it', (
    tester,
  ) async {
    server.permissions = [
      requested('calm'),
      requested('db:admin', risk: RiskLevel.critical, reason: 'Runs the lot'),
    ];
    await pumpSections(tester);
    final dialog = find.byType(AlertDialog);
    Finder inDialog(String text) =>
        find.descendant(of: dialog, matching: find.text(text));

    await press(tester, accept);

    expect(inDialog('Runs the lot'), findsOneWidget);
    expect(inDialog('db:admin'), findsOneWidget);
    expect(inDialog('calm'), findsNothing);
    await press(tester, inDialog('Cancel'));
    expect(writes(), isEmpty);

    await press(tester, accept);
    await press(tester, inDialog('Allow'));
    expect(writes(), ['reviewConsent(calm, db:admin)']);
  });

  testWidgets('a Critical switch asks before it allows, and not before it '
      'refuses', (tester) async {
    server.permissions = [
      requested('p', required: false, risk: RiskLevel.critical),
    ];
    await pumpSections(tester);

    await press(tester, switchOf('p'));
    expect(writes(), isEmpty);
    await press(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Allow'),
      ),
    );
    expect(writes(), ['toggleConsent(p, true)']);

    await press(tester, switchOf('p'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(writes(), ['toggleConsent(p, true)', 'toggleConsent(p, false)']);
  });

  testWidgets('a caller who may not answer reads every permission, with no '
      'control', (tester) async {
    server.permissions = [
      requested('asked'),
      requested('choice', required: false),
      requested('raised', required: false, staleRisk: true),
      requested('allowed', decision: PluginConsentDecision.granted),
    ];

    await pumpSections(tester, mayAnswer: false, declineNote: 'Note');

    for (final slug in ['asked', 'choice', 'raised', 'allowed']) {
      expect(find.text(slug), findsOneWidget, reason: slug);
    }
    expect(anyControl, findsNothing);
    expect(find.text('Note'), findsNothing);
  });

  for (final offline in [true, false]) {
    testWidgets(
      offline
          ? 'offline, every control is disabled and says why'
          : "every control waits for another's write",
      (tester) async {
        server.permissions = [
          requested('asked'),
          requested('choice', required: false),
          requested('raised', required: false, staleRisk: true),
        ];
        final notifier = ValueNotifier(offline);
        addTearDown(notifier.dispose);

        await pumpSections(tester, offline: notifier, enabled: offline);

        for (final button in [accept, keep('raised'), refuse('raised')]) {
          expect(
            tester.widget<ButtonStyleButton>(button).onPressed,
            isNull,
            reason: '$button',
          );
        }
        expect(
          tester.widget<SwitchListTile>(switchOf('choice')).onChanged,
          isNull,
        );
        // One under Accept, and one under the optional ones.
        expect(
          find.text(onlineOnlyCopy),
          offline ? findsNWidgets(2) : findsNothing,
        );
      },
    );
  }

  testWidgets('each permission names the feature it is for, wherever it is '
      'listed', (tester) async {
    server
      ..features = [
        featureState('sync'),
        featureState('search'),
        featureState('mail'),
      ]
      ..permissions = [
        requested('required', feature: 'sync'),
        requested('optional', required: false, feature: 'search'),
        requested(
          'settled',
          feature: 'mail',
          decision: PluginConsentDecision.granted,
        ),
        requested('whole'),
      ];

    await pumpSections(tester);

    for (final name in ['sync', 'search', 'mail']) {
      expect(
        find.text('For the feature “Feature $name”'),
        findsOneWidget,
        reason: name,
      );
    }
    expect(find.textContaining('For the feature'), findsNWidgets(3));
  });

  testWidgets('a feature the read does not list goes by its own name', (
    tester,
  ) async {
    server.permissions = [requested('a', feature: 'sync')];

    await pumpSections(tester);

    expect(find.text('For the feature “sync”'), findsOneWidget);
  });

  group('the other permissions', () {
    testWidgets('say who decides them', (tester) async {
      PluginRequestedPermission perUnit(
        String slug,
        PluginConsentScope scope,
      ) => requested(
        slug,
        scope: scope,
        decidable: false,
        decision: PluginConsentDecision.perUnit,
      );
      server.permissions = [
        requested('allowed', decision: PluginConsentDecision.granted),
        perUnit('household', PluginConsentScope.household),
        perUnit('user', PluginConsentScope.user),
        perUnit('other', PluginConsentScope.unknown),
      ];

      await pumpSections(tester);

      // Nothing is above them to be other than.
      headingNode(tester, 'Permissions', level: 2);
      for (final words in [
        'Allowed',
        'Each household decides',
        'Each user decides',
        "This app doesn't know who decides",
      ]) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
    });

    testWidgets('a plugin that asks for nothing says so', (tester) async {
      await pumpSections(tester);

      expect(find.text('It asks for no permissions.'), findsOneWidget);
    });
  });

  group('a feature', () {
    Future<void> pumpFeature(
      WidgetTester tester,
      PluginFeatureState feature, {
      List<PluginRequestedPermission> permissions = const [],
      Map<String, PluginConsentKind> kinds = const {},
    }) {
      server
        ..features = [feature]
        ..permissions = permissions
        ..kinds = kinds;
      return pumpSections(tester);
    }

    testWidgets('with all it needs is on', (tester) async {
      await pumpFeature(tester, featureState('sync'));

      headingNode(tester, 'What it adds', level: 2);
      expect(find.text('Feature sync'), findsOneWidget);
      expect(find.text('On'), findsOneWidget);
    });

    for (final (name, permission, kind, words) in [
      (
        'refused',
        requested(
          'p',
          reason: 'Read games',
          decision: PluginConsentDecision.denied,
        ),
        null,
        "Off: “Read games” isn't allowed",
      ),
      (
        'never asked',
        requested('p', reason: 'Read games'),
        null,
        'Off: “Read games” is waiting for an answer',
      ),
      (
        'whose risk went up',
        requested('p', reason: 'Read games', staleRisk: true),
        null,
        'Off: “Read games” is waiting for an answer',
      ),
      (
        'the server cannot give',
        requested('p', reason: 'Read games', grantable: false),
        null,
        "Off: “Read games” can't be allowed here",
      ),
      (
        'somebody else decides',
        requested('p', reason: 'Read games', decidable: false),
        PluginConsentKind.outstandingElsewhere,
        'Off: a server admin decides about “Read games”',
      ),
    ]) {
      testWidgets('that needs one $name says so', (tester) async {
        await pumpFeature(
          tester,
          featureState('sync', active: false, blocking: ['p']),
          permissions: [permission],
          kinds: {'p': ?kind},
        );

        expect(find.text(words), findsOneWidget);
      });
    }

    testWidgets('a server admin refused is not said to be refused here', (
      tester,
    ) async {
      // What a household reads: the permission is denied, by somebody else.
      await pumpFeature(
        tester,
        featureState('sync', active: false, blocking: ['p']),
        permissions: [
          requested(
            'p',
            decidable: false,
            decision: PluginConsentDecision.denied,
          ),
        ],
        kinds: {'p': PluginConsentKind.outstandingElsewhere},
      );

      expect(
        find.text('Off: a server admin decides about “Reason for p”'),
        findsOneWidget,
      );
      expect(find.textContaining("isn't allowed"), findsNothing);
    });

    testWidgets('names every permission that keeps it off', (tester) async {
      await pumpFeature(
        tester,
        featureState('sync', active: false, blocking: ['a', 'b']),
        permissions: [
          requested('a'),
          requested('b', decision: PluginConsentDecision.denied),
        ],
      );

      expect(
        find.text('Off: “Reason for a” is waiting for an answer'),
        findsOneWidget,
      );
      expect(find.text("Off: “Reason for b” isn't allowed"), findsOneWidget);
    });

    testWidgets("a feature decided by households isn't said to be on for "
        'everyone', (tester) async {
      await pumpFeature(tester, featureState('sync', perUnit: ['p']));

      expect(
        find.text('Each household or user also decides for itself.'),
        findsOneWidget,
      );
    });

    for (final (state, words) in [
      (PluginUnitState.off, 'Off: the plugin is switched off'),
      (PluginUnitState.needsConfiguration, 'Off: the plugin needs settings'),
      (PluginUnitState.unavailable, "Off: the plugin can't run"),
    ]) {
      testWidgets('allowed all it needs is not on while the plugin is '
          '${state.name}', (tester) async {
        server
          ..state = state
          ..served = false;

        await pumpFeature(tester, featureState('sync'));

        expect(find.text(words), findsOneWidget);
        expect(find.text('On'), findsNothing);
      });
    }
  });

  testWidgets('permissions that could not be read say so, and are read again '
      'on request', (tester) async {
    remote.onFetchConsent = () async => throw unreachable();
    await pumpSections(tester);
    expect(
      find.textContaining("couldn't load this plugin's permissions"),
      findsOneWidget,
    );

    server.attach(remote);
    await press(tester, find.byKey(PluginConsentUnread.retryKey));

    expect(find.text('It asks for no permissions.'), findsOneWidget);
  });

  group('accessibility audit', () {
    const long =
        'Reads the games in your collection, and how you have rated them, to '
        'suggest others';

    void everything() {
      server
        ..permissions = [
          requested('games:read', reason: long, feature: 'sync'),
          requested(
            'games:administrate-everything',
            risk: RiskLevel.critical,
            decision: PluginConsentDecision.denied,
          ),
          requested('b', grantable: false, risk: RiskLevel.high),
          requested('newer', risk: RiskLevel.unknown),
          requested('raised', required: false, reason: long, staleRisk: true),
          requested(
            'choice',
            required: false,
            reason: long,
            feature: 'search',
          ),
          requested('allowed', decision: PluginConsentDecision.granted),
        ]
        ..features = [
          featureState('sync', active: false, blocking: ['games:read', 'b']),
          featureState('search', perUnit: ['choice']),
        ];
    }

    auditScreen(
      'every section, whole',
      pump: (tester, theme) {
        everything();
        return pumpSections(tester, theme: theme, onDecline: () {});
      },
      arrange: (tester) async {
        await useWholePage(tester);
        expect(accept, findsOneWidget);
        expect(keep('raised'), findsOneWidget);
        expect(switchOf('choice'), findsOneWidget);
      },
    );

    for (final busy in ['a review', 'a switch', 'a risk that went up']) {
      auditScreen(
        '$busy on its way',
        pump: (tester, theme) {
          everything();
          server.change(
            'games:administrate-everything',
            (p) => p.copyWith(riskLevel: RiskLevel.low),
          );
          remote
            ..onReview = ((_) => Completer<void>().future)
            ..onToggle = (_) => Completer<void>().future;
          return pumpSections(tester, theme: theme);
        },
        settle: false,
        arrange: (tester) async {
          await useWholePage(tester);
          await tester.tap(switch (busy) {
            'a review' => accept,
            'a switch' => switchOf('choice'),
            _ => keep('raised'),
          });
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(
            busy == 'a review'
                ? find.text('Accepting…')
                : find.byType(LinearProgressIndicator),
            findsOneWidget,
          );
        },
      );
    }

    auditScreen(
      'the dialog before a Critical permission is allowed',
      pump: (tester, theme) {
        everything();
        return pumpSections(tester, theme: theme);
      },
      arrange: (tester) async {
        await useWholePage(tester);
        await tester.tap(accept);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      },
    );

    auditScreen(
      'permissions that could not be read',
      pump: (tester, theme) {
        remote.onFetchConsent = () async => throw unreachable();
        return pumpSections(tester, theme: theme);
      },
      arrange: (tester) async =>
          expect(find.byKey(PluginConsentUnread.retryKey), findsOneWidget),
    );
  });
}
