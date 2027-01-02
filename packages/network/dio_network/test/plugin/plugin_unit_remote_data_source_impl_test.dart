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

/// Each unit's path, which its consent routes are under.
const _paths = <(PluginUnit, String)>[
  (PluginServerUnit(), '/api/plugins/bgg'),
  (
    PluginHouseholdUnit('household-1'),
    '/api/households/household-1/plugins/bgg',
  ),
  (PluginUserUnit(), '/api/users/me/plugins/bgg'),
];

Map<String, dynamic> _text(String value) => {
  'value': value,
  'locale': 'en',
  'usedFallback': true,
};

/// One requested permission as the server sends it, with [overrides] on top.
Map<String, dynamic> _checkJson([Map<String, dynamic> overrides = const {}]) =>
    {
      'slug': 'game:read',
      'origin': 'core',
      'required': true,
      'consentScope': 'server',
      'feature': null,
      'decidableByUnit': true,
      'decision': 'granted',
      'riskLevel': 'Low',
      'decidedRiskLevel': 'Low',
      'staleRisk': false,
      'grantable': true,
      'stagedOnly': false,
      'reason': _text('To read games'),
      ...overrides,
    };

/// A consent read as the server sends it, with [overrides] on top.
Map<String, dynamic> _consentJson([
  Map<String, dynamic> overrides = const {},
]) => {
  'presentation': {
    'plugin': {'id': 'p1', 'slug': 'bgg', 'enabled': true},
    'manifestVersion': '1.2.0',
    'source': 'active',
    'manifestSha256': 'abc123',
    'stagedUpdate': null,
    'locale': 'de',
    'unit': {'scopeType': 'Server'},
    'displayName': _text('BoardGameGeek'),
    'description': _text('Game data'),
    'features': [
      {
        'name': 'search',
        'displayName': _text('Search'),
        'description': _text('Finds games'),
      },
    ],
    'checks': [_checkJson()],
    ...overrides,
  },
};

/// A feature state read as the server sends it, with [overrides] on top.
Map<String, dynamic> _featuresJson([
  Map<String, dynamic> overrides = const {},
]) => {
  'featureState': {
    'plugin': {'id': 'p1', 'slug': 'bgg'},
    'unit': {'scopeType': 'Server'},
    'served': true,
    'serverEnabled': true,
    'state': 'review_pending',
    'dormancy': null,
    'consent': {
      'outstanding': <Object>[],
      'optionalOff': <Object>[],
      'lastActAt': '2026-12-01T10:00:00.000Z',
    },
    'features': <Object>[],
    ...overrides,
  },
};

const _lists = <(PluginUnit, String)>[
  (PluginHouseholdUnit('household-1'), '/api/households/household-1/plugins'),
  (PluginUserUnit(), '/api/users/me/plugins'),
];

/// A row of a household's or a user's list as the server sends it, with
/// [overrides] on top.
Map<String, dynamic> _rowJson([Map<String, dynamic> overrides = const {}]) => {
  'id': 'plugin-1',
  'slug': 'alice.bgg',
  'category': 'DataGateway',
  'scope': 'Household',
  'displayName': 'BoardGameGeek',
  'description': 'Game data',
  'manifestUnreadable': false,
  'serverEnabled': true,
  'unit': {
    'anchored': true,
    'enabled': true,
    'state': 'review_pending',
    'dormancy': null,
    'consent': {
      'outstanding': [
        {
          'slug': 'game:read',
          'kind': 'never_asked',
          'required': true,
          'feature': null,
          'riskLevel': 'High',
          'reason': 'To read games',
        },
      ],
      'optionalOff': <Object>[],
      'lastActAt': null,
    },
  },
  ...overrides,
};

Map<String, dynamic> _pageJson(List<Map<String, dynamic>> rows) => {
  'plugins': rows,
  'pagination': {
    'page': 1,
    'limit': 100,
    'total': rows.length,
    'totalPages': 1,
    'hasMore': false,
  },
};

/// What an answer was given on.
const _shown = PluginConsentSurface(
  displayName: 'BoardGameGeek',
  description: 'Game data',
  version: '1.2.0',
  manifestSha256: 'abc123',
  locale: 'de',
  permissions: [],
);

const _allow = PluginConsentAnswer(
  slug: 'game:read',
  granted: true,
  shownRisk: RiskLevel.critical,
);

const _refuse = PluginConsentAnswer(
  slug: 'game:write',
  granted: false,
  shownRisk: RiskLevel.low,
);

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

  group('fetchPage', () {
    test("reads each unit's list from its own path", () async {
      for (final (unit, path) in _lists) {
        server.json('GET', path, _pageJson([_rowJson()]));

        final page = await remoteWith().fetchPage(unit, page: 2);

        final row = page.items.single;
        expect(row.id, 'plugin-1');
        expect(row.slug, 'alice.bgg');
        expect(row.category, PluginCategory.dataGateway);
        expect(row.scope, PluginScope.household);
        expect(row.label, 'BoardGameGeek');
        expect(row.description, 'Game data');
        expect(row.manifestUnreadable, isFalse);
        expect(row.serverEnabled, isTrue);
        expect(row.anchored, isTrue);
        expect(row.enabled, isTrue);
        expect(row.standing.state, PluginUnitState.reviewPending);
        expect(row.standing.consent.outstanding.single.slug, 'game:read');
        expect(server.requestsTo('GET', path).single.queryParameters, {
          'page': 2,
          'limit': 100,
        });
      }
    });

    test('a plugin never switched on, whose manifest can not be read, is still '
        'a row', () async {
      final (unit, path) = _lists.first;
      server.json(
        'GET',
        path,
        _pageJson([
          _rowJson({
            'category': 'Hologram',
            'displayName': null,
            'description': null,
            'manifestUnreadable': true,
            'serverEnabled': false,
            'unit': {
              'anchored': false,
              'enabled': false,
              'state': 'off',
              'dormancy': 'unavailable',
              'consent': {
                'outstanding': <Object>[],
                'optionalOff': <Object>[],
                'lastActAt': null,
              },
            },
          }),
        ]),
      );

      final row = (await remoteWith().fetchPage(unit)).items.single;

      expect(row.label, 'alice.bgg');
      expect(row.manifestUnreadable, isTrue);
      expect(row.category, PluginCategory.unknown);
      expect(row.serverEnabled, isFalse);
      expect(row.anchored, isFalse);
      expect(row.standing.dormancy, PluginDormancy.unavailable);
    });

    test('the server has a list of its own', () async {
      await expectLater(
        remoteWith().fetchPage(const PluginServerUnit()),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    test('a page or a limit the server would refuse is not sent', () async {
      await expectLater(
        remoteWith().fetchPage(const PluginUserUnit(), limit: 101),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    test('a refused list is forbidden, and a missing one no missing '
        'plugin', () async {
      final (unit, path) = _lists.first;
      for (final (status, failure) in [
        (403, isA<PluginForbiddenException>()),
        (404, isA<PluginTransientException>()),
      ]) {
        server.json('GET', path, _refusal(status), status: status);

        await expectLater(remoteWith().fetchPage(unit), throwsA(failure));
      }
    });
  });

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
        throwsA(_refusedWith(PluginRefusalCode.unitScope)),
      );
    });

    for (final throwing in [false, true]) {
      test('a manifest the server cannot read is told from any other 500 '
          '(${throwing ? 'thrown' : 'answered'})', () async {
        Future<Object?> settingsAt500(Map<String, dynamic> body) {
          server.json('GET', _household, body, status: 500);
          return remoteWith(throwing: throwing).fetchSettings(
            const PluginHouseholdUnit('household-1'),
            'bgg',
          );
        }

        for (final code in [
          'PLUGIN_CONSENT_PRESENTATION_MANIFEST',
          'PLUGIN_FEATURE_STATE_MANIFEST',
          'PLUGIN_UNIT_MANIFEST',
        ]) {
          await expectLater(
            settingsAt500(
              _refusal(500, code: code, fields: {'issues': <Object>[]}),
            ),
            throwsA(_refusedWith(PluginRefusalCode.manifestUnreadable)),
            reason: code,
          );
        }
        for (final code in [null, 'PLUGIN_SOMETHING_ELSE']) {
          await expectLater(
            settingsAt500(_refusal(500, code: code)),
            throwsA(isA<PluginTransientException>()),
            reason: '$code',
          );
        }
      });
    }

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

  group('fetchConsent', () {
    test('reads what each unit is asked from its own path', () async {
      for (final (unit, path) in _paths) {
        server.json('GET', '$path/consent', _consentJson());

        final surface = await remoteWith().fetchConsent(unit, 'bgg');

        final request = server.requestsTo('GET', '$path/consent').single;
        expect(request.queryParameters, isEmpty, reason: path);
        expect(surface.displayName, 'BoardGameGeek');
        expect(surface.description, 'Game data');
        expect(surface.version, '1.2.0');
        expect(surface.manifestSha256, 'abc123');
        expect(surface.locale, 'de');
        expect(surface.staged, isFalse);
        expect(surface.stagedUpdate, isNull);
        expect(surface.features, const [
          PluginFeature(
            name: 'search',
            displayName: 'Search',
            description: 'Finds games',
          ),
        ]);
        expect(surface.permissions, const [
          PluginRequestedPermission(
            slug: 'game:read',
            required: true,
            consentScope: PluginConsentScope.server,
            decidableByUnit: true,
            decision: PluginConsentDecision.granted,
            riskLevel: RiskLevel.low,
            staleRisk: false,
            grantable: true,
            reason: 'To read games',
          ),
        ]);
      }
    });

    test('reads the rest of a permission, and the update that waits', () async {
      server.json(
        'GET',
        '/api/plugins/bgg/consent',
        _consentJson({
          'stagedUpdate': {'manifestVersion': '1.3.0', 'manifestSha256': 'd4'},
          'checks': [
            _checkJson({
              'required': false,
              'consentScope': 'household',
              'feature': 'search',
              'decidableByUnit': false,
              'decision': 'per-unit',
              'riskLevel': 'High',
              'staleRisk': true,
              'grantable': false,
              'stagedOnly': true,
            }),
          ],
        }),
      );

      final surface = await remoteWith().fetchConsent(
        const PluginServerUnit(),
        'bgg',
      );

      expect(surface.stagedUpdate, (version: '1.3.0', sha256: 'd4'));
      expect(
        surface.permissions.single,
        const PluginRequestedPermission(
          slug: 'game:read',
          required: false,
          consentScope: PluginConsentScope.household,
          feature: 'search',
          decidableByUnit: false,
          decision: PluginConsentDecision.perUnit,
          riskLevel: RiskLevel.high,
          staleRisk: true,
          grantable: false,
          stagedOnly: true,
          reason: 'To read games',
        ),
      );
    });

    test('a permission with no risk, and names it does not know, degrade and '
        "can't be answered", () async {
      server.json(
        'GET',
        '/api/plugins/bgg/consent',
        _consentJson({
          'checks': [
            _checkJson({'riskLevel': null}),
            _checkJson({
              'riskLevel': 'Apocalyptic',
              'consentScope': 'galaxy',
              'decision': 'maybe',
            }),
          ],
        }),
      );

      final surface = await remoteWith().fetchConsent(
        const PluginServerUnit(),
        'bgg',
      );

      final [none, odd] = surface.permissions;
      expect(none.riskLevel, RiskLevel.unknown);
      expect(none.answerable, isFalse);
      expect(odd.riskLevel, RiskLevel.unknown);
      expect(odd.consentScope, PluginConsentScope.unknown);
      expect(odd.decision, PluginConsentDecision.unknown);
    });

    test('asks a household or a user for the staged update', () async {
      for (final (unit, path) in _paths.skip(1)) {
        server.json(
          'GET',
          '$path/consent',
          _consentJson({'source': 'staged'}),
        );

        final surface = await remoteWith().fetchConsent(
          unit,
          'bgg',
          staged: true,
        );

        expect(surface.staged, isTrue, reason: path);
        expect(
          server.requestsTo('GET', '$path/consent').single.queryParameters,
          {'manifest': 'staged'},
        );
      }
    });

    test("never asks for the server's staged update", () async {
      await expectLater(
        remoteWith().fetchConsent(
          const PluginServerUnit(),
          'bgg',
          staged: true,
        ),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    for (final (name, body) in [
      ('a body that is no consent read', {'plugin': 'no'}),
      (
        "one that doesn't say which manifest it is of",
        _consentJson({
          'source': null,
        }),
      ),
    ]) {
      test('$name is permanent', () async {
        server.json('GET', '/api/plugins/bgg/consent', body);

        await expectLater(
          remoteWith().fetchConsent(const PluginServerUnit(), 'bgg'),
          throwsA(isA<PluginPermanentException>()),
        );
      });
    }
  });

  group('fetchFeatures', () {
    test("reads each unit's features and standing from its own path", () async {
      for (final (unit, path) in _paths) {
        server.json(
          'GET',
          '$path/features',
          _featuresJson({
            'dormancy': 'needs_configuration',
            'consent': {
              'outstanding': [
                {
                  'slug': 'game:read',
                  'kind': 'risk_raised',
                  'required': true,
                  'feature': 'search',
                  'riskLevel': 'Critical',
                  'reason': 'To read games',
                },
              ],
              'optionalOff': [
                {
                  'slug': 'mail:send',
                  'kind': 'a_new_kind',
                  'required': false,
                  'feature': null,
                  'riskLevel': null,
                  'reason': 'To send mail',
                },
              ],
              'lastActAt': '2026-12-01T10:00:00.000Z',
            },
            'features': [
              {
                'name': 'search',
                'displayName': 'Search',
                'description': 'Finds games',
                'state': 'disabled',
                'reason': 'denied',
                'blockingSlugs': ['game:read'],
                'perUnitSlugs': ['user:read'],
              },
              {
                'name': 'mail',
                'displayName': 'Mail',
                'description': 'Sends mail',
                'state': 'active',
                'reason': null,
                'blockingSlugs': <Object>[],
                'perUnitSlugs': <Object>[],
              },
            ],
          }),
        );

        final features = await remoteWith().fetchFeatures(unit, 'bgg');

        expect(
          features,
          PluginUnitFeatures(
            standing: PluginUnitStanding(
              state: PluginUnitState.reviewPending,
              dormancy: PluginDormancy.needsConfiguration,
              consent: PluginConsentStanding(
                outstanding: const [
                  PluginConsentEntry(
                    slug: 'game:read',
                    kind: PluginConsentKind.riskRaised,
                    required: true,
                    feature: 'search',
                    riskLevel: RiskLevel.critical,
                    reason: 'To read games',
                  ),
                ],
                optionalOff: const [
                  PluginConsentEntry(
                    slug: 'mail:send',
                    kind: PluginConsentKind.unknown,
                    required: false,
                    riskLevel: RiskLevel.unknown,
                    reason: 'To send mail',
                  ),
                ],
                lastActAt: DateTime.utc(2026, 12, 1, 10),
              ),
            ),
            served: true,
            serverEnabled: true,
            features: const [
              PluginFeatureState(
                name: 'search',
                displayName: 'Search',
                description: 'Finds games',
                active: false,
                blockingSlugs: ['game:read'],
                perUnitSlugs: ['user:read'],
              ),
              PluginFeatureState(
                name: 'mail',
                displayName: 'Mail',
                description: 'Sends mail',
                active: true,
              ),
            ],
          ),
          reason: path,
        );
      }
    });

    test("a feature that doesn't say where it stands is permanent, not "
        'off', () async {
      server.json(
        'GET',
        '/api/plugins/bgg/features',
        _featuresJson({
          'features': [
            {
              'name': 'search',
              'displayName': 'Search',
              'description': 'Finds games',
              'blockingSlugs': <Object>[],
              'perUnitSlugs': <Object>[],
            },
          ],
        }),
      );

      await expectLater(
        remoteWith().fetchFeatures(const PluginServerUnit(), 'bgg'),
        throwsA(isA<PluginPermanentException>()),
      );
    });
  });

  group('answering', () {
    test('a toggle sends the one answer with what was shown', () async {
      for (final (unit, path) in _paths) {
        server.json('POST', '$path/consent/toggle', {'changed': false});

        await remoteWith().toggleConsent(unit, 'bgg', _shown, _refuse);

        expect(
          server.requestsTo('POST', '$path/consent/toggle').single.data,
          {
            'manifestSha256': 'abc123',
            'locale': 'de',
            'answer': {
              'permissionSlug': 'game:write',
              'status': 'Denied',
              'riskLevel': 'Low',
            },
          },
          reason: path,
        );
      }
    });

    test('a review sends every answer with what was shown', () async {
      for (final (unit, path) in _paths) {
        server.json('POST', '$path/consent/review', {'changed': true});

        await remoteWith().reviewConsent(unit, 'bgg', _shown, [
          _allow,
          _refuse,
        ]);

        expect(
          server.requestsTo('POST', '$path/consent/review').single.data,
          {
            'manifestSha256': 'abc123',
            'locale': 'de',
            'answers': [
              {
                'permissionSlug': 'game:read',
                'status': 'Granted',
                'riskLevel': 'Critical',
              },
              {
                'permissionSlug': 'game:write',
                'status': 'Denied',
                'riskLevel': 'Low',
              },
            ],
          },
          reason: path,
        );
      }
    });

    test('an answer whose risk is unknown is not sent', () async {
      const answer = PluginConsentAnswer(
        slug: 'game:read',
        granted: true,
        shownRisk: RiskLevel.unknown,
      );

      await expectLater(
        remoteWith().toggleConsent(
          const PluginServerUnit(),
          'bgg',
          _shown,
          answer,
        ),
        throwsArgumentError,
      );
      await expectLater(
        remoteWith().reviewConsent(const PluginServerUnit(), 'bgg', _shown, [
          _allow,
          answer,
        ]),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    for (final (wire, status, code) in [
      ('PLUGIN_CONSENT_ACT_STALE', 409, PluginRefusalCode.consentStale),
      (
        'PLUGIN_CONSENT_ACT_REQUIRED_SET',
        422,
        PluginRefusalCode.consentRequiredSet,
      ),
      ('PLUGIN_CONSENT_ACT_ANSWER', 422, PluginRefusalCode.consentAnswer),
      (
        'PLUGIN_CONSENT_ACT_UNGRANTABLE',
        409,
        PluginRefusalCode.consentUngrantable,
      ),
      (
        'PLUGIN_CONSENT_ACT_NO_USER_SCOPE',
        422,
        PluginRefusalCode.consentNoUserScope,
      ),
      ('PLUGIN_CONSENT_ACT_UNIT_OFF', 409, PluginRefusalCode.unitOff),
      ('PLUGIN_UNIT_SCOPE', 422, PluginRefusalCode.unitScope),
    ]) {
      test('$wire is a refusal the client words', () async {
        server
          ..json(
            'POST',
            '/api/plugins/bgg/consent/toggle',
            _refusal(status, code: wire),
            status: status,
          )
          ..json(
            'POST',
            '/api/plugins/bgg/consent/review',
            _refusal(status, code: wire),
            status: status,
          );

        await expectLater(
          remoteWith().toggleConsent(
            const PluginServerUnit(),
            'bgg',
            _shown,
            _allow,
          ),
          throwsA(_refusedWith(code)),
        );
        await expectLater(
          remoteWith().reviewConsent(const PluginServerUnit(), 'bgg', _shown, [
            _allow,
          ]),
          throwsA(_refusedWith(code)),
        );
      });
    }
  });

  group('the switch of a household or a user', () {
    const settings = PluginSettingsWrite(
      config: {'webhookUrl': 'https://example.com/hook'},
      secrets: {'token': 'hunter2', 'extra': null},
    );

    test('switching on sends the answers as shown, and no settings without '
        'any', () async {
      for (final (unit, path) in _paths.skip(1)) {
        server.json('POST', '$path/enable', {'changed': true});

        await remoteWith().switchOn(unit, 'bgg', _shown, [_allow]);

        expect(server.requestsTo('POST', '$path/enable').single.data, {
          'manifestSha256': 'abc123',
          'locale': 'de',
          'answers': [
            {
              'permissionSlug': 'game:read',
              'status': 'Granted',
              'riskLevel': 'Critical',
            },
          ],
        }, reason: path);
      }
    });

    test('switching on sends the settings with it, and an empty list of '
        'answers where it asks for none', () async {
      const path = '/api/users/me/plugins/bgg/enable';
      server.json('POST', path, {'changed': true});

      await remoteWith().switchOn(
        const PluginUserUnit(),
        'bgg',
        _shown,
        const [],
        settings: settings,
      );

      expect(server.requestsTo('POST', path).single.data, {
        'manifestSha256': 'abc123',
        'locale': 'de',
        'answers': <Object>[],
        'config': {'webhookUrl': 'https://example.com/hook'},
        'secrets': {'token': 'hunter2', 'extra': null},
      });
    });

    test('switching off sends nothing but the request', () async {
      for (final (unit, path) in _paths.skip(1)) {
        server.json('POST', '$path/disable', {'changed': true});

        await remoteWith().switchOff(unit, 'bgg');

        expect(server.requestsTo('POST', '$path/disable').single.data, isNull);
      }
    });

    test("the slug keeps its author's part, and is one segment of the "
        'path', () async {
      server
        ..json('POST', '/api/users/me/plugins/alice.s3-storage/enable', {})
        ..json('POST', '/api/users/me/plugins/alice.s3-storage/disable', {})
        ..json('POST', '/api/users/me/plugins/a%2Fb/disable', {});

      await remoteWith().switchOn(
        const PluginUserUnit(),
        'alice.s3-storage',
        _shown,
        [_allow],
      );
      await remoteWith().switchOff(const PluginUserUnit(), 'alice.s3-storage');
      await remoteWith().switchOff(const PluginUserUnit(), 'a/b');

      expect(server.requests, hasLength(3));
    });

    test("the server's own switch is not here", () async {
      await expectLater(
        remoteWith().switchOn(const PluginServerUnit(), 'bgg', _shown, [
          _allow,
        ], settings: settings),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '$error',
            'words',
            isNot(contains('hunter2')),
          ),
        ),
      );
      await expectLater(
        remoteWith().switchOff(const PluginServerUnit(), 'bgg'),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    for (final (wire, status, code) in [
      ('PLUGIN_CONSENT_ACT_STALE', 409, PluginRefusalCode.consentStale),
      (
        'PLUGIN_SERVER_SETTINGS_REQUIRED',
        409,
        PluginRefusalCode.serverSettingsRequired,
      ),
      (
        'PLUGIN_UNIT_CONFIG_REQUIRED',
        409,
        PluginRefusalCode.unitSettingsRequired,
      ),
      (
        'PLUGIN_CONSENT_ACT_NO_USER_SCOPE',
        422,
        PluginRefusalCode.consentNoUserScope,
      ),
      ('PLUGIN_UNIT_SCOPE', 422, PluginRefusalCode.unitScope),
    ]) {
      test('a switch-on refused with $wire is one the client words', () async {
        server.json(
          'POST',
          '/api/households/household-1/plugins/bgg/enable',
          _refusal(status, code: wire),
          status: status,
        );

        await expectLater(
          remoteWith().switchOn(
            const PluginHouseholdUnit('household-1'),
            'bgg',
            _shown,
            [_allow],
          ),
          throwsA(_refusedWith(code)),
        );
      });
    }

    test('switching off a plugin that was never on says so', () async {
      server.json(
        'POST',
        '/api/users/me/plugins/bgg/disable',
        _refusal(404, code: 'PLUGIN_UNIT_NOT_ENROLLED'),
        status: 404,
      );

      await expectLater(
        remoteWith().switchOff(const PluginUserUnit(), 'bgg'),
        throwsA(_refusedWith(PluginRefusalCode.neverSwitchedOn)),
      );
    });
  });
}
