import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

const _server = '/api/plugins/bgg/settings';
const _household = '/api/households/household-1/plugins/bgg/settings';
const _user = '/api/users/me/plugins/bgg/settings';
const _enable = '/api/plugins/bgg/enable';

const _units = <(PluginUnit, String)>[
  (PluginServerUnit(), _server),
  (PluginHouseholdUnit('household-1'), _household),
  (PluginUserUnit(), _user),
];

/// A settings read as the server sends it, with [overrides] on top.
Map<String, dynamic> _settingsJson([
  Map<String, dynamic> overrides = const {},
]) => {
  'schema': {
    'type': 'object',
    'properties': {
      'webhookUrl': {'type': 'string'},
    },
  },
  'config': {'webhookUrl': 'https://example.com/hook'},
  'secrets': [
    {
      'name': 'token',
      'label': 'API token',
      'description': 'From your account page',
      'required': true,
      'set': true,
      'updatedAt': '2026-12-01T10:00:00.000Z',
    },
    {
      'name': 'extra',
      'label': 'Extra key',
      'description': null,
      'required': false,
      'set': false,
      'updatedAt': null,
    },
  ],
  ...overrides,
};

/// Nest's rendering of a refusal, coded or not.
Map<String, dynamic> _refusal(
  int status, {
  String? code,
  Map<String, dynamic> fields = const {},
}) => {
  'statusCode': status,
  'error': 'Some Error',
  'message': 'The server says no.',
  'code': ?code,
  ...fields,
};

TypeMatcher<PluginRefusedException> _refusedWith(PluginRefusalCode code) =>
    isA<PluginRefusedException>().having((e) => e.refusal.code, 'code', code);

void main() {
  late ScriptedServer server;

  /// A remote over a real Dio, permissive about status as the factories are
  /// unless [throwing].
  PluginUnitRemoteDataSource remoteWith({bool throwing = false}) {
    final dio = Dio(
      BaseOptions(validateStatus: throwing ? null : (_) => true),
    )..httpClientAdapter = server;
    return PluginUnitRemoteDataSourceImpl(dio);
  }

  setUp(() => server = ScriptedServer());

  group('fetchSettings', () {
    test("reads each unit's settings from its own path", () async {
      for (final (unit, path) in _units) {
        server.json('GET', path, _settingsJson());

        final settings = await remoteWith().fetchSettings(unit, 'bgg');

        expect(server.requestsTo('GET', path), hasLength(1), reason: path);
        expect(settings!.config, {'webhookUrl': 'https://example.com/hook'});
        expect(settings.schema['type'], 'object');
        expect(settings.documentRequired, isFalse);
        expect(settings.outboundHosts, isNull);
        final [token, extra] = settings.secrets;
        expect(token.name, 'token');
        expect(token.label, 'API token');
        expect(token.description, 'From your account page');
        expect(token.required, isTrue);
        expect(token.isSet, isTrue);
        expect(token.updatedAt, DateTime.utc(2026, 12, 1, 10));
        expect(extra.isSet, isFalse);
        expect(extra.description, isNull);
        expect(extra.updatedAt, isNull);
      }
    });

    test(
      'reads whether a document is required, and the reachable hosts',
      () async {
        server.json(
          'GET',
          _server,
          _settingsJson({
            'required': true,
            'outboundHosts': ['example.com', '192.168.1.4:8080'],
          }),
        );

        final settings = await remoteWith().fetchSettings(
          const PluginServerUnit(),
          'bgg',
        );

        expect(settings!.documentRequired, isTrue);
        expect(settings.outboundHosts, ['example.com', '192.168.1.4:8080']);
      },
    );

    for (final throwing in [false, true]) {
      test('a plugin with no settings part reads null'
          '${throwing ? ' when Dio throws' : ''}', () async {
        server.json(
          'GET',
          _user,
          _refusal(422, code: 'PLUGIN_SETTINGS_UNDECLARED'),
          status: 422,
        );

        final settings = await remoteWith(
          throwing: throwing,
        ).fetchSettings(const PluginUserUnit(), 'bgg');

        expect(settings, isNull);
      });
    }

    test('any other refusal of a read is thrown', () async {
      server.json(
        'GET',
        _household,
        _refusal(422, code: 'PLUGIN_UNIT_SCOPE'),
        status: 422,
      );

      await expectLater(
        remoteWith().fetchSettings(
          const PluginHouseholdUnit('household-1'),
          'bgg',
        ),
        throwsA(_refusedWith(PluginRefusalCode.unknown)),
      );
    });

    test('a body that is not a settings read is permanent', () async {
      server.json('GET', _server, {'schema': 'no'});

      await expectLater(
        remoteWith().fetchSettings(const PluginServerUnit(), 'bgg'),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test(
      'percent-encodes the ids, and refuses one that would move the request',
      () async {
        const path = '/api/households/a%2Fb/plugins/c%20d/settings';
        server.json('GET', path, _settingsJson());

        await remoteWith().fetchSettings(
          const PluginHouseholdUnit('a/b'),
          'c d',
        );

        expect(server.requestsTo('GET', path), hasLength(1));
        await expectLater(
          remoteWith().fetchSettings(const PluginHouseholdUnit('..'), 'bgg'),
          throwsArgumentError,
        );
        await expectLater(
          remoteWith().fetchSettings(const PluginServerUnit(), ''),
          throwsArgumentError,
        );
        expect(server.requests, hasLength(1));
      },
    );
  });

  group('saveSettings', () {
    Object? sentBody() => server.requests.single.data;

    test('sends config and only the secrets that changed', () async {
      server.json('PATCH', _household, {'message': 'Saved.'});

      await remoteWith().saveSettings(
        const PluginHouseholdUnit('household-1'),
        'bgg',
        const PluginSettingsWrite(config: {'a': 1}, secrets: {'token': null}),
      );

      expect(sentBody(), {
        'config': {'a': 1},
        'secrets': {'token': null},
      });
    });

    test('leaves out the secrets when none changed', () async {
      server.json('PATCH', _user, {'message': 'Saved.'});

      await remoteWith().saveSettings(
        const PluginUserUnit(),
        'bgg',
        const PluginSettingsWrite(config: {}),
      );

      expect(sentBody(), {'config': <String, Object?>{}});
    });

    test('leaves out a document that is not sent', () async {
      server.json('PATCH', _server, {'message': 'Saved.'});

      await remoteWith().saveSettings(
        const PluginServerUnit(),
        'bgg',
        const PluginSettingsWrite(secrets: {'token': 'new'}),
      );

      expect(sentBody(), {
        'secrets': {'token': 'new'},
      });
    });

    test('a write with neither part is not sent', () async {
      await expectLater(
        remoteWith().saveSettings(
          const PluginServerUnit(),
          'bgg',
          const PluginSettingsWrite(),
        ),
        throwsArgumentError,
      );

      expect(server.requests, isEmpty);
    });

    for (final throwing in [false, true]) {
      test('a refused save carries every issue with its path'
          '${throwing ? ' when Dio throws' : ''}', () async {
        server.json(
          'PATCH',
          _server,
          _refusal(
            422,
            code: 'PLUGIN_CONFIG_VALIDATION',
            fields: {
              'issues': [
                {
                  'keyword': 'format',
                  'path': '/webhookUrl',
                  'message': 'Enter an address.',
                  'params': <String, Object>{},
                },
                {
                  'keyword': 'secret-required',
                  'path': 'secrets.token',
                  'message': 'Set the token.',
                  'params': <String, Object>{},
                },
                {'keyword': 'type', 'path': 3, 'message': 'odd'},
              ],
            },
          ),
          status: 422,
        );

        await expectLater(
          remoteWith(throwing: throwing).saveSettings(
            const PluginServerUnit(),
            'bgg',
            const PluginSettingsWrite(config: {}),
          ),
          throwsA(
            _refusedWith(PluginRefusalCode.settingsInvalid).having(
              (e) => e.refusal.settingsIssues,
              'issues',
              const [
                PluginSettingsIssue(
                  keyword: 'format',
                  path: '/webhookUrl',
                  message: 'Enter an address.',
                ),
                PluginSettingsIssue(
                  keyword: 'secret-required',
                  path: 'secrets.token',
                  message: 'Set the token.',
                ),
              ],
            ),
          ),
        );
      });
    }

    test(
      'a switch-on refused for settings says whether a document is required',
      () async {
        // The switch-on goes through the same reading of a refusal.
        server.json(
          'POST',
          _enable,
          _refusal(
            409,
            code: 'PLUGIN_UNIT_CONFIG_REQUIRED',
            fields: {'documentRequired': true, 'issues': <Object>[]},
          ),
          status: 409,
        );
        final dio = Dio(BaseOptions(validateStatus: (_) => true))
          ..httpClientAdapter = server;

        await expectLater(
          PluginRemoteDataSourceImpl(dio).setEnabled('bgg', enabled: true),
          throwsA(
            _refusedWith(PluginRefusalCode.unitSettingsRequired)
                .having(
                  (e) => e.refusal.documentRequired,
                  'documentRequired',
                  isTrue,
                )
                .having((e) => e.refusal.settingsIssues, 'issues', isEmpty),
          ),
        );
      },
    );

    test('an unusable schema is a refusal, though it is a 500', () async {
      server.json(
        'PATCH',
        _server,
        _refusal(500, code: 'PLUGIN_CONFIG_SCHEMA_UNUSABLE'),
        status: 500,
      );

      await expectLater(
        remoteWith().saveSettings(
          const PluginServerUnit(),
          'bgg',
          const PluginSettingsWrite(config: {}),
        ),
        throwsA(_refusedWith(PluginRefusalCode.settingsUnusable)),
      );
    });

    for (final code in [
      'PLUGIN_LIFECYCLE_PLUGIN_CHANGED',
      'PLUGIN_UNIT_PLUGIN_CHANGED',
    ]) {
      test('a plugin that changed mid-save is a refusal: $code', () async {
        server.json(
          'PATCH',
          _server,
          _refusal(409, code: code),
          status: 409,
        );

        await expectLater(
          remoteWith().saveSettings(
            const PluginServerUnit(),
            'bgg',
            const PluginSettingsWrite(config: {}),
          ),
          throwsA(_refusedWith(PluginRefusalCode.pluginChanged)),
        );
      });
    }

    test('saving for a unit that never switched on is a refusal, not a missing '
        'plugin', () async {
      server.json(
        'PATCH',
        _user,
        _refusal(404, code: 'PLUGIN_UNIT_NOT_ENROLLED'),
        status: 404,
      );

      await expectLater(
        remoteWith().saveSettings(
          const PluginUserUnit(),
          'bgg',
          const PluginSettingsWrite(config: {}),
        ),
        throwsA(_refusedWith(PluginRefusalCode.neverSwitchedOn)),
      );
    });

    test('a 404 without that code is a missing plugin', () async {
      server.json('PATCH', _user, _refusal(404), status: 404);

      await expectLater(
        remoteWith().saveSettings(
          const PluginUserUnit(),
          'bgg',
          const PluginSettingsWrite(config: {}),
        ),
        throwsA(isA<PluginNotFoundException>()),
      );
    });

    test('a server admin part the plugin has none of is a refusal', () async {
      server.json(
        'PATCH',
        _server,
        _refusal(422, code: 'PLUGIN_SETTINGS_UNDECLARED'),
        status: 422,
      );

      await expectLater(
        remoteWith().saveSettings(
          const PluginServerUnit(),
          'bgg',
          const PluginSettingsWrite(config: {}),
        ),
        throwsA(_refusedWith(PluginRefusalCode.settingsUndeclared)),
      );
    });

    test("another switch's server-settings refusal is read", () async {
      server.json(
        'PATCH',
        _household,
        _refusal(409, code: 'PLUGIN_SERVER_SETTINGS_REQUIRED'),
        status: 409,
      );

      await expectLater(
        remoteWith().saveSettings(
          const PluginHouseholdUnit('household-1'),
          'bgg',
          const PluginSettingsWrite(config: {}),
        ),
        throwsA(_refusedWith(PluginRefusalCode.serverSettingsRequired)),
      );
    });
  });
}
