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

/// #238: the per-server plugin remote is the network installer's to register,
/// beside the DataGateway remote: it shares the per-server Dio, which carries
/// the base URL and the session every `/api/plugins` route requires.
void main() {
  late DependencyContainerImpl container;

  setUp(() {
    // The token interceptor reads the keychain before each request; the
    // plugin's own in-memory store stands in for it, empty, so requests go
    // out with no session.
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

  group('registerServerNetwork plugin remote (#238)', () {
    test('registers the interface, not the implementation type', () {
      expect(container.isRegistered<PluginRemoteDataSource>(), isTrue);
      expect(
        container.get<PluginRemoteDataSource>(),
        isA<PluginRemoteDataSourceImpl>(),
      );
      expect(container.isRegistered<PluginRemoteDataSourceImpl>(), isFalse);
    });

    test('resolves as one instance over the shared per-server Dio', () {
      expect(
        container.get<PluginRemoteDataSource>(),
        same(container.get<PluginRemoteDataSource>()),
      );
      expect(container.get<Dio>().options.baseUrl, 'https://bge.example.com');
    });

    test('registers beside the DataGateway remote, not instead of it', () {
      expect(container.isRegistered<DataGatewayRemoteDataSource>(), isTrue);
    });

    test('sends on the shared per-server Dio', () async {
      // The remote keeps its Dio private, so this checks it by what it does:
      // a request reaches the transport of the Dio the container holds.
      final server = ScriptedServer()
        ..json('POST', '/api/plugins/bgg/enable', {'message': 'Enabled.'});
      container.get<Dio>().httpClientAdapter = server;

      await container.get<PluginRemoteDataSource>().setEnabled(
        'bgg',
        enabled: true,
      );

      expect(
        server.requestsTo('POST', '/api/plugins/bgg/enable'),
        hasLength(1),
      );
    });
  });
  group('registerServerNetwork plugin artifact remote (#236)', () {
    test('registers the interface, not the implementation type', () {
      expect(
        container.get<PluginArtifactRemoteDataSource>(),
        isA<PluginArtifactRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<PluginArtifactRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('sends on the shared per-server Dio', () async {
      final sha256 = 'ab' * 32;
      final server = ScriptedServer()
        ..json('GET', '/api/plugins/artifacts/$sha256', const {}, status: 503);
      container.get<Dio>().httpClientAdapter = server;

      await expectLater(
        container.get<PluginArtifactRemoteDataSource>().fetch(sha256),
        throwsA(isA<PluginTransientException>()),
      );

      expect(server.requests, hasLength(1));
    });
  });

  group('registerServerNetwork plugin unit remote (#1241)', () {
    test('registers the interface, not the implementation type', () {
      expect(
        container.get<PluginUnitRemoteDataSource>(),
        isA<PluginUnitRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<PluginUnitRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('sends on the shared per-server Dio', () async {
      final server = ScriptedServer()
        ..json('PATCH', '/api/plugins/bgg/settings', {'message': 'Saved.'});
      container.get<Dio>().httpClientAdapter = server;

      await container.get<PluginUnitRemoteDataSource>().saveSettings(
        const PluginServerUnit(),
        'bgg',
        const PluginSettingsWrite(config: {}),
      );

      expect(server.requests, hasLength(1));
    });
  });
}
