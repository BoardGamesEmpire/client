import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:di/di.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart'
    show PrivacyPolicyRemoteDataSourceImpl;
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:web_network/src/auth/session_channel.dart';
import 'package:web_network/src/network/register_server_network_web.dart';

import '../support/fake_session_channel.dart';

/// #593: the policy is readable signed out, so its remote sits on the origin
/// Dio. The server scope's session remotes sit behind a gate that sends
/// nothing, and the policy remote among them would fail every signed-out read.
void main() {
  late DependencyContainerImpl container;

  void register({required bool withBindings}) => registerServerNetworkWeb(
    container: container,
    identity: testServerIdentity(),
    originProvider: () => 'https://bge.example.com',
    sessionBindings: withBindings
        ? WebSessionBindings(
            openChannel: FakeSessionChannel.new,
            attention: () => const Stream<void>.empty(),
          )
        : null,
  );

  setUp(() {
    container = DependencyContainerImpl();
  });

  tearDown(() async => container.dispose());

  group('registerServerNetworkWeb privacy policy remote (#593)', () {
    test('registers the interface, not the implementation type', () {
      register(withBindings: false);

      expect(
        container.get<PrivacyPolicyRemoteDataSource>(),
        isA<PrivacyPolicyRemoteDataSourceImpl>(),
      );
      expect(
        container.isRegistered<PrivacyPolicyRemoteDataSourceImpl>(),
        isFalse,
      );
    });

    for (final withBindings in [true, false]) {
      test('sends its request on the origin Dio, '
          '${withBindings ? 'with' : 'without'} session bindings', () async {
        register(withBindings: withBindings);
        final server = ScriptedServer()
          ..json('GET', '/api/privacy-policy', {
            'privacyPolicy': {
              'language': 'en',
              'markdown': '# Privacy',
              'updatedAt': '2026-11-18T00:00:00.000Z',
              'source': 'standard',
              'availableLanguages': ['en'],
            },
          });
        container.get<Dio>().httpClientAdapter = server;

        final policy = await container
            .get<PrivacyPolicyRemoteDataSource>()
            .fetchPrivacyPolicy(endpoint: '/api/privacy-policy');

        // The session remotes' gate would have refused the request before it
        // reached the adapter.
        expect(server.requestsTo('GET', '/api/privacy-policy'), hasLength(1));
        expect(policy.markdown, '# Privacy');
      });
    }
  });
}
