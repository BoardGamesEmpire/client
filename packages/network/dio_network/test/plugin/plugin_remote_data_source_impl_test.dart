import 'dart:convert';

import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

const _list = '/api/plugins';
const _one = '/api/plugins/bgg';
const _enable = '/api/plugins/bgg/enable';
const _disable = '/api/plugins/bgg/disable';
const _mode = '/api/plugins/bgg/execution-mode';

/// An entry as `GET /api/plugins` sends it, with [overrides] on top.
Map<String, dynamic> _pluginJson([Map<String, dynamic> overrides = const {}]) =>
    {
      'id': 'plugin-1',
      'slug': 'bgg',
      'category': 'DataGateway',
      'scope': 'Server',
      'displayName': 'BoardGameGeek',
      'description': 'Game data from BoardGameGeek',
      'manifestUnreadable': false,
      'version': '1.2.0',
      'enabled': true,
      'executionMode': {
        'effective': 'SeparateProcess',
        'override': null,
        'requested': null,
      },
      'notRunning': <Object>[],
      'uninstalledAt': null,
      'restartRequired': true,
      'restartProcessRoles': ['api', 'coordinator'],
      'installedAt': '2026-12-01T10:00:00.000Z',
      'provenance': {
        'sha256': 'abc123',
        'url': 'https://plugins.example.com/bgg.tgz',
        'registrySlug': null,
      },
      'pendingUpdate': {
        'version': '1.3.0',
        'since': '2026-12-02T10:00:00.000Z',
        'stagingId': 'staging-1',
      },
      'unit': {
        'state': 'needs_configuration',
        'dormancy': 'needs_configuration',
        'consent': {
          'outstanding': <Object>[],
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

void main() {
  late ScriptedServer server;

  /// A remote over a real Dio, permissive about status as the factories are
  /// unless [throwing].
  PluginRemoteDataSource remoteWith({bool throwing = false}) {
    final dio = Dio(
      BaseOptions(validateStatus: throwing ? null : (_) => true),
    )..httpClientAdapter = server;
    return PluginRemoteDataSourceImpl(dio);
  }

  setUp(() => server = ScriptedServer());

  group('fetchPage', () {
    test('parses a row field by field', () async {
      server.json('GET', _list, _pageJson([_pluginJson()]));

      final page = await remoteWith().fetchPage();

      final plugin = page.items.single;
      expect(plugin.id, 'plugin-1');
      expect(plugin.slug, 'bgg');
      expect(plugin.displayName, 'BoardGameGeek');
      expect(plugin.label, 'BoardGameGeek');
      expect(plugin.description, 'Game data from BoardGameGeek');
      expect(plugin.category, PluginCategory.dataGateway);
      expect(plugin.scope, PluginScope.server);
      expect(plugin.version, '1.2.0');
      expect(plugin.enabled, isTrue);
      expect(plugin.manifestUnreadable, isFalse);
      expect(plugin.restartRequired, isTrue);
      expect(plugin.restartProcessRoles, [
        PluginProcessRole.api,
        PluginProcessRole.coordinator,
      ]);
      expect(plugin.installedAt, DateTime.utc(2026, 12, 1, 10));
      expect(plugin.uninstalledAt, isNull);
      expect(plugin.provenance.sha256, 'abc123');
      expect(plugin.provenance.url, 'https://plugins.example.com/bgg.tgz');
      expect(plugin.provenance.registrySlug, isNull);
      expect(plugin.pendingVersion, '1.3.0');
      expect(plugin.state, PluginUnitState.needsConfiguration);
      expect(plugin.needsServerSettings, isTrue);
      expect(plugin.features, isEmpty);
      expect(plugin.effectiveMode, PluginExecutionMode.separateProcess);
      expect(plugin.requestedMode, isNull);
      expect(plugin.overrideMode, isNull);
      expect(plugin.notRunning, isEmpty);
      expect(page.meta.total, 1);
    });

    test('reads how a plugin runs, and why it is not running', () async {
      server.json(
        'GET',
        _list,
        _pageJson([
          _pluginJson({
            'executionMode': {
              'effective': 'InProcess',
              'override': 'InProcess',
              'requested': 'SeparateProcess',
            },
            'notRunning': [
              {
                'processRole': 'coordinator',
                'reason': 'SeparateProcessUnavailable',
                'code': 'PLUGIN_NOT_RUNNING_SEPARATE_PROCESS_UNAVAILABLE',
                'message': 'Run the server on Node.js 25 or later.',
              },
            ],
          }),
        ]),
      );

      final plugin = (await remoteWith().fetchPage()).items.single;

      expect(plugin.effectiveMode, PluginExecutionMode.inProcess);
      expect(plugin.overrideMode, PluginExecutionMode.inProcess);
      expect(plugin.requestedMode, PluginExecutionMode.separateProcess);
      expect(plugin.notRunning, const [
        PluginNotRunning(
          processRole: PluginProcessRole.coordinator,
          code: 'PLUGIN_NOT_RUNNING_SEPARATE_PROCESS_UNAVAILABLE',
          message: 'Run the server on Node.js 25 or later.',
        ),
      ]);
    });

    test('reads a row that says nothing of what is not running', () async {
      final row = _pluginJson()..remove('notRunning');
      server.json('GET', _list, _pageJson([row]));

      final plugin = (await remoteWith().fetchPage()).items.single;

      expect(plugin.notRunning, isEmpty);
    });

    test('reads an uninstalled row with nothing staged', () async {
      server.json(
        'GET',
        _list,
        _pageJson([
          _pluginJson({
            'uninstalledAt': '2026-12-03T10:00:00.000Z',
            'pendingUpdate': null,
            'unit': {
              'state': 'off',
              'dormancy': null,
              'consent': {
                'outstanding': <Object>[],
                'optionalOff': <Object>[],
                'lastActAt': null,
              },
            },
          }),
        ]),
      );

      final plugin = (await remoteWith().fetchPage()).items.single;

      expect(plugin.uninstalledAt, DateTime.utc(2026, 12, 3, 10));
      expect(plugin.pendingVersion, isNull);
      expect(plugin.state, PluginUnitState.off);
      expect(plugin.needsServerSettings, isFalse);
    });

    test('asks for uninstalled plugins only when told to', () async {
      server.json('GET', _list, _pageJson([]));

      await remoteWith().fetchPage();
      await remoteWith().fetchPage(page: 2, includeUninstalled: true);

      final requests = server.requestsTo('GET', _list);
      expect(requests.first.queryParameters, {'page': 1, 'limit': 100});
      expect(requests.last.queryParameters, {
        'page': 2,
        'limit': 100,
        'includeUninstalled': true,
      });
    });

    test('degrades a name it does not know, and keeps the row', () async {
      server.json(
        'GET',
        _list,
        _pageJson([
          _pluginJson({
            'category': 'Hologram',
            'scope': 'Galaxy',
            'restartProcessRoles': ['scheduler'],
            'unit': {
              'state': 'sleeping',
              'dormancy': 'dreaming',
              'consent': {
                'outstanding': [
                  {
                    'slug': 'game:read',
                    'kind': 'forgotten',
                    'required': true,
                    'feature': null,
                    'riskLevel': null,
                    'reason': 'To read games',
                  },
                ],
                'optionalOff': <Object>[],
                'lastActAt': null,
              },
            },
            'executionMode': {
              'effective': 'Remote',
              'override': 'Remote',
              'requested': 'Remote',
            },
            'notRunning': [
              {'processRole': 'scheduler', 'code': 'NEW', 'message': 'Why.'},
            ],
          }),
        ]),
      );

      final plugin = (await remoteWith().fetchPage()).items.single;

      expect(plugin.category, PluginCategory.unknown);
      expect(plugin.scope, PluginScope.unknown);
      expect(plugin.restartProcessRoles, [PluginProcessRole.unknown]);
      expect(plugin.state, PluginUnitState.unknown);
      expect(plugin.standing.dormancy, PluginDormancy.unknown);
      expect(
        plugin.standing.consent.outstanding.single.kind,
        PluginConsentKind.unknown,
      );
      expect(plugin.needsServerSettings, isFalse);
      expect(plugin.effectiveMode, PluginExecutionMode.unknown);
      expect(plugin.overrideMode, PluginExecutionMode.unknown);
      expect(plugin.requestedMode, PluginExecutionMode.unknown);
      expect(plugin.notRunning.single.processRole, PluginProcessRole.unknown);
    });

    test('a plugin whose manifest cannot be read is labelled by its '
        'slug', () async {
      server.json(
        'GET',
        _list,
        _pageJson([
          _pluginJson({
            'displayName': null,
            'description': null,
            'manifestUnreadable': true,
          }),
        ]),
      );

      final plugin = (await remoteWith().fetchPage()).items.single;

      expect(plugin.manifestUnreadable, isTrue);
      expect(plugin.displayName, isNull);
      expect(plugin.label, 'bgg');
    });

    test('refuses a page the server would refuse', () async {
      await expectLater(
        remoteWith().fetchPage(limit: 101),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    test('a 404 means the route is not there, not that a plugin is '
        'gone', () async {
      server.json('GET', _list, _refusal(404), status: 404);

      await expectLater(
        remoteWith().fetchPage(),
        throwsA(isA<PluginTransientException>()),
      );
    });
  });

  group('fetchOne', () {
    test('reads the plugin from its envelope, with its features', () async {
      server.json('GET', _one, {
        'plugin': _pluginJson({
          'features': [
            {
              'name': 'search',
              'displayName': 'Search',
              'description': 'Search for games',
            },
          ],
        }),
      });

      final plugin = await remoteWith().fetchOne('bgg');

      final feature = plugin.features.single;
      expect(feature.name, 'search');
      expect(feature.displayName, 'Search');
      expect(feature.description, 'Search for games');
    });

    test('encodes a slug that holds a slash', () async {
      server.json('GET', '/api/plugins/a%2Fb', {'plugin': _pluginJson()});

      await remoteWith().fetchOne('a/b');

      expect(server.requestsTo('GET', '/api/plugins/a%2Fb'), hasLength(1));
    });

    for (final slug in ['', '.', '..']) {
      test('refuses the slug "$slug"', () async {
        await expectLater(remoteWith().fetchOne(slug), throwsArgumentError);
        expect(server.requests, isEmpty);
      });
    }

    for (final (status, matcher) in [
      (403, isA<PluginForbiddenException>()),
      (404, isA<PluginNotFoundException>()),
      (410, isA<PluginUninstalledException>()),
    ]) {
      for (final throwing in [false, true]) {
        final how = throwing ? 'thrown' : 'returned';
        test('a $status from the API, $how, keeps its own '
            'exception', () async {
          server.json(
            'GET',
            _one,
            _refusal(status, code: 'PLUGIN_SOMETHING'),
            status: status,
          );

          await expectLater(
            remoteWith(throwing: throwing).fetchOne('bgg'),
            throwsA(matcher),
          );
        });
      }
    }

    test("a 403 that is not the API's is transient", () async {
      server.on(
        'GET',
        _one,
        (_) => const ScriptedResponse('<html>Blocked</html>', status: 403),
      );

      await expectLater(
        remoteWith().fetchOne('bgg'),
        throwsA(isA<PluginTransientException>()),
      );
    });

    for (final status in [500, 502, 503]) {
      test('a $status whose code is not listed is transient', () async {
        server.json(
          'GET',
          _one,
          _refusal(status, code: 'PLUGIN_SOMETHING'),
          status: status,
        );

        await expectLater(
          remoteWith().fetchOne('bgg'),
          throwsA(isA<PluginTransientException>()),
        );
      });
    }

    test('a 401 is transient, whatever its code', () async {
      server.json(
        'GET',
        _one,
        _refusal(401, code: 'PLUGIN_SOMETHING'),
        status: 401,
      );

      await expectLater(
        remoteWith().fetchOne('bgg'),
        throwsA(isA<PluginTransientException>()),
      );
    });

    test('a 200 that is not the contract is permanent', () async {
      server.json('GET', _one, {'plugin': 'bgg'});

      await expectLater(
        remoteWith().fetchOne('bgg'),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test('a request that never answers is transient', () async {
      server.drop('GET', _one);

      await expectLater(
        remoteWith().fetchOne('bgg'),
        throwsA(isA<PluginTransientException>()),
      );
    });
  });

  group('a refusal the server codes', () {
    // Longer than the 4 KiB the shared probe reads, as a list of findings
    // can be.
    final long = _refusal(
      409,
      code: 'PLUGIN_SOMETHING_NEW',
      fields: {'findings': List.filled(512, 'x' * 16)},
    );

    for (final throwing in [false, true]) {
      final how = throwing ? 'thrown' : 'returned';

      test('is a refusal when $how, however long', () async {
        expect(jsonEncode(long).length, greaterThan(8 * 1024));
        server.json('POST', _enable, long, status: 409);

        await expectLater(
          remoteWith(throwing: throwing).setEnabled('bgg', enabled: true),
          throwsA(
            isA<PluginRefusedException>()
                .having(
                  (e) => e.refusal.code,
                  'code',
                  PluginRefusalCode.unknown,
                )
                .having((e) => e.statusCode, 'statusCode', 409),
          ),
        );
      });

      test('that says it is retryable is transient when $how', () async {
        server.json('POST', _enable, {
          ...long,
          'retryable': true,
        }, status: 409);

        await expectLater(
          remoteWith(throwing: throwing).setEnabled('bgg', enabled: true),
          throwsA(isA<PluginTransientException>()),
        );
      });
    }

    test('without a code is permanent', () async {
      server.json('POST', _enable, _refusal(400), status: 400);

      await expectLater(
        remoteWith().setEnabled('bgg', enabled: true),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test("that is not the API's envelope is not read", () async {
      server.json('POST', _enable, {'code': 'PLUGIN_SOMETHING'}, status: 409);

      await expectLater(
        remoteWith().setEnabled('bgg', enabled: true),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test('over 1 MiB is not read', () async {
      server.json(
        'POST',
        _enable,
        _refusal(
          409,
          code: 'PLUGIN_SOMETHING',
          fields: {'findings': 'x' * (1024 * 1024)},
        ),
        status: 409,
      );

      await expectLater(
        remoteWith().setEnabled('bgg', enabled: true),
        throwsA(isA<PluginPermanentException>()),
      );
    });
  });

  group('setEnabled', () {
    test('posts to the switch it names, and reads nothing back', () async {
      // The answer is the plugin's database row, not an inventory entry.
      server
        ..json('POST', _enable, {
          'message': 'Enabled.',
          'plugin': <String, Object>{},
        })
        ..json('POST', _disable, {'message': 'Disabled.'});

      await remoteWith().setEnabled('bgg', enabled: true);
      await remoteWith().setEnabled('bgg', enabled: false);

      expect(server.requests.map((r) => '${r.method} ${r.path}'), [
        'POST $_enable',
        'POST $_disable',
      ]);
    });

    test('a slug with a slash is encoded', () async {
      server.json('POST', '/api/plugins/a%2Fb/enable', {'message': 'ok'});

      await remoteWith().setEnabled('a/b', enabled: true);

      expect(
        server.requestsTo('POST', '/api/plugins/a%2Fb/enable'),
        hasLength(1),
      );
    });

    test('a 410 says the plugin was uninstalled', () async {
      server.json(
        'POST',
        _disable,
        _refusal(410, code: 'PLUGIN_LIFECYCLE_TOMBSTONED'),
        status: 410,
      );

      await expectLater(
        remoteWith().setEnabled('bgg', enabled: false),
        throwsA(isA<PluginUninstalledException>()),
      );
    });
  });

  group('setExecutionMode', () {
    for (final (mode, sent) in [
      (PluginExecutionMode.inProcess, 'InProcess'),
      (PluginExecutionMode.separateProcess, 'SeparateProcess'),
      (null, null),
    ]) {
      test('patches the mode as $sent, and reads nothing back', () async {
        // The answer is the plugin's database row, not an inventory entry.
        server.json('PATCH', _mode, {
          'message': 'Updated.',
          'plugin': <String, Object>{},
        });

        await remoteWith().setExecutionMode('bgg', mode);

        // Sent when null too: the server refuses a body without it.
        expect(server.requestsTo('PATCH', _mode).single.data, {'mode': sent});
      });
    }

    test('a slug with a slash is encoded', () async {
      const path = '/api/plugins/a%2Fb/execution-mode';
      server.json('PATCH', path, {'message': 'ok'});

      await remoteWith().setExecutionMode('a/b', null);

      expect(server.requestsTo('PATCH', path), hasLength(1));
    });

    test('refuses a mode this client does not know before sending', () async {
      await expectLater(
        remoteWith().setExecutionMode('bgg', PluginExecutionMode.unknown),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    test('a mode the category cannot run in is a refusal', () async {
      server.json(
        'PATCH',
        _mode,
        _refusal(
          409,
          code: 'PLUGIN_EXECUTION_MODE_UNSUPPORTED',
          fields: {'slug': 'bgg', 'category': 'StorageDriver'},
        ),
        status: 409,
      );

      await expectLater(
        remoteWith().setExecutionMode(
          'bgg',
          PluginExecutionMode.separateProcess,
        ),
        throwsA(
          isA<PluginRefusedException>().having(
            (e) => e.refusal.code,
            'code',
            PluginRefusalCode.executionModeUnsupported,
          ),
        ),
      );
    });

    test('a 410 says the plugin was uninstalled', () async {
      server.json(
        'PATCH',
        _mode,
        _refusal(410, code: 'PLUGIN_LIFECYCLE_TOMBSTONED'),
        status: 410,
      );

      await expectLater(
        remoteWith().setExecutionMode('bgg', null),
        throwsA(isA<PluginUninstalledException>()),
      );
    });
  });
}
