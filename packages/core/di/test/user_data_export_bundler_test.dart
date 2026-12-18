import 'dart:async';

import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:di/di.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/portability.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';

class _MockDependencyContainer extends Mock implements DependencyContainer {}

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockUserDataExporter extends Mock implements UserDataExporter {}

const _bgeServerId = 'bge-uuid-1234';

// The locally-editable nickname deliberately differs from the
// server-vended identity name, so the envelope tests pin `serverName`
// to the vended source rather than the nickname.
const _displayNameNickname = 'My nickname';
const _vendedServerName = 'Example BGE';

const _buildInfo = BuildInfo(
  version: '0.1.0',
  buildNumber: '42',
  appName: 'Board Games Empire',
  packageName: 'com.example.bge',
);

final AuthResponse _session = testAuthResponse().copyWith.user(
  id: 'user-1',
  username: 'alice',
);

ServerIdentity _identity() => testServerIdentity().copyWith(
  serverId: _bgeServerId,
  name: _vendedServerName,
);

void main() {
  late ActiveServer server;

  setUpAll(() {
    registerFallbackValue(
      ActiveServer(
        serverId: 'fallback',
        displayName: 'fallback',
        identity: _identity(),
        container: _MockDependencyContainer(),
      ),
    );
  });

  group('UserDataExportBundler', () {
    late _MockDependencyContainer container;
    late _MockAuthRepository authRepository;
    late UserDataExportRegistryImpl registry;
    late FakeSessionLease lease;

    setUp(() {
      container = _MockDependencyContainer();
      authRepository = _MockAuthRepository();
      registry = UserDataExportRegistryImpl();
      server = ActiveServer(
        serverId: 'local-1',
        displayName: _displayNameNickname,
        identity: _identity(),
        container: container,
      );

      lease = FakeSessionLease();
      when(() => container.get<AuthRepository>()).thenReturn(authRepository);
      when(() => container.isRegistered<SessionLease>()).thenReturn(true);
      when(() => container.get<SessionLease>()).thenReturn(lease);
    });

    UserDataExportBundler bundler({DateTime Function()? now}) =>
        UserDataExportBundler(
          registry: registry,
          buildInfo: _buildInfo,
          now: now ?? () => DateTime.utc(2026, 5, 17, 19, 33),
        );

    void stubAuthenticated() {
      when(
        () => authRepository.getCachedSession(),
      ).thenAnswer((_) async => _session);
    }

    _MockUserDataExporter exporterReturning(
      String key,
      Map<String, Object?>? payload, {
      UserDataExportGap? gap,
    }) {
      final exporter = _MockUserDataExporter();
      when(() => exporter.key).thenReturn(key);
      when(
        () => exporter.export(server, refresh: any(named: 'refresh')),
      ).thenAnswer(
        (_) async => payload == null ? null : UserDataExport(payload, gap: gap),
      );
      return exporter;
    }

    test('assembles the envelope with locked metadata sourcing', () async {
      stubAuthenticated();
      registry
        ..register(exporterReturning('profile', {'username': 'alice'}))
        ..register(
          exporterReturning('gameCollection', {'entries': <Object?>[]}),
        );

      final bundle = await bundler().assemble(server);

      expect(bundle.json, {
        'schemaVersion': 1,
        'bgeClientVersion': '0.1.0',
        'exportedAt': '2026-05-17T19:33:00.000Z',
        'serverId': _bgeServerId,
        'serverName': _vendedServerName,
        'userId': 'user-1',
        'categories': {
          'profile': {'username': 'alice'},
          'gameCollection': {'entries': <Object?>[]},
        },
      });
      expect(bundle.gaps, isEmpty);
    });

    test(
      'serverId and serverName come from the active server identity',
      () async {
        stubAuthenticated();

        final bundle = await bundler().assemble(server);

        expect(bundle.json['serverId'], server.identity.serverId);
        expect(bundle.json['serverName'], server.identity.name);
        expect(bundle.json['serverName'], isNot(_displayNameNickname));
        expect(bundle.json['serverId'], isNot(server.serverId));
      },
    );

    test('categories preserve registration order', () async {
      stubAuthenticated();
      registry
        ..register(exporterReturning('profile', {'a': 1}))
        ..register(exporterReturning('gameCollection', {'b': 2}));

      final bundle = await bundler().assemble(server);
      final categories = bundle.json['categories']! as Map<String, Object?>;

      expect(categories.keys.toList(), ['profile', 'gameCollection']);
    });

    test('a null export omits the category entirely', () async {
      stubAuthenticated();
      registry
        ..register(exporterReturning('empty', null))
        ..register(exporterReturning('profile', {'username': 'alice'}));

      final bundle = await bundler().assemble(server);
      final categories = bundle.json['categories']! as Map<String, Object?>;

      expect(categories, hasLength(1));
      expect(categories, isNot(contains('empty')));
      expect(categories, contains('profile'));
      expect(bundle.gaps, isEmpty);
    });

    test('an empty registry yields an empty categories object', () async {
      stubAuthenticated();

      final bundle = await bundler().assemble(server);

      expect(bundle.json['categories'], equals(<String, Object?>{}));
    });

    test('gaps names each category with a gap, with its reason, in '
        'registration order, and cannot be changed (#91)', () async {
      stubAuthenticated();
      registry
        ..register(exporterReturning('a', {'a': 1}))
        ..register(
          exporterReturning(
            'b',
            {'b': 2},
            gap: UserDataExportGap.maybeOutdated,
          ),
        )
        ..register(
          exporterReturning(
            'c',
            {'c': 3},
            gap: UserDataExportGap.partlyMissing,
          ),
        );

      final bundle = await bundler().assemble(server);

      expect(bundle.gaps.entries.map((e) => (e.key, e.value)), [
        ('b', UserDataExportGap.maybeOutdated),
        ('c', UserDataExportGap.partlyMissing),
      ]);
      expect(
        (bundle.json['categories']! as Map<String, Object?>).keys,
        ['a', 'b', 'c'],
      );
      expect(
        () => bundle.gaps['d'] = UserDataExportGap.maybeOutdated,
        throwsUnsupportedError,
      );
    });

    test('refresh is passed to every exporter', () async {
      stubAuthenticated();
      final first = exporterReturning('first', {'a': 1});
      final second = exporterReturning('second', {'b': 2});
      registry
        ..register(first)
        ..register(second);

      await bundler().assemble(server, refresh: true);

      verify(() => first.export(server, refresh: true)).called(1);
      verify(() => second.export(server, refresh: true)).called(1);
    });

    test('refresh defaults to false', () async {
      stubAuthenticated();
      final exporter = exporterReturning('first', {'a': 1});
      registry.register(exporter);

      await bundler().assemble(server);

      verify(() => exporter.export(server)).called(1);
    });

    test('no exporter runs before the session gate passes: a null cached '
        'session throws ExportNotAuthenticatedException', () async {
      when(
        () => authRepository.getCachedSession(),
      ).thenAnswer((_) async => null);
      final exporter = exporterReturning('profile', {'a': 1});
      registry.register(exporter);

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );

      verifyNever(
        () => exporter.export(any(), refresh: any(named: 'refresh')),
      );
    });

    // Native reads the session from the keychain, and a locked one throws a
    // raw PlatformException, not an AuthException.
    for (final failure in <Exception>[
      const AuthNetworkException(message: 'No connection.'),
      PlatformException(code: 'keychain_locked'),
    ]) {
      test('a session read that throws ${failure.runtimeType} is wrapped as '
          'ExportSessionUnavailableException with the cause preserved and no '
          'exporter runs', () async {
        when(
          () => authRepository.getCachedSession(),
        ).thenAnswer((_) async => throw failure);
        final exporter = exporterReturning('profile', {'a': 1});
        registry.register(exporter);

        await expectLater(
          () => bundler().assemble(server),
          throwsA(
            isA<ExportSessionUnavailableException>().having(
              (e) => e.cause,
              'cause',
              same(failure),
            ),
          ),
        );

        verifyNever(
          () => exporter.export(any(), refresh: any(named: 'refresh')),
        );
      });
    }

    test('a bug in the session read is not reported as an unreadable '
        'session', () async {
      when(
        () => authRepository.getCachedSession(),
      ).thenAnswer((_) async => throw StateError('boom'));

      await expectLater(() => bundler().assemble(server), throwsStateError);
    });

    /// An exporter that answers when the returned completer does.
    (_MockUserDataExporter, Completer<UserDataExport?>) exporterWaiting(
      String key,
    ) {
      final exporter = _MockUserDataExporter();
      final answer = Completer<UserDataExport?>();
      when(() => exporter.key).thenReturn(key);
      when(
        () => exporter.export(server, refresh: any(named: 'refresh')),
      ).thenAnswer((_) => answer.future);
      return (exporter, answer);
    }

    // Each may wait on the network for its own bounded time. One after the
    // other, those waits would add up.
    test('the exporters run side by side, and the bundle keeps their '
        'registration order whichever answers first (#91)', () async {
      stubAuthenticated();
      final (first, firstAnswer) = exporterWaiting('first');
      final (second, secondAnswer) = exporterWaiting('second');
      registry
        ..register(first)
        ..register(second);

      final assembling = bundler().assemble(server);
      await pumpEventQueue();
      verify(() => first.export(server)).called(1);
      verify(() => second.export(server)).called(1);

      secondAnswer.complete(
        const UserDataExport({
          'b': 2,
        }, gap: UserDataExportGap.partlyMissing),
      );
      await pumpEventQueue();
      firstAnswer.complete(
        const UserDataExport({
          'a': 1,
        }, gap: UserDataExportGap.maybeOutdated),
      );

      final bundle = await assembling;
      expect(
        (bundle.json['categories']! as Map<String, Object?>).keys,
        ['first', 'second'],
      );
      expect(bundle.gaps.keys, ['first', 'second']);
    });

    test('an exporter failure fails the whole bundle at once, and one that '
        'fails after it raises nothing', () async {
      stubAuthenticated();
      final (slow, slowAnswer) = exporterWaiting('slow');
      final (failing, failingAnswer) = exporterWaiting('failing');
      registry
        ..register(slow)
        ..register(failing);

      final assembling = expectLater(
        bundler().assemble(server),
        throwsStateError,
      );
      await pumpEventQueue();
      failingAnswer.completeError(StateError('boom'));
      // While the slow one is still out.
      await assembling;

      // The test fails on an error nothing handled.
      slowAnswer.completeError(ArgumentError('late'));
      await pumpEventQueue();
    });

    // An exporter whose scope is torn down mid-export answers null, as
    // the collection exporter does when its repository is gone; the
    // session read after it reflects the change [change] made.
    _MockUserDataExporter exporterEndingSession(void Function() change) {
      final exporter = _MockUserDataExporter();
      when(() => exporter.key).thenReturn('gameCollection');
      when(
        () => exporter.export(server, refresh: any(named: 'refresh')),
      ).thenAnswer((_) async {
        change();
        return null;
      });
      return exporter;
    }

    test(
      'a session that ends while the exporters run fails the export',
      () async {
        AuthResponse? current = _session;
        when(
          () => authRepository.getCachedSession(),
        ).thenAnswer((_) async => current);
        registry.register(exporterEndingSession(() => current = null));

        await expectLater(
          () => bundler().assemble(server),
          throwsA(isA<ExportNotAuthenticatedException>()),
        );
      },
    );

    test('a different user by the end fails the export', () async {
      AuthResponse? current = _session;
      when(
        () => authRepository.getCachedSession(),
      ).thenAnswer((_) async => current);
      registry.register(
        exporterEndingSession(
          () => current = _session.copyWith.user(id: 'user-2'),
        ),
      );

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );
    });

    test('no exporter runs while the session is ended: an ended lease with '
        'a cached session throws ExportNotAuthenticatedException', () async {
      stubAuthenticated();
      lease.isLive = false;
      final exporter = exporterReturning('profile', {'a': 1});
      registry.register(exporter);

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );

      verifyNever(
        () => exporter.export(any(), refresh: any(named: 'refresh')),
      );
    });

    test('no exporter runs with no lease registered: no session is open, '
        'whatever the cache holds', () async {
      stubAuthenticated();
      when(() => container.isRegistered<SessionLease>()).thenReturn(false);
      final exporter = exporterReturning('profile', {'a': 1});
      registry.register(exporter);

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );

      verifyNever(
        () => exporter.export(any(), refresh: any(named: 'refresh')),
      );
      verifyNever(() => container.get<SessionLease>());
    });

    // A server switch ends the session's lease but leaves the server's
    // cached session in place, so the same user still reads as signed in.
    test('a session that ends while its cached session survives fails the '
        'export', () async {
      stubAuthenticated();
      registry.register(exporterEndingSession(() => lease.isLive = false));

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );
    });

    test('the lease is the one taken at the start: a new live session by '
        'the end does not vouch for the bundle', () async {
      stubAuthenticated();
      registry.register(
        exporterEndingSession(() {
          lease.isLive = false;
          when(
            () => container.get<SessionLease>(),
          ).thenReturn(FakeSessionLease());
        }),
      );

      await expectLater(
        () => bundler().assemble(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );
    });

    test(
      'a failing second session read is a session-unavailable failure',
      () async {
        final failure = PlatformException(code: 'keychain_locked');
        var reads = 0;
        when(() => authRepository.getCachedSession()).thenAnswer((_) async {
          reads += 1;
          if (reads > 1) throw failure;
          return _session;
        });
        registry.register(exporterReturning('profile', {'a': 1}));

        await expectLater(
          () => bundler().assemble(server),
          throwsA(
            isA<ExportSessionUnavailableException>().having(
              (e) => e.cause,
              'cause',
              same(failure),
            ),
          ),
        );
        expect(reads, 2);
      },
    );

    test(
      'exportedAt converts an injected local clock to UTC ISO-8601',
      () async {
        stubAuthenticated();
        final local = DateTime(2026, 5, 17, 12);

        final bundle = await bundler(now: () => local).assemble(server);

        expect(bundle.json['exportedAt'], local.toUtc().toIso8601String());
      },
    );

    test('the default clock emits a UTC timestamp', () async {
      stubAuthenticated();
      final before = DateTime.now().toUtc();

      final bundle = await UserDataExportBundler(
        registry: registry,
        buildInfo: _buildInfo,
      ).assemble(server);

      final exportedAt = DateTime.parse(bundle.json['exportedAt']! as String);
      expect(exportedAt.isUtc, isTrue);
      expect(
        exportedAt.isAfter(before.subtract(const Duration(seconds: 5))),
        isTrue,
      );
    });
  });
}
