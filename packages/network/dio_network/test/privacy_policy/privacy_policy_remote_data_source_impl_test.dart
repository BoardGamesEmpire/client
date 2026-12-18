import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// `GET /api/privacy-policy`'s answer.
String _body({
  String language = 'de',
  String source = 'operator',
  List<String> availableLanguages = const ['de', 'en'],
}) => jsonEncode({
  'privacyPolicy': {
    'language': language,
    'markdown': '# Datenschutz',
    'updatedAt': '2026-11-18T00:00:00.000Z',
    'source': source,
    'availableLanguages': availableLanguages,
  },
});

/// Nest's rendering of an `HttpException` carrying a message.
String _envelope(int status, String error, String message) =>
    jsonEncode({'statusCode': status, 'message': message, 'error': error});

/// One request as the transport received it.
typedef _Sent = ({
  String method,
  String path,
  Map<String, dynamic> query,
  Map<String, dynamic> headers,
});

/// Answers every request with one canned response, and records what it was
/// sent.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body, this.status);

  final String body;
  final int status;
  final List<_Sent> sent = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add((
      method: options.method,
      path: options.path,
      query: options.queryParameters,
      headers: options.headers,
    ));
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _RecordingAdapter adapter;

  /// A data source over a real Dio, permissive about status like the
  /// production factories.
  PrivacyPolicyRemoteDataSource answering(String body, {int status = 200}) {
    adapter = _RecordingAdapter(body, status);
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    return PrivacyPolicyRemoteDataSourceImpl(dio);
  }

  group('privacy policy (#593)', () {
    test('reads the policy from the endpoint', () async {
      final remote = answering(_body());

      final policy = await remote.fetchPrivacyPolicy(
        endpoint: '/api/privacy-policy',
      );

      final sent = adapter.sent.single;
      expect(sent.method, 'GET');
      expect(sent.path, '/api/privacy-policy');
      expect(sent.query, isEmpty);
      expect(policy.language, 'de');
      expect(policy.markdown, '# Datenschutz');
      expect(policy.updatedAt, DateTime.utc(2026, 11, 18));
      expect(policy.source, PrivacyPolicySource.operator);
      expect(policy.availableLanguages, ['de', 'en']);
    });

    test('sends lang only when given', () async {
      final remote = answering(_body());

      await remote.fetchPrivacyPolicy(
        endpoint: '/api/privacy-policy',
        lang: 'de',
      );

      expect(adapter.sent.single.query, {'lang': 'de'});
    });

    test('sends Accept-Language when given', () async {
      final remote = answering(_body());

      await remote.fetchPrivacyPolicy(
        endpoint: '/api/privacy-policy',
        acceptLanguage: 'de-AT',
      );

      expect(adapter.sent.single.headers['Accept-Language'], 'de-AT');
    });

    test('sends no Accept-Language when none is given', () async {
      final remote = answering(_body());

      await remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy');

      expect(adapter.sent.single.headers.containsKey('Accept-Language'), false);
    });

    test('rejects an endpoint that is not root-relative', () async {
      final remote = answering(_body());

      for (final endpoint in [
        'https://elsewhere.test/p',
        '//elsewhere.test/p',
        'api/p',
        '',
      ]) {
        await expectLater(
          remote.fetchPrivacyPolicy(endpoint: endpoint),
          throwsArgumentError,
          reason: endpoint,
        );
      }
      expect(adapter.sent, isEmpty);
    });

    test('rejects a lang over 35 characters', () async {
      final remote = answering(_body());

      await expectLater(
        remote.fetchPrivacyPolicy(
          endpoint: '/api/privacy-policy',
          lang: 'a' * 36,
        ),
        throwsArgumentError,
      );
      expect(adapter.sent, isEmpty);

      await remote.fetchPrivacyPolicy(
        endpoint: '/api/privacy-policy',
        lang: 'a' * 35,
      );
      expect(adapter.sent, hasLength(1));
    });

    test('a 503 is transient', () async {
      final remote = answering(
        _envelope(503, 'Service Unavailable', 'down'),
        status: 503,
      );

      await expectLater(
        remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy'),
        throwsA(isA<PrivacyPolicyRemoteTransientException>()),
      );
    });

    test('an enveloped 404 is transient: the route is not deployed', () async {
      final remote = answering(
        _envelope(404, 'Not Found', 'Cannot GET'),
        status: 404,
      );

      await expectLater(
        remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy'),
        throwsA(isA<PrivacyPolicyRemoteTransientException>()),
      );
    });

    test('an enveloped 400 is permanent', () async {
      final remote = answering(
        _envelope(400, 'Bad Request', 'lang too long'),
        status: 400,
      );

      await expectLater(
        remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy'),
        throwsA(isA<PrivacyPolicyRemotePermanentException>()),
      );
    });

    test('a 2xx body without privacyPolicy is permanent', () async {
      final remote = answering(jsonEncode({'other': 1}));

      await expectLater(
        remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy'),
        throwsA(isA<PrivacyPolicyRemotePermanentException>()),
      );
    });

    test('a 2xx body that is not a policy is permanent', () async {
      final remote = answering(
        jsonEncode({
          'privacyPolicy': {'language': 'en'},
        }),
      );

      await expectLater(
        remote.fetchPrivacyPolicy(endpoint: '/api/privacy-policy'),
        throwsA(isA<PrivacyPolicyRemotePermanentException>()),
      );
    });
  });
}
