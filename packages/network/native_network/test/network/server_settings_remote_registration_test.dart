import 'package:bge_test_support/domain.dart';
import 'package:di/di.dart';
import 'package:dio_network/dio_network.dart';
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

/// Answers every read with [_identity], and keeps each address asked for.
class _WellKnownClient implements WellKnownClient {
  final List<String> asked = [];

  @override
  Future<ServerIdentity> fetchIdentity(String serverUrl) async {
    asked.add(serverUrl);
    return _identity();
  }
}

/// #807: the server settings and notification remotes are the network
/// installer's to register, beside the staff households remote and for the same
/// reason: they share the per-server Dio, which carries the base URL and the
/// session their routes require.
void main() {
  late DependencyContainerImpl container;

  setUp(() {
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

  group('registerServerNetwork server settings remotes (#807)', () {
    test('registers a SystemSettingsRemoteDataSource, as the interface', () {
      expect(
        container.get<SystemSettingsRemoteDataSource>(),
        isA<SystemSettingsRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<SystemSettingsRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('registers a NotificationRemoteDataSource, as the interface', () {
      expect(
        container.get<NotificationRemoteDataSource>(),
        isA<NotificationRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<NotificationRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('registers beside the other remotes, not instead of them', () {
      expect(container.isRegistered<AdminHouseholdRemoteDataSource>(), isTrue);
      expect(container.isRegistered<DataGatewayRemoteDataSource>(), isTrue);
    });
  });

  group('registerServerNetwork server identity reader (#1575)', () {
    late DependencyContainerImpl scoped;
    late List<_WellKnownClient> built;

    setUp(() {
      built = [];
      scoped = DependencyContainerImpl();
      registerServerNetwork(
        container: scoped,
        config: _config(),
        sessionTombstones: InMemorySessionTombstoneStore(),
        wellKnownClient: () {
          final client = _WellKnownClient();
          built.add(client);
          return client;
        },
      );
    });

    tearDown(() => scoped.dispose());

    test('each read asks this server again, through one client', () async {
      final reader = scoped.get<ServerIdentityReader>();

      expect(await reader.read(), _identity());
      await reader.read();

      expect(built, hasLength(1));
      expect(built.single.asked, [
        'https://bge.example.com',
        'https://bge.example.com',
      ]);
    });

    test('registering it builds no client', () {
      expect(scoped.isRegistered<ServerIdentityReader>(), isTrue);
      scoped.get<ServerIdentityReader>();

      expect(built, isEmpty);
    });

    test('a composition that names no client has a reader too', () {
      expect(container.isRegistered<ServerIdentityReader>(), isTrue);
    });
  });
}
