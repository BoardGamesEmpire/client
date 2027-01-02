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

ServerConfig _config() => ServerConfig(
  id: 'local-1',
  displayName: 'Test BGE Server',
  serverUrl: 'https://bge.example.com',
  connectionState: ConnectionState.active,
  bgeServerId: 'bge-uuid-1',
  cachedIdentity: testServerIdentity().copyWith(serverId: 'bge-uuid-1'),
  lastIdentityFetchedAt: DateTime.utc(2026),
);

/// #1371: the per-server home layout remote is the network installer's to
/// register, for the same reason the collection sharing remote is: it shares
/// the per-server Dio, which carries the base URL and the session its routes
/// require. This suite pins its type, its identity and the Dio it sends on.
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

  group('registerServerNetwork home layout remote (#1371)', () {
    test('registers the interface, not the implementation type, as one '
        'instance', () {
      expect(container.isRegistered<HomeLayoutRemoteDataSource>(), isTrue);
      expect(
        container.get<HomeLayoutRemoteDataSource>(),
        isA<HomeLayoutRemoteDataSourceImpl>(),
      );
      expect(
        container.get<HomeLayoutRemoteDataSource>(),
        same(container.get<HomeLayoutRemoteDataSource>()),
      );
      expect(container.isRegistered<HomeLayoutRemoteDataSourceImpl>(), isFalse);
    });

    test('sends on the shared per-server Dio', () async {
      // The remote keeps its Dio private, so this checks it by what it
      // does: a request reaches the transport of the Dio the container
      // holds. A remote on a Dio of its own would miss it, and with it the
      // session the routes require.
      final server = ScriptedServer()
        ..json('GET', '/api/users/me/home-layout', {
          'layout': null,
          'default': null,
        });
      container.get<Dio>().httpClientAdapter = server;

      expect(
        await container.get<HomeLayoutRemoteDataSource>().fetch(),
        const HomeLayoutRead(),
      );

      expect(server.requests, hasLength(1));
    });
  });
}
