import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:native_network/native_network.dart';
import 'package:network_interface/network_interface.dart';

import '../support/in_memory_session_tombstone_store.dart';

ServerIdentity _identity() =>
    testServerIdentity().copyWith(serverId: 'bge-uuid-1');

ServerConfig _config() => ServerConfig(
  id: 'local-1',
  displayName: 'Test BGE Server',
  serverUrl: 'https://bge.example.com',
  connectionState: ConnectionState.active,
  bgeServerId: 'bge-uuid-1',
  cachedIdentity: _identity(),
  lastIdentityFetchedAt: DateTime.utc(2026),
);

/// #593: the per-server privacy policy remote is the network installer's to
/// register, beside the language remote and for the same reason: it shares the
/// per-server Dio, which carries the base URL. The route needs no session, and
/// the Dio sends none while signed out.
void main() {
  late DependencyContainerImpl container;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    container = DependencyContainerImpl();
    registerServerNetwork(
      container: container,
      config: _config(),
      sessionTombstones: InMemorySessionTombstoneStore(),
    );
  });

  tearDown(() async {
    await container.dispose();
  });

  group('registerServerNetwork privacy policy remote (#593)', () {
    test('registers the interface, not the implementation type', () {
      expect(container.isRegistered<PrivacyPolicyRemoteDataSource>(), isTrue);
      expect(
        container.get<PrivacyPolicyRemoteDataSource>(),
        isA<PrivacyPolicyRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<PrivacyPolicyRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('resolves as one instance', () {
      expect(
        container.get<PrivacyPolicyRemoteDataSource>(),
        same(container.get<PrivacyPolicyRemoteDataSource>()),
      );
    });

    test('sends on the shared per-server Dio, with no session', () async {
      final server = ScriptedServer()
        ..json('GET', '/api/privacy-policy', {
          'privacyPolicy': {
            'language': 'en',
            'markdown': '# Privacy',
            'updatedAt': '2026-11-18T00:00:00.000Z',
            'source': 'standard',
            'availableLanguages': ['en'],
          },
        });
      container.get<Dio>().httpClientAdapter = server;

      final policy = await container
          .get<PrivacyPolicyRemoteDataSource>()
          .fetchPrivacyPolicy(endpoint: '/api/privacy-policy');

      final sent = server.requestsTo('GET', '/api/privacy-policy');
      expect(sent, hasLength(1));
      expect(sent.single.authorization, isNull);
      expect(policy.source, PrivacyPolicySource.standard);
    });
  });
}
