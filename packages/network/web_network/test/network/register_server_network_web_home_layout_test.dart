import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart'
    show HomeLayoutRemoteDataSourceImpl;
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:web_network/src/network/register_server_network_web.dart';

/// #1371: the per-origin home layout remote is the web network installer's to
/// register, on the same convention as native's. It shares the per-origin Dio,
/// which carries the base URL and the browser-owned session cookie.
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

  HomeLayoutRemoteDataSource remote() =>
      container.get<HomeLayoutRemoteDataSource>();

  group('registerServerNetworkWeb home layout remote (#1371)', () {
    test("registers native's implementation under the interface", () {
      expect(container.isRegistered<HomeLayoutRemoteDataSource>(), isTrue);
      expect(remote(), isA<HomeLayoutRemoteDataSourceImpl>());
      expect(container.isRegistered<HomeLayoutRemoteDataSourceImpl>(), isFalse);
    });

    test('a layout changed elsewhere reaches the caller as one, over the '
        'registered Dio', () async {
      // The factory's permissive validateStatus is what lets the remote read
      // the body at all.
      container.get<Dio>().httpClientAdapter = ScriptedServer()
        ..json('DELETE', '/api/users/me/home-layout', {
          'statusCode': 409,
          'message': 'translated',
          'error': 'Conflict',
          'code': 'HOME_LAYOUT_CHANGED',
          'current': {
            'entries': [
              {'id': 'core.stats', 'hidden': false},
            ],
            'updatedAt': '2027-01-02T09:30:00.000Z',
            'version': 7,
          },
        }, status: 409);

      await expectLater(
        remote().remove(baseVersion: 3),
        throwsA(
          isA<HomeLayoutChangedException>().having(
            (changed) => changed.current,
            'current',
            VersionedHomeLayout(
              layout: HomeLayout(const [HomeLayoutEntry('core.stats')]),
              version: 7,
            ),
          ),
        ),
      );
    });
  });
}
