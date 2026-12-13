import 'package:di/di.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:dio_network/src/realtime/realtime_installer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_socket_io_server.dart';
import '../support/live_topics_support.dart';

const _server = ScopedServer(serverId: 'bge-uuid-1', displayName: 'Server');

/// The live topics (#1127) on the wire: installed as a session installs them,
/// over the real socket.io client, against a small in-process socket.io
/// server. It holds the frames' names and shapes to the server's own.
void main() {
  late FakeSocketIoServer server;
  late DependencyContainerImpl serverScope;
  late UserScopeHost session;

  setUp(() async {
    server = await FakeSocketIoServer.start();
    serverScope = DependencyContainerImpl()
      ..registerSingleton<RealtimeEndpoint>(
        RealtimeEndpoint(server: server.url()),
      );
    session = UserScopeHost(parent: () => serverScope);
    // The installer's own manager factory is socket.io's.
    await session.open(
      (view) => const RealtimeInstaller().install(view, _server, 'user-1'),
    );
  });

  tearDown(() async {
    await session.close();
    await serverScope.dispose();
    await server.close();
  });

  /// Every `subscribe` the server has heard, in order.
  List<({String namespace, String event, Object? data, int arity})>
  subscribes() => [
    for (final connection in server.connections)
      for (final event in connection.events)
        if (event.event == 'subscribe') event,
  ];

  /// The correlation id of a heard `subscribe`.
  String idOf(({String namespace, String event, Object? data, int arity}) e) =>
      (e.data! as Map)['correlationId']! as String;

  /// Follows the live [topic] and waits until the server has heard its
  /// subscribe.
  Future<Heard> followAndSubscribe(String topic, {int subscribed = 1}) async {
    final heard = Heard(session.maybeGet<LiveTopics>()!.follow(topic));
    addTearDown(heard.subscription.cancel);
    await server.until(() => subscribes().length >= subscribed);
    return heard;
  }

  test(
    'a follow subscribes on /live with its topic and a correlation id',
    () async {
      await followAndSubscribe('game:1');

      final heard = subscribes().single;
      expect(heard.namespace, '/live');
      expect(heard.data, {
        'topic': 'game:1',
        'correlationId': matches(
          RegExp(
            '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      });
      expect(server.connects.single.namespace, '/live');
    },
  );

  test(
    'topic:subscribed joins, and a topic frame reaches the follower',
    () async {
      final heard = await followAndSubscribe('game:1');
      server.connections.single
        ..send('/live', 'topic:subscribed', {
          'topic': 'game:1',
          'correlationId': idOf(subscribes().single),
          'state': {'role': 'viewer'},
        })
        ..send('/live', 'game:updated', {
          'topic': 'game:1',
          'data': {'id': 1},
        });
      await heard.until((events) => events.length == 2);

      expect(heard.events, [
        joined({'role': 'viewer'}, resumed: false),
        isA<LiveTopicFrame>()
            .having((e) => e.event, 'event', 'game:updated')
            .having((e) => e.data, 'data', {'id': 1}),
      ]);
    },
  );

  test(
    'the engine connection closing reconnects, and subscribes again with a '
    'new id',
    () async {
      final heard = await followAndSubscribe('game:1');
      final first = idOf(subscribes().single);
      server.connections.single.send('/live', 'topic:subscribed', {
        'topic': 'game:1',
        'correlationId': first,
        'state': null,
      });
      await heard.until((events) => events.isNotEmpty);

      await server.connections.single.close();
      await server.until(() => subscribes().length == 2);

      final second = subscribes().last;
      expect(server.connections, hasLength(2));
      expect(second.data, containsPair('topic', 'game:1'));
      expect(idOf(second), isNot(first));
      expect(heard.events.last, const LiveTopicInterrupted());

      server.connections.last.send('/live', 'topic:subscribed', {
        'topic': 'game:1',
        'correlationId': idOf(second),
        'state': null,
      });
      await heard.until(
        (events) => events.last is LiveTopicJoined,
      );

      expect(heard.events.last, joined(null, resumed: true));
    },
  );

  test('an exception refusing the subscribe loses the topic', () async {
    final heard = await followAndSubscribe('game:1');

    server.connections.single.send('/live', 'exception', {
      'statusCode': 400,
      'error': 'Bad Request',
      'message': 'Invalid topic',
      'code': 'LIVE_TOPIC_INVALID',
      'pattern': 'subscribe',
      'correlationId': idOf(subscribes().single),
    });
    await heard.until((events) => events.isNotEmpty);
    await pumpEventQueue();

    expect(heard.events, [
      const LiveTopicLost(code: 'LIVE_TOPIC_INVALID', statusCode: 400),
    ]);
    expect(heard.done, isTrue);
  });
}
