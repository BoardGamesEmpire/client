import 'dart:convert';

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

/// #1332: the per-server settings remote is the network installer's to
/// register, sharing the per-server Dio, which carries the base URL and the
/// session `/api/users/me/settings` requires.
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

  group('registerServerNetwork settings remote (#1332)', () {
    test('registers the interface, not the implementation type', () {
      expect(container.isRegistered<UserSettingsRemoteDataSource>(), isTrue);
      expect(
        container.get<UserSettingsRemoteDataSource>(),
        isA<UserSettingsRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<UserSettingsRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('resolves as one instance over the shared per-server Dio', () async {
      final remote = container.get<UserSettingsRemoteDataSource>();
      expect(container.get<UserSettingsRemoteDataSource>(), same(remote));
      expect(container.get<Dio>().options.baseUrl, 'https://bge.example.com');

      // The canned answer arrives only if the remote sends through the Dio
      // the container holds.
      container.get<Dio>().httpClientAdapter = CannedAdapter(
        body: jsonEncode({
          'settings': {
            'shareTyping': true,
            'showCollectionToFriends': false,
            'allowFriendRequests': true,
            'allowHouseholdInvitesFrom': 'Public',
            'allowEventInvitesFrom': 'Public',
          },
          'limits': {
            'householdInviteePolicy': 'Public',
            'eventInviteePolicy': 'Public',
          },
        }),
        statusCode: 200,
      );

      final settings = await remote.fetch();

      expect(settings.showCollectionToFriends, isFalse);
    });
  });
}
