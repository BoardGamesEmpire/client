import 'dart:convert';

import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart'
    show EventChatRemoteDataSourceImpl;
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:web_network/src/network/register_server_network_web.dart';

/// #1128: the per-origin event chat remote is the web network installer's to
/// register, on the same convention as native's. Without it web has no chat.
void main() {
  late DependencyContainerImpl container;

  setUp(() {
    container = DependencyContainerImpl();
    registerServerNetworkWeb(
      container: container,
      identity: testServerIdentity(),
      originProvider: () => 'https://bge.example.com',
    );
  });

  tearDown(() async {
    await container.dispose();
  });

  EventChatRemoteDataSource remote() =>
      container.get<EventChatRemoteDataSource>();

  group('registerServerNetworkWeb event chat remote (#1128)', () {
    test("registers native's implementation under the interface", () {
      expect(remote(), isA<EventChatRemoteDataSourceImpl>());
      expect(
        container.isRegistered<EventChatRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('resolves as one instance', () {
      expect(remote(), same(remote()));
    });

    test("a chat's refusal reaches the caller over the registered Dio", () {
      container.get<Dio>().httpClientAdapter = CannedAdapter(
        body: jsonEncode({
          'statusCode': 403,
          'error': 'Forbidden',
          'message': 'The chat is off.',
          'code': EventChatRefusedException.off,
        }),
        statusCode: 403,
      );

      return expectLater(
        remote().fetchMessages('ev_1'),
        throwsA(isA<EventChatRefusedException>()),
      );
    });
  });
}
