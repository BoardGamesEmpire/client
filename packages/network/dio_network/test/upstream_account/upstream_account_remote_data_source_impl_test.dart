import 'dart:convert';

import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

const _list = '/api/users/me/upstream-accounts';
const _link = '/api/users/me/upstream-accounts/boardgamegeek';

/// Longer than the server's username limit leaves room for, and easy to find in
/// a message that should not hold it.
const _secretName = 'SecretFan';

/// The timeout the production factories set.
const _factoryTimeout = Duration(seconds: 10);

Map<String, dynamic> _accountJson({
  String upstream = 'boardgamegeek',
  String externalId = 'BGFan',
}) => {
  'upstream': upstream,
  'externalId': externalId,
  'displayName': externalId,
  'profileUrl': 'https://boardgamegeek.com/user/$externalId',
  'verified': false,
  'linkedAt': '2026-11-19T10:00:00.000Z',
};

Map<String, dynamic> _listJson() => {
  'upstreamAccounts': [_accountJson()],
  'linkableUpstreams': ['boardgamegeek'],
  'privacyPolicy': {
    'url': '/api/privacy-policy',
    'language': 'de',
    'updatedAt': '2026-11-18T00:00:00.000Z',
  },
};

Map<String, dynamic> _linkedJson() => {
  'message': 'Linked.',
  'upstreamAccount': _accountJson(),
};

/// Nest's rendering of a coded refusal, `{ statusCode, error, message, code,
/// ...fields }`.
Map<String, dynamic> _coded(
  int status,
  String? code, [
  Map<String, dynamic> fields = const {},
]) => {
  'statusCode': status,
  'error': 'Some Error',
  'message': 'The server says no.',
  'code': ?code,
  ...fields,
};

void main() {
  late ScriptedServer server;
  late List<RequestOptions> sent;

  /// A remote over a real Dio holding the factories' timeouts, permissive
  /// about status as they are unless [throwing].
  UpstreamAccountRemoteDataSource remoteWith({
    bool browser = false,
    bool throwing = false,
  }) {
    final dio =
        Dio(
            BaseOptions(
              validateStatus: throwing ? null : (_) => true,
              connectTimeout: _factoryTimeout,
              receiveTimeout: _factoryTimeout,
            ),
          )
          ..httpClientAdapter = server
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                sent.add(options);
                handler.next(options);
              },
            ),
          );
    return UpstreamAccountRemoteDataSourceImpl(dio, browser: browser);
  }

  setUp(() {
    server = ScriptedServer();
    sent = [];
  });

  test('fetch sends Accept-Language and parses the answer', () async {
    server.json('GET', _list, _listJson());

    final accounts = await remoteWith().fetch(acceptLanguage: 'de-DE');

    final request = server.requestsTo('GET', _list).single;
    expect(request.headers['Accept-Language'], 'de-DE');
    expect(accounts.upstreamAccounts.single.name, 'BGFan');
    expect(accounts.linkableUpstreams, ['boardgamegeek']);
    expect(accounts.privacyPolicy.endpointOrNull, '/api/privacy-policy');
    expect(accounts.privacyPolicy.language, 'de');
    expect(accounts.privacyPolicy.updatedAt, DateTime.utc(2026, 11, 18));
  });

  test('fetch sends no Accept-Language without a locale', () async {
    server.json('GET', _list, _listJson());

    await remoteWith().fetch();

    final request = server.requestsTo('GET', _list).single;
    expect(request.headers.containsKey('Accept-Language'), isFalse);
  });

  test('link sends only the trimmed username', () async {
    server.json('POST', _link, _linkedJson(), status: 201);

    final account = await remoteWith().linkBoardGameGeek('  BGFan ');

    expect(server.requestsTo('POST', _link).single.data, {'username': 'BGFan'});
    expect(account.externalId, 'BGFan');
    expect(account.upstream, UpstreamKeys.boardGameGeek);
  });

  test('link waits 60 seconds', () async {
    server.json('POST', _link, _linkedJson(), status: 201);

    await remoteWith().linkBoardGameGeek('BGFan');
    await remoteWith(browser: true).linkBoardGameGeek('BGFan');

    const wait = Duration(seconds: 60);
    expect(sent.first.receiveTimeout, wait);
    expect(sent.first.connectTimeout, _factoryTimeout);
    expect(sent.last.receiveTimeout, wait);
    expect(sent.last.connectTimeout, wait);
  });

  group('rejects a username the server would refuse', () {
    for (final (label, username) in [
      ('only spaces', '   '),
      ('65 characters', '$_secretName${'a' * 56}'),
      ('a NUL', '$_secretName\u{0}x'),
    ]) {
      test(label, () async {
        await expectLater(
          remoteWith().linkBoardGameGeek(username),
          throwsA(
            isA<ArgumentError>()
                .having((e) => e.name, 'name', 'username')
                .having((e) => e.invalidValue, 'invalidValue', isNull)
                .having(
                  (e) => '$e',
                  'toString',
                  isNot(contains(_secretName)),
                ),
          ),
        );
        expect(server.requests, isEmpty);
      });
    }

    test('but 64 emoji are 64 characters to the server', () async {
      server.json('POST', _link, _linkedJson(), status: 201);

      await remoteWith().linkBoardGameGeek('\u{1F3B2}' * 64);

      expect(server.requestsTo('POST', _link).single.data, {
        'username': '\u{1F3B2}' * 64,
      });
    });
  });

  group('each coded refusal has its type', () {
    for (final (status, code, matcher) in [
      (
        404,
        'UPSTREAM_ACCOUNT_UNKNOWN_USERNAME',
        isA<UpstreamAccountUnknownUsernameException>(),
      ),
      (
        409,
        'UPSTREAM_NOT_LINKABLE',
        isA<UpstreamAccountNotLinkableException>(),
      ),
      (
        409,
        'UPSTREAM_ACCOUNT_ALREADY_LINKED',
        isA<UpstreamAccountAlreadyLinkedException>(),
      ),
      (
        403,
        'UPSTREAM_LINK_SESSION_REQUIRED',
        isA<UpstreamAccountForbiddenException>(),
      ),
    ]) {
      for (final throwing in [false, true]) {
        final how = throwing ? 'thrown' : 'returned';
        test('$status $code, $how', () async {
          server.json('POST', _link, _coded(status, code), status: status);

          await expectLater(
            remoteWith(throwing: throwing).linkBoardGameGeek('BGFan'),
            throwsA(
              allOf(
                matcher,
                isA<UpstreamAccountRemoteException>().having(
                  (e) => e.statusCode,
                  'statusCode',
                  status,
                ),
              ),
            ),
          );
        });
      }
    }

    for (final throwing in [false, true]) {
      final how = throwing ? 'thrown' : 'returned';

      test('503 UPSTREAM_THROTTLED, $how', () async {
        server.json(
          'POST',
          _link,
          _coded(503, 'UPSTREAM_THROTTLED', {'retryAfterMs': 30000}),
          status: 503,
        );

        await expectLater(
          remoteWith(throwing: throwing).linkBoardGameGeek('BGFan'),
          throwsA(
            isA<UpstreamAccountThrottledException>()
                .having(
                  (e) => e.retryAfter,
                  'retryAfter',
                  const Duration(seconds: 30),
                )
                .having((e) => e.statusCode, 'statusCode', 503),
          ),
        );
      });

      test('503 UPSTREAM_UNREACHABLE, $how', () async {
        server.json(
          'POST',
          _link,
          _coded(503, 'UPSTREAM_UNREACHABLE'),
          status: 503,
        );

        await expectLater(
          remoteWith(throwing: throwing).linkBoardGameGeek('BGFan'),
          throwsA(
            isA<UpstreamAccountUnreachableException>().having(
              (e) => e.statusCode,
              'statusCode',
              503,
            ),
          ),
        );
      });
    }

    test('404 UPSTREAM_ACCOUNT_NOT_FOUND, on an unlink', () async {
      server.json(
        'DELETE',
        '$_list/steam',
        _coded(404, 'UPSTREAM_ACCOUNT_NOT_FOUND'),
        status: 404,
      );

      await expectLater(
        remoteWith().unlink('steam'),
        throwsA(isA<UpstreamAccountNotFoundException>()),
      );
    });
  });

  group('retryAfterMs is milliseconds', () {
    Future<Duration?> waitFor(String body) async {
      server.on('POST', _link, (_) => ScriptedResponse(body, status: 503));
      try {
        await remoteWith().linkBoardGameGeek('BGFan');
      } on UpstreamAccountThrottledException catch (error) {
        return error.retryAfter;
      }
      fail('the link was not throttled');
    }

    String throttled(String? retryAfterMs) {
      final body = jsonEncode(_coded(503, 'UPSTREAM_THROTTLED'));
      return retryAfterMs == null
          ? body
          : '${body.substring(0, body.length - 1)},'
                '"retryAfterMs":$retryAfterMs}';
    }

    test('a number above 0 is the wait, rounded up', () async {
      expect(await waitFor(throttled('30000')), const Duration(seconds: 30));
      expect(
        await waitFor(throttled('1500.2')),
        const Duration(milliseconds: 1501),
      );
    });

    test('anything else is no wait', () async {
      for (final value in [null, '0', '-1', '"x"', '1e400']) {
        expect(await waitFor(throttled(value)), isNull, reason: '$value');
      }
    });
  });

  test('a 503 without the envelope is transient', () async {
    server.json('POST', _link, {'code': 'UPSTREAM_THROTTLED'}, status: 503);

    await expectLater(
      remoteWith().linkBoardGameGeek('BGFan'),
      throwsA(isA<UpstreamAccountTransientException>()),
    );
  });

  test('a coded 409 without the envelope is not a coded refusal', () async {
    server.json('POST', _link, {'code': 'UPSTREAM_NOT_LINKABLE'}, status: 409);

    await expectLater(
      remoteWith().linkBoardGameGeek('BGFan'),
      throwsA(isA<UpstreamAccountPermanentException>()),
    );
  });

  test("fetch and unlink don't read a link's codes", () async {
    final body = _coded(404, 'UPSTREAM_ACCOUNT_UNKNOWN_USERNAME');
    server
      ..json('GET', _list, body, status: 404)
      ..json('DELETE', '$_list/steam', body, status: 404);

    await expectLater(
      remoteWith().fetch(),
      throwsA(isA<UpstreamAccountTransientException>()),
    );
    await expectLater(
      remoteWith().unlink('steam'),
      throwsA(isA<UpstreamAccountTransientException>()),
    );
  });

  test('an enveloped 403 with no code is forbidden', () async {
    final body = _coded(403, null);
    server
      ..json('GET', _list, body, status: 403)
      ..json('POST', _link, body, status: 403)
      ..json('DELETE', '$_list/steam', body, status: 403);

    final forbidden = throwsA(isA<UpstreamAccountForbiddenException>());
    await expectLater(remoteWith().fetch(), forbidden);
    await expectLater(remoteWith().linkBoardGameGeek('BGFan'), forbidden);
    await expectLater(remoteWith().unlink('steam'), forbidden);
  });

  test('a timeout is transient', () async {
    final dio = unreachableDio(DioExceptionType.receiveTimeout);
    final remote = UpstreamAccountRemoteDataSourceImpl(dio, browser: false);

    final transient = throwsA(isA<UpstreamAccountTransientException>());
    await expectLater(remote.fetch(), transient);
    await expectLater(remote.linkBoardGameGeek('BGFan'), transient);
    await expectLater(remote.unlink('steam'), transient);
  });

  test('a 201 with no upstreamAccount is permanent', () async {
    server.json('POST', _link, {'message': 'Linked.'}, status: 201);

    await expectLater(
      remoteWith().linkBoardGameGeek('BGFan'),
      throwsA(
        isA<UpstreamAccountPermanentException>().having(
          (e) => e.statusCode,
          'statusCode',
          201,
        ),
      ),
    );
  });

  test('unlink encodes the key', () async {
    server.json('DELETE', '$_list/a%2Fb', {'message': 'Unlinked.'});

    await remoteWith().unlink('a/b');

    expect(server.requestsTo('DELETE', '$_list/a%2Fb'), hasLength(1));
  });

  test('unlink refuses an empty key before sending', () async {
    await expectLater(remoteWith().unlink(''), throwsArgumentError);
    expect(server.requests, isEmpty);
  });
}
