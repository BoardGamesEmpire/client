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
/// server is known to hold what is now chosen. Where the last request fails,
/// the value goes back to what the server last answered.
///
/// ## Doubt
///
/// A request with no answer that says what happened may have been made, so
/// nobody knows what the server holds for that setting until a save of it is
/// answered, or a read begun since succeeds. Meanwhile a wish is sent even
/// where it is what was last answered, and a failure doesn't say the change
/// wasn't made.
///
/// A read that succeeds drops a failed save where it shows what was asked for.
/// Where it shows something else, and began after the failure, the change
/// wasn't made.
///
/// ## Answers out of order
///
/// An older answer never undoes a newer one. A save's answer changes its own
/// setting and the server's limits, and no other setting, since two saves can
/// answer in either order. A read's answer leaves alone any setting saved since
/// the read began. One being saved takes it, under the choice on its way.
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

  /// How many requests, doubts and failed saves there have been, so that each
  /// knows its place among them.
  int _asked = 0;

  /// The place of the latest doubt about what the server holds for a setting.
  /// None where there is none.
  final Map<PrivacySetting, int> _doubtedAt = {};

  /// The place of each failed save in [PrivacySettingsState.failures].
  final Map<PrivacySetting, int> _failedAt = {};

  /// The place of the request whose answer gave the limits now held.
  int _limitsFrom = 0;

  /// How many pages show the failed saves.
  int _pages = 0;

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
  /// change. A change being saved isn't laid over them: they have it once it is
  /// answered, or a read shows it.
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
        _doubtedAt.remove(setting);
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

      if (_mayBeMade(failure)) _doubtedAt[setting] = ++_asked;
      final inDoubt = _doubtedAt.containsKey(setting);
      final held = state.settings!;
      // The server holds what is now chosen: there is nothing to send, or to
      // say.
      final settled =
          !inDoubt && PrivacySettingsState.withChange(held, wished) == held;
      if (changed && !settled) continue;
      if (!settled) _failedAt[setting] = ++_asked;
      emit(
        state.copyWith(
          saving: saving,
          failures: settled
              ? null
              : {
                  ...state.failures,
                  setting: PrivacySaveFailure(
                    cause: failure,
                    patch: sent,
                    inDoubt: inDoubt,
                  ),
                },
        ),
      );
      return;
    }
  }

  /// Says that a page shows the failed saves, until its [pageClosed].
  void pageOpened() => _pages++;

  /// Drops the failed saves as the last page that showed them goes. One that
  /// fails later is kept for the next.
  ///
  /// A page can open before the one it replaces is gone, and shows the same
  /// failures: they stay for it.
  void pageClosed() {
    assert(_pages > 0, 'a page closes once, after it opened');
    _pages--;
    if (_pages > 0 || _over || state.failures.isEmpty) return;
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

    if (answer == null) {
      emit(state.copyWith(reading: false, readFailure: () => failure));
      return;
    }
    // It says what the server holds, for any doubt older than it.
    _doubtedAt.removeWhere((_, doubted) => doubted < asked);
    final settings = _merged(answer, since: since, asked: asked);
    emit(
      state.copyWith(
        settings: settings,
        reading: false,
        failures: _standingBeside(settings, asked: asked),
      ),
    );
  }

  /// The failed saves to be told beside [settings], which a read made at
  /// [asked] brought: those it doesn't show the change of. One that failed
  /// after it began stays as it was told.
  Map<PrivacySetting, PrivacySaveFailure> _standingBeside(
    UserSettings settings, {
    required int asked,
  }) => {
    for (final MapEntry(key: setting, value: failed) in state.failures.entries)
      if (PrivacySettingsState.withChange(settings, failed.patch) != settings)
        setting: _failedAt[setting]! > asked
            ? failed
            : PrivacySaveFailure(
                cause: failed.cause,
                patch: failed.patch,
                inDoubt: false,
              ),
  };

  /// A read's [answer], keeping what a save has been answered for since the
  /// read began.
  UserSettings _merged(
    UserSettings answer, {
    required Map<PrivacySetting, int> since,
    required int asked,
  }) {
    var merged = answer;
    if (state.settings case final held?) {
      for (final setting in PrivacySetting.values) {
        if (_saves[setting] != since[setting]) {
          merged = _take(merged, setting, from: held);
        }
      }
      if (asked < _limitsFrom) merged = _takeLimits(merged, from: held);
    }
    _limitsFrom = max(_limitsFrom, asked);
    return merged;
  }

  /// Whether a save that failed as [failure] may have been made all the same:
  /// nothing that came back says what happened. The server's refusal, a 4xx,
  /// changed nothing, and a session that couldn't be confirmed sent nothing.
  static bool _mayBeMade(UserSettingsRemoteException failure) {
    if (identical(failure, privacySessionNotConfirmed)) return false;
    final status = failure.statusCode;
    return status == null || status < 400 || status >= 500;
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
