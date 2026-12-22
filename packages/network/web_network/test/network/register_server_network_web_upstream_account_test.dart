import 'dart:convert';

import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart'
    show UpstreamAccountRemoteDataSourceImpl;
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:web_network/src/network/register_server_network_web.dart';

/// #1051: the per-origin upstream account remote is the web network
/// installer's to register, on the same convention as native's and beside the
/// other remotes. It shares the per-origin Dio, which carries the base URL and
/// the browser-owned session cookie.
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

  UpstreamAccountRemoteDataSource remote() =>
      container.get<UpstreamAccountRemoteDataSource>();

  group('registerServerNetworkWeb upstream account remote (#1051)', () {
    test("registers native's implementation under the interface", () {
      expect(
        container.isRegistered<UpstreamAccountRemoteDataSource>(),
        isTrue,
      );
      expect(remote(), isA<UpstreamAccountRemoteDataSourceImpl>());
      expect(
        container.isRegistered<UpstreamAccountRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    test('registers beside the household remote, not instead of it', () {
      expect(container.isRegistered<HouseholdRemoteDataSource>(), isTrue);
    });

    test('a refusal from the API reaches the caller as one, over the '
        'registered Dio', () async {
      // The factory's permissive validateStatus is what lets the remote read
      // the envelope at all.
      container.get<Dio>().httpClientAdapter = CannedAdapter(
        body: jsonEncode({
          'statusCode': 404,
          'message': 'No such account.',
          'error': 'Not Found',
          'code': 'UPSTREAM_ACCOUNT_NOT_FOUND',
        }),
        statusCode: 404,
      );

      await expectLater(
        remote().unlink('steam'),
        throwsA(isA<UpstreamAccountNotFoundException>()),
      );
    });
  });
}
