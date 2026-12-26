// Changing the user's names (#1478), driven through a real Dio, so the
// status, the body and Dio's handling of both are what production sees.
import 'dart:async';

import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';
import 'package:native_network/src/auth/auth_repository_impl.dart';
import 'package:native_network/src/auth/token_storage_service.dart';
import 'package:native_network/src/network/token_interceptor.dart';
import 'package:observability/observability.dart' show LogRecordFormatter;

class _MockTokenStorage extends Mock implements TokenStorageService {}

const _path = '$testAuthBasePath/update-user';

const _ada = OwnNamesPatch(firstName: SettingValue.set('Ada'));

Map<String, Object?> _session({required String firstName}) => {
  'session': {
    'id': 'sess-1',
    'token': 'session-tok-abc',
    'expiresAt': '2099-01-01T00:00:00.000Z',
    'userId': 'user-1',
  },
  'user': {
    'id': 'user-1',
    'name': 'testuser',
    'email': 'test@example.com',
    'emailVerified': true,
    'createdAt': '2024-01-01T00:00:00.000Z',
    'updatedAt': '2024-01-01T00:00:00.000Z',
    'firstName': firstName,
  },
};

String? _nameIn(AuthState state) =>
    (state as AuthStateAuthenticated).session.user.firstName;

void main() {
  late _MockTokenStorage storage;

  setUpAll(() {
    registerFallbackValue(
      BgeSessionResponse.fromJson(_session(firstName: 'Ada')).user,
    );
    registerFallbackValue(DateTime.utc(2026));
  });

  setUp(() {
    storage = _MockTokenStorage();
    when(() => storage.retrieve()).thenAnswer(
      (_) async => StoredSession(
        token: 'session-tok-abc',
        expiresAt: DateTime.utc(2099),
        persistedAt: DateTime.utc(2026),
        user: BgeSessionResponse.fromJson(_session(firstName: 'Ada')).user,
      ),
    );
    when(
      () => storage.store(
        token: any(named: 'token'),
        expiresAt: any(named: 'expiresAt'),
        persistedAt: any(named: 'persistedAt'),
        user: any(named: 'user'),
      ),
    ).thenAnswer((_) async {});
  });

  ({AuthRepositoryImpl repo, ScriptedServer server}) build({
    bool permissive = true,
  }) {
    final server = ScriptedServer();
    final dio = Dio(
      BaseOptions(
        baseUrl: testServerUrl,
        validateStatus: permissive ? (_) => true : null,
      ),
    )..httpClientAdapter = server;
    dio.interceptors.add(TokenInterceptor(tokenStorage: storage));
    final repo = AuthRepositoryImpl(
      identity: testServerIdentity(),
      serverUrl: testServerUrl,
      tokenStorage: storage,
      dio: dio,
    );
    addTearDown(repo.onDispose);
    return (repo: repo, server: server);
  }

  /// What [updateOwnNames] throws when [server] answers as scripted.
  Matcher serverFault(int status) =>
      isA<AuthServerException>().having((e) => e.statusCode, 'status', status);

  group('updateOwnNames', () {
    test('posts a set first name alone to update-user', () async {
      final h = build();
      h.server.json('POST', _path, {'status': true});

      await h.repo.updateOwnNames(
        const OwnNamesPatch(firstName: SettingValue.set('Ada')),
      );

      // The one request: it reads no session itself.
      final request = h.server.requests.single;
      expect(request.method, 'POST');
      expect(request.path, _path);
      expect(request.data, {'firstName': 'Ada'});
      expect(request.authorization, 'Bearer session-tok-abc');
    });

    test('sends a cleared last name as null', () async {
      final h = build();
      h.server.json('POST', _path, {'status': true});

      await h.repo.updateOwnNames(
        const OwnNamesPatch(lastName: SettingValue.clear()),
      );

      expect(h.server.requests.single.data, {'lastName': null});
    });

    test('sends both names when both change', () async {
      final h = build();
      h.server.json('POST', _path, {'status': true});

      await h.repo.updateOwnNames(
        const OwnNamesPatch(
          firstName: SettingValue.set('Ada'),
          lastName: SettingValue.set('Lovelace'),
        ),
      );

      expect(h.server.requests.single.data, {
        'firstName': 'Ada',
        'lastName': 'Lovelace',
      });
    });

    test('an empty patch throws ArgumentError and sends nothing', () async {
      final h = build();

      await expectLater(
        h.repo.updateOwnNames(const OwnNamesPatch()),
        throwsArgumentError,
      );

      expect(h.server.requests, isEmpty);
    });

    for (final body in ['', '<html></html>', '[]', '{"code":"ODD"}']) {
      test('a 2xx completes with the body "$body"', () async {
        final h = build();
        h.server.on('POST', _path, (_) => ScriptedResponse(body));

        await expectLater(h.repo.updateOwnNames(_ada), completes);
      });
    }

    for (final permissive in [true, false]) {
      final shape = permissive ? 'a resolved' : 'a thrown';

      for (final (kind, body) in [
        ('a code', '{"code":"SESSION_NOT_FRESH","message":"No"}'),
        ('no code', '<html></html>'),
      ]) {
        for (final status in [400, 401, 403, 409, 422, 500]) {
          test('$shape $status with $kind is AuthServerException', () async {
            final h = build(permissive: permissive);
            h.server.on(
              'POST',
              _path,
              (_) => ScriptedResponse(body, status: status),
            );

            await expectLater(
              h.repo.updateOwnNames(_ada),
              throwsA(serverFault(status)),
            );
          });
        }

        test('$shape 429 with $kind is the rate limit and its wait', () async {
          final h = build(permissive: permissive);
          h.server.on(
            'POST',
            _path,
            (_) => ScriptedResponse(
              body,
              status: 429,
              headers: const {
                'x-retry-after': ['30'],
              },
            ),
          );

          await expectLater(
            h.repo.updateOwnNames(_ada),
            throwsA(
              isA<AuthRateLimitedException>().having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(seconds: 30),
              ),
            ),
          );
        });
      }

      test('no answer is AuthNetworkException ($shape status)', () async {
        final h = build(permissive: permissive);
        h.server.drop('POST', _path);

        await expectLater(
          h.repo.updateOwnNames(_ada),
          throwsA(isA<AuthNetworkException>()),
        );
      });
    }

    test('a refusal logs its status and code, and never a name', () async {
      final records = <LogRecord>[];
      final previousLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(() async {
        Logger.root.level = previousLevel;
        await subscription.cancel();
      });
      final h = build();
      h.server.json('POST', _path, {
        'code': 'NAME_REFUSED',
        'message': 'Ada is not allowed',
      }, status: 400);

      await expectLater(
        h.repo.updateOwnNames(_ada),
        throwsA(serverFault(400)),
      );

      const formatter = LogRecordFormatter(includeTimestamp: false);
      final lines = records.map(formatter.formatLine).join('\n');
      expect(lines, contains('NAME_REFUSED'));
      expect(lines, contains('400'));
      expect(lines, isNot(contains('Ada')));
    });
  });

  test('a session read after a save carries the new names to the auth '
      'state', () async {
    final h = build();
    h.server.json('GET', '/get-session', _session(firstName: 'Ada'));
    final states = <AuthState>[];
    final sub = h.repo.watchAuthState().listen(states.add);
    addTearDown(sub.cancel);

    await h.repo.getSession();
    h.server
      ..json('POST', _path, {'status': true})
      ..json('GET', '/get-session', _session(firstName: 'Grace'));
    await h.repo.updateOwnNames(
      const OwnNamesPatch(firstName: SettingValue.set('Grace')),
    );
    await pumpEventQueue();
    // The save itself changes nothing here: only a read does.
    expect(_nameIn(h.repo.currentAuthState), 'Ada');

    await h.repo.getSession();
    await pumpEventQueue();
    expect(_nameIn(h.repo.currentAuthState), 'Grace');
    expect(states.whereType<AuthStateAuthenticated>().map(_nameIn), [
      'Ada',
      'Grace',
    ]);
  });

  /// Answers each session read in turn with one of [answers].
  void holdReads(
    ScriptedServer server,
    List<Completer<ScriptedResponse>> answers,
  ) {
    var read = 0;
    server.on('GET', '/get-session', (_) => answers[read++].future);
  }

  ScriptedResponse session(String firstName) =>
      ScriptedResponse.json(_session(firstName: firstName));

  // Two saves' reads can be out at once, as from a page that closed and the
  // one opened after it, and so can a 401's recheck.
  group('session reads out at once', () {
    test('an older one that answers last does not put the old names '
        'back', () async {
      final h = build();
      final older = Completer<ScriptedResponse>();
      final newer = Completer<ScriptedResponse>();
      holdReads(h.server, [older, newer]);
      final states = <AuthState>[];
      final sub = h.repo.watchAuthState().listen(states.add);
      addTearDown(sub.cancel);

      final first = h.repo.getSession();
      await pumpEventQueue();
      final second = h.repo.getSession();
      await pumpEventQueue();
      newer.complete(session('Katherine'));
      expect((await second)?.user.firstName, 'Katherine');
      older.complete(session('Grace'));

      // Null would say there is no session.
      expect((await first)?.user.firstName, 'Katherine');
      await pumpEventQueue();
      expect(_nameIn(h.repo.currentAuthState), 'Katherine');
      expect(states.whereType<AuthStateAuthenticated>().map(_nameIn), [
        'Katherine',
      ]);
      verify(
        () => storage.store(
          token: any(named: 'token'),
          expiresAt: any(named: 'expiresAt'),
          persistedAt: any(named: 'persistedAt'),
          user: any(named: 'user'),
        ),
      ).called(1);
    });

    test('an older one lands when the newer one fails', () async {
      final h = build();
      final older = Completer<ScriptedResponse>();
      final newer = Completer<ScriptedResponse>();
      holdReads(h.server, [older, newer]);

      final first = h.repo.getSession();
      await pumpEventQueue();
      final second = h.repo.getSession();
      newer.complete(const ScriptedResponse('', status: 500));
      await expectLater(second, throwsA(serverFault(500)));
      older.complete(session('Grace'));

      expect((await first)?.user.firstName, 'Grace');
      expect(_nameIn(h.repo.currentAuthState), 'Grace');
    });

    test('an older one still being stored does not publish over the newer '
        'one', () async {
      final h = build();
      final writes = [Completer<void>(), Completer<void>()];
      var write = 0;
      when(
        () => storage.store(
          token: any(named: 'token'),
          expiresAt: any(named: 'expiresAt'),
          persistedAt: any(named: 'persistedAt'),
          user: any(named: 'user'),
        ),
      ).thenAnswer((_) => writes[write++].future);

      h.server.json('GET', '/get-session', _session(firstName: 'Grace'));
      final first = h.repo.getSession();
      await pumpEventQueue();
      h.server.json('GET', '/get-session', _session(firstName: 'Katherine'));
      final second = h.repo.getSession();
      await pumpEventQueue();
      expect(write, 2);

      // Nothing is published yet, and there is still a session to report.
      writes[0].complete();
      expect(await first, isNotNull);
      expect(h.repo.currentAuthState, isA<AuthStateUnknown>());

      writes[1].complete();
      expect((await second)?.user.firstName, 'Katherine');
      expect(_nameIn(h.repo.currentAuthState), 'Katherine');
    });
  });
}
