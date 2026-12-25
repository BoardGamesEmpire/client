import 'dart:async';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:privacy_settings/src/privacy_settings_state.dart';
import 'package:session_check/session_check.dart';

/// Reads and changes one user session's privacy settings on a server (#1332).
///
/// One serves a whole session: the Privacy page, and whatever else needs a
/// setting. Nothing is stored on the device.
///
/// ## Saving
///
/// A change shows at once. Each setting has one request out at a time, and
/// what is chosen meanwhile is sent once that is answered, so the last choice
/// wins. A failed one is sent on in the same way, unless nothing has to be: the
/// server refused it, and holds what is now chosen. Where the last request
/// fails, the value goes back to what the server last answered.
///
/// ## Answers out of order
///
/// An older answer never undoes a newer one. A save's answer changes its own
/// setting and the server's limits, and no other setting, since two saves can
/// answer in either order. A read's answer leaves alone any setting being
/// saved, or saved since the read began.
///
/// ## The session
///
/// Once `sessionIsLive` says no, nothing is asked and nothing is emitted, so
/// a late answer can't show under the next user. `confirmSession` is asked
/// before each request, where the server can move the session to another user
/// underneath the app (#432).
///
/// No method throws: a failure is in the state.
class PrivacySettingsCubit extends Cubit<PrivacySettingsState> {
  PrivacySettingsCubit({
    required this._remote,
    required this._sessionIsLive,
    this._confirmSession,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.privacy_settings'),
       super(const PrivacySettingsState());

  final UserSettingsRemoteDataSource _remote;
  final bool Function() _sessionIsLive;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  /// How often each setting has been saved. A read compares these with what
  /// they were as it began.
  final Map<PrivacySetting, int> _saves = {};

  /// How many requests and failed saves there have been, so that each knows its
  /// place among them.
  int _asked = 0;

  /// The place of each failed save in [PrivacySettingsState.failures].
  final Map<PrivacySetting, int> _failedAt = {};

  /// The place of the request whose answer gave the limits now held.
  int _limitsFrom = 0;

  /// The read that is out, or null.
  Future<void>? _reading;

  bool get _over => isClosed || !_sessionIsLive();

  /// Reads the settings. What was read before stays while it does, and where
  /// it fails. Asked for while a read is out, it is that read.
  Future<void> read() {
    if (_over) return Future.value();
    return _reading ??= _read().whenComplete(() {
      _reading = null;
    });
  }

  /// Reads the settings, unless a read has succeeded. One already out is
  /// waited for.
  Future<void> ensureRead() => state.settings == null ? read() : Future.value();

  /// The settings as the server holds them: what is held now, then each
  /// change. A change being saved isn't in them until it is answered.
  ///
  /// Listening reads them where no read has succeeded, and a read that fails
  /// sends nothing. Done once this closes.
  Stream<UserSettings> watch() => Stream.multi((listener) {
    UserSettings? told;
    void tell(PrivacySettingsState state) {
      final settings = state.settings;
      if (settings == null || settings == told) return;
      listener.add(told = settings);
    }

    final changes = stream.listen(tell, onDone: listener.close);
    listener.onCancel = changes.cancel;
    tell(state);
    unawaited(ensureRead());
  });

  /// Saves [patch], which changes one setting. While that setting is being
  /// saved, [patch] is shown in place of what was chosen before, and sent after
  /// the request that is out. Ignored before the settings are read.
  Future<void> change(UserSettingsPatch patch) async {
    final setting = _settingOf(patch);
    if (_over || state.settings == null) return;
    final isOut = state.saving.containsKey(setting);
    emit(
      state.copyWith(
        saving: {...state.saving, setting: patch},
        failures: {...state.failures}..remove(setting),
      ),
    );
    // The request that is out sends this once it is answered.
    if (!isOut) await _save(setting);
  }

  /// Sends what is chosen for [setting] until the server holds it, or the
  /// request for the latest choice fails.
  Future<void> _save(PrivacySetting setting) async {
    // Whether a request since the server's last answer may have been made, so
    // that nobody knows what it holds.
    var unsure = false;
    while (true) {
      final sent = state.saving[setting]!;
      final asked = ++_asked;

      UserSettings? answer;
      UserSettingsRemoteException failure = privacySessionNotConfirmed;
      try {
        if (await _confirmed('Privacy setting not sent') && !_over) {
          answer = await _remote.update(sent);
        }
      } on Object catch (error, stackTrace) {
        failure = _failureOf(error, stackTrace, 'Saving a setting failed');
      }
      if (_over) return;

      final wished = state.saving[setting]!;
      final changed = wished != sent;
      final saving = {...state.saving}..remove(setting);
      if (answer != null) {
        unsure = false;
        _saves.update(setting, (count) => count + 1, ifAbsent: () => 1);
        var settings = _take(state.settings!, setting, from: answer);
        if (asked > _limitsFrom) {
          settings = _takeLimits(settings, from: answer);
          _limitsFrom = asked;
        }
        emit(
          state.copyWith(settings: settings, saving: changed ? null : saving),
        );
        if (changed) continue;
        return;
      }

      unsure = unsure || saveMayBeDone(failure);
      final held = state.settings!;
      if (changed &&
          (unsure || PrivacySettingsState.withChange(held, wished) != held)) {
        continue;
      }
      if (!changed) _failedAt[setting] = ++_asked;
      emit(
        state.copyWith(
          saving: saving,
          // Where the choice has changed, what failed leaves the server as the
          // user now wants it.
          failures: changed ? null : {...state.failures, setting: failure},
        ),
      );
      return;
    }
  }

  /// Drops the failed saves, for a page that showed them and is going. One
  /// that fails later is kept for the next.
  void forgetFailures() {
    if (_over || state.failures.isEmpty) return;
    emit(state.copyWith(failures: const {}));
  }

  Future<void> _read() async {
    final asked = ++_asked;
    final since = Map.of(_saves);
    emit(state.copyWith(reading: true, readFailure: () => null));

    UserSettings? answer;
    UserSettingsRemoteException failure = privacySessionNotConfirmed;
    try {
      if (await _confirmed('Privacy settings not read') && !_over) {
        answer = await _remote.fetch();
      }
    } on Object catch (error, stackTrace) {
      failure = _failureOf(error, stackTrace, 'Reading the settings failed');
    }
    if (_over) return;

    emit(
      answer == null
          ? state.copyWith(reading: false, readFailure: () => failure)
          : state.copyWith(
              settings: _merged(answer, since: since, asked: asked),
              reading: false,
              failures: _standingAfter(asked),
            ),
    );
  }

  /// The failed saves a read that was made at [asked], and succeeded, leaves to
  /// be shown: those the server refused, and those that failed after it began.
  /// It says what the server holds for any other.
  Map<PrivacySetting, UserSettingsRemoteException> _standingAfter(
    int asked,
  ) => {
    for (final MapEntry(key: setting, value: failure) in state.failures.entries)
      if (refusedByServer(failure) || _failedAt[setting]! > asked)
        setting: failure,
  };

  /// A read's [answer], keeping what a save has had a say in since the read
  /// began.
  UserSettings _merged(
    UserSettings answer, {
    required Map<PrivacySetting, int> since,
    required int asked,
  }) {
    var merged = answer;
    if (state.settings case final held?) {
      for (final setting in PrivacySetting.values) {
        if (state.saving.containsKey(setting) ||
            _saves[setting] != since[setting]) {
          merged = _take(merged, setting, from: held);
        }
      }
      if (asked < _limitsFrom) merged = _takeLimits(merged, from: held);
    }
    _limitsFrom = max(_limitsFrom, asked);
    return merged;
  }

  Future<bool> _confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);

  /// [error] as a failure to show, logged as [what] went wrong.
  UserSettingsRemoteException _failureOf(
    Object error,
    StackTrace stackTrace,
    String what,
  ) {
    _logger.warn(what, error: error, stackTrace: stackTrace);
    return error is UserSettingsRemoteException
        ? error
        : UserSettingsTransientException(what, cause: error);
  }

  static PrivacySetting _settingOf(UserSettingsPatch patch) {
    final changed = [
      if (patch.shareTyping != null) PrivacySetting.shareTyping,
      if (patch.showCollectionToFriends != null)
        PrivacySetting.showCollectionToFriends,
      if (patch.allowFriendRequests != null) PrivacySetting.allowFriendRequests,
      if (patch.allowHouseholdInvitesFrom != null)
        PrivacySetting.householdInvites,
      if (patch.allowEventInvitesFrom != null) PrivacySetting.eventInvites,
    ];
    assert(changed.length == 1, 'a change is of one setting');
    return changed.first;
  }

  /// [into], with [setting] as [from] has it.
  static UserSettings _take(
    UserSettings into,
    PrivacySetting setting, {
    required UserSettings from,
  }) => switch (setting) {
    PrivacySetting.shareTyping => into.copyWith(shareTyping: from.shareTyping),
    PrivacySetting.showCollectionToFriends => into.copyWith(
      showCollectionToFriends: from.showCollectionToFriends,
    ),
    PrivacySetting.allowFriendRequests => into.copyWith(
      allowFriendRequests: from.allowFriendRequests,
    ),
    PrivacySetting.householdInvites => into.copyWith(
      allowHouseholdInvitesFrom: from.allowHouseholdInvitesFrom,
    ),
    PrivacySetting.eventInvites => into.copyWith(
      allowEventInvitesFrom: from.allowEventInvitesFrom,
    ),
  };

  static UserSettings _takeLimits(
    UserSettings into, {
    required UserSettings from,
  }) => into.copyWith(
    householdInviteLimit: from.householdInviteLimit,
    eventInviteLimit: from.eventInviteLimit,
  );
}
