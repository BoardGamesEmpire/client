import 'package:bge_test_support/domain.dart';
import 'package:di/di.dart';
import 'package:dio_network/dio_network.dart';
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

/// #1128: the per-server event chat remote is the network installer's to
/// register, sharing the per-server Dio.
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

  group('registerServerNetwork event chat remote (#1128)', () {
    test('registers the interface, not the implementation type', () {
      expect(
        container.get<EventChatRemoteDataSource>(),
        isA<EventChatRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<EventChatRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('resolves as one instance', () {
      expect(
        container.get<EventChatRemoteDataSource>(),
        same(container.get<EventChatRemoteDataSource>()),
      );
    });
  });
}
