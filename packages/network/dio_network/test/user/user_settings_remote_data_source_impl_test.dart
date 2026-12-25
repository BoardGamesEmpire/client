import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

Map<String, dynamic> _settings() => {
  'shareTyping': false,
  'showCollectionToFriends': true,
  'allowFriendRequests': false,
  'allowHouseholdInvitesFrom': 'FriendsOfFriends',
  'allowEventInvitesFrom': 'Private',
  // The route serves these too, and this app has no use for them.
  'theme': 'dark',
  'language': 'pt-BR',
  'accentColor': '#1a2b3c',
};

Map<String, dynamic> _limits() => {
  'householdInviteePolicy': 'Friends',
  'eventInviteePolicy': 'Public',
};

String _answer({
  Map<String, dynamic>? settings,
  Map<String, dynamic>? limits,
}) => jsonEncode({
  'settings': settings ?? _settings(),
  'limits': limits ?? _limits(),
});

const _read = UserSettings(
  shareTyping: false,
  showCollectionToFriends: true,
  allowFriendRequests: false,
  allowHouseholdInvitesFrom: Reach.friendsOfFriends,
  allowEventInvitesFrom: Reach.private,
  householdInviteLimit: Reach.friends,
  eventInviteLimit: Reach.public,
);

typedef _Sent = ({String method, String path, Object? data});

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
    sent.add((method: options.method, path: options.path, data: options.data));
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

  UserSettingsRemoteDataSource answering(String body, {int status = 200}) {
    adapter = _RecordingAdapter(body, status);
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    return UserSettingsRemoteDataSourceImpl(dio);
  }

  group('fetch', () {
    test('reads the settings and the limits on them', () async {
      final remote = answering(_answer());

      final settings = await remote.fetch();

      expect(adapter.sent.single.method, 'GET');
      expect(adapter.sent.single.path, '/api/users/me/settings');
      expect(settings, _read);
    });

    test('an unknown reach reads as unknown, not a failure', () async {
      final remote = answering(
        _answer(
          settings: {..._settings(), 'allowEventInvitesFrom': 'Galactic'},
          limits: {..._limits(), 'householdInviteePolicy': 'Galactic'},
        ),
      );

      final settings = await remote.fetch();

      expect(settings.allowEventInvitesFrom, Reach.unknown);
      expect(settings.householdInviteLimit, Reach.unknown);
    });

    for (final field in [
      'shareTyping',
      'showCollectionToFriends',
      'allowFriendRequests',
    ]) {
      test('a missing $field is permanent', () async {
        final remote = answering(
          _answer(settings: _settings()..remove(field)),
        );

        await expectLater(
          remote.fetch(),
          throwsA(isA<UserSettingsPermanentException>()),
        );
      });
    }

    for (final key in ['settings', 'limits']) {
      test('a body without $key is permanent', () async {
        final body = jsonDecode(_answer()) as Map<String, dynamic>..remove(key);
        final remote = answering(jsonEncode(body));

        await expectLater(
          remote.fetch(),
          throwsA(isA<UserSettingsPermanentException>()),
        );
      });
    }

    test('a 503 is transient', () async {
      final remote = answering(
        jsonEncode({'statusCode': 503, 'message': 'down'}),
        status: 503,
      );

      await expectLater(
        remote.fetch(),
        throwsA(
          isA<UserSettingsTransientException>().having(
            (e) => e.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
    });
  });

  group('update', () {
    final patches = <UserSettingsPatch, Map<String, Object>>{
      const UserSettingsPatch(shareTyping: true): {'shareTyping': true},
      const UserSettingsPatch(showCollectionToFriends: false): {
        'showCollectionToFriends': false,
      },
      const UserSettingsPatch(allowFriendRequests: true): {
        'allowFriendRequests': true,
      },
      const UserSettingsPatch(allowHouseholdInvitesFrom: Reach.friends): {
        'allowHouseholdInvitesFrom': 'Friends',
      },
      const UserSettingsPatch(allowEventInvitesFrom: Reach.public): {
        'allowEventInvitesFrom': 'Public',
      },
      const UserSettingsPatch(
        shareTyping: false,
        allowEventInvitesFrom: Reach.friendsOfFriends,
      ): {
        'shareTyping': false,
        'allowEventInvitesFrom': 'FriendsOfFriends',
      },
    };

    for (final MapEntry(key: patch, value: sent) in patches.entries) {
      test('sends only what the patch holds: $sent', () async {
        final remote = answering(_answer());

        final settings = await remote.update(patch);

        expect(adapter.sent.single.method, 'PATCH');
        expect(adapter.sent.single.path, '/api/users/me/settings');
        expect(adapter.sent.single.data, sent);
        expect(settings, _read);
      });
    }

    final refused = <String, UserSettingsPatch>{
      'an empty patch': const UserSettingsPatch(),
      // The server's invite settings take neither.
      for (final reach in [Reach.unknown, Reach.extendedNetwork]) ...{
        'a household reach of ${reach.name}': UserSettingsPatch(
          allowHouseholdInvitesFrom: reach,
        ),
        'an event reach of ${reach.name}': UserSettingsPatch(
          shareTyping: true,
          allowEventInvitesFrom: reach,
        ),
      },
    };

    for (final MapEntry(key: name, value: patch) in refused.entries) {
      test('refuses $name and sends nothing', () async {
        final remote = answering(_answer());

        await expectLater(remote.update(patch), throwsArgumentError);
        expect(adapter.sent, isEmpty);
      });
    }

    test('a 400 is permanent', () async {
      final remote = answering(
        jsonEncode({
          'statusCode': 400,
          'error': 'Bad Request',
          'message': 'nothing to update',
          'code': 'NOTHING_TO_UPDATE',
        }),
        status: 400,
      );

      await expectLater(
        remote.update(const UserSettingsPatch(shareTyping: true)),
        throwsA(isA<UserSettingsPermanentException>()),
      );
    });
  });
}
