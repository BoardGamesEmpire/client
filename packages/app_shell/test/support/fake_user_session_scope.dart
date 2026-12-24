import 'package:interfaces/orchestration.dart';

/// A user scope that holds whoever the shell last activated.
class FakeUserSessionScope implements UserSessionScope {
  @override
  String? activeUserId;

  @override
  Future<void> activate(String userId) async => activeUserId = userId;

  @override
  Future<void> deactivate() async => activeUserId = null;
}

/// A user scope whose activation lands only once [_started] completes, as a
/// session still being installed.
class StartingUserSessionScope extends FakeUserSessionScope {
  StartingUserSessionScope(this._started);

  final Future<void> _started;

  @override
  Future<void> activate(String userId) async {
    await _started;
    await super.activate(userId);
  }
}
