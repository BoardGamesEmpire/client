import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/plugins.dart';
import 'package:plugins/src/settings/plugin_settings_form.dart';
import 'package:plugins/src/settings/widgets/plugin_secret_section.dart';
import 'package:plugins/src/settings/widgets/setting_field_view.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/connectivity.dart';
import '../support/fake_plugin_remote.dart';
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_settings.dart';

const Map<String, Object?> _schema = {
  'type': 'object',
  'properties': {
    'url': {'type': 'string', 'title': 'Webhook address'},
    'limit': {'type': 'integer', 'title': 'Limit'},
  },
  'required': ['url'],
};

/// The server admin's words for a manifest the server can't read.
const String _unreadable =
    "The server can't read this plugin. A server admin has to fix that.";

void main() {
  late FakePluginUnitRemote remote;
  late FakePluginRemote plugins;

  /// The settings as the server has them.
  late PluginSettings server;

  setUp(() {
    server = pluginSettings(
      schema: _schema,
      config: {'url': 'https://example.com'},
      secrets: [pluginSecret('token', label: 'API token')],
      outboundHosts: ['example.com', '192.168.1.4'],
    );
    remote = FakePluginUnitRemote()
      ..onFetch = (() async => server)
      ..onSave = (write) async {
        server = server.copyWith(config: write.config ?? server.config);
      };
    plugins = FakePluginRemote()..onFetchOne = ((_) async => plugin('bgg'));
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    ThemeData? theme,
    ValueNotifier<bool>? offline,
    PluginUnit unit = const PluginServerUnit(),
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        localizationsDelegates: PluginsLocalizations.localizationsDelegates,
        supportedLocales: PluginsLocalizations.supportedLocales,
        builder: offline == null ? null : connectivityBuilder(offline),
        home: PluginSettingsScreen(
          remote: remote,
          plugins: plugins,
          unit: unit,
          slug: 'bgg',
          name: 'BoardGameGeek',
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  final saveButton = find.byKey(PluginSettingsScreen.saveKey);
  final outcome = find.byKey(PluginSettingsScreen.outcomeKey);
  final failure = find.byKey(PluginSettingsScreen.failureKey);

  Finder inputAt(String pointer) => find.descendant(
    of: find.byKey(SettingFieldView.keyOf(pointer)),
    matching: find.byType(TextField),
  );

  Finder within(Finder finder, String text) =>
      find.descendant(of: finder, matching: find.textContaining(text));

  String shown(WidgetTester tester, String pointer) =>
      tester.widget<TextField>(inputAt(pointer)).controller!.text;

  Future<void> type(WidgetTester tester, Finder input, String text) async {
    await tester.ensureVisible(input);
    await tester.pumpAndSettle();
    await tester.enterText(input, text);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the plugin and its settings under a heading', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.widgetWithText(AppBar, 'BoardGameGeek'), findsOneWidget);
    headingNode(tester, 'Settings', level: 2);
    expect(shown(tester, '/url'), 'https://example.com');
    expect(find.text('Saved'), findsOneWidget);
    expect(remote.calls, ['fetchSettings(bgg)']);
  });

  testWidgets('saves, reads back and says so', (tester) async {
    await pumpScreen(tester);
    await type(tester, inputAt('/limit'), '5');

    await press(tester, saveButton);

    expect(remote.writes.single.config, {
      'url': 'https://example.com',
      'limit': 5,
    });
    expect(remote.writes.single.secrets, isEmpty);
    expect(within(outcome, 'Settings saved'), findsOneWidget);
    expect(within(outcome, 'Restart required'), findsNothing);
    expect(shown(tester, '/limit'), '5');
    expect(failure, findsNothing);
  });

  testWidgets('a setting emptied over its default stays empty once saved', (
    tester,
  ) async {
    server = pluginSettings(
      schema: const {
        'type': 'object',
        'properties': {
          'url': {'type': 'string', 'default': 'https://example.com'},
        },
      },
    );
    await pumpScreen(tester);
    expect(shown(tester, '/url'), 'https://example.com');

    await type(tester, inputAt('/url'), '');
    await press(tester, saveButton);

    expect(within(outcome, 'Settings saved'), findsOneWidget);
    expect(shown(tester, '/url'), isEmpty);

    await press(tester, saveButton);
    expect(
      [for (final write in remote.writes) write.config],
      [
        isEmpty,
        isEmpty,
      ],
    );
  });

  for (final unit in const [PluginHouseholdUnit('hh'), PluginUserUnit()]) {
    testWidgets('a default stays away from what $unit has emptied, as the '
        'plugin is on there', (tester) async {
      server = pluginSettings(
        schema: const {
          'type': 'object',
          'properties': {
            'url': {'type': 'string', 'default': 'https://example.com'},
          },
        },
      );
      await pumpScreen(tester, unit: unit);

      expect(shown(tester, '/url'), isEmpty);
    });
  }

  testWidgets('a saved change that waits for a restart says of what', (
    tester,
  ) async {
    plugins.onFetchOne = (_) async => plugin(
      'bgg',
      restartRequired: true,
      roles: [PluginProcessRole.api],
    );
    await pumpScreen(tester);

    await press(tester, saveButton);

    expect(
      within(outcome, "Restart required: the server's API process"),
      findsOneWidget,
    );
  });

  testWidgets('a form with an error sends nothing', (tester) async {
    await pumpScreen(tester);
    await type(tester, inputAt('/url'), '');

    await press(tester, saveButton);

    expect(remote.writes, isEmpty);
    expect(find.text('Enter a value.'), findsOneWidget);
  });

  testWidgets('while a save is out the fields are read-only and the button '
      'busy', (tester) async {
    final answer = Completer<void>();
    remote.onSave = (_) => answer.future;
    await pumpScreen(tester);

    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pump();

    expect(tester.widget<TextField>(inputAt('/url')).readOnly, isTrue);
    expect(find.text('Saving settings'), findsOneWidget);

    answer.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(inputAt('/url')).readOnly, isFalse);
  });

  testWidgets('a refused save keeps what was typed and shows each message', (
    tester,
  ) async {
    remote.onSave = (_) async => throw const PluginRefusedException(
      PluginRefusal(
        code: PluginRefusalCode.settingsInvalid,
        settingsIssues: [
          PluginSettingsIssue(
            keyword: 'format',
            path: '/url',
            message: 'Not a web address.',
          ),
          PluginSettingsIssue(
            keyword: 'secret-type',
            path: 'secrets.token',
            message: 'That token was revoked.',
          ),
          PluginSettingsIssue(
            keyword: 'more-issues',
            path: '',
            message: 'There are more problems.',
          ),
        ],
      ),
    );
    await pumpScreen(tester);
    await type(tester, inputAt('/url'), 'nope');

    await press(tester, saveButton);

    expect(within(failure, 'Some settings need fixing.'), findsOneWidget);
    expect(find.text('Not a web address.'), findsOneWidget);
    expect(find.text('That token was revoked.'), findsOneWidget);
    expect(
      within(
        find.byKey(PluginSettingsForm.unplacedKey),
        'There are more problems.',
      ),
      findsOneWidget,
    );
    expect(shown(tester, '/url'), 'nope');

    // What the server said stops applying once the form is edited.
    await type(tester, inputAt('/url'), 'nope still');
    expect(failure, findsNothing);
    expect(find.text('Not a web address.'), findsNothing);
  });

  testWidgets('a plugin that changed mid-save keeps what was typed and sends '
      'nothing more', (tester) async {
    remote.onSave = (_) async {
      server = server.copyWith(
        schema: {
          'type': 'object',
          'properties': {
            'url': {'type': 'string', 'title': 'Webhook address'},
            'retries': {'type': 'integer', 'title': 'Retries'},
          },
        },
      );
      throw const PluginRefusedException(
        PluginRefusal(code: PluginRefusalCode.pluginChanged),
      );
    };
    await pumpScreen(tester);
    await type(tester, inputAt('/url'), 'typed');
    await press(
      tester,
      find.byKey(PluginSecretSection.removeKeyOf('token')),
    );

    await press(tester, saveButton);

    expect(within(failure, 'This plugin changed'), findsOneWidget);
    expect(shown(tester, '/url'), 'typed');
    expect(inputAt('/retries'), findsOneWidget);
    expect(inputAt('/limit'), findsNothing);
    expect(find.text('Will be removed when you save'), findsOneWidget);
    expect(remote.writes, hasLength(1));
  });

  testWidgets('a lost answer to a save that applied says it was saved', (
    tester,
  ) async {
    remote.onSave = (write) async {
      server = server.copyWith(config: write.config!);
      throw const PluginTransientException('lost');
    };
    await pumpScreen(tester);
    await type(tester, inputAt('/limit'), '5');

    await press(tester, saveButton);

    expect(within(outcome, 'Settings saved'), findsOneWidget);
    expect(failure, findsNothing);
  });

  testWidgets('a save the server will not take blames no connection', (
    tester,
  ) async {
    remote.onSave = (_) async =>
        throw const PluginPermanentException('no', statusCode: 400);
    await pumpScreen(tester);
    await type(tester, inputAt('/limit'), '5');

    await press(tester, saveButton);

    expect(within(failure, "The settings weren't saved."), findsOneWidget);
    expect(within(failure, 'connection'), findsNothing);
  });

  testWidgets('a lost answer to a save that did not apply keeps the typing', (
    tester,
  ) async {
    remote.onSave = (_) async => throw const PluginTransientException('lost');
    await pumpScreen(tester);
    await type(tester, inputAt('/limit'), '5');

    await press(tester, saveButton);

    expect(within(failure, "The settings weren't saved."), findsOneWidget);
    expect(shown(tester, '/limit'), '5');
  });

  testWidgets('a lost answer to a save with a secret cannot be confirmed', (
    tester,
  ) async {
    remote.onSave = (_) async => throw const PluginTransientException('lost');
    await pumpScreen(tester);
    await press(
      tester,
      find.byKey(PluginSecretSection.removeKeyOf('token')),
    );

    await press(tester, saveButton);

    expect(
      within(outcome, "We couldn't confirm that the settings were saved."),
      findsOneWidget,
    );
    expect(find.text('Will be removed when you save'), findsOneWidget);
  });

  testWidgets('coming back into view keeps unsaved typing', (tester) async {
    await pumpScreen(tester);
    await type(tester, inputAt('/url'), 'unsaved');
    server = server.copyWith(config: {'url': 'from elsewhere'});

    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold()),
        );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    expect(shown(tester, '/url'), 'unsaved');
    expect(remote.calls, ['fetchSettings(bgg)']);
  });

  testWidgets('settings that cannot be used say so and offer no Save', (
    tester,
  ) async {
    remote.onFetch = () async => throw const PluginRefusedException(
      PluginRefusal(code: PluginRefusalCode.settingsUnusable),
    );

    await pumpScreen(tester);

    expect(find.byKey(PluginSettingsScreen.unusableKey), findsOneWidget);
    expect(
      find.textContaining('Another version has to be installed.'),
      findsOneWidget,
    );
    expect(find.byKey(PluginSettingsScreen.errorKey), findsNothing);
    expect(saveButton, findsNothing);
  });

  for (final (code, unit, words) in [
    (
      PluginRefusalCode.unitScope,
      const PluginHouseholdUnit('hh'),
      'it works for the whole server only now',
    ),
    (
      PluginRefusalCode.manifestUnreadable,
      const PluginUserUnit(),
      "It can't run here until a server admin fixes that.",
    ),
    (
      PluginRefusalCode.manifestUnreadable,
      const PluginServerUnit(),
      _unreadable,
    ),
  ]) {
    testWidgets('a ${unit.runtimeType} refused for good with ${code.name} is '
        'told why, and not to try again', (tester) async {
      remote.onFetch = () async =>
          throw PluginRefusedException(PluginRefusal(code: code));

      await pumpScreen(tester, unit: unit);

      expect(
        within(find.byKey(PluginSettingsScreen.unusableKey), words),
        findsOneWidget,
      );
      expect(find.byKey(PluginSettingsScreen.errorKey), findsNothing);
      expect(saveButton, findsNothing);
    });
  }

  testWidgets('a version with no settings says so', (tester) async {
    remote.onFetch = () async => null;

    await pumpScreen(tester);

    expect(find.byKey(PluginSettingsScreen.noneKey), findsOneWidget);
    expect(saveButton, findsNothing);
  });

  testWidgets('a failed read is retried', (tester) async {
    var fail = true;
    remote.onFetch = () async {
      if (fail) throw const PluginTransientException('down');
      return server;
    };
    await pumpScreen(tester);
    expect(find.byKey(PluginSettingsScreen.errorKey), findsOneWidget);

    fail = false;
    await press(tester, find.text('Try again'));

    expect(inputAt('/url'), findsOneWidget);
  });

  testWidgets('with nothing to change there is no Save', (tester) async {
    server = pluginSettings();

    await pumpScreen(tester);

    expect(find.text("There's nothing to change here."), findsOneWidget);
    expect(saveButton, findsNothing);
  });

  testWidgets('a document that must be saved can be, with no field', (
    tester,
  ) async {
    server = pluginSettings(documentRequired: true);

    await pumpScreen(tester);
    await press(tester, saveButton);

    expect(remote.writes.single.config, <String, Object?>{});
  });

  for (final (name, schema, config, saved)
      in <
        (
          String,
          Map<String, Object?>,
          Map<String, Object?>,
          Map<String, Object?>,
        )
      >[
        (
          'holds what the schema no longer allows',
          {'type': 'object', 'additionalProperties': false},
          {'legacy': 1},
          {},
        ),
        (
          'lacks a constant it must have',
          {
            'type': 'object',
            'properties': {
              'version': {'const': 2},
            },
            'required': ['version'],
          },
          {},
          {'version': 2},
        ),
      ]) {
    testWidgets('a document that $name can be saved, with no field', (
      tester,
    ) async {
      server = pluginSettings(schema: schema, config: config);

      await pumpScreen(tester);
      await press(tester, saveButton);

      expect(remote.writes.single.config, saved);
    });
  }

  testWidgets('a secret that was saved is not sent again when the settings '
      'cannot be read back', (tester) async {
    server = server.copyWith(
      secrets: [pluginSecret('token', label: 'API token', isSet: false)],
    );
    await pumpScreen(tester);
    final input = find.descendant(
      of: find.byKey(PluginSecretSection.keyOf('token')),
      matching: find.byType(TextField),
    );
    await type(tester, input, 's3cret');
    remote.onFetch = () async => throw const PluginTransientException('down');

    await press(tester, saveButton);

    expect(within(outcome, 'saved'), findsOneWidget);
    expect(find.byKey(PluginSecretSection.changeKeyOf('token')), findsOne);
    expect(input, findsNothing);

    await type(tester, inputAt('/url'), 'https://other.example');
    await press(tester, saveButton);

    expect(remote.writes.first.secrets, {'token': 's3cret'});
    expect(remote.writes.last.secrets, isEmpty);
  });

  testWidgets('shows the addresses the plugin can reach, and that the network '
      'policy still applies', (tester) async {
    await pumpScreen(tester);

    expect(
      find.text('This plugin can reach: example.com, 192.168.1.4'),
      findsOneWidget,
    );
    const policy =
        "An address on your home network must also be allowed by the server's "
        'outbound HTTP policy.';
    expect(find.text(policy), findsOneWidget);

    server = server.copyWith(outboundHosts: const []);
    await press(tester, saveButton);

    expect(
      find.text("This plugin can't reach any address yet."),
      findsOneWidget,
    );
    expect(find.text(policy), findsOneWidget);
  });

  testWidgets("another unit's settings say nothing of addresses", (
    tester,
  ) async {
    await pumpScreen(tester, unit: const PluginUserUnit());

    expect(find.textContaining('can reach'), findsNothing);
    expect(find.textContaining('home network'), findsNothing);
  });

  for (final (unit, denied) in <(PluginUnit, String)>[
    (
      const PluginHouseholdUnit('household-1'),
      'Ask an owner or admin of this household if you need them.',
    ),
    (
      const PluginUserUnit(),
      'Ask an admin of this server if you need them.',
    ),
  ]) {
    testWidgets('for a ${unit.runtimeType}, a refused read says whom to ask, '
        'and settings nobody can use are a server admin to fix', (
      tester,
    ) async {
      remote.onFetch = () async => throw forbidden();
      await pumpScreen(tester, unit: unit);
      expect(find.text(denied), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      remote.onFetch = () async => throw const PluginRefusedException(
        PluginRefusal(code: PluginRefusalCode.settingsUnusable),
        statusCode: 500,
      );
      await pumpScreen(tester, unit: unit);

      expect(
        find.textContaining('A server admin has to fix that.'),
        findsOneWidget,
      );
      expect(find.textContaining('has to be installed'), findsNothing);
    });
  }

  testWidgets('offline, Save is disabled and says why', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpScreen(tester, offline: ValueNotifier(true));
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();

    expect(find.text(onlineOnlyCopy), findsOneWidget);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    expect(remote.writes, isEmpty);
    handle.dispose();
  });

  group('a refused save goes to what it flags, from Save at the foot', () {
    PluginSettingsIssue issue(String path, [String message = 'Wrong.']) =>
        PluginSettingsIssue(
          keyword: path.isEmpty ? 'more-issues' : 'format',
          path: path,
          message: message,
        );

    /// A form several screens long, refused with [issues].
    Future<void> pumpLong(
      WidgetTester tester,
      List<PluginSettingsIssue> issues, {
      Completer<void>? held,
    }) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      server = pluginSettings(
        properties: {
          'url': {'type': 'string', 'title': 'Webhook address'},
          'loud': {'type': 'boolean', 'title': 'Loud'},
          'mail': {
            'type': 'object',
            'title': 'Mail server',
            'properties': {
              'host': {'type': 'string', 'title': 'Host'},
            },
          },
          for (var i = 0; i < 12; i++) 'f$i': {'type': 'string'},
        },
        secrets: [pluginSecret('token', label: 'API token')],
      );
      remote.onSave = (_) async {
        await held?.future;
        throw PluginRefusedException(
          PluginRefusal(
            code: PluginRefusalCode.settingsInvalid,
            settingsIssues: issues,
          ),
        );
      };
      await pumpScreen(tester);
    }

    /// Saves a change to the last field, from the foot of the form.
    Future<void> save(WidgetTester tester) async {
      await type(tester, inputAt('/f11'), 'x');
      await press(tester, saveButton);
    }

    void expectInView(WidgetTester tester, Finder finder) {
      final rect = tester.getRect(finder);
      expect(rect.top, greaterThanOrEqualTo(kToolbarHeight));
      expect(rect.bottom, lessThanOrEqualTo(600));
    }

    /// Whether focus is on something within [finder].
    bool focusIsIn(WidgetTester tester, Finder finder) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final target = tester.element(finder);
      var within = focused == target;
      focused.visitAncestorElements((element) {
        within = within || element == target;
        return !within;
      });
      return within;
    }

    testWidgets('a text field', (tester) async {
      await pumpLong(tester, [issue('/url'), issue('', 'And more.')]);

      await save(tester);

      expectInView(tester, find.byKey(SettingFieldView.keyOf('/url')));
      expect(
        tester.widget<TextField>(inputAt('/url')).focusNode!.hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('a text field, with Save pressed from the keyboard', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await pumpLong(tester, [issue('/url')]);
      await type(tester, inputAt('/f11'), 'x');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(
          find.descendant(of: saveButton, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(remote.writes, hasLength(1));
      expectInView(tester, find.byKey(SettingFieldView.keyOf('/url')));
      expect(
        tester.widget<TextField>(inputAt('/url')).focusNode!.hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('a switch', (tester) async {
      await pumpLong(tester, [issue('/loud')]);

      await save(tester);

      final view = find.byKey(SettingFieldView.keyOf('/loud'));
      expectInView(tester, view);
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile))
            .focusNode!
            .hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('a group', (tester) async {
      await pumpLong(tester, [issue('/mail')]);

      await save(tester);

      expectInView(tester, find.text('Mail server'));
      expectInView(tester, find.text('Wrong.'));
      expect(
        focusIsIn(tester, find.byKey(SettingFieldView.keyOf('/mail'))),
        isTrue,
      );
      expect(
        tester.widget<TextField>(inputAt('/mail/host')).focusNode!.hasFocus,
        isFalse,
      );
    });

    testWidgets('a saved secret', (tester) async {
      await pumpLong(tester, [issue('secrets.token')]);

      await save(tester);

      expectInView(tester, find.text('Wrong.'));
      expect(
        focusIsIn(
          tester,
          find.byKey(PluginSecretSection.changeKeyOf('token')),
        ),
        isTrue,
      );
    });

    testWidgets('the first of several that are no field', (tester) async {
      await pumpLong(tester, [issue('secrets.token'), issue('/loud')]);

      await save(tester);

      expectInView(tester, find.byKey(SettingFieldView.keyOf('/loud')));
      expect(
        focusIsIn(tester, find.byKey(SettingFieldView.keyOf('/loud'))),
        isTrue,
      );
    });

    testWidgets('a switch, before a text field further down', (tester) async {
      await pumpLong(tester, [issue('/f8'), issue('/loud')]);

      await save(tester);

      final view = find.byKey(SettingFieldView.keyOf('/loud'));
      expectInView(tester, view);
      expect(focusIsIn(tester, view), isTrue);
    });

    testWidgets('a text field, before a switch further down', (tester) async {
      await pumpLong(tester, [issue('/loud'), issue('/url')]);

      await save(tester);

      expectInView(tester, find.byKey(SettingFieldView.keyOf('/url')));
      expect(
        tester.widget<TextField>(inputAt('/url')).focusNode!.hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('the whole form, by its message', (tester) async {
      await pumpLong(tester, [issue('', 'Too much.')]);

      await save(tester);

      expectInView(tester, find.byKey(PluginSettingsForm.unplacedKey));
    });

    testWidgets('a field, past the message about the whole form', (
      tester,
    ) async {
      await pumpLong(tester, [issue('', 'Too much.'), issue('/f8')]);

      await save(tester);

      expectInView(tester, find.byKey(SettingFieldView.keyOf('/f8')));
      expect(
        tester.widget<TextField>(inputAt('/f8')).focusNode!.hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('nothing, under another route', (tester) async {
      final held = Completer<void>();
      await pumpLong(tester, [issue('/url')], held: held);
      await type(tester, inputAt('/f11'), 'x');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pump();
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(PluginSettingsForm)),
          builder: (_) =>
              const AlertDialog(content: TextField(autofocus: true)),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      held.complete();
      await tester.pumpAndSettle();

      expect(
        focusIsIn(tester, find.byType(AlertDialog, skipOffstage: false)),
        isTrue,
      );
    });
  });

  group('accessibility audit', () {
    setUp(() {
      remote.onSave = (_) async => throw const PluginRefusedException(
        PluginRefusal(
          code: PluginRefusalCode.settingsInvalid,
          settingsIssues: [
            PluginSettingsIssue(
              keyword: 'format',
              path: '/url',
              message: 'This is not a web address the plugin can post to.',
            ),
          ],
        ),
      );
    });

    auditScreen(
      'the form',
      pump: (tester, theme) => pumpScreen(tester, theme: theme),
      arrange: useWholePage,
    );

    auditScreen(
      'a refused save',
      pump: (tester, theme) => pumpScreen(tester, theme: theme),
      arrange: (tester) async {
        await useWholePage(tester);
        await press(tester, saveButton);
      },
    );

    auditScreen(
      'saved',
      pump: (tester, theme) async {
        remote.onSave = (_) async {};
        await pumpScreen(tester, theme: theme);
      },
      arrange: (tester) async {
        await useWholePage(tester);
        await press(tester, saveButton);
      },
    );

    auditScreen(
      'offline',
      pump: (tester, theme) =>
          pumpScreen(tester, theme: theme, offline: ValueNotifier(true)),
      arrange: useWholePage,
    );

    auditScreen(
      'unusable settings',
      pump: (tester, theme) async {
        remote.onFetch = () async => throw const PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.settingsUnusable),
        );
        await pumpScreen(tester, theme: theme);
      },
    );

    auditScreen(
      'a failed read',
      pump: (tester, theme) async {
        remote.onFetch = () async =>
            throw const PluginTransientException('down');
        await pumpScreen(tester, theme: theme);
      },
    );
  });
}
