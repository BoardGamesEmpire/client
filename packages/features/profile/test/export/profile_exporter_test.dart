import 'dart:async';
import 'dart:convert';

import 'package:bge_test_support/domain.dart';
import 'package:di/di.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/portability.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';

import '../support/fake_user_profile_remote.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

const _topLevelKeys = ['account', 'details', 'detailsStatus'];

const _accountKeys = [
  'email',
  'emailVerified',
  'username',
  'firstName',
  'lastName',
  'image',
  'createdAt',
  'updatedAt',
];

const _detailsKeys = [
  'username',
  'displayName',
  'avatarUrl',
  'bio',
  'pronouns',
  'location',
  'preferredPlayerCount',
  'willingToTeach',
  'openToNewPlayers',
  'houseRulesPreference',
  'hostingCapability',
  'dietaryRestrictions',
  'accessibilityNeeds',
  'reach',
  'isSearchable',
];

void main() {
  late DependencyContainerImpl container;
  late _MockAuthRepository auth;
  late FakeUserProfileRemote remote;
  late ActiveServer server;

  /// The session of the user [profileFixture] describes.
  final session = testAuthResponse().copyWith.user(
    id: 'user-1',
    username: 'ada',
  );

  void signedInAs(
    AuthResponse? session, {
    SessionVerification verification = SessionVerification.verified,
  }) {
    when(() => auth.getCachedSession()).thenAnswer((_) async => session);
    when(() => auth.currentAuthState).thenReturn(
      session == null
          ? const AuthStateUnauthenticated()
          : AuthStateAuthenticated(
              session: session,
              verification: verification,
            ),
    );
  }

  setUp(() {
    container = DependencyContainerImpl();
    addTearDown(container.dispose);
    auth = _MockAuthRepository();
    remote = FakeUserProfileRemote();
    container
      ..registerSingleton<AuthRepository>(auth)
      ..registerSingleton<UserProfileRemoteDataSource>(remote);
    server = ActiveServer(
      serverId: 'local-1',
      displayName: 'Server',
      identity: testServerIdentity(),
      container: container,
    );
    signedInAs(session);
  });

  const exporter = ProfileExporter();

  /// Exports while the server answers the profile read through [answer].
  Future<UserDataExport?> exportWhile(void Function() answer) async {
    final export = exporter.export(server);
    await pumpEventQueue();
    answer();
    return export;
  }

  Future<UserDataExport> exportWith(UserProfile profile) async =>
      (await exportWhile(() => remote.fetches.single.complete(profile)))!;

  Map<String, Object?> part(UserDataExport export, String key) =>
      export.data[key]! as Map<String, Object?>;

  /// Expects the account alone, with [status] in the file and [gap] reported.
  void expectNoDetails(
    UserDataExport export, {
    required String status,
    required UserDataExportGap? gap,
  }) {
    expect(export.data.keys, _topLevelKeys);
    expect(part(export, 'account').keys, _accountKeys);
    expect(export.data['details'], isNull);
    expect(export.data['detailsStatus'], status);
    expect(export.gap, gap);
  }

  test('names its category and the two label keys', () {
    expect(exporter.key, 'profile');
    expect(exporter.categoryNameKey, 'profileExportName');
    expect(exporter.descriptionKey, 'profileExportDescription');
  });

  group('what it holds', () {
    test('a profile that was read is exported whole, with exactly the listed '
        'keys', () async {
      final export = await exportWith(profileFixture());

      expect(export.data.keys, _topLevelKeys);
      expect(part(export, 'account').keys, _accountKeys);
      expect(part(export, 'details').keys, _detailsKeys);
      expect(export.data['detailsStatus'], 'included');
      expect(export.gap, isNull);
    });

    test('every value is carried as it is', () async {
      // The same instant as 2026-01-02T03:04:05Z, held as a local time.
      final created = DateTime.utc(2026, 1, 2, 3, 4, 5).toLocal();
      expect(created.isUtc, isFalse);
      signedInAs(
        session.copyWith.user(
          email: 'ada@example.com',
          emailVerified: false,
          firstName: 'Ada',
          lastName: 'Lovelace',
          image: 'https://example.com/account.png',
          createdAt: created,
          updatedAt: DateTime.utc(2026, 2, 3),
        ),
      );

      final export = await exportWith(
        profileFixture(
          displayName: 'Countess',
          bio: '  # Hello',
          pronouns: 'she/her',
          location: 'London',
          preferredPlayerCount: 4,
          houseRulesPreference: 'As written',
          dietaryRestrictions: 'No nuts',
          accessibilityNeeds: 'Step-free',
          willingToTeach: true,
          hostingCapability: true,
          isSearchable: false,
        ).copyWith(avatarUrl: 'https://example.com/avatar.png'),
      );

      expect(export.data, {
        'account': {
          'email': 'ada@example.com',
          'emailVerified': false,
          'username': 'ada',
          'firstName': 'Ada',
          'lastName': 'Lovelace',
          'image': 'https://example.com/account.png',
          'createdAt': '2026-01-02T03:04:05.000Z',
          'updatedAt': '2026-02-03T00:00:00.000Z',
        },
        'details': {
          'username': 'ada',
          'displayName': 'Countess',
          'avatarUrl': 'https://example.com/avatar.png',
          'bio': '  # Hello',
          'pronouns': 'she/her',
          'location': 'London',
          'preferredPlayerCount': 4,
          'willingToTeach': true,
          'openToNewPlayers': false,
          'houseRulesPreference': 'As written',
          'hostingCapability': true,
          'dietaryRestrictions': 'No nuts',
          'accessibilityNeeds': 'Step-free',
          'reach': 'Friends',
          'isSearchable': false,
        },
        'detailsStatus': 'included',
      });
    });

    test('no credential and no account-state field is exported', () async {
      signedInAs(
        session
            .copyWith(token: 'secret-token')
            .copyWith
            .user(
              banned: true,
              banReason: 'ban-reason-text',
              banExpires: DateTime.utc(2031, 5, 6),
              isAnonymous: true,
              twoFactorEnabled: true,
            ),
      );

      final export = await exportWith(profileFixture());

      final file = jsonEncode(export.data);
      for (final absent in [
        'secret-token',
        'token',
        'ban-reason-text',
        'banned',
        'banReason',
        'banExpires',
        '2031',
        'isAnonymous',
        'twoFactorEnabled',
      ]) {
        expect(file, isNot(contains(absent)));
      }
    });

    test('a reach this build cannot read is null', () async {
      final export = await exportWith(profileFixture(reach: Reach.unknown));

      final details = part(export, 'details');
      expect(details, containsPair('reach', null));
      expect(export.data['detailsStatus'], 'included');
    });
  });

  group('when the profile is not there', () {
    test('a user with no profile yet is confirmed, and the file says it was '
        'not created', () async {
      final export = await exportWhile(
        () => remote.fetches.single.completeError(
          const UserProfileNotFoundException('none', statusCode: 404),
        ),
      );

      expectNoDetails(export!, status: 'notCreated', gap: null);
    });

    for (final failure in const <UserProfileRemoteException>[
      UserProfileTransientException('down', statusCode: 503),
      UserProfilePermanentException('bad', statusCode: 400),
      UserProfileRefusedException('no', statusCode: 403),
    ]) {
      test('a read that fails with ${failure.statusCode} leaves the account, '
          'partly missing', () async {
        final export = await exportWhile(
          () => remote.fetches.single.completeError(failure),
        );

        expectNoDetails(
          export!,
          status: 'unavailable',
          gap: UserDataExportGap.partlyMissing,
        );
      });
    }

    test('a read that hangs is given up on after 20 s', () {
      fakeAsync((async) {
        UserDataExport? export;
        unawaited(exporter.export(server).then((value) => export = value));

        async.elapse(const Duration(seconds: 19));
        expect(export, isNull);
        async.elapse(const Duration(seconds: 1));

        expectNoDetails(
          export!,
          status: 'unavailable',
          gap: UserDataExportGap.partlyMissing,
        );
      });
    });

    test('a read that fails after it was given up on raises nothing', () {
      // fakeAsync rethrows an error nothing handled.
      fakeAsync((async) {
        UserDataExport? export;
        unawaited(exporter.export(server).then((value) => export = value));
        async.elapse(const Duration(seconds: 25));
        expect(export, isNotNull);

        remote.fetches.single.completeError(
          const UserProfileTransientException('late'),
        );
        async.elapse(const Duration(seconds: 1));

        expect(export!.data['detailsStatus'], 'unavailable');
      });
    });

    test('with no profile remote the details are unavailable', () async {
      final bare = DependencyContainerImpl()
        ..registerSingleton<AuthRepository>(auth);
      addTearDown(bare.dispose);

      final export = await exporter.export(
        ActiveServer(
          serverId: 'local-1',
          displayName: 'Server',
          identity: testServerIdentity(),
          container: bare,
        ),
      );

      expectNoDetails(
        export!,
        status: 'unavailable',
        gap: UserDataExportGap.partlyMissing,
      );
    });
  });

  group('the session', () {
    test("another user's profile ends the export as not authenticated", () {
      expect(
        exportWhile(
          () => remote.fetches.single.complete(
            profileFixture().copyWith(userId: 'user-2'),
          ),
        ),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );
    });

    // Absent would read as "this server has no profiles", and the file would
    // be saved without one if the session were back by the bundler's check.
    test('with none the export ends as not authenticated, and nothing is '
        'asked', () async {
      signedInAs(null);

      await expectLater(
        exporter.export(server),
        throwsA(isA<ExportNotAuthenticatedException>()),
      );
      expect(remote.fetches, isEmpty);
    });

    test('one the device cannot read ends the export as unavailable, and '
        'nothing is asked', () async {
      final failure = PlatformException(code: 'keychain_locked');
      when(
        () => auth.getCachedSession(),
      ).thenAnswer((_) async => throw failure);

      await expectLater(
        exporter.export(server),
        throwsA(
          isA<ExportSessionUnavailableException>().having(
            (e) => e.cause,
            'cause',
            same(failure),
          ),
        ),
      );
      expect(remote.fetches, isEmpty);
    });
  });

  // A session restored offline holds the account as it was when this device
  // last reached the server.
  group('a session the server has not confirmed', () {
    setUp(
      () => signedInAs(
        session,
        verification: SessionVerification.unverifiedOffline,
      ),
    );

    test('leaves a profile that was read maybe outdated', () async {
      final export = await exportWith(profileFixture());

      expect(export.data['detailsStatus'], 'included');
      expect(export.gap, UserDataExportGap.maybeOutdated);
    });

    test('leaves a user with no profile yet maybe outdated', () async {
      final export = await exportWhile(
        () => remote.fetches.single.completeError(
          const UserProfileNotFoundException('none', statusCode: 404),
        ),
      );

      expectNoDetails(
        export!,
        status: 'notCreated',
        gap: UserDataExportGap.maybeOutdated,
      );
    });

    test('is still maybe outdated when the server confirms it during the '
        'read: the account was taken before', () async {
      final export = await exportWhile(() {
        signedInAs(session);
        remote.fetches.single.complete(profileFixture());
      });

      expect(export!.gap, UserDataExportGap.maybeOutdated);
    });

    test(
      'with the profile unread is partly missing, the greater gap',
      () async {
        final export = await exportWhile(
          () => remote.fetches.single.completeError(
            const UserProfileTransientException('down', statusCode: 503),
          ),
        );

        expectNoDetails(
          export!,
          status: 'unavailable',
          gap: UserDataExportGap.partlyMissing,
        );
      },
    );
  });

  test('an unexpected error fails the export', () {
    expect(
      exportWhile(
        () => remote.fetches.single.completeError(StateError('boom')),
      ),
      throwsStateError,
    );
  });
}
