import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/plugins.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

final String _sha = 'ab' * 32;
const _post = '/api/plugins/artifacts';
final String _one = '$_post/$_sha';
final String _recheck = '$_one/advisory-check';
const _install = '/api/plugins/install';

/// The timeout the production factories set.
const _factoryTimeout = Duration(seconds: 10);

/// What the server answers for a posted plugin artifact, with [overrides] on
/// top.
Map<String, dynamic> _reviewJson([
  Map<String, dynamic> overrides = const {},
]) =>
    // Encoded and decoded, so a test can put a null or another type in it.
    jsonDecode(
      jsonEncode({
        'artifact': {
          'sha256': _sha,
          'slug': 'bgg',
          'version': '1.2.0',
          'compressedBytes': 20480,
          'url': 'https://plugins.example.com/bgg.tgz',
          'registrySlug': null,
          'expiresAt': '2026-12-30T10:00:00.000Z',
        },
        'manifest': {
          'slug': 'bgg',
          'version': '1.2.0',
          'displayName': 'BoardGameGeek',
          'description': 'Game data from BoardGameGeek',
          'category': 'data-gateway',
          'scope': 'server',
          'bgeCompat': '^1.0.0',
          'executionMode': null,
          'outboundDomains': ['boardgamegeek.com'],
          'outboundDomainSettings': <dynamic>[],
          'features': [
            {
              'name': 'search',
              'displayName': 'Search',
              'description': 'Search for games',
            },
          ],
        },
        'executionMode': {
          'effective': 'SeparateProcess',
          'override': null,
          'requested': null,
        },
        'checks': [
          {
            'slug': 'game:create',
            'origin': 'core',
            'required': true,
            'consentScope': 'server',
            'feature': 'search',
            'riskLevel': 'High',
            'reason': {
              'value': 'To add the games it finds',
              'locale': 'en',
              'usedFallback': false,
            },
          },
        ],
        'locale': 'en',
        'criticalSlugsToReenter': ['server:manage'],
        'forbiddenImportsToAccept': ['node:net'],
        'dataGatewayNameConflict': 'BoardGameGeek',
        'analysis': {
          'findings': [
            {
              'file': 'dist/index.js',
              'kind': 'esm-import',
              'specifier': 'node:net',
              'severity': 'forbidden',
              'scanScope': 'default',
            },
            {
              'file': 'dist/odd.js',
              'kind': 'non-literal-import',
              'specifier': null,
              'severity': 'warning',
              'scanScope': 'default',
            },
          ],
          'truncated': true,
          'scannedFileCount': 12,
        },
        'warnings': [
          {
            'code': 'IN_PROCESS_REQUESTED',
            'message': 'The author asks to run in process.',
            'path': 'executionMode',
          },
        ],
        'advisoryCheck': {
          'outcome': 'Checked',
          'code': 'ADVISORIES_FOUND',
          'message': 'npm lists 1 problem.',
          'failure': null,
          'upstreamStatus': null,
          'checkedAt': '2026-12-23T10:00:00.000Z',
          'findings': [
            {
              'advisoryUrl': 'https://github.com/advisories/GHSA-1',
              'packageName': 'lodash',
              'severity': 'high',
              'title': 'Prototype pollution',
              'version': '4.17.0',
            },
          ],
          'packagesToReenter': ['lodash'],
          'skipConfirmationRequired': false,
        },
        'installedPlugin': {'state': 'uninstalled', 'version': '1.0.0'},
        'update': null,
        ...overrides,
      }),
    ) as Map<String, dynamic>;

/// An inventory entry, as the install answers it.
Map<String, dynamic> _pluginJson() => {
  'id': 'plugin-1',
  'slug': 'bgg',
  'category': 'DataGateway',
  'scope': 'Server',
  'displayName': 'BoardGameGeek',
  'description': 'Game data from BoardGameGeek',
  'manifestUnreadable': false,
  'version': '1.2.0',
  'enabled': false,
  'executionMode': {
    'effective': 'SeparateProcess',
    'override': null,
    'requested': null,
  },
  'notRunning': <Object>[],
  'uninstalledAt': null,
  'restartRequired': false,
  'restartProcessRoles': <Object>[],
  'installedAt': '2026-12-23T10:00:00.000Z',
  'provenance': {'sha256': _sha, 'url': null, 'registrySlug': null},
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
  'features': <Object>[],
};

/// Nest's rendering of a coded refusal.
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

/// A picked file whose [read] is called for each [open], and which counts how
/// it was used.
class _FakeArtifact implements PickedPluginArtifact {
  _FakeArtifact(this.read, {required this.length});

  _FakeArtifact.of(List<int> bytes)
    : read = (() => Stream.fromIterable([
        Uint8List.fromList(bytes.sublist(0, bytes.length ~/ 2)),
        Uint8List.fromList(bytes.sublist(bytes.length ~/ 2)),
      ])),
      length = bytes.length;

  final Stream<Uint8List> Function() read;
  int opened = 0;
  int released = 0;

  @override
  String get name => 'bgg-1.2.0.tgz';

  @override
  final int length;

  @override
  Stream<Uint8List> open() {
    opened++;
    return read();
  }

  @override
  Future<void> release() async => released++;
}

/// Reads each request's body to its end, as a transport does, then hands on
/// to [inner].
class _ReadingServer implements HttpClientAdapter {
  _ReadingServer(this.inner);

  final ScriptedServer inner;
  final List<String> bodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = BytesBuilder();
    await requestStream?.forEach(bytes.add);
    bodies.add(latin1.decode(bytes.takeBytes()));
    return inner.fetch(options, null, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

TypeMatcher<PluginRefusedException> _refused(
  PluginRefusalCode code, {
  String? reason,
  List<String> names = const [],
  String? subject,
}) => isA<PluginRefusedException>()
    .having((e) => e.refusal.code, 'code', code)
    .having((e) => e.refusal.reason, 'reason', reason)
    .having((e) => e.refusal.names, 'names', names)
    .having((e) => e.refusal.subject, 'subject', subject);

void main() {
  late ScriptedServer server;
  late _ReadingServer transport;
  late List<RequestOptions> sent;

  /// A remote over a real Dio holding the factories' timeouts, permissive
  /// about status as they are unless [throwing].
  PluginArtifactRemoteDataSource remoteWith({
    bool browser = false,
    bool throwing = false,
  }) {
    final dio =
        Dio(
            BaseOptions(
              validateStatus: throwing ? null : (_) => true,
              connectTimeout: _factoryTimeout,
              receiveTimeout: _factoryTimeout,
            ),
          )
          ..httpClientAdapter = transport
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                sent.add(options);
                handler.next(options);
              },
            ),
          );
    return PluginArtifactRemoteDataSourceImpl(dio, browser: browser);
  }

  setUp(() {
    server = ScriptedServer();
    transport = _ReadingServer(server);
    sent = [];
  });

  group('the review', () {
    test('parses field by field', () async {
      server.json('GET', _one, _reviewJson());

      final review = await remoteWith().fetch(_sha);

      expect(review.sha256, _sha);
      expect(review.slug, 'bgg');
      expect(review.version, '1.2.0');
      expect(review.url, 'https://plugins.example.com/bgg.tgz');
      expect(review.compressedBytes, 20480);
      expect(review.expiresAt, DateTime.utc(2026, 12, 30, 10));
      expect(review.displayName, 'BoardGameGeek');
      expect(review.description, 'Game data from BoardGameGeek');
      expect(review.category, PluginCategory.dataGateway);
      expect(review.scope, PluginScope.server);
      expect(review.outboundDomains, ['boardgamegeek.com']);
      expect(review.features.single.displayName, 'Search');
      expect(review.permissions, const [
        PluginPermissionRequest(
          slug: 'game:create',
          required: true,
          consentScope: PluginConsentScope.server,
          feature: 'search',
          riskLevel: RiskLevel.high,
          reason: 'To add the games it finds',
        ),
      ]);
      expect(review.locale, 'en');
      expect(review.criticalSlugsToReenter, ['server:manage']);
      expect(review.forbiddenImportsToAccept, ['node:net']);
      expect(review.dataGatewayNameConflict, 'BoardGameGeek');
      expect(review.findings, const [
        PluginAnalysisFinding(
          file: 'dist/index.js',
          specifier: 'node:net',
          forbidden: true,
        ),
        PluginAnalysisFinding(file: 'dist/odd.js', forbidden: false),
      ]);
      expect(review.findingsTruncated, isTrue);
      expect(review.warnings, const [
        PluginManifestIssue(
          code: 'IN_PROCESS_REQUESTED',
          path: 'executionMode',
          message: 'The author asks to run in process.',
        ),
      ]);
      expect(
        review.advisoryCheck,
        PluginAdvisoryCheck(
          outcome: PluginAdvisoryOutcome.checked,
          message: 'npm lists 1 problem.',
          checkedAt: DateTime.utc(2026, 12, 23, 10),
          findings: const [
            PluginAdvisoryFinding(
              packageName: 'lodash',
              version: '4.17.0',
              severity: PluginAdvisorySeverity.high,
              title: 'Prototype pollution',
              advisoryUrl: 'https://github.com/advisories/GHSA-1',
            ),
          ],
          packagesToReenter: const ['lodash'],
          skipConfirmationRequired: false,
        ),
      );
      expect(review.installState, PluginInstallState.uninstalled);
      expect(review.installedVersion, '1.0.0');
    });

    test('reads the settings a host comes from', () async {
      final json = _reviewJson();
      (json['manifest'] as Map<String, dynamic>)['outboundDomainSettings'] = [
        {'setting': 'host', 'title': 'Server address'},
        {'setting': 'proxy', 'title': null},
      ];
      server.json('GET', _one, json);

      expect((await remoteWith().fetch(_sha)).outboundDomainSettings, const [
        PluginDomainSetting(setting: 'host', title: 'Server address'),
        PluginDomainSetting(setting: 'proxy'),
      ]);
    });

    test('a review that names no such setting reads none', () async {
      server.json('GET', _one, _reviewJson());

      expect((await remoteWith().fetch(_sha)).outboundDomainSettings, isEmpty);
    });

    test('a permission with no risk level is unknown', () async {
      final json = _reviewJson();
      ((json['checks'] as List).single as Map<String, dynamic>)['riskLevel'] =
          null;
      server.json('GET', _one, json);

      final review = await remoteWith().fetch(_sha);

      expect(review.permissions.single.riskLevel, RiskLevel.unknown);
    });

    test('a name it does not know degrades, and the review stays', () async {
      final json = _reviewJson({
        'installedPlugin': {'state': 'paused', 'version': null},
      });
      final advisory = json['advisoryCheck'] as Map<String, dynamic>;
      advisory['outcome'] = 'Pondering';
      ((advisory['findings'] as List).single
              as Map<String, dynamic>)['severity'] =
          'catastrophic';
      ((json['checks'] as List).single
              as Map<String, dynamic>)['consentScope'] =
          'galaxy';
      server.json('GET', _one, json);

      final review = await remoteWith().fetch(_sha);

      expect(review.advisoryCheck.outcome, PluginAdvisoryOutcome.unknown);
      expect(
        review.advisoryCheck.findings!.single.severity,
        PluginAdvisorySeverity.unknown,
      );
      expect(
        review.permissions.single.consentScope,
        PluginConsentScope.unknown,
      );
      expect(review.installState, PluginInstallState.unknown);
    });

    test('a check that asked nobody has no findings to read', () async {
      final json = _reviewJson();
      (json['advisoryCheck'] as Map<String, dynamic>)['findings'] = null;
      server.json('GET', _one, json);

      expect((await remoteWith().fetch(_sha)).advisoryCheck.findings, isNull);
    });

    test('a 200 that is not the contract is permanent', () async {
      server.json('GET', _one, {'artifact': 'bgg'});

      await expectLater(
        remoteWith().fetch(_sha),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test("a finding that doesn't say how severe it is is permanent, not "
        'allowed', () async {
      final json = _reviewJson();
      final analysis = json['analysis'] as Map<String, dynamic>;
      ((analysis['findings'] as List).first as Map<String, dynamic>).remove(
        'severity',
      );
      server.json('GET', _one, json);

      await expectLater(
        remoteWith().fetch(_sha),
        throwsA(isA<PluginPermanentException>()),
      );
    });

    test('refuses a checksum that is no path segment', () async {
      await expectLater(remoteWith().fetch(''), throwsArgumentError);
      await expectLater(
        remoteWith().recheckAdvisories('..'),
        throwsArgumentError,
      );
      expect(server.requests, isEmpty);
    });

    test('a 404 with no code is transient: the route is not there', () async {
      server.json('GET', _one, _refusal(404), status: 404);

      await expectLater(
        remoteWith().fetch(_sha),
        throwsA(isA<PluginTransientException>()),
      );
    });
  });

  group('post', () {
    test('a link goes as JSON', () async {
      server.json('POST', _post, _reviewJson());

      final review = await remoteWith().post(
        const PluginArtifactLink('https://plugins.example.com/bgg.tgz'),
        sha256: _sha,
      );

      expect(review.slug, 'bgg');
      expect(jsonDecode(transport.bodies.single), {
        'url': 'https://plugins.example.com/bgg.tgz',
        'sha256': _sha,
      });
    });

    for (final browser in [false, true]) {
      final where = browser ? 'in a browser' : 'natively';

      test('a file goes as multipart, its checksum first, $where', () async {
        server.json('POST', _post, _reviewJson());
        final file = _FakeArtifact.of(utf8.encode('plugin bytes'));

        await remoteWith(
          browser: browser,
        ).post(PluginArtifactUpload(file), sha256: _sha);

        final body = transport.bodies.single;
        expect(body, contains('name="sha256"'));
        expect(body, contains('name="file"; filename="bgg-1.2.0.tgz"'));
        expect(body, contains('\r\n\r\nplugin bytes\r\n'));
        expect(
          body.indexOf('name="sha256"'),
          lessThan(body.indexOf('name="file"')),
        );
        expect(file.released, 0);
      });

      test('the same file can be sent again, $where', () async {
        server.json('POST', _post, _reviewJson());
        final remote = remoteWith(browser: browser);
        final file = _FakeArtifact.of(utf8.encode('plugin bytes'));

        await remote.post(PluginArtifactUpload(file), sha256: _sha);
        await remote.post(PluginArtifactUpload(file), sha256: _sha);

        expect(file.opened, 2);
        expect(transport.bodies, hasLength(2));
        expect(
          transport.bodies,
          everyElement(contains('\r\n\r\nplugin bytes\r\n')),
        );
      });

      for (final (what, read) in <(String, Stream<Uint8List> Function())>[
        ('that will not open', () => throw StateError('gone')),
        (
          'that fails partway',
          () async* {
            yield Uint8List(4);
            throw StateError('gone');
          },
        ),
        ('shorter than it was', () => Stream.value(Uint8List(4))),
        ('longer than it was', () => Stream.value(Uint8List(40))),
      ]) {
        test('a file $what is unreadable, not unanswered, $where', () async {
          server.json('POST', _post, _reviewJson());

          await expectLater(
            remoteWith(browser: browser).post(
              PluginArtifactUpload(_FakeArtifact(read, length: 12)),
              sha256: _sha,
            ),
            throwsA(isA<PluginArtifactUnreadableException>()),
          );
        });
      }

      test('a cancel while the file is read stops the read and sends '
          'nothing, $where', () async {
        server.json('POST', _post, _reviewJson());
        final cancelled = Completer<void>();
        final stopped = Completer<void>();
        final source = StreamController<Uint8List>(onCancel: stopped.complete);
        final reading = Completer<void>();
        source.onListen = reading.complete;

        final post = remoteWith(browser: browser).post(
          PluginArtifactUpload(_FakeArtifact(() => source.stream, length: 12)),
          sha256: _sha,
          cancelled: cancelled.future,
        );
        final outcome = expectLater(
          post,
          throwsA(isA<PluginPostCancelledException>()),
        );
        await reading.future;
        source.add(Uint8List(4));
        cancelled.complete();

        await outcome;
        expect(stopped.isCompleted, isTrue, reason: 'the read had stopped');
        expect(server.requests, isEmpty);
      });

      test('a cancel while the server works ends the call, $where', () async {
        final answer = Completer<ScriptedResponse>();
        server.hold('POST', _post, answer.future);
        final cancelled = Completer<void>();

        final post = remoteWith(browser: browser).post(
          PluginArtifactUpload(_FakeArtifact.of(utf8.encode('plugin bytes'))),
          sha256: _sha,
          cancelled: cancelled.future,
        );
        final outcome = expectLater(
          post,
          throwsA(isA<PluginPostCancelledException>()),
        );
        while (server.requests.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        cancelled.complete();

        await outcome;
      });
    }

    test('a cancelled link is cancelled too', () async {
      final answer = Completer<ScriptedResponse>();
      server.hold('POST', _post, answer.future);
      final cancelled = Completer<void>();

      final outcome = expectLater(
        remoteWith().post(
          const PluginArtifactLink('https://plugins.example.com/bgg.tgz'),
          sha256: _sha,
          cancelled: cancelled.future,
        ),
        throwsA(isA<PluginPostCancelledException>()),
      );
      while (server.requests.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      cancelled.complete();

      await outcome;
    });

    test('reports progress', () async {
      server.json('POST', _post, _reviewJson());
      final progress = <(int, int)>[];

      await remoteWith().post(
        PluginArtifactUpload(_FakeArtifact.of(utf8.encode('plugin bytes'))),
        sha256: _sha,
        onSendProgress: (sent, total) => progress.add((sent, total)),
      );

      expect(progress, isNotEmpty);
      expect(progress.last.$1, progress.last.$2);
    });

    test('a dropped connection is transient', () async {
      server.drop('POST', _post);

      await expectLater(
        remoteWith().post(
          PluginArtifactUpload(_FakeArtifact.of(utf8.encode('plugin bytes'))),
          sha256: _sha,
        ),
        throwsA(isA<PluginTransientException>()),
      );
    });
  });

  test('a recheck posts no body and reads the review it answers', () async {
    server.json('POST', _recheck, _reviewJson());

    final review = await remoteWith().recheckAdvisories(_sha);

    expect(review.advisoryCheck.outcome, PluginAdvisoryOutcome.checked);
    expect(server.requestsTo('POST', _recheck).single.data, isNull);
  });

  group('install', () {
    test('sends every confirmation, and reads the plugin', () async {
      server.json('POST', _install, {'plugin': _pluginJson()}, status: 201);

      final plugin = await remoteWith().install(
        PluginInstallRequest(
          sha256: _sha,
          shownRisks: const [
            PluginShownRisk(
              permissionSlug: 'game:create',
              riskLevel: RiskLevel.high,
            ),
            PluginShownRisk(
              permissionSlug: 'server:manage',
              riskLevel: RiskLevel.critical,
            ),
          ],
          locale: 'en',
          confirmCriticalSlugs: const ['server:manage'],
          acknowledgeForbiddenImports: const ['node:net'],
          acknowledgeAdvisoryPackages: const ['lodash'],
          confirmAdvisorySkip: true,
        ),
      );

      expect(plugin.slug, 'bgg');
      expect(plugin.enabled, isFalse);
      expect(server.requestsTo('POST', _install).single.data, {
        'sha256': _sha,
        'shownRisks': [
          {'permissionSlug': 'game:create', 'riskLevel': 'High'},
          {'permissionSlug': 'server:manage', 'riskLevel': 'Critical'},
        ],
        'locale': 'en',
        'confirmCriticalSlugs': ['server:manage'],
        'acknowledgeForbiddenImports': ['node:net'],
        'acknowledgeAdvisoryPackages': ['lodash'],
        'confirmAdvisorySkip': true,
      });
    });

    test('leaves out what nobody confirmed', () async {
      server.json('POST', _install, {'plugin': _pluginJson()}, status: 201);

      await remoteWith().install(
        PluginInstallRequest(sha256: _sha, shownRisks: const [], locale: 'en'),
      );

      expect(server.requestsTo('POST', _install).single.data, {
        'sha256': _sha,
        'shownRisks': <Object>[],
        'locale': 'en',
      });
    });
  });

  group('time limits', () {
    // On native, the receive limit starts once the body is sent. In a browser
    // the adapter caps the whole request at connect plus receive.
    for (final (
          what,
          call,
          browser,
          connect,
          receive,
        )
        in <
          (
            String,
            Future<void> Function(PluginArtifactRemoteDataSource),
            bool,
            Duration,
            Duration,
          )
        >[
          for (final browser in [false, true]) ...[
            (
              'a posted link',
              (r) => r.post(
                const PluginArtifactLink('https://plugins.example.com/a.tgz'),
                sha256: _sha,
              ),
              browser,
              _factoryTimeout,
              const Duration(minutes: 16),
            ),
            (
              'an upload',
              (r) => r.post(
                PluginArtifactUpload(_FakeArtifact.of([1, 2, 3, 4])),
                sha256: _sha,
              ),
              browser,
              _factoryTimeout,
              browser
                  ? const Duration(minutes: 65)
                  : const Duration(minutes: 5),
            ),
            (
              'a recheck',
              (r) => r.recheckAdvisories(_sha),
              browser,
              browser ? const Duration(seconds: 45) : _factoryTimeout,
              const Duration(seconds: 45),
            ),
            (
              'an install',
              (r) => r.install(
                PluginInstallRequest(
                  sha256: _sha,
                  shownRisks: const [],
                  locale: 'en',
                ),
              ),
              browser,
              _factoryTimeout,
              const Duration(minutes: 2),
            ),
            (
              'a read',
              (r) => r.fetch(_sha),
              browser,
              _factoryTimeout,
              _factoryTimeout,
            ),
          ],
        ]) {
      test('$what, ${browser ? 'in a browser' : 'natively'}', () async {
        server
          ..json('POST', _post, _reviewJson())
          ..json('GET', _one, _reviewJson())
          ..json('POST', _recheck, _reviewJson())
          ..json('POST', _install, {'plugin': _pluginJson()}, status: 201);

        await call(remoteWith(browser: browser));

        expect(sent.single.connectTimeout, connect);
        expect(sent.single.receiveTimeout, receive);
      });
    }
  });

  group('refusals', () {
    final rows = <(String, int, Map<String, dynamic>, Matcher)>[
      (
        'PLUGIN_ARTIFACT_CHECKSUM_MISMATCH',
        422,
        {'expectedSha256': _sha, 'actualSha256': 'cd' * 32},
        _refused(
          PluginRefusalCode.checksumMismatch,
          subject: 'cd' * 32,
        ),
      ),
      (
        'PLUGIN_ARTIFACT_CHECKSUM_MISMATCH',
        422,
        {'expectedSha256': _sha, 'actualSha256': null},
        _refused(PluginRefusalCode.checksumMismatch),
      ),
      (
        'PLUGIN_ARCHIVE_REFUSED',
        422,
        {'rule': 'unsafe-path', 'entry': '../etc'},
        _refused(
          PluginRefusalCode.archiveRefused,
          reason: 'unsafe-path',
          subject: '../etc',
        ),
      ),
      (
        'PLUGIN_ARTIFACT_LINK_REFUSED',
        422,
        {'reason': 'blocked-by-policy'},
        _refused(PluginRefusalCode.linkRefused, reason: 'blocked-by-policy'),
      ),
      (
        'PLUGIN_ARTIFACT_DOWNLOAD_FAILED',
        502,
        {'reason': 'upstream-status', 'upstreamStatus': 404},
        _refused(
          PluginRefusalCode.downloadFailed,
          reason: 'upstream-status',
          subject: '404',
        ),
      ),
      (
        'PLUGIN_ARTIFACT_TOO_LARGE',
        413,
        {'limitBytes': 104857600},
        _refused(PluginRefusalCode.tooLarge, subject: '104857600'),
      ),
      (
        'PLUGIN_ARTIFACT_UPLOAD_INVALID',
        400,
        const {},
        _refused(PluginRefusalCode.uploadInvalid),
      ),
      (
        'PLUGIN_ARTIFACT_SOURCE',
        400,
        const {},
        _refused(PluginRefusalCode.sourceInvalid),
      ),
      (
        'PLUGIN_ARTIFACT_NOT_FOUND',
        404,
        const {},
        _refused(PluginRefusalCode.artifactNotFound),
      ),
      (
        'PLUGIN_STATIC_ANALYSIS_UNAVAILABLE',
        503,
        const {},
        _refused(PluginRefusalCode.analysisUnavailable),
      ),
      (
        'PLUGIN_ADVISORY_CONFIRMATION',
        409,
        {
          'problem': 'packages',
          'expectedPackages': ['lodash', 'minimist'],
        },
        _refused(
          PluginRefusalCode.advisoryConfirmation,
          reason: 'packages',
          names: ['lodash', 'minimist'],
        ),
      ),
      (
        'PLUGIN_INSTALL_CRITICAL_CONFIRMATION',
        409,
        {
          'expectedSlugs': ['server:manage'],
        },
        _refused(
          PluginRefusalCode.criticalConfirmation,
          names: ['server:manage'],
        ),
      ),
      (
        'PLUGIN_CONSENT_ACT_STALE',
        409,
        const {},
        _refused(PluginRefusalCode.consentStale),
      ),
      (
        'PLUGIN_CONSENT_ACT_LOCALE',
        422,
        const {},
        _refused(PluginRefusalCode.consentLocale),
      ),
      (
        'PLUGIN_INSTALL_CONFLICT',
        409,
        const {},
        _refused(PluginRefusalCode.installConflict),
      ),
      (
        'PLUGIN_REINSTALL_CONFLICT',
        409,
        const {},
        _refused(PluginRefusalCode.reinstallConflict),
      ),
      (
        'PLUGIN_INSTALL_DATA_GATEWAY_NAME_CONFLICT',
        409,
        {'dataGatewayName': 'BoardGameGeek'},
        _refused(
          PluginRefusalCode.dataGatewayNameConflict,
          subject: 'BoardGameGeek',
        ),
      ),
      (
        'PLUGIN_INSTALL_PERMISSION_COLLISION',
        409,
        {
          'collidingSlugs': ['plugin|bgg|sync'],
        },
        _refused(
          PluginRefusalCode.permissionCollision,
          names: ['plugin|bgg|sync'],
        ),
      ),
      (
        'PLUGIN_INSTALL_UNKNOWN_CORE_PERMISSION',
        422,
        {
          'missingSlugs': ['game:teleport'],
        },
        _refused(
          PluginRefusalCode.unknownCorePermission,
          names: ['game:teleport'],
        ),
      ),
      (
        'PLUGIN_INSTALL_FORBIDDEN_PERMISSION',
        403,
        {'permissionSlug': 'server:manage'},
        _refused(
          PluginRefusalCode.forbiddenPermission,
          subject: 'server:manage',
        ),
      ),
      (
        'PLUGIN_INSTALL_AUTHORITY',
        403,
        const {},
        _refused(PluginRefusalCode.installAuthority),
      ),
    ];

    for (final (code, status, fields, matcher) in rows) {
      for (final throwing in [false, true]) {
        test('$code $fields is one, ${throwing ? 'thrown' : 'returned'}', () {
          server.json(
            'GET',
            _one,
            _refusal(status, code: code, fields: fields),
            status: status,
          );

          return expectLater(
            remoteWith(throwing: throwing).fetch(_sha),
            throwsA(matcher),
          );
        });
      }
    }

    test('PLUGIN_INSTALL_MANIFEST lists what is wrong', () async {
      server.json(
        'POST',
        _post,
        _refusal(
          422,
          code: 'PLUGIN_INSTALL_MANIFEST',
          fields: {
            'issues': [
              {
                'code': 'EXECUTION_MODE_UNSUPPORTED',
                'path': 'executionMode',
                'message': 'It cannot run that way yet.',
              },
              'odd',
            ],
          },
        ),
        status: 422,
      );

      await expectLater(
        remoteWith().post(
          const PluginArtifactLink('https://plugins.example.com/a.tgz'),
          sha256: _sha,
        ),
        throwsA(
          _refused(PluginRefusalCode.manifestInvalid).having(
            (e) => e.refusal.issues,
            'issues',
            const [
              PluginManifestIssue(
                code: 'EXECUTION_MODE_UNSUPPORTED',
                path: 'executionMode',
                message: 'It cannot run that way yet.',
              ),
            ],
          ),
        ),
      );
    });

    test('PLUGIN_INSTALL_STATIC_ANALYSIS gives its names, however many '
        'findings it lists', () async {
      final body = _refusal(
        409,
        code: 'PLUGIN_INSTALL_STATIC_ANALYSIS',
        fields: {
          'unacknowledgedSpecifiers': ['node:net'],
          'findings': [
            for (var i = 0; i < 200; i++)
              {
                'file': 'dist/file-$i.js',
                'kind': 'esm-import',
                'specifier': 'node:net',
                'severity': 'forbidden',
                'scanScope': 'default',
              },
          ],
        },
      );
      expect(jsonEncode(body).length, greaterThan(8 * 1024));
      server.json('POST', _install, body, status: 409);

      await expectLater(
        remoteWith().install(
          PluginInstallRequest(
            sha256: _sha,
            shownRisks: const [],
            locale: 'en',
          ),
        ),
        throwsA(
          _refused(PluginRefusalCode.staticAnalysis, names: ['node:net']),
        ),
      );
    });

    for (final status in [502, 503, 504]) {
      for (final throwing in [false, true]) {
        test('a bare $status is transient, '
            '${throwing ? 'thrown' : 'returned'}', () async {
          server.on(
            'GET',
            _one,
            (_) => ScriptedResponse('<html>Bad gateway</html>', status: status),
          );

          await expectLater(
            remoteWith(throwing: throwing).fetch(_sha),
            throwsA(isA<PluginTransientException>()),
          );
        });
      }
    }
  });
}
