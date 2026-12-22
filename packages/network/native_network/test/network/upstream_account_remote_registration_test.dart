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

/// #1051: the per-server upstream account remote is the network installer's to
/// register, beside the API key remote and for the same reason: it shares the
/// per-server Dio, which carries the base URL and the session every
/// `/api/users/me/upstream-accounts` route requires.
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

  group('registerServerNetwork upstream account remote (#1051)', () {
    test('registers the interface, not the implementation type', () {
      expect(
        container.isRegistered<UpstreamAccountRemoteDataSource>(),
        isTrue,
      );
      expect(
        container.get<UpstreamAccountRemoteDataSource>(),
        isA<UpstreamAccountRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<UpstreamAccountRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('resolves as one instance over the shared per-server Dio', () {
      expect(
        container.get<UpstreamAccountRemoteDataSource>(),
        same(container.get<UpstreamAccountRemoteDataSource>()),
      );
      expect(container.get<Dio>().options.baseUrl, 'https://bge.example.com');
    });

    test('registers beside the household remote, not instead of it', () {
      expect(container.isRegistered<HouseholdRemoteDataSource>(), isTrue);
    });

    test('sends on the shared per-server Dio', () async {
      // The remote keeps its Dio private, so this checks it by what it does:
      // a request reaches the transport of the Dio the container holds.
      final server = ScriptedServer()
        ..json('DELETE', '/api/users/me/upstream-accounts/steam', {
          'message': 'Unlinked.',
        });
      container.get<Dio>().httpClientAdapter = server;

      await container.get<UpstreamAccountRemoteDataSource>().unlink('steam');

      expect(
        server.requestsTo('DELETE', '/api/users/me/upstream-accounts/steam'),
        hasLength(1),
      );
    });
  });
}
