import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/l10n/plugins_localizations_en.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/plugin_settings_form.dart';
import 'package:plugins/src/settings/widgets/plugin_secret_section.dart';
import 'package:plugins/src/settings/widgets/setting_field_view.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/plugin_settings.dart';

/// The English words under another locale, whose number marks differ.
class _EnglishAnywhere extends LocalizationsDelegate<PluginsLocalizations> {
  const _EnglishAnywhere();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<PluginsLocalizations> load(Locale locale) =>
      SynchronousFuture(PluginsLocalizationsEn());

  @override
  bool shouldReload(_EnglishAnywhere old) => false;
}

const Map<String, Object?> _text = {'type': 'string'};
const Map<String, Object?> _number = {'type': 'number'};

/// Every kind of field, and a secret in each state it starts in.
PluginSettings _everything() => pluginSettings(
  properties: {
    'url': {
      'type': 'string',
      'title': 'Webhook address',
      'description': 'Where the plugin posts what happened',
      'format': 'uri',
    },
    'notes': {'type': 'string', 'title': 'Notes', 'maxLength': 500},
    'limit': {'type': 'integer', 'title': 'Limit', 'minimum': 1},
    'ratio': {'type': 'number', 'title': 'Ratio'},
    'loud': {
      'type': 'boolean',
      'title': 'Loud',
      'description': 'Says more about what it does',
    },
    'colour': {
      'title': 'Colour',
      'description': 'The colour of its messages',
      'enum': ['red', 'green'],
    },
    'tags': {
      'type': 'array',
      'title': 'Tags',
      'items': {'type': 'string'},
    },
    'rules': {'type': 'array', 'title': 'Rules'},
    'kind': {'const': 'v2'},
    'mail': {
      'type': 'object',
      'title': 'Mail server',
      'description': 'Where mail goes',
      'properties': {
        'host': {'type': 'string', 'title': 'Host'},
        'tls': {'type': 'boolean', 'title': 'Use TLS'},
      },
      'required': ['host'],
    },
  },
  required: ['kind'],
  secrets: [
    pluginSecret('token', label: 'API token', required: true),
    pluginSecret('extra', label: 'Extra key'),
    pluginSecret(
      'fresh',
      label: 'Fresh key',
      description: 'From your account page',
      isSet: false,
    ),
  ],
);

void main() {
  PluginSettingsController controllerFor(
    PluginSettings settings, {
    PluginSettingsController? carryFrom,
  }) {
    final controller = PluginSettingsController(
      settings,
      carryFrom: carryFrom,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> pump(
    WidgetTester tester,
    PluginSettingsController controller, {
    bool readOnly = false,
    ThemeData? theme,
    Locale? locale,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? BgeTheme.light(),
        locale: locale,
        localizationsDelegates: locale == null
            ? PluginsLocalizations.localizationsDelegates
            : const [
                _EnglishAnywhere(),
                ...GlobalMaterialLocalizations.delegates,
              ],
        supportedLocales: [locale ?? const Locale('en')],
        home: BgePage(
          title: const Text('Settings'),
          child: PluginSettingsForm(
            controller: controller,
            readOnly: readOnly,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder fieldAt(String pointer) => find.byKey(SettingFieldView.keyOf(pointer));

  Finder inputAt(String pointer) =>
      find.descendant(of: fieldAt(pointer), matching: find.byType(TextField));

  Finder secretInput(String name) => find.descendant(
    of: find.byKey(PluginSecretSection.keyOf(name)),
    matching: find.byType(TextField),
  );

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

  Future<PluginSettingsWrite?> submit(
    WidgetTester tester,
    PluginSettingsController controller,
  ) async {
    final write = controller.submit();
    await tester.pumpAndSettle();
    return write;
  }

  String shown(WidgetTester tester, Finder input) =>
      tester.widget<TextField>(input).controller!.text;

  FocusNode focusOf(WidgetTester tester, Finder input) =>
      tester.widget<TextField>(input).focusNode!;

  group('each field draws and saves its value', () {
    testWidgets('as the server stored it', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'url': {'type': 'string', 'title': 'Webhook address'},
            'limit': {'type': 'integer'},
            'loud': {'type': 'boolean'},
            'colour': {
              'enum': ['red', 'green'],
            },
            'tags': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'rules': {'type': 'array'},
          },
          config: {
            'url': 'https://example.com',
            'limit': 1234567,
            'loud': true,
            'colour': 'green',
            'tags': ['a', 'b'],
            'rules': [1],
          },
        ),
      );
      await pump(tester, controller);

      expect(find.text('Webhook address'), findsOneWidget);
      expect(shown(tester, inputAt('/url')), 'https://example.com');
      expect(shown(tester, inputAt('/limit')), '1234567');
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(find.text('green'), findsOneWidget);
      expect(shown(tester, inputAt('/tags')), 'a\nb');
      expect(shown(tester, inputAt('/rules')), '[\n  1\n]');
    });

    testWidgets('as typed and chosen', (tester) async {
      final controller = controllerFor(_everything());
      await pump(tester, controller);

      await type(tester, inputAt('/url'), 'https://example.com/hook');
      await type(tester, inputAt('/notes'), 'one\ntwo');
      await type(tester, inputAt('/limit'), '5');
      await type(tester, inputAt('/ratio'), '-0.5');
      await press(tester, find.text('Loud'));
      await press(
        tester,
        find.descendant(
          of: fieldAt('/colour'),
          matching: find.byType(InputDecorator),
        ),
      );
      await press(tester, find.widgetWithText(MenuItemButton, 'green'));
      await type(tester, inputAt('/tags'), ' a \n\nb');
      await type(tester, inputAt('/rules'), '[{"on": true}]');
      await type(tester, inputAt('/mail/host'), 'mail.example.com');

      final write = await submit(tester, controller);

      expect(write!.config, {
        'url': 'https://example.com/hook',
        'notes': 'one\ntwo',
        'limit': 5,
        'ratio': -0.5,
        'loud': true,
        'colour': 'green',
        'tags': ['a', 'b'],
        'rules': [
          {'on': true},
        ],
        'kind': 'v2',
        'mail': {'host': 'mail.example.com', 'tls': false},
      });
      expect(write.secrets, isEmpty);
    });

    testWidgets('and a group is a heading over its fields', (tester) async {
      await pump(tester, controllerFor(_everything()));

      headingNode(tester, 'Mail server', level: 3);
      expect(find.text('Where mail goes'), findsOneWidget);
      expect(find.text('v2'), findsNothing);
    });

    group('a group says how to remove it', () {
      const plain = 'Optional. To remove it, clear everything here.';
      const switched =
          'Optional. To remove it, clear everything here and switch '
          'everything off.';
      const host = {'host': _text};
      const stored = {
        'mail': {'host': 'h'},
      };

      for (final (name, mail, required, config, hint)
          in <
            (
              String,
              Map<String, Object?>,
              List<String>,
              Map<String, Object?>,
              String?,
            )
          >[
            ('where it is optional', {'properties': host}, [], stored, plain),
            (
              'where it allows null',
              {
                'type': ['object', 'null'],
                'properties': host,
              },
              ['mail'],
              stored,
              plain,
            ),
            (
              'with a switch in it',
              {
                'properties': {
                  ...host,
                  'tls': {'type': 'boolean'},
                },
              },
              [],
              stored,
              switched,
            ),
            (
              'where its default fills it',
              {
                'properties': host,
                'default': {'host': 'h'},
              },
              [],
              {},
              plain,
            ),
            ('but not before it is saved', {'properties': host}, [], {}, null),
            (
              'but not where it must be there',
              {'properties': host},
              ['mail'],
              stored,
              null,
            ),
            (
              'but not where it may be saved empty',
              {'properties': host, 'required': <String>[]},
              [],
              stored,
              null,
            ),
            (
              'but not where it holds what the form does not draw',
              {'properties': host},
              [],
              {
                'mail': {'host': 'h', 'old': 1},
              },
              null,
            ),
          ]) {
        testWidgets(name, (tester) async {
          final controller = controllerFor(
            pluginSettings(
              properties: {
                'mail': {
                  'type': 'object',
                  'required': ['host'],
                  ...mail,
                },
              },
              required: required,
              config: config,
            ),
          );
          await pump(tester, controller);

          expect(
            find.textContaining('To remove it'),
            hint == null ? findsNothing : findsOneWidget,
          );
          if (hint == null) return;
          expect(find.text(hint), findsOneWidget);

          await type(tester, inputAt('/mail/host'), '');
          final write = await submit(tester, controller);
          expect(write!.config!['mail'], isNull);
        });
      }
    });

    testWidgets('an optional choice can be put back to not set', (
      tester,
    ) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'colour': {
              'title': 'Colour',
              'enum': ['red'],
            },
          },
          config: {'colour': 'red'},
        ),
      );
      await pump(tester, controller);

      await press(tester, find.text('red'));
      await press(tester, find.widgetWithText(MenuItemButton, 'Not set'));

      expect((await submit(tester, controller))!.config, <String, Object?>{});
    });

    testWidgets('the whole document is one box', (tester) async {
      final controller = controllerFor(
        pluginSettings(schema: {'type': 'array'}, config: {'a': 1}),
      );
      await pump(tester, controller);
      final box = inputAt('');

      expect(find.text('Settings, as JSON'), findsOneWidget);
      expect(shown(tester, box), '{\n  "a": 1\n}');

      await type(tester, box, '[1]');
      expect(await submit(tester, controller), isNull);
      expect(
        find.text('Enter a JSON object, written in curly brackets.'),
        findsOneWidget,
      );

      await type(tester, box, '{');
      expect(find.text("This isn't valid JSON."), findsOneWidget);

      await type(tester, box, '{"b": 2}');
      expect((await submit(tester, controller))!.config, {'b': 2});
    });

    testWidgets('a document is sent only where there is one to send', (
      tester,
    ) async {
      final secretsOnly = controllerFor(
        pluginSettings(secrets: [pluginSecret('token')]),
      );
      final required = controllerFor(pluginSettings(documentRequired: true));

      await pump(tester, secretsOnly);
      expect((await submit(tester, secretsOnly))!.config, isNull);
      expect(secretsOnly.hasFields, isTrue);

      await pump(tester, required);
      expect((await submit(tester, required))!.config, <String, Object?>{});
      expect(required.hasFields, isFalse);
    });

    testWidgets('what the schema no longer allows is taken out, with no field '
        'to draw', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          schema: const {
            'type': 'object',
            'properties': <String, Object?>{},
            'additionalProperties': false,
          },
          config: {'legacy': 1},
          secrets: [pluginSecret('token')],
        ),
      );
      await pump(tester, controller);

      expect((await submit(tester, controller))!.config, <String, Object?>{});
    });
  });

  testWidgets('only text of several lines is taken for prose', (
    tester,
  ) async {
    final controller = controllerFor(
      pluginSettings(
        properties: {
          'name': _text,
          'url': {'type': 'string', 'format': 'uri', 'maxLength': 500},
          'notes': {'type': 'string', 'maxLength': 500},
        },
      ),
    );
    await pump(tester, controller);

    for (final (pointer, prose) in [
      ('/name', false),
      ('/url', false),
      ('/notes', true),
    ]) {
      final input = tester.widget<TextField>(inputAt(pointer));
      expect(input.autocorrect, prose, reason: pointer);
      expect(input.enableSuggestions, prose, reason: pointer);
    }
  });

  group('secrets', () {
    final saved = pluginSettings(
      secrets: [
        pluginSecret('token', label: 'API token', required: true),
        pluginSecret('extra', label: 'Extra key'),
      ],
    );

    testWidgets('a saved one is a line, with no value to see', (tester) async {
      await pump(tester, controllerFor(saved));

      expect(find.text('Saved'), findsNWidgets(2));
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('a required secret that is saved offers no Remove', (
      tester,
    ) async {
      await pump(tester, controllerFor(saved));

      expect(
        find.byKey(PluginSecretSection.removeKeyOf('token')),
        findsNothing,
      );
      expect(
        find.byKey(PluginSecretSection.removeKeyOf('extra')),
        findsOneWidget,
      );

      await press(
        tester,
        find.byKey(PluginSecretSection.changeKeyOf('token')),
      );
      expect(
        find.byKey(PluginSecretSection.removeKeyOf('token')),
        findsNothing,
      );
    });

    testWidgets('an unchanged secret is not sent', (tester) async {
      final controller = controllerFor(saved);
      await pump(tester, controller);

      await press(
        tester,
        find.byKey(PluginSecretSection.changeKeyOf('extra')),
      );
      await type(tester, secretInput('extra'), 'dropped');
      await press(tester, find.byKey(PluginSecretSection.keepKeyOf('extra')));

      expect((await submit(tester, controller))!.secrets, isEmpty);
    });

    testWidgets('a new value is sent as typed, and never trimmed', (
      tester,
    ) async {
      final controller = controllerFor(saved);
      await pump(tester, controller);

      await press(
        tester,
        find.byKey(PluginSecretSection.changeKeyOf('token')),
      );
      expect(focusOf(tester, secretInput('token')).hasPrimaryFocus, isTrue);
      expect(
        tester.widget<TextField>(secretInput('token')).obscureText,
        isTrue,
      );
      await type(tester, secretInput('token'), '  new  ');

      expect((await submit(tester, controller))!.secrets, {'token': '  new  '});
    });

    testWidgets('an empty new value is an error, never a clear', (
      tester,
    ) async {
      final controller = controllerFor(saved);
      await pump(tester, controller);

      await press(
        tester,
        find.byKey(PluginSecretSection.changeKeyOf('extra')),
      );

      expect(await submit(tester, controller), isNull);
      expect(find.text('Enter a value.'), findsOneWidget);
    });

    testWidgets('removing one sends null, and can be taken back', (
      tester,
    ) async {
      final controller = controllerFor(saved);
      await pump(tester, controller);

      await press(
        tester,
        find.byKey(PluginSecretSection.removeKeyOf('extra')),
      );
      expect(find.text('Will be removed when you save'), findsOneWidget);
      expect((await submit(tester, controller))!.secrets, {'extra': null});

      await press(tester, find.byKey(PluginSecretSection.keepKeyOf('extra')));
      expect((await submit(tester, controller))!.secrets, isEmpty);
    });

    testWidgets('focus goes to what replaces the button pressed', (
      tester,
    ) async {
      await pump(tester, controllerFor(saved));
      bool focused(Key key) => Focus.of(
        tester.element(
          find.descendant(of: find.byKey(key), matching: find.byType(Text)),
        ),
      ).hasPrimaryFocus;

      await press(
        tester,
        find.byKey(PluginSecretSection.removeKeyOf('extra')),
      );
      expect(focused(PluginSecretSection.keepKeyOf('extra')), isTrue);

      await press(tester, find.byKey(PluginSecretSection.keepKeyOf('extra')));
      expect(focused(PluginSecretSection.changeKeyOf('extra')), isTrue);
    });

    testWidgets('one with none saved is sent only when typed', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          secrets: [pluginSecret('fresh', isSet: false, required: true)],
        ),
      );
      await pump(tester, controller);

      expect(find.byType(TextButton), findsNothing);
      expect((await submit(tester, controller))!.secrets, isEmpty);

      await type(tester, secretInput('fresh'), 'value');
      expect((await submit(tester, controller))!.secrets, {'fresh': 'value'});
    });
  });

  group("the server's messages", () {
    PluginSettingsIssue issue(String path, String message) =>
        PluginSettingsIssue(keyword: 'format', path: path, message: message);

    testWidgets('a server message shows beside its field and goes when the '
        'field is edited', (tester) async {
      final handle = tester.ensureSemantics();
      final controller = controllerFor(_everything());
      await pump(tester, controller);

      controller.showIssues([issue('/url', 'Not a web address.')]);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: fieldAt('/url'),
          matching: find.text('Not a web address.'),
        ),
        findsOneWidget,
      );
      // Tied to the field: a screen reader says it with the field.
      expect(
        tester
            .getSemantics(
              find.descendant(
                of: fieldAt('/url'),
                matching: find.byType(EditableText),
              ),
            )
            .hint,
        contains('Not a web address.'),
      );

      await type(tester, inputAt('/url'), 'https://example.com');
      expect(find.text('Not a web address.'), findsNothing);
      handle.dispose();
    });

    testWidgets('one stays while another field is edited', (tester) async {
      final controller = controllerFor(_everything());
      await pump(tester, controller);
      controller.showIssues([issue('/url', 'Not a web address.')]);
      await tester.pumpAndSettle();

      await type(tester, inputAt('/notes'), 'x');

      expect(find.text('Not a web address.'), findsOneWidget);
    });

    testWidgets('a save drops them and asks the server again', (tester) async {
      final controller = controllerFor(_everything());
      await pump(tester, controller);
      controller.showIssues([
        issue('/url', 'Not a web address.'),
        issue('/loud', 'Too loud.'),
        issue('', 'Too much.'),
      ]);
      await tester.pumpAndSettle();

      expect(await submit(tester, controller), isNotNull);

      expect(find.text('Not a web address.'), findsNothing);
      expect(find.text('Too loud.'), findsNothing);
      expect(find.byKey(PluginSettingsForm.unplacedKey), findsNothing);
    });

    testWidgets('a switch, a choice and a group show theirs', (tester) async {
      final handle = tester.ensureSemantics();
      final controller = controllerFor(_everything());
      await pump(tester, controller);

      controller.showIssues([
        issue('/loud', 'Too loud.'),
        issue('/colour', 'Not that colour.'),
        issue('/mail', 'No mail today.'),
      ]);
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.byType(Switch).first).label,
        contains('Too loud.'),
      );
      expect(
        find.descendant(
          of: fieldAt('/colour'),
          matching: find.text('Not that colour.'),
        ),
        findsOneWidget,
      );
      expect(find.text('No mail today.'), findsOneWidget);

      await press(tester, find.text('Loud'));
      expect(find.text('Too loud.'), findsNothing);
      expect(find.text('No mail today.'), findsOneWidget);

      await type(tester, inputAt('/mail/host'), 'h');
      expect(find.text('No mail today.'), findsNothing);
      handle.dispose();
    });

    testWidgets('a secret shows its own, saved or being typed', (tester) async {
      final controller = controllerFor(_everything());
      await pump(tester, controller);

      controller.showIssues([
        issue('secrets.token', 'That token was revoked.'),
        issue('secrets.fresh', 'Too short.'),
      ]);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(PluginSecretSection.keyOf('token')),
          matching: find.text('That token was revoked.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(PluginSecretSection.keyOf('fresh')),
          matching: find.text('Too short.'),
        ),
        findsOneWidget,
      );

      await press(
        tester,
        find.byKey(PluginSecretSection.changeKeyOf('token')),
      );
      expect(find.text('That token was revoked.'), findsNothing);
    });

    testWidgets('a message about the whole form shows above it', (
      tester,
    ) async {
      final controller = controllerFor(_everything());
      await pump(tester, controller);

      controller.showIssues(const [
        PluginSettingsIssue(
          keyword: 'minProperties',
          path: '',
          message: 'Set more of these.',
        ),
        PluginSettingsIssue(
          keyword: 'more-issues',
          path: '',
          message: 'There are more problems.',
        ),
      ]);
      await tester.pumpAndSettle();

      final banner = find.byKey(PluginSettingsForm.unplacedKey);
      expect(
        tester.widget<BgeInlineBanner>(banner).message,
        'Set more of these.\nThere are more problems.',
      );
      expect(
        tester.getTopLeft(banner).dy,
        lessThan(tester.getTopLeft(fieldAt('/url')).dy),
      );

      await type(tester, inputAt('/url'), 'x');
      expect(banner, findsNothing);
    });
  });

  group('local checks', () {
    testWidgets('submit moves focus to the first invalid field', (
      tester,
    ) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {'a': _text, 'b': _text, 'c': _text},
          required: ['b', 'c'],
        ),
      );
      await pump(tester, controller);

      expect(await submit(tester, controller), isNull);

      expect(find.text('Enter a value.'), findsNWidgets(2));
      expect(focusOf(tester, inputAt('/b')).hasPrimaryFocus, isTrue);
    });

    testWidgets('a required choice must be chosen, and has no Not set', (
      tester,
    ) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'colour': {
              'title': 'Colour',
              'enum': ['red'],
            },
          },
          required: ['colour'],
        ),
      );
      await pump(tester, controller);

      expect(await submit(tester, controller), isNull);
      expect(find.text('Choose a value.'), findsOneWidget);

      await press(tester, find.byType(InputDecorator));
      expect(find.widgetWithText(MenuItemButton, 'Not set'), findsNothing);
    });

    for (final (name, property, config)
        in <(String, Map<String, Object?>, Map<String, Object?>)>[
          ('stored', _text, {'prefix': ''}),
          ('blank and stored', _text, {'prefix': ' '}),
          ('the default', {..._text, 'default': ''}, {}),
        ]) {
      testWidgets('a required text that is empty already may stay so, $name', (
        tester,
      ) async {
        final controller = controllerFor(
          pluginSettings(
            properties: {'prefix': property, 'other': _text},
            required: ['prefix'],
            config: config,
          ),
        );
        await pump(tester, controller);
        final started = shown(tester, inputAt('/prefix'));

        await type(tester, inputAt('/other'), 'x');
        expect((await submit(tester, controller))!.config, {
          'prefix': started,
          'other': 'x',
        });
      });
    }

    testWidgets('a required text that is emptied is refused', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {'prefix': _text},
          required: ['prefix'],
          config: {'prefix': 'x'},
        ),
      );
      await pump(tester, controller);

      await type(tester, inputAt('/prefix'), '');

      expect(await submit(tester, controller), isNull);
      expect(find.text('Enter a value.'), findsOneWidget);
    });

    testWidgets('a stored group that may stay out can be emptied, a choice in '
        'it included', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'mail': {
              'type': ['object', 'null'],
              'properties': {
                'host': _text,
                'user': _text,
                'mode': {
                  'title': 'Mode',
                  'enum': ['smtp', 'api'],
                },
              },
              'required': ['host', 'mode'],
            },
          },
          required: ['mail'],
          config: {
            'mail': {'host': 'h', 'user': 'ada', 'mode': 'smtp'},
          },
        ),
      );
      await pump(tester, controller);

      await type(tester, inputAt('/mail/host'), '');
      await press(
        tester,
        find.descendant(
          of: fieldAt('/mail/mode'),
          matching: find.byType(InputDecorator),
        ),
      );
      await press(tester, find.widgetWithText(MenuItemButton, 'Not set').last);
      expect(await submit(tester, controller), isNull);
      expect(find.text('Enter a value.'), findsOneWidget);
      expect(find.text('Choose a value.'), findsOneWidget);

      await type(tester, inputAt('/mail/user'), '');
      expect((await submit(tester, controller))!.config, {'mail': null});
    });

    testWidgets('a required list left empty is an empty list', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'tags': {
              'type': 'array',
              'items': {'type': 'string'},
            },
          },
          required: ['tags'],
        ),
      );
      await pump(tester, controller);

      expect((await submit(tester, controller))!.config, {
        'tags': <Object?>[],
      });
    });

    testWidgets('an optional group demands nothing until it is filled', (
      tester,
    ) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'mail': {
              'type': 'object',
              'properties': {'host': _text, 'user': _text, 'port': _number},
              'required': ['host', 'port'],
            },
          },
        ),
      );
      await pump(tester, controller);

      expect((await submit(tester, controller))!.config, <String, Object?>{});

      await type(tester, inputAt('/mail/user'), 'ada');
      expect(await submit(tester, controller), isNull);
      expect(find.text('Enter a value.'), findsNWidgets(2));
    });

    for (final (name, config) in <(String, Map<String, Object?>)>[
      ('stored as null', {'mail': null}),
      ('not stored', {}),
    ]) {
      testWidgets('a required group that allows null demands nothing until it '
          'is filled, $name', (tester) async {
        final controller = controllerFor(
          pluginSettings(
            properties: {
              'mail': {
                'type': ['object', 'null'],
                'properties': {'host': _text, 'user': _text},
                'required': ['host'],
              },
            },
            required: ['mail'],
            config: config,
          ),
        );
        await pump(tester, controller);

        expect((await submit(tester, controller))!.config, {'mail': null});
        expect(find.text('Enter a value.'), findsNothing);

        await type(tester, inputAt('/mail/user'), 'ada');
        expect(await submit(tester, controller), isNull);
        expect(find.text('Enter a value.'), findsOneWidget);

        await type(tester, inputAt('/mail/user'), '');
        expect((await submit(tester, controller))!.config, {'mail': null});
      });
    }

    for (final (locale, refused) in [
      (null, '1,000'),
      (null, '1,000.5'),
      (const Locale('de'), '1.000'),
      (const Locale('de'), '1.000,5'),
    ]) {
      testWidgets('a number with a grouping mark is refused: $refused', (
        tester,
      ) async {
        final controller = controllerFor(
          pluginSettings(properties: {'n': _number}),
        );
        await pump(tester, controller, locale: locale);

        await type(tester, inputAt('/n'), refused);

        expect(await submit(tester, controller), isNull);
        final mark = locale == null ? '.' : ',';
        expect(
          find.text(
            'Enter a number, with “$mark” for decimals and no other '
            'separators.',
          ),
          findsOneWidget,
        );
      });
    }

    for (final (locale, typed, value) in [
      (null, '1.5', 1.5),
      (const Locale('de'), '1,5', 1.5),
      (null, '.5', 0.5),
      (null, '5.', 5),
      (null, '-3', -3),
      (null, ' 42 ', 42),
    ]) {
      testWidgets("a number takes the locale's decimal mark: $typed", (
        tester,
      ) async {
        final controller = controllerFor(
          pluginSettings(properties: {'n': _number}),
        );
        await pump(tester, controller, locale: locale);

        await type(tester, inputAt('/n'), typed);

        expect((await submit(tester, controller))!.config, {'n': value});
      });
    }

    testWidgets('a default fills an empty document only until it is saved', (
      tester,
    ) async {
      final settings = pluginSettings(
        properties: {
          'n': {..._number, 'default': 5},
        },
      );
      final controller = controllerFor(settings);
      await pump(tester, controller);
      expect(shown(tester, inputAt('/n')), '5');

      final again = PluginSettingsController(settings, saved: true);
      addTearDown(again.dispose);
      await pump(tester, again);
      expect(shown(tester, inputAt('/n')), isEmpty);
      expect((await submit(tester, again))!.config, isEmpty);
    });

    testWidgets("shows a stored number with the locale's mark, ungrouped", (
      tester,
    ) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {'n': _number, 'huge': _number},
          config: {'n': 1234.5, 'huge': 1e300},
        ),
      );
      await pump(tester, controller, locale: const Locale('de'));

      expect(shown(tester, inputAt('/n')), '1234,5');
      // Untouched, even one written with an exponent saves as it was.
      expect((await submit(tester, controller))!.config, {
        'n': 1234.5,
        'huge': 1e300,
      });
    });

    for (final text in ['abc', '1.2.3', '1 000', '-', '.', '1e3', '١']) {
      testWidgets('what is no number is refused: "$text"', (tester) async {
        final controller = controllerFor(
          pluginSettings(properties: {'n': _number}),
        );
        await pump(tester, controller);

        await type(tester, inputAt('/n'), text);

        expect(await submit(tester, controller), isNull);
      });
    }

    testWidgets('says what limit a number is out of', (tester) async {
      final controller = controllerFor(
        pluginSettings(
          properties: {
            'low': {'type': 'number', 'minimum': 1.5},
            'high': {'type': 'integer', 'maximum': 10},
            'above': {'type': 'number', 'exclusiveMinimum': 0},
            'below': {'type': 'number', 'exclusiveMaximum': 5},
            'whole': {'type': 'integer'},
          },
        ),
      );
      await pump(tester, controller);

      await type(tester, inputAt('/low'), '1');
      await type(tester, inputAt('/high'), '11');
      await type(tester, inputAt('/above'), '0');
      await type(tester, inputAt('/below'), '5');
      await type(tester, inputAt('/whole'), '1.5');

      expect(await submit(tester, controller), isNull);
      expect(find.text('Enter 1.5 or more.'), findsOneWidget);
      expect(find.text('Enter 10 or less.'), findsOneWidget);
      expect(find.text('Enter more than 0.'), findsOneWidget);
      expect(find.text('Enter less than 5.'), findsOneWidget);
      expect(
        find.text('Enter a whole number, with no separators.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('typed values carry over to a schema that still has them', (
    tester,
  ) async {
    final first = controllerFor(
      pluginSettings(
        properties: {
          'kept': _text,
          'retyped': _text,
          'untouched': _text,
          'gone': _text,
          'colour': {
            'enum': ['red', 'green'],
          },
          'dropped': {
            'enum': ['x', 'y'],
          },
          'needed': {
            'enum': ['m', 'n'],
          },
        },
        secrets: [
          pluginSecret('token'),
          pluginSecret('extra'),
          pluginSecret('fresh', isSet: false),
        ],
      ),
    );
    await pump(tester, first);
    await type(tester, inputAt('/kept'), 'typed');
    await type(tester, inputAt('/retyped'), 'typed');
    await type(tester, inputAt('/gone'), 'typed');
    await press(
      tester,
      find.descendant(
        of: fieldAt('/colour'),
        matching: find.byType(InputDecorator),
      ),
    );
    await press(tester, find.widgetWithText(MenuItemButton, 'green'));
    await press(
      tester,
      find.descendant(
        of: fieldAt('/dropped'),
        matching: find.byType(InputDecorator),
      ),
    );
    await press(tester, find.widgetWithText(MenuItemButton, 'y'));
    await press(
      tester,
      find.descendant(
        of: fieldAt('/needed'),
        matching: find.byType(InputDecorator),
      ),
    );
    await press(tester, find.widgetWithText(MenuItemButton, 'n'));
    await press(tester, find.byKey(PluginSecretSection.changeKeyOf('token')));
    await type(tester, secretInput('token'), 'new token');
    await press(tester, find.byKey(PluginSecretSection.removeKeyOf('extra')));
    await type(tester, secretInput('fresh'), 'new');

    final second = controllerFor(
      pluginSettings(
        properties: {
          'kept': _text,
          'retyped': _number,
          'untouched': _text,
          'colour': {
            'enum': ['blue', 'green'],
          },
          'dropped': {
            'enum': ['x'],
          },
          'needed': {
            'enum': ['m'],
          },
        },
        required: ['needed'],
        config: {
          'untouched': 'from the server',
          'dropped': 'x',
          'needed': 'm',
        },
        secrets: [
          pluginSecret('token'),
          pluginSecret('extra'),
          pluginSecret('fresh', isSet: false),
        ],
      ),
      carryFrom: first,
    );
    await pump(tester, second);

    expect(shown(tester, inputAt('/kept')), 'typed');
    expect(shown(tester, inputAt('/retyped')), '');
    expect(shown(tester, inputAt('/untouched')), 'from the server');
    expect((await submit(tester, second))!.config, {
      'kept': 'typed',
      'untouched': 'from the server',
      'colour': 'green',
      'dropped': 'x',
      'needed': 'm',
    });
    expect((await submit(tester, second))!.secrets, {
      'token': 'new token',
      'extra': null,
      'fresh': 'new',
    });
  });

  testWidgets('while a save is out, fields are read-only and not disabled', (
    tester,
  ) async {
    await pump(tester, controllerFor(_everything()), readOnly: true);

    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.readOnly, isTrue);
      expect(field.enabled, isNot(false));
    }
    expect(
      tester
          .widget<TextButton>(
            find.descendant(
              of: find.byKey(PluginSecretSection.changeKeyOf('token')),
              matching: find.byType(TextButton),
            ),
          )
          .onPressed,
      isNull,
    );
  });

  group('accessibility audit', () {
    /// Every field, with errors and server messages of each kind.
    Future<void> pumpAll(WidgetTester tester, ThemeData theme) async {
      final controller = controllerFor(
        _everything().copyWith(
          config: {
            'mail': {'host': 'smtp.example'},
          },
        ),
      );
      await pump(tester, controller, theme: theme);
      await press(
        tester,
        find.byKey(PluginSecretSection.removeKeyOf('extra')),
      );
      controller.showIssues(const [
        PluginSettingsIssue(
          keyword: 'format',
          path: '/url',
          message: 'This is not a web address the plugin can post to.',
        ),
        PluginSettingsIssue(keyword: 'type', path: '/loud', message: 'Loud.'),
        PluginSettingsIssue(keyword: 'type', path: '/mail', message: 'Mail.'),
        PluginSettingsIssue(
          keyword: 'secret-type',
          path: 'secrets.token',
          message: 'That token was revoked.',
        ),
        PluginSettingsIssue(keyword: 'more-issues', path: '', message: 'More.'),
      ]);
      await tester.pumpAndSettle();
    }

    auditScreen(
      'every field',
      pump: pumpAll,
      arrange: useWholePage,
    );

    testWidgets('meets the 44pt tap target too', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpAll(tester, BgeTheme.light());
      await useWholePage(tester);

      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('fits 320dp at 200% text', (tester) async {
      useViewSize(tester, const Size(320, 800));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await pumpAll(tester, BgeTheme.light());
      await scrollPageToEnd(tester);

      expect(tester.takeException(), isNull);
    });
  });
}
