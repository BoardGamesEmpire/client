import 'dart:async';

import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:logging/logging.dart';
import 'package:models/domain.dart';
import 'package:native_network/native_network.dart';
import 'package:observability/observability.dart';

import '../support/in_memory_session_tombstone_store.dart';

final String _sessionEndpoint = testServerIdentity().sessionEndpoint;

/// #1517: what a server's own requests log is never in another server's
/// report, whenever they were sent. The per-server Dio, its interceptors, the
/// repository and the token storage are real; the keychain and the socket are
/// not.
void main() {
  const mine = BreadcrumbSession(serverId: 'bge-uuid-1');
  const other = BreadcrumbSession(serverId: 'bge-uuid-2', userId: 'b');
  const failed = 'HTTP server error response';
  const refused = 'Stored session rejected; clearing session material';

  late DependencyContainerImpl container;
  late ScriptedServer server;
  late BreadcrumbBuffer buffer;
  late Level previousLevel;

  void sessionIs(BreadcrumbSession? session) =>
      BreadcrumbOrigin.sessionSource = () => session;

  List<String> trail(List<Breadcrumb> crumbs) => [
    for (final crumb in crumbs) crumb.message,
  ];

  /// The crumbs that name the first server's address.
  Iterable<Breadcrumb> naming(List<Breadcrumb> crumbs) => crumbs.where(
    (crumb) => '${crumb.sanitizedContext}'.contains(testServerUrl),
  );

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    previousLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    sessionIs(mine);
    buffer = BreadcrumbBuffer()..attach();
    server = ScriptedServer();
    container = DependencyContainerImpl();
    registerServerNetwork(
      container: container,
      config: ServerConfig(
        id: 'local-1',
        displayName: 'Test BGE Server',
        serverUrl: testServerUrl,
        connectionState: ConnectionState.active,
        bgeServerId: mine.serverId,
        cachedIdentity: testServerIdentity().copyWith(serverId: mine.serverId),
        lastIdentityFetchedAt: DateTime.utc(2026),
      ),
      sessionTombstones: InMemorySessionTombstoneStore(),
    );
    container.get<Dio>().httpClientAdapter = server;
    await container.get<TokenStorageService>().store(
      token: 'tok-A',
      expiresAt: null,
      persistedAt: DateTime.utc(2026),
    );
  });

  tearDown(() async {
    BreadcrumbOrigin.sessionSource = null;
    Logger.root.level = previousLevel;
    await buffer.detach();
    await container.dispose();
  });

  test("a request sent in its own server's session is in its report", () async {
    server.json('GET', '/api/x', null, status: 500);

    await container.get<Dio>().get<String>('/api/x');

    expect(trail(buffer.snapshotFor(mine)), contains(failed));
  });

  test(
    'a request sent once another server is active is in no report',
    () async {
      server.json('GET', '/api/x', null, status: 500);
      sessionIs(other);

      await container.get<Dio>().get<String>('/api/x');

      expect(trail(buffer.snapshot()), contains(failed));
      expect(naming(buffer.snapshotFor(other)), isEmpty);
      expect(naming(buffer.snapshotFor(mine)), isEmpty);
    },
  );

  test('nor is a session read whose server changes as the stored session '
      'loads', () async {
    server.json('GET', _sessionEndpoint, null, status: 500);

    final read = container.get<AuthRepository>().getSession();
    sessionIs(other);
    await expectLater(read, throwsA(isA<AuthException>()));

    expect(trail(buffer.snapshot()), contains(failed));
    expect(naming(buffer.snapshotFor(other)), isEmpty);
  });

  // A line logged with no server active is in every report, so the server's id
  // alone can't keep this one out. The session the read started in does.
  test('nor one whose server is left with none active meanwhile', () async {
    server.json('GET', _sessionEndpoint, null, status: 500);

    final read = container.get<AuthRepository>().getSession();
    sessionIs(null);
    await expectLater(read, throwsA(isA<AuthException>()));

    expect(trail(buffer.snapshot()), contains(failed));
    expect(naming(buffer.snapshotFor(other)), isEmpty);
  });

  test('nor the session read a sign-in makes once another server is '
      'active', () async {
    final granted = Completer<ScriptedResponse>();
    server
      ..hold('POST', '/sign-in/email', granted.future)
      ..json('GET', _sessionEndpoint, null, status: 401);

    final signIn = container.get<AuthRepository>().signIn(
      email: 'a@b.com',
      password: 'pass',
    );
    await pumpEventQueue();
    sessionIs(other);
    granted.complete(
      ScriptedResponse.json({
        'token': 'tok-B',
        'user': {
          'id': 'user-1',
          'name': 'testuser',
          'email': 'test@example.com',
          'emailVerified': true,
          'createdAt': '2024-01-01T00:00:00.000Z',
          'updatedAt': '2024-01-01T00:00:00.000Z',
        },
      }),
    );
    await expectLater(signIn, throwsA(isA<AuthException>()));

    expect(trail(buffer.snapshot()), contains(refused));
    expect(naming(buffer.snapshotFor(other)), isEmpty);
  });
}
