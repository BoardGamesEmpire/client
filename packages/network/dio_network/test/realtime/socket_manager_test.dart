import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:dio_network/src/realtime/socket_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/fake_socket_io_server.dart';

/// How long a wire test waits on a connect before failing, rather than
/// hanging.
const _wire = Duration(seconds: 10);

/// #473: the socket.io adapter, through its options and then on the wire,
/// against a small in-process socket.io server and the real client.
void main() {
  group('socketIoOptions', () {
    Map<String, dynamic> optionsFor(String server) =>
        socketIoOptions(RealtimeEndpoint(server: Uri.parse(server)));

    test("socket path follows the server URL's path", () {
      expect(optionsFor('https://h.test/bge/')['path'], '/bge/socket.io');
      expect(optionsFor('https://h.test/bge')['path'], '/bge/socket.io');
      expect(optionsFor('https://h.test')['path'], '/socket.io');
      expect(optionsFor('https://h.test/')['path'], '/socket.io');
    });

    test(
      'WebSocket alone, connecting on the first lease, and reconnecting',
      () {
        final options = optionsFor('https://h.test');

        expect(options['transports'], ['websocket']);
        expect(options['autoConnect'], isFalse);
        // socket.io reconnects unless told `reconnection: false`.
        expect(options['reconnection'], isNot(false));
      },
    );
  });

  group('on the wire', () {
    late FakeSocketIoServer server;
    final connections = <RealtimeConnection>[];

    setUp(() async {
      server = await FakeSocketIoServer.start(path: '/bge/socket.io/');
    });

    tearDown(() async {
      for (final connection in connections) {
        await connection.close();
      }
      connections.clear();
      await server.close();
    });

    /// A connection over the real socket.io adapter, to the server under
    /// `/bge`.
    RealtimeConnection connectionTo({Future<String?> Function()? token}) {
      final connection = RealtimeConnectionImpl(
        endpoint: RealtimeEndpoint(server: server.url('/bge'), token: token),
      );
      connections.add(connection);
      return connection;
    }

    test(
      'a server under a path prefix is reached at its socket.io path, on the '
      'namespace',
      () async {
        final lease = connectionTo(
          token: () async => 't1',
        ).lease('games/search');

        await lease.ready(timeout: _wire);

        expect(server.missed, isEmpty);
        final connect = server.connects.single;
        expect(connect.namespace, '/games/search');
        expect(connect.auth, {'token': 't1'});
      },
    );

    // The app keeps every record but socket.io's packet records, which it
    // drops by their loggers' names (`ShellObservability.keeps`). This holds
    // those names to what socket.io logs the token from.
    test(
      'the token is logged only below INFO by socket.io, from its own '
      'loggers',
      () async {
        const token = 'sentinel-session-token';
        final previous = Logger.root.level;
        Logger.root.level = Level.ALL;
        addTearDown(() => Logger.root.level = previous);
        final records = <LogRecord>[];
        final listening = Logger.root.onRecord.listen(records.add);
        addTearDown(listening.cancel);

        await connectionTo(
          token: () async => token,
        ).lease('games/search').ready(timeout: _wire);

        expect(server.connects.single.auth, {'token': token});
        final withToken = [
          for (final record in records)
            if (record.message.contains(token)) record,
        ];
        expect(
          withToken,
          isNotEmpty,
          reason:
              'socket.io logs its packets; if it no longer does, the '
              "app's filter can go",
        );
        for (final record in withToken) {
          expect(record.loggerName, startsWith('socket_io'));
          expect(record.level < Level.INFO, isTrue, reason: record.message);
        }
      },
    );

    test('a reconnect sends the token as it is then', () async {
      var token = 't1';
      final lease = connectionTo(token: () async => token)
          .lease('games/search');
      await lease.ready(timeout: _wire);
      final dropped = lease.frames.firstWhere(
        (frame) => frame.event == RealtimeLease.disconnectEvent,
      );

      token = 't2';
      await server.connections.single.close();
      await dropped.timeout(_wire);
      await server.until(() => server.connects.length == 2);

      expect(server.connects.map((c) => c.auth), [
        {'token': 't1'},
        {'token': 't2'},
      ]);
      expect(server.connections, hasLength(2));
      await lease.ready(timeout: _wire);
    });

    test("a refused handshake's status reaches ready", () async {
      server.refusal = (_) => {
        'message': 'Your session is invalid',
        'data': {
          'statusCode': 401,
          'error': 'Unauthorized',
          'message': 'Your session is invalid',
        },
      };
      // An expired session: the native endpoint's token is null.
      final lease = connectionTo(token: () async => null).lease('games/search');

      await expectLater(
        lease.ready(timeout: _wire),
        throwsA(
          isA<RealtimeUnavailableException>().having(
            (e) => e.statusCode,
            'statusCode',
            401,
          ),
        ),
      );
      expect(server.connects.single.auth, isEmpty, reason: 'no token sent');
    });

    test(
      'a refused namespace connects again when its lease next asks',
      () async {
        // socket.io destroys a socket the server refused, and never retries
        // it: the next ready connects the same socket again.
        server.refusal = (_) => {
          'message': 'Internal server error',
          'data': {'statusCode': 500},
        };
        var token = 't1';
        final lease = connectionTo(token: () async => token)
            .lease('games/search');
        await expectLater(
          lease.ready(timeout: _wire),
          throwsA(isA<RealtimeUnavailableException>()),
        );

        server.refusal = (_) => null;
        token = 't2';
        await lease.ready(timeout: _wire);

        expect(server.connects.map((c) => c.auth), [
          {'token': 't1'},
          {'token': 't2'},
        ]);
        final heard = lease.frames.first;
        server.connections.last.send(
          '/games/search',
          'search:done',
          {'correlationId': 'c1'},
        );
        expect((await heard.timeout(_wire)).event, 'search:done');
      },
    );

    test(
      'reconnect() opens a new connection, with a new handshake for every '
      'namespace on it',
      () async {
        var token = 't1';
        final connection = connectionTo(token: () async => token);
        final live = connection.lease('live');
        final search = connection.lease('games/search');
        await live.ready(timeout: _wire);
        await search.ready(timeout: _wire);

        token = 't2';
        await live.reconnect(timeout: _wire);
        await server.until(() => server.connects.length == 4);
        await search.ready(timeout: _wire);

        expect(server.connections, hasLength(2));
        expect(
          {for (final c in server.connects.skip(2)) c.namespace: c.auth},
          {
            '/live': {'token': 't2'},
            '/games/search': {'token': 't2'},
          },
        );
        expect(
          server.connects.skip(2).map((c) => c.connection).toSet(),
          {server.connections.last},
        );
        final heard = live.frames.first;
        server.connections.last.send('/live', 'game:updated', {'n': 1});
        expect((await heard.timeout(_wire)).data, {'n': 1});
      },
    );

    test(
      "reconnect() calls off socket.io's own reconnect, so one connection "
      'comes of it',
      () async {
        final lease = connectionTo().lease('live');
        await lease.ready(timeout: _wire);
        final dropped = lease.frames.firstWhere(
          (frame) => frame.event == RealtimeLease.disconnectEvent,
        );
        await server.connections.single.close();
        await dropped.timeout(_wire);

        await lease.reconnect(timeout: _wire);
        // Past the longest first delay of socket.io's own backoff, 1.5 s.
        await Future<void>.delayed(const Duration(milliseconds: 1700));

        expect(server.connections, hasLength(2));
        expect(server.connects, hasLength(2));
        expect(lease.connected, isTrue);
      },
    );

    test('reconnect() connects a namespace the server refused', () async {
      server.refusal = (_) => {
        'message': 'Internal server error',
        'data': {'statusCode': 500},
      };
      final lease = connectionTo().lease('live');
      await expectLater(
        lease.ready(timeout: _wire),
        throwsA(isA<RealtimeUnavailableException>()),
      );

      server.refusal = (_) => null;
      await lease.reconnect(timeout: _wire);

      expect(server.connections, hasLength(2));
      expect(server.connects, hasLength(2));
    });

    test(
      'a connection reconnect() opened comes back by itself when it drops',
      () async {
        final lease = connectionTo().lease('live');
        await lease.ready(timeout: _wire);
        await lease.reconnect(timeout: _wire);

        await server.connections.last.close();
        await server.until(() => server.connects.length == 3);

        expect(server.connections, hasLength(3));
      },
    );

    test('with no token, the handshake carries no auth', () async {
      final lease = connectionTo().lease('games/search');

      await lease.ready(timeout: _wire);

      expect(server.connects.single.auth, isNull);
    });

    test(
      'frames carry server events, and the server disconnecting the '
      'namespace ends it',
      () async {
        final lease = connectionTo().lease('games/search');
        await lease.ready(timeout: _wire);
        final heard = lease.frames.take(2).toList();

        server.connections.single
          ..send('/games/search', 'search:result', {'correlationId': 'c1'})
          ..disconnect('/games/search');
        final frames = await heard.timeout(_wire);

        expect(frames.first.event, 'search:result');
        expect(frames.first.data, {'correlationId': 'c1'});
        expect(frames.last.event, RealtimeLease.disconnectEvent);
        // socket.io does not retry a namespace the server disconnected, so
        // the lease's next ready connects it again.
        expect(server.connects, hasLength(1));
        await lease.ready(timeout: _wire);
        expect(server.connects, hasLength(2));
      },
    );

    test(
      'the server ending the socket, as after auth:error, lets no error '
      'escape',
      () async {
        final warnings = <LogRecord>[];
        final previous = Logger.root.level;
        Logger.root.level = Level.ALL;
        addTearDown(() => Logger.root.level = previous);
        final listening = Logger('bge.network.realtime').onRecord
            .where((record) => record.level == Level.WARNING)
            .listen(warnings.add);
        addTearDown(listening.cancel);
        final lease = connectionTo().lease('live');
        await lease.ready(timeout: _wire);
        final dropped = lease.frames.firstWhere(
          (frame) => frame.event == RealtimeLease.disconnectEvent,
        );

        // The backend's `refuseSocket`: `auth:error`, then
        // `client.disconnect(true)`, which disconnects the namespace and
        // closes the engine connection under it.
        final connection = server.connections.single
          ..send('/live', 'auth:error', {'statusCode': 401})
          ..disconnect('/live');
        await connection.close();
        await dropped.timeout(_wire);
        // Whatever socket.io leaves running on the close gets its turn.
        await Future<void>.delayed(const Duration(milliseconds: 200));

        // socket_io_client 3.1.6 fails its transport's close here. Logged,
        // with its type, and not thrown into this test's zone.
        expect(
          [
            for (final record in warnings)
              if (record.object case ContextLogMessage(:final context))
                context['type'],
          ],
          contains('WebSocketConnectionClosed'),
        );
      },
    );

    test('an error that escapes is logged without what it carries', () async {
      const payload = 'sentinel-payload';
      final warnings = <LogRecord>[];
      final listening = Logger('bge.network.realtime').onRecord
          .where((record) => record.level == Level.WARNING)
          .listen(warnings.add);
      addTearDown(listening.cancel);
      final manager = socketIoManager(
        RealtimeEndpoint(server: server.url('/bge')),
      );
      addTearDown(manager.close);

      // Thrown where socket.io calls back, as from its own parser. Its text
      // names the value it was given.
      manager.socket('/live')
        ..onConnect(() => throw ArgumentError.value(payload, 'frame'))
        ..connect();
      await server.until(() => server.connects.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final logged = warnings.single;
      expect(
        (logged.object! as ContextLogMessage).context,
        {'type': 'ArgumentError'},
      );
      expect('${logged.message} ${logged.error}', isNot(contains(payload)));
    });

    test(
      'a frame carries its payload alone, with or without the offset the '
      "server's connection-state recovery appends",
      () async {
        final lease = connectionTo().lease('games/search');
        await lease.ready(timeout: _wire);
        final heard = lease.frames.take(4).toList();
        const offset = '1794869781894-0';

        server.connections.single
          ..send('/games/search', 'search:result', {'correlationId': 'c1'})
          ..send(
            '/games/search',
            'exception',
            {'statusCode': 403, 'correlationId': 'c1'},
            extra: [offset],
          )
          ..send(
            '/games/search',
            'auth:error',
            {'statusCode': 401},
            extra: [offset, 'more'],
          )
          // A payload that is itself a list is still the frame's whole data
          // when an offset follows it.
          ..send('/games/search', 'listed', ['a', 'b'], extra: [offset]);
        final frames = await heard.timeout(_wire);

        expect(frames.map((f) => f.event), [
          'search:result',
          'exception',
          'auth:error',
          'listed',
        ]);
        expect(frames[0].data, {'correlationId': 'c1'});
        expect(frames[1].data, {'statusCode': 403, 'correlationId': 'c1'});
        expect(frames[2].data, {'statusCode': 401});
        expect(frames[3].data, ['a', 'b']);
      },
    );

    test('an event with no payload is heard with none', () async {
      final lease = connectionTo().lease('games/search');
      await lease.ready(timeout: _wire);
      final heard = lease.frames.first;

      server.connections.single.sendBare('/games/search', 'search:done');

      expect(
        await heard.timeout(_wire),
        (event: 'search:done', data: null),
      );
    });

    test(
      'a lease sends on its namespace, and its release disconnects it',
      () async {
        final lease = connectionTo().lease('games/search');
        await lease.ready(timeout: _wire);
        final engine = server.connections.single;

        lease
          ..emit('search:cancel', {'correlationId': 'c1'})
          // socket.io would spread a list into several arguments.
          ..emit('search:start', ['a', 'b']);
        await server.until(() => engine.events.length == 2);
        await lease.release();
        await server.until(() => engine.disconnected.isNotEmpty);

        expect(engine.events.map((e) => e.namespace), [
          '/games/search',
          '/games/search',
        ]);
        expect(engine.events.first.event, 'search:cancel');
        expect(engine.events.first.data, {'correlationId': 'c1'});
        expect(engine.events.last.data, ['a', 'b']);
        expect(engine.events.map((e) => e.arity), [1, 1]);
        expect(engine.disconnected, ['/games/search']);
      },
    );

    test('a null payload is sent as the one argument', () async {
      final lease = connectionTo().lease('games/search');
      await lease.ready(timeout: _wire);
      final engine = server.connections.single;

      // socket.io would send a bare null as no argument at all.
      lease.emit('search:done', null);
      await server.until(() => engine.events.isNotEmpty);

      expect(engine.events.single.event, 'search:done');
      expect(engine.events.single.arity, 1);
      expect(engine.events.single.data, isNull);
    });

    test(
      'a namespace leased again on a live connection connects again',
      () async {
        // socket.io hands a namespace's old socket back, with the auth hook
        // it was built with: with a token to send, a stale one never would.
        final connection = connectionTo(token: () async => 't1');
        final search = connection.lease('games/search');
        final imports = connection.lease('games/import');
        await search.ready(timeout: _wire);
        await imports.ready(timeout: _wire);

        await search.release();
        await server.until(
          () => server.connections.single.disconnected.isNotEmpty,
        );
        final again = connection.lease('games/search');

        await again.ready(timeout: _wire);
        expect(
          server.connections,
          hasLength(1),
          reason: 'games/import kept the connection up',
        );
        expect(
          server.connects
              .where((c) => c.namespace == '/games/search')
              .map((c) => c.auth),
          [
            {'token': 't1'},
            {'token': 't1'},
          ],
        );
      },
    );

    test(
      'two connections to one server keep a socket each, never one shared '
      "through socket.io's io() cache",
      () async {
        final alice = connectionTo(
          token: () async => 'alice',
        ).lease('games/search');
        final bob = connectionTo(token: () async => 'bob')
            .lease('games/import');

        await alice.ready(timeout: _wire);
        await bob.ready(timeout: _wire);

        expect(server.connections, hasLength(2));
        expect(
          {for (final c in server.connects) c.namespace: c.auth},
          {
            '/games/search': {'token': 'alice'},
            '/games/import': {'token': 'bob'},
          },
        );
        expect(
          server.connects.map((c) => c.connection).toSet(),
          hasLength(2),
        );
      },
    );
  });
}
