import 'package:dio/dio.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [UserSettingsRemoteDataSource] over a **per-server** Dio instance (#1332).
///
/// Built like `SystemSettingsRemoteDataSourceImpl`: the body is asked for as
/// a `String`, and a failure is classified by the shared rules alone. It does
/// not build or own its Dio.
class UserSettingsRemoteDataSourceImpl implements UserSettingsRemoteDataSource {
  const UserSettingsRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  static const String _path = '/api/users/me/settings';

  static const _failures = RemoteFailureFamily<UserSettingsRemoteException>(
    transient: UserSettingsTransientException.new,
    permanent: UserSettingsPermanentException.new,
  );

  /// A fresh instance per call, because `Options` is mutable. See
  /// `GameCollectionRemoteDataSourceImpl._plainBody` for why it is pinned.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  @override
  Future<UserSettings> fetch() => sendForParsed(
    () => _dio.get<String>(_path, options: _plainBody),
    action: 'Settings fetch',
    family: _failures,
    map: _mapSettings,
  );

  @override
  Future<UserSettings> update(UserSettingsPatch patch) async {
    // Checked before the first `toWire`, so an unknown reach is an
    // ArgumentError and never the StateError its wire name throws.
    _validate(patch);

    return sendForParsed(
      () => _dio.patch<String>(
        _path,
        data: _bodyOf(patch),
        options: _plainBody,
      ),
      action: 'Settings update',
      family: _failures,
      map: _mapSettings,
    );
  }

  static void _validate(UserSettingsPatch patch) {
    if (patch.isEmpty) {
      throw ArgumentError.value(patch, 'patch', 'changes nothing');
    }
    // The server's invite gate admits nobody at the extended network, so its
    // invite settings refuse it.
    for (final reach in [
      patch.allowHouseholdInvitesFrom,
      patch.allowEventInvitesFrom,
    ]) {
      if (reach == Reach.unknown || reach == Reach.extendedNetwork) {
        throw ArgumentError.value(reach, 'patch', 'is no invite setting');
      }
    }
  }

  static Map<String, Object> _bodyOf(UserSettingsPatch patch) => {
    'shareTyping': ?patch.shareTyping,
    'showCollectionToFriends': ?patch.showCollectionToFriends,
    'allowFriendRequests': ?patch.allowFriendRequests,
    'allowHouseholdInvitesFrom': ?patch.allowHouseholdInvitesFrom?.toWire(),
    'allowEventInvitesFrom': ?patch.allowEventInvitesFrom?.toWire(),
  };

  static UserSettings _mapSettings(Map<String, dynamic> body) {
    final settings = _object(body, 'settings');
    final limits = _object(body, 'limits');
    return UserSettings(
      shareTyping: settings['shareTyping'] as bool,
      showCollectionToFriends: settings['showCollectionToFriends'] as bool,
      allowFriendRequests: settings['allowFriendRequests'] as bool,
      allowHouseholdInvitesFrom: Reach.fromWire(
        settings['allowHouseholdInvitesFrom'] as String,
      ),
      allowEventInvitesFrom: Reach.fromWire(
        settings['allowEventInvitesFrom'] as String,
      ),
      householdInviteLimit: Reach.fromWire(
        limits['householdInviteePolicy'] as String,
      ),
      eventInviteLimit: Reach.fromWire(limits['eventInviteePolicy'] as String),
    );
  }

  static Map<String, dynamic> _object(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value is Map<String, dynamic>) return value;
    throw FormatException('response has no "$key" object');
  }
}
