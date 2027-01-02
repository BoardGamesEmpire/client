import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:plugins/src/review/widgets/advisory_section.dart';
import 'package:plugins/src/review/widgets/analysis_section.dart';
import 'package:plugins/src/review/widgets/retype_field.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_artifacts.dart';
import '../support/fake_plugin_remote.dart' show plugin;

const _critical = PluginPermissionRequest(
  slug: 'server:manage',
  required: true,
  consentScope: PluginConsentScope.server,
  riskLevel: RiskLevel.critical,
  reason: 'To change server settings',
);
const _optional = PluginPermissionRequest(
  slug: 'game:read',
  required: false,
  consentScope: PluginConsentScope.server,
  riskLevel: RiskLevel.low,
  reason: 'To see which games there are',
);
const _household = PluginPermissionRequest(
  slug: 'event:read',
  required: true,
  consentScope: PluginConsentScope.household,
  riskLevel: RiskLevel.medium,
  reason: 'To see your events',
);
const _user = PluginPermissionRequest(
  slug: 'user:read',
  required: true,
  consentScope: PluginConsentScope.user,
  riskLevel: RiskLevel.high,
  reason: 'To see your name',
);

const _lodash = PluginAdvisoryFinding(
  packageName: 'lodash',
  version: '4.17.20',
  severity: PluginAdvisorySeverity.high,
  title: 'Command injection in lodash',
  advisoryUrl: 'https://github.com/advisories/GHSA-35jh-r3h4-6jhm',
);

const _brokenManifest = PluginManifestIssue(
  code: 'INVALID_SLUG',
  path: 'permissions.0',
  message: 'Expected a permission slug',
);

/// A review with one of everything to confirm, and something in every section.
PluginArtifactReview fullest() => review(
  features: const [
    PluginFeature(
      name: 'search',
      displayName: 'Game search',
      description: 'Finds games on BoardGameGeek',
    ),
  ],
  permissions: const [_optional, _household, _critical, _user],
  criticalSlugsToReenter: ['server:manage'],
  forbiddenImportsToAccept: ['node:net'],
  advisoryCheck: advisories(
    outcome: PluginAdvisoryOutcome.failed,
    message: 'npm did not answer in time.',
    skipConfirmationRequired: true,
    findings: const [_lodash],
    packagesToReenter: ['lodash'],
  ),
  findings: const [
    PluginAnalysisFinding(
      file: 'dist/index.js',
      forbidden: true,
      specifier: 'node:net',
    ),
    PluginAnalysisFinding(file: 'dist/other.js', forbidden: false),
    PluginAnalysisFinding(
      file: 'dist/lazy.js',
      forbidden: false,
      specifier: 'left-pad',
    ),
  ],
  findingsTruncated: true,
  warnings: const [
    PluginManifestIssue(
      code: 'IN_PROCESS_REQUESTED',
      path: 'executionMode',
      message: 'raw server words',
    ),
    PluginManifestIssue(
      code: 'REQUIRED_UNIT_SCOPE_PERMISSION',
      path: 'permissions.1',
      message: 'A household can switch this plugin on only by agreeing.',
    ),
  ],
);

void main() {
  late FakePluginArtifactRemote remote;
  late PluginArtifactReview server;
  late List<String> left;
  late List<Uri> opened;

  setUp(() {
    server = review();
    remote = FakePluginArtifactRemote()
      ..onFetch = ((_) async => server)
      ..onInstall = (_) async => plugin('bgg', enabled: false);
    left = [];
    opened = [];
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    bool opensDataGateways = true,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginReviewScreen(
          remote: remote,
          sha256: sha,
          onInstalled: (_, slug) => left.add('installed $slug'),
          onAddAgain: (_) => left.add('add again'),
          onOpenDataGateways: opensDataGateways
              ? (_) => left.add('DataGateways')
              : null,
          openLink: (uri) async => opened.add(uri),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  final install = find.byKey(PluginReviewScreen.installKey);
  final checkAgain = find.byKey(AdvisorySection.checkAgainKey);
  final skip = find.byKey(AdvisorySection.skipKey);
  final readAgain = find.byKey(PluginReviewScreen.readAgainKey);
  final openDataGateways = find.byKey(PluginReviewScreen.openDataGatewaysKey);

  Finder outcome(String text) => find.descendant(
    of: find.byKey(PluginReviewScreen.outcomeKey),
    matching: find.textContaining(text),
  );

  Finder field(PluginRetypeKind kind, String name) =>
      find.byKey(RetypeField.fieldKey(kind, name));
  final criticalField = field(PluginRetypeKind.permission, 'server:manage');
  final importField = field(PluginRetypeKind.import, 'node:net');
  final packageField = field(PluginRetypeKind.package, 'lodash');

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> type(WidgetTester tester, Finder target, String text) async {
    await tester.ensureVisible(target);
    await tester.enterText(target, text);
    await tester.pumpAndSettle();
  }

  Future<void> confirmAll(WidgetTester tester) async {
    await type(tester, criticalField, 'server:manage');
    await type(tester, packageField, 'lodash');
    await press(tester, skip);
    await type(tester, importField, ' node:net ');
  }

  bool hasFocus(WidgetTester tester, Finder within) {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused != null &&
        find
            .descendant(
              of: within,
              matching: find.byElementPredicate((e) => e == focused),
              matchRoot: true,
            )
            .evaluate()
            .isNotEmpty;
  }

  /// The words on the page, from top to bottom.
  List<String> words(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(find.byType(Text))) ?text.data,
  ];

  group('says', () {
    testWidgets('what the plugin is', (tester) async {
      server = fullest();
      await pumpScreen(tester);

      headingNode(tester, 'BoardGameGeek', level: 2);
      for (final text in [
        'Game data from BoardGameGeek',
        'Version 1.2.0',
        'DataGateway',
        'Size: 2 KiB',
        'Downloaded from plugins.example.com',
        'Game search',
        'It says it contacts: boardgamegeek.com',
        'Kept until December 30, 2026',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.widgetWithText(SelectableText, sha), findsOneWidget);
    });

    testWidgets('names the setting a host comes from', (tester) async {
      server = review(
        outboundDomainSettings: const [
          PluginDomainSetting(setting: 'host', title: 'Server address'),
        ],
        url: null,
      );
      await pumpScreen(tester);

      expect(
        find.text('It says it contacts: boardgamegeek.com'),
        findsOneWidget,
      );
      expect(
        find.text(
          'It also contacts the address entered in its setting '
          '“Server address”.',
        ),
        findsOneWidget,
      );
      expect(find.text('Uploaded'), findsOneWidget);
    });

    testWidgets('a setting with no title goes by its name', (tester) async {
      server = review(
        outboundDomains: const [],
        outboundDomainSettings: const [
          PluginDomainSetting(setting: 'host'),
          PluginDomainSetting(setting: 'proxy', title: ''),
        ],
      );
      await pumpScreen(tester);

      // With no fixed host there is nothing for it to be "also" to, and
      // saying it contacts nothing would be wrong.
      for (final name in ['host', 'proxy']) {
        expect(
          find.text(
            'It contacts the address entered in its setting “$name”.',
          ),
          findsOneWidget,
        );
      }
      expect(find.textContaining('no addresses'), findsNothing);
    });

    testWidgets('that it contacts nothing, and asks for nothing', (
      tester,
    ) async {
      server = review(outboundDomains: []);
      await pumpScreen(tester);

      expect(find.text('It says it contacts no addresses.'), findsOneWidget);
      expect(find.text('It asks for no permissions.'), findsOneWidget);
      expect(
        find.text("Code the server doesn't expect"),
        findsNothing,
      );
      expect(find.text('Notes from the server'), findsNothing);
    });

    testWidgets('which feature a permission is for', (tester) async {
      server = review(
        features: const [
          PluginFeature(
            name: 'search',
            displayName: 'Game search',
            description: 'Finds games on BoardGameGeek',
          ),
        ],
        permissions: [
          _optional.copyWith(feature: 'search'),
          _household,
        ],
      );
      await pumpScreen(tester);

      expect(find.text('For the feature “Game search”'), findsOneWidget);
      expect(find.textContaining('For the feature'), findsOneWidget);
    });

    testWidgets('who decides each permission, the riskiest first', (
      tester,
    ) async {
      server = fullest();
      await pumpScreen(tester);

      const serverNote =
          'Installing agrees to all of these for the server, the optional '
          'ones too.';
      final said = words(tester);
      expect(
        [
          for (final text in said)
            if ({
              'For the server',
              serverNote,
              'server:manage',
              'Critical risk',
              'game:read',
              'Optional',
              'Low risk',
              'For each household',
              'Each household decides these when it switches the plugin on.',
              'event:read',
              'Medium risk',
              'For each user',
              'Each user decides these when they switch the plugin on.',
              'user:read',
              'High risk',
            }.contains(text))
              text,
        ],
        [
          'For the server',
          serverNote,
          'server:manage',
          'Critical risk',
          'game:read',
          'Optional',
          'Low risk',
          'For each household',
          'Each household decides these when it switches the plugin on.',
          'event:read',
          'Medium risk',
          'For each user',
          'Each user decides these when they switch the plugin on.',
          'user:read',
          'High risk',
        ],
      );
      expect(find.text('To change server settings'), findsOneWidget);
    });

    testWidgets('the known problems, each with its advisory', (tester) async {
      server = fullest();
      await pumpScreen(tester);

      expect(find.text('npm did not answer in time.'), findsOneWidget);
      await tester.ensureVisible(find.text('lodash'));
      await tester.pumpAndSettle();
      headingNode(tester, 'lodash', level: 3);
      expect(find.text('High severity, version 4.17.20'), findsOneWidget);

      await press(tester, find.text('Command injection in lodash'));
      expect(opened, [Uri.parse(_lodash.advisoryUrl)]);
    });

    testWidgets('a problem whose address is no web address without a link', (
      tester,
    ) async {
      server = review(
        advisoryCheck: advisories(
          findings: [_lodash.copyWith(advisoryUrl: 'javascript:alert(1)')],
        ),
      );
      await pumpScreen(tester);

      await press(tester, find.text('Command injection in lodash'));
      expect(opened, isEmpty);
    });

    testWidgets('the forbidden imports, and the other findings unfolded', (
      tester,
    ) async {
      server = fullest();
      await pumpScreen(tester);

      await tester.ensureVisible(find.text('node:net'));
      await tester.pumpAndSettle();
      headingNode(tester, 'node:net', level: 3);
      expect(find.text('In dist/index.js'), findsOneWidget);
      expect(find.text('Some findings were left out.'), findsOneWidget);
      expect(find.text('left-pad'), findsNothing);

      await press(tester, find.byKey(AnalysisSection.othersKey));

      expect(find.text('left-pad'), findsOneWidget);
      expect(find.text('In dist/lazy.js'), findsOneWidget);
      expect(find.text("Code the server couldn't check"), findsOneWidget);
      expect(find.text('Hide 2 other findings'), findsOneWidget);
    });

    testWidgets("the server's notes, one in the client's words", (
      tester,
    ) async {
      server = fullest();
      await pumpScreen(tester);

      expect(
        find.text(
          'The author asks to run this plugin inside the server. It will run '
          'in its own process unless a server admin changes that.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('raw server words'), findsNothing);
      expect(
        find.textContaining(
          'A household can switch this plugin on only by agreeing. '
          '(permissions.1, REQUIRED_UNIT_SCOPE_PERMISSION)',
        ),
        findsOneWidget,
      );
    });
  });

  for (final (name, blocked, reason) in [
    (
      'it is installed already',
      review(
        installState: PluginInstallState.installed,
        installedVersion: '1.1.0',
      ),
      "BoardGameGeek 1.1.0 is already installed. The app can't update a "
          'plugin yet.',
    ),
    (
      'a DataGateway has its name',
      review(dataGatewayNameConflict: 'BGG'),
      'Another DataGateway is already named BGG. Rename it, then come back '
          'here.',
    ),
    (
      "the server doesn't know a permission",
      review(
        permissions: [_critical.copyWith(riskLevel: RiskLevel.unknown)],
      ),
      "This server doesn't know the permission server:manage, so the plugin "
          "can't be installed.",
    ),
  ]) {
    testWidgets('offers no Install when $name, and says why', (tester) async {
      server = blocked;
      await pumpScreen(tester);

      expect(install, findsNothing);
      expect(
        find.descendant(
          of: find.byKey(PluginReviewScreen.blockedKey),
          matching: find.text(reason),
        ),
        findsOneWidget,
      );
      // Again where Install would be.
      expect(find.text(reason), findsNWidgets(2));
    });
  }

  testWidgets('announces why there is no Install', (tester) async {
    server = review(dataGatewayNameConflict: 'BGG');
    await pumpScreen(tester);

    final announced = tester.widgetList<Semantics>(
      find.ancestor(
        of: find.text(
          'Another DataGateway is already named BGG. Rename it, then come '
          'back here.',
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && (widget.properties.liveRegion ?? false),
        ),
      ),
    );
    // Once, where Install would be: the section above says it in silence.
    expect(announced, hasLength(1));
  });

  testWidgets('of an installed plugin asks for nothing to be confirmed', (
    tester,
  ) async {
    server = fullest().copyWith(
      installState: PluginInstallState.installed,
      installedVersion: '1.1.0',
    );
    await pumpScreen(tester);

    expect(find.byType(RetypeField), findsWidgets);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(AdvisorySection.skipKey), findsNothing);
  });

  group('a plugin that is blocked', () {
    setUp(() => server = review(dataGatewayNameConflict: 'BGG'));

    testWidgets('is read again on request, and offers Install once nothing '
        'stops it', (tester) async {
      await pumpScreen(tester);
      final answer = Completer<PluginArtifactReview>();
      remote.onFetch = (_) => answer.future;

      await press(tester, readAgain);
      expect(find.text('Reading the review…'), findsOneWidget);
      expect(find.text('Game data from BoardGameGeek'), findsOneWidget);
      await press(tester, readAgain);
      expect(remote.calls, hasLength(2));

      answer.complete(review());
      await tester.pumpAndSettle();
      expect(readAgain, findsNothing);
      expect(find.byKey(PluginReviewScreen.blockedKey), findsNothing);
      expect(find.byKey(PluginReviewScreen.outcomeKey), findsNothing);
      await press(tester, install);
      expect(left, ['installed bgg']);
    });

    testWidgets('keeps focus on the button while nothing changes', (
      tester,
    ) async {
      await pumpScreen(tester);
      Focus.of(
        tester.element(
          find.descendant(of: readAgain, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(remote.calls, hasLength(2));
      expect(hasFocus(tester, readAgain), isTrue);
    });

    testWidgets('says when it could not be read again, and keeps the review', (
      tester,
    ) async {
      await pumpScreen(tester);
      remote.onFetch = (_) async =>
          throw const PluginTransientException('lost');

      await press(tester, readAgain);
      await tester.pumpAndSettle();

      expect(outcome("We couldn't read the review again."), findsOneWidget);
      expect(find.text('Game data from BoardGameGeek'), findsOneWidget);
      expect(readAgain, findsOneWidget);
    });

    testWidgets('is not read again while offline', (tester) async {
      final offline = ValueNotifier(true);
      addTearDown(offline.dispose);
      await pumpScreen(tester, offline: offline);

      await tester.tap(readAgain, warnIfMissed: false);
      await tester.pump();

      expect(remote.calls, hasLength(1));
    });

    testWidgets('by the name of a DataGateway leads to the DataGateways', (
      tester,
    ) async {
      await pumpScreen(tester);

      await press(tester, openDataGateways);

      expect(left, ['DataGateways']);
    });

    testWidgets('by anything else, or with nowhere to go, offers no way to '
        'them', (tester) async {
      await pumpScreen(tester, opensDataGateways: false);
      expect(openDataGateways, findsNothing);

      await tester.pumpWidget(const SizedBox());
      server = review(installState: PluginInstallState.installed);
      await pumpScreen(tester);
      expect(openDataGateways, findsNothing);
      expect(readAgain, findsOneWidget);
    });
  });

  testWidgets('a review that comes back into view is read again, and keeps '
      'what was typed', (tester) async {
    server = fullest();
    await pumpScreen(tester);
    await type(tester, criticalField, 'server:manage');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(remote.calls, hasLength(1));

    navigator.pop();
    await tester.pumpAndSettle();

    expect(remote.calls, ['fetch($sha)', 'fetch($sha)']);
    expect(find.text('server:manage'), findsNWidgets(2));
    expect(find.byKey(PluginReviewScreen.outcomeKey), findsNothing);
  });

  group('Install', () {
    testWidgets('installs once everything is confirmed', (tester) async {
      server = fullest();
      await pumpScreen(tester);
      await confirmAll(tester);

      await press(tester, install);

      expect(remote.installs, hasLength(1));
      expect(remote.installs.single.confirmAdvisorySkip, isTrue);
      expect(left, ['installed bgg']);
    });

    testWidgets('goes to the first thing left to confirm, in reading order', (
      tester,
    ) async {
      server = fullest();
      await pumpScreen(tester);

      await press(tester, install);
      await tester.pumpAndSettle();
      expect(hasFocus(tester, criticalField), isTrue);
      expect(
        find.text("This doesn't match server:manage."),
        findsWidgets,
      );

      await type(tester, criticalField, 'server:manage');
      await type(tester, importField, 'node:ne');
      await press(tester, install);
      await tester.pumpAndSettle();
      expect(hasFocus(tester, packageField), isTrue);

      await type(tester, packageField, 'lodash');
      await press(tester, install);
      await tester.pumpAndSettle();
      expect(hasFocus(tester, skip), isTrue);
      expect(
        find.text(
          'Tick this to install without the check, or run the check again.',
        ),
        findsOneWidget,
      );

      await press(tester, skip);
      await press(tester, install);
      await tester.pumpAndSettle();
      expect(hasFocus(tester, importField), isTrue);
      expect(remote.installs, isEmpty);
    });

    testWidgets('holds the page while it installs', (tester) async {
      server = fullest();
      final answer = Completer<InstalledPlugin>();
      remote.onInstall = (_) => answer.future;
      await pumpScreen(tester);
      await confirmAll(tester);

      await press(tester, install);

      expect(find.text('Installing…'), findsOneWidget);
      for (final field in tester.widgetList<TextField>(
        find.byType(TextField),
      )) {
        expect(field.readOnly, isTrue);
      }
      await press(tester, skip);
      expect(tester.widget<CheckboxListTile>(skip).value, isTrue);
      expect(tester.widget<OutlinedButton>(checkAgain).onPressed, isNull);
      answer.complete(plugin('bgg'));
      await tester.pump();
    });

    testWidgets('with no answer keeps everything typed, and says that '
        'installing again is safe', (tester) async {
      server = fullest();
      remote.onInstall = (_) async =>
          throw const PluginTransientException('lost');
      await pumpScreen(tester);
      await confirmAll(tester);

      await press(tester, install);
      await tester.pumpAndSettle();

      expect(
        outcome(
          "The server didn't answer. Installing again is safe: it won't "
          'install twice.',
        ),
        findsOneWidget,
      );
      remote.onInstall = (_) async => plugin('bgg');
      await press(tester, install);
      expect(left, ['installed bgg']);
    });

    testWidgets('of a review that changed shows the new one, and keeps what '
        'was typed for a name still asked for', (tester) async {
      server = fullest();
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.criticalConfirmation);
      await pumpScreen(tester);
      await confirmAll(tester);
      server = fullest().copyWith(
        permissions: [
          _critical,
          _optional.copyWith(riskLevel: RiskLevel.critical),
        ],
        criticalSlugsToReenter: ['server:manage', 'game:read'],
        forbiddenImportsToAccept: ['node:tls'],
      );

      await press(tester, install);
      await tester.pumpAndSettle();

      expect(
        outcome(
          'Something changed since you opened this. Check it again before '
          'installing.',
        ),
        findsOneWidget,
      );
      String typed(Finder field) => tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .controller
          .text;
      expect(typed(criticalField), 'server:manage');
      expect(typed(packageField), 'lodash');
      expect(tester.widget<CheckboxListTile>(skip).value, isTrue);
      expect(importField, findsNothing);
      expect(typed(field(PluginRetypeKind.import, 'node:tls')), isEmpty);

      await press(tester, install);
      await tester.pumpAndSettle();
      expect(
        hasFocus(tester, field(PluginRetypeKind.permission, 'game:read')),
        isTrue,
      );
      expect(remote.installs, hasLength(1));

      await type(
        tester,
        field(PluginRetypeKind.permission, 'game:read'),
        'game:read',
      );
      expect(find.byKey(PluginReviewScreen.outcomeKey), findsNothing);
    });

    testWidgets('refused for good says why', (tester) async {
      remote.onInstall = (_) async => throw refused(
        PluginRefusalCode.permissionCollision,
        names: ['plugin|bgg|sync'],
      );
      await pumpScreen(tester);

      await press(tester, install);
      await tester.pumpAndSettle();

      expect(outcome("We couldn't install the plugin"), findsOneWidget);
      expect(
        outcome('already exist on this server: plugin|bgg|sync.'),
        findsOneWidget,
      );
    });

    testWidgets('of one that is gone offers to add it again', (tester) async {
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.artifactNotFound);
      await pumpScreen(tester);
      await press(tester, install);
      await tester.pumpAndSettle();

      expect(
        find.text("This plugin isn't waiting to be installed"),
        findsOneWidget,
      );
      expect(
        find.text("It may have expired, or it's already installed."),
        findsOneWidget,
      );
      await press(tester, find.text('Add it again'));
      expect(left, ['add again']);
    });

    testWidgets('sends nothing while offline', (tester) async {
      final offline = ValueNotifier(true);
      addTearDown(offline.dispose);
      await pumpScreen(tester, offline: offline);

      await tester.tap(install, warnIfMissed: false);
      await tester.pump();

      expect(remote.installs, isEmpty);
      expect(find.text(onlineOnlyCopy), findsWidgets);
    });
  });

  group('Check again', () {
    setUp(() => server = fullest());

    testWidgets('replaces only the advisory section, and moves focus to its '
        'heading as it goes', (tester) async {
      final answer = Completer<PluginArtifactReview>();
      remote.onRecheck = (_) => answer.future;
      await pumpScreen(tester);
      await type(tester, criticalField, 'server:man');
      Focus.of(
        tester.element(
          find.descendant(of: checkAgain, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      expect(hasFocus(tester, checkAgain), isTrue);

      answer.complete(review(description: 'Something else'));
      await tester.pumpAndSettle();

      expect(find.text('npm lists no known security problems.'), findsOne);
      expect(checkAgain, findsNothing);
      expect(skip, findsNothing);
      expect(packageField, findsNothing);
      expect(find.text('Something else'), findsNothing);
      expect(find.text('server:man'), findsOneWidget);
      expect(importField, findsOneWidget);
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        find.descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: find.text('Known security problems'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps focus when the check fails again', (tester) async {
      remote.onRecheck = (_) async =>
          throw const PluginTransientException('lost');
      await pumpScreen(tester);
      Focus.of(
        tester.element(
          find.descendant(of: checkAgain, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(outcome("We couldn't run the check again."), findsOneWidget);
      expect(hasFocus(tester, checkAgain), isTrue);
    });
  });

  testWidgets('a read that failed can be tried again', (tester) async {
    remote.onFetch = (_) async => throw const PluginTransientException('lost');
    await pumpScreen(tester);
    expect(find.byKey(PluginReviewScreen.failedKey), findsOneWidget);

    remote.onFetch = (_) async => server;
    await press(tester, find.text('Try again'));
    await tester.pumpAndSettle();

    expect(install, findsOneWidget);
  });

  for (final (name, error, why) in <(String, PluginRefusedException, String)>[
    (
      'an invalid manifest',
      refused(
        PluginRefusalCode.manifestInvalid,
        issues: const [_brokenManifest],
      ),
      "This plugin's manifest can't be used on this server:\n"
          '• Expected a permission slug (permissions.0, INVALID_SLUG)',
    ),
    (
      'an unknown permission',
      refused(PluginRefusalCode.unknownCorePermission, names: ['read:moon']),
      "This plugin asks for permissions this server doesn't know: read:moon.",
    ),
    (
      'a forbidden permission',
      refused(PluginRefusalCode.forbiddenPermission, subject: 'manage:all'),
      'This plugin asks for manage:all, a permission that no plugin can have.',
    ),
    (
      'a scanner that is not working',
      refused(PluginRefusalCode.analysisUnavailable),
      "This server can't scan a plugin's code right now, so it installs none. "
          'Whoever runs the server needs to repair its installation.',
    ),
  ]) {
    testWidgets('a read refused for $name says so, and can be tried '
        'again', (tester) async {
      remote.onFetch = (_) async => throw error;
      await pumpScreen(tester);

      expect(find.text("We couldn't load this review"), findsOneWidget);
      expect(find.textContaining(why), findsOneWidget);
      expect(find.textContaining('Check your connection'), findsNothing);

      remote.onFetch = (_) async => server;
      await press(tester, find.text('Try again'));
      await tester.pumpAndSettle();
      expect(install, findsOneWidget);
    });

    testWidgets('a check refused for $name says so', (tester) async {
      server = fullest();
      remote.onRecheck = (_) async => throw error;
      await pumpScreen(tester);

      await press(tester, checkAgain);
      await tester.pumpAndSettle();

      expect(outcome(why), findsOneWidget);
      expect(outcome("We couldn't install the plugin"), findsNothing);
    });
  }

  group('an install answered', () {
    testWidgets('under another page goes on once the user is back', (
      tester,
    ) async {
      final answer = Completer<InstalledPlugin>();
      remote.onInstall = (_) => answer.future;
      await pumpScreen(tester);
      await press(tester, install);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator))
        ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      answer.complete(plugin('bgg', enabled: false));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(left, isEmpty);

      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(left, ['installed bgg']);
    });

    testWidgets('after the user left goes nowhere', (tester) async {
      final answer = Completer<InstalledPlugin>();
      remote.onInstall = (_) => answer.future;
      await pumpScreen(tester);
      await press(tester, install);
      await tester.pumpWidget(const SizedBox());

      answer.complete(plugin('bgg', enabled: false));
      await tester.pump();

      expect(left, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) screen(
      PluginArtifactReview Function() of,
    ) => (tester, theme) {
      server = of();
      return pumpScreen(tester, theme: theme);
    };

    // The review runs past every viewport, so its other end is a cell of its
    // own.
    for (final (name, target) in [
      ('the permissions', criticalField),
      ('the known problems', skip),
      ('the code, with every finding shown', importField),
    ]) {
      auditScreen(
        'the fullest review, at $name',
        pump: screen(fullest),
        arrange: (tester) async {
          await press(tester, find.byKey(AnalysisSection.othersKey));
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
        },
      );
    }

    auditScreen(
      'the fullest review, rejected',
      pump: screen(fullest),
      arrange: (tester) async {
        await press(tester, install);
        await tester.pumpAndSettle();
        expect(hasFocus(tester, criticalField), isTrue);
      },
    );

    auditScreen(
      'blocked',
      pump: screen(
        () => review(
          installState: PluginInstallState.installed,
          installedVersion: '1.1.0',
          dataGatewayNameConflict: 'BoardGameGeek',
        ),
      ),
      arrange: (_) async => expect(install, findsNothing),
    );

    auditScreen(
      'blocked, and not read again',
      pump: screen(() => review(dataGatewayNameConflict: 'BoardGameGeek')),
      arrange: (tester) async {
        remote.onFetch = (_) async =>
            throw const PluginTransientException('lost');
        await press(tester, readAgain);
        await tester.pumpAndSettle();
        expect(outcome("We couldn't read the review again."), findsOneWidget);
        // Whole, for the reason below.
        await tester.ensureVisible(find.textContaining('npm lists'));
      },
    );

    auditScreen(
      'an install with no answer',
      pump: screen(review),
      arrange: (tester) async {
        remote.onInstall = (_) async =>
            throw const PluginTransientException('lost');
        await press(tester, install);
        await tester.pumpAndSettle();
        expect(outcome("The server didn't answer."), findsOneWidget);
        // Whole, since the contrast check reads a line that the footer cuts
        // off as if the footer's colours were its own.
        await tester.ensureVisible(find.textContaining('npm lists'));
      },
    );

    auditScreen(
      'loading',
      pump: (tester, theme) {
        remote.onFetch = (_) => Completer<PluginArtifactReview>().future;
        return pumpScreen(tester, theme: theme, settle: false);
      },
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(PluginReviewScreen.loadingKey), findsOneWidget);
      },
    );

    for (final (name, error, key) in <(String, Exception, Key)>[
      (
        'gone',
        refused(PluginRefusalCode.artifactNotFound),
        PluginReviewScreen.goneKey,
      ),
      (
        'failed',
        const PluginTransientException('lost'),
        PluginReviewScreen.failedKey,
      ),
      (
        'refused',
        refused(
          PluginRefusalCode.manifestInvalid,
          issues: List.filled(4, _brokenManifest),
        ),
        PluginReviewScreen.failedKey,
      ),
      (
        'denied',
        const PluginForbiddenException('no'),
        PluginReviewScreen.deniedKey,
      ),
    ]) {
      auditScreen(
        name,
        pump: (tester, theme) {
          remote.onFetch = (_) async => throw error;
          return pumpScreen(tester, theme: theme);
        },
        arrange: (_) async => expect(find.byKey(key), findsOneWidget),
      );
    }
  });
}
