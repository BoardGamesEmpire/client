import 'package:bge_test_support/session.dart';
import 'package:di/di.dart';
import 'package:dio_network/src/games/game_search_channel_impl.dart';
import 'package:dio_network/src/games/session_confirmed_game_search.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:dio_network/src/realtime/realtime_installer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_socket_manager.dart';
import '../support/live_topics_support.dart';

const _server = ScopedServer(serverId: 'bge-uuid-1', displayName: 'Server');

/// Counts the rejected sessions reported to it (#484).
class _FakeSessionRejectionSignal implements SessionRejectionSignal {
  int reports = 0;

  @override
  Future<void> report() async {
    reports += 1;
  }
}

/// #473: the session's socket connection is the user scope's, built from the
/// server scope's endpoint. Run through the real user-scope view, whose
/// lookups fall through to the server scope, as sign-in runs it.
void main() {
  late DependencyContainerImpl serverScope;
  late UserScopeHost session;
  late FakeSocketManagerFactory factory;

  setUp(() {
    serverScope = DependencyContainerImpl();
    session = UserScopeHost(parent: () => serverScope);
    factory = FakeSocketManagerFactory();
  });

  tearDown(() async {
    await session.close();
    await serverScope.dispose();
  });

  Future<void> signIn({String userId = 'user-1'}) => session.open(
    (view) => RealtimeInstaller(
      managerFactory: factory.call,
    ).install(view, _server, userId),
  );

  test('registers a connection when the server has an endpoint', () async {
    final endpoint = RealtimeEndpoint(server: Uri.parse('https://h.test'));
    serverScope.registerSingleton<RealtimeEndpoint>(endpoint);

    await signIn();

    final connection = session.maybeGet<RealtimeConnection>();
    expect(connection, isA<RealtimeConnectionImpl>());
    expect(
      serverScope.isRegistered<RealtimeConnection>(),
      isFalse,
      reason: 'the session owns it, not the server',
    );
    expect(factory.managers, isEmpty, reason: 'the first lease connects');

    connection!.lease('games/search');

    expect(factory.managers.single.endpoint, same(endpoint));
  });

  test('registers a games search source beside the connection', () async {
    serverScope.registerSingleton<RealtimeEndpoint>(
      RealtimeEndpoint(server: Uri.parse('https://h.test')),
    );

    await signIn();

    final source = session.maybeGet<GameSearchStreamSource>();
    expect(source, isA<GameSearchStreamSourceImpl>());
    expect(
      serverScope.isRegistered<GameSearchStreamSource>(),
      isFalse,
      reason: "the session's, as its connection is",
    );
    expect(factory.managers, isEmpty, reason: 'opening a channel connects');

    final channel = source!.open();
    // A lease on the session's connection shares the channel's socket.
    session.maybeGet<RealtimeConnection>()!.lease('games/search');

    final socket = factory.managers.single.sockets.single;
    expect(socket.namespace, '/games/search');

    await channel.close();

    expect(socket.disposed, isFalse, reason: 'the other lease still holds it');
  });

  test(
    'passes the registered SessionRejectionSignal to the search source',
    () async {
      // The server scope holds the signal; the source is the session's, and
      // finds it through the user-scope view (#484).
      final signal = _FakeSessionRejectionSignal();
      serverScope
        ..registerSingleton<RealtimeEndpoint>(
          RealtimeEndpoint(server: Uri.parse('https://h.test')),
        )
        ..registerSingleton<SessionRejectionSignal>(signal);
      await signIn();
      final channel = session.maybeGet<GameSearchStreamSource>()!.open();
      addTearDown(channel.close);
      final errors = <Object>[];
      channel.search('catan').listen(null, onError: errors.add);
      final socket = factory.managers.single.sockets.single..accept();
      await pumpEventQueue();

      socket.hear('auth:error', {
        'statusCode': 401,
        'error': 'Unauthorized',
        'message': 'Your session is invalid',
        'pattern': 'search:start',
      });
      await pumpEventQueue();

      expect(signal.reports, 1);
      expect(errors.single, isA<GamesRemoteTransientException>());
    },
  );

  // #666: on web every tab shares one session cookie, and the server scope
  // holds a guard that says whose it is.
  group('where the server has a session guard', () {
    /// A server scope with an endpoint, the guard, and [signal] when given.
    void serverWith(
      SessionIdentityGuard guard, {
      SessionRejectionSignal? signal,
    }) {
      serverScope
        ..registerSingleton<RealtimeEndpoint>(
          RealtimeEndpoint(server: Uri.parse('https://h.test')),
        )
        ..registerSingleton<SessionIdentityGuard>(guard);
      if (signal != null) {
        serverScope.registerSingleton<SessionRejectionSignal>(signal);
      }
    }

    test('the search source asks it, for the user who signed in', () async {
      final guard = ScriptedSessionGuard([SessionConfirmation.confirmed]);
      serverWith(guard);

      await signIn();

      final source = session.maybeGet<GameSearchStreamSource>();
      expect(source, isA<SessionConfirmedGameSearchSource>());
      expect(guard.asked, isEmpty, reason: 'signing in asks nothing');
      expect(factory.managers, isEmpty, reason: 'opening a channel connects');

      final channel = source!.open();
      addTearDown(channel.close);
      final socket = factory.managers.single.sockets.single..accept();
      channel.search('catan').listen(null);
      await pumpEventQueue();

      expect(guard.asked, ['user-1']);
      expect(socket.sent.single.event, 'search:start');
    });

    test('a search the guard refuses sends nothing', () async {
      serverWith(ScriptedSessionGuard([SessionConfirmation.notThisUser]));
      await signIn();
      final channel = session.maybeGet<GameSearchStreamSource>()!.open();
      addTearDown(channel.close);
      final socket = factory.managers.single.sockets.single..accept();
      final errors = <Object>[];

      channel.search('catan').listen(null, onError: errors.add);
      await pumpEventQueue();

      expect(errors.single, isA<GamesRemoteTransientException>());
      expect(socket.sent, isEmpty);
    });

    test('the next user signing in is asked about as themself', () async {
      final guard = ScriptedSessionGuard([SessionConfirmation.confirmed]);
      serverWith(guard);
      await signIn();
      await session.close();
      await signIn(userId: 'user-2');

      final channel = session.maybeGet<GameSearchStreamSource>()!.open();
      addTearDown(channel.close);
      channel.search('catan').listen(null);
      await pumpEventQueue();

      expect(guard.asked, ['user-2']);
    });

    test(
      'a refused session still reaches the SessionRejectionSignal',
      () async {
        final signal = _FakeSessionRejectionSignal();
        serverWith(
          ScriptedSessionGuard([SessionConfirmation.confirmed]),
          signal: signal,
        );
        await signIn();
        final channel = session.maybeGet<GameSearchStreamSource>()!.open();
        addTearDown(channel.close);
        final errors = <Object>[];
        final socket = factory.managers.single.sockets.single..accept();
        channel.search('catan').listen(null, onError: errors.add);
        await pumpEventQueue();

        socket.hear('auth:error', {
          'statusCode': 401,
          'error': 'Unauthorized',
          'message': 'Your session is invalid',
          'pattern': 'search:start',
        });
        await pumpEventQueue();

        expect(signal.reports, 1);
        expect(
          errors.single,
          isA<GamesRemoteTransientException>().having(
            (e) => e.statusCode,
            'statusCode',
            401,
          ),
        );
      },
    );
  });

  test('the session ending closes its connection', () async {
    serverScope.registerSingleton<RealtimeEndpoint>(
      RealtimeEndpoint(server: Uri.parse('https://h.test')),
    );
    await signIn();
    final connection = session.maybeGet<RealtimeConnection>()!
      ..lease('games/search');

    await session.close();

    expect(factory.managers.single.closed, isTrue);
    expect(() => connection.lease('games/search'), throwsStateError);
  });

  // #1127: the live topics are the session's too, over the same connection.
  group('live topics', () {
    void serverWithEndpoint() =>
        serverScope.registerSingleton<RealtimeEndpoint>(
          RealtimeEndpoint(server: Uri.parse('https://h.test')),
        );

    /// The id of the one `subscribe` [socket] has sent.
    Object? subscribedId(FakeNamespaceSocket socket) =>
        (socket.sent.single.data! as Map)['correlationId'];

    test('registers LiveTopics beside the connection', () async {
      serverWithEndpoint();

      await signIn();

      final topics = session.maybeGet<LiveTopics>();
      expect(topics, isNotNull);
      expect(
        serverScope.isRegistered<LiveTopics>(),
        isFalse,
        reason: "the session's, as its connection is",
      );
      expect(
        factory.managers,
        isEmpty,
        reason: 'nothing connects until a follow',
      );

      final heard = Heard(topics!.follow('game:1'));
      addTearDown(heard.subscription.cancel);
      await pumpEventQueue();

      final socket = factory.managers.single.sockets.single;
      expect(socket.namespace, '/live');
      // A lease of the connection's own shares the socket.
      session.maybeGet<RealtimeConnection>()!.lease('live');
      expect(factory.managers, hasLength(1), reason: 'one manager for both');
      expect(factory.managers.single.sockets, hasLength(1));
    });

    test('no endpoint, no LiveTopics', () async {
      await signIn();

      expect(session.scopeHasRegistration<LiveTopics>(), isFalse);
      expect(session.maybeGet<LiveTopics>(), isNull);
    });

    test(
      'tearing the scope down ends the followers, and nothing escapes',
      () async {
        serverWithEndpoint();
        await signIn();
        final topics = session.maybeGet<LiveTopics>()!;
        final heard = Heard(topics.follow('game:1'));
        await pumpEventQueue();
        final manager = factory.managers.single;
        final socket = manager.sockets.single..accept();
        await pumpEventQueue();

        // A StateError from a lease let go of on a closed connection would
        // escape here, and fail the test.
        await session.close();
        await pumpEventQueue();

        expect(heard.done, isTrue);
        expect(heard.events, isEmpty);
        expect(socket.disposed, isTrue);
        expect(manager.closed, isTrue);
        expect(() => topics.follow('game:2'), throwsStateError);
      },
    );

    test(
      "LiveTopics reports auth:error to the server scope's "
      'SessionRejectionSignal',
      () async {
        final signal = _FakeSessionRejectionSignal();
        serverWithEndpoint();
        serverScope.registerSingleton<SessionRejectionSignal>(signal);
        await signIn();
        final heard = Heard(session.maybeGet<LiveTopics>()!.follow('game:1'));
        addTearDown(heard.subscription.cancel);
        final socket = factory.managers.single.sockets.single..accept();
        await pumpEventQueue();

        socket.hear('auth:error', {
          'statusCode': 401,
          'error': 'Unauthorized',
          'message': 'Your session is invalid',
          'pattern': 'subscribe',
        });
        await pumpEventQueue();

        expect(signal.reports, 1);
        expect(heard.events.last, const LiveTopicInterrupted(statusCode: 401));
      },
    );

    test(
      "with a SessionIdentityGuard, LiveTopics asks it for the scope's user",
      () async {
        final guard = ScriptedSessionGuard([SessionConfirmation.confirmed]);
        serverWithEndpoint();
        serverScope.registerSingleton<SessionIdentityGuard>(guard);
        await signIn();
        expect(guard.asked, isEmpty, reason: 'signing in asks nothing');
        final heard = Heard(session.maybeGet<LiveTopics>()!.follow('game:1'));
        addTearDown(heard.subscription.cancel);
        final socket = factory.managers.single.sockets.single..accept();
        await pumpEventQueue();

        expect(guard.asked, ['user-1']);
        expect(socket.sent, [
          subscribe('game:1', subscribedId(socket)! as String),
        ]);
      },
    );

    test('without a guard, it subscribes without asking', () async {
      serverWithEndpoint();
      await signIn();
      final heard = Heard(session.maybeGet<LiveTopics>()!.follow('game:1'));
      addTearDown(heard.subscription.cancel);
      final socket = factory.managers.single.sockets.single..accept();
      await pumpEventQueue();

      expect(socket.sent.single.event, 'subscribe');
    });
  });

  test('registers nothing without one', () async {
    await signIn();

    expect(session.scopeHasRegistration<RealtimeConnection>(), isFalse);
    expect(session.scopeHasRegistration<GameSearchStreamSource>(), isFalse);
    expect(factory.managers, isEmpty);
  });
}
