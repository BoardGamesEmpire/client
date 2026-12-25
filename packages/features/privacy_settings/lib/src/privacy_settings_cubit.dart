import 'dart:async';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:privacy_settings/src/privacy_settings_state.dart';
import 'package:session_check/session_check.dart';

/// What a request fails with when the session can't be confirmed to be the
/// same user's (#432). Nothing was sent.
const _notConfirmed = UserSettingsTransientException(
  'The session could not be confirmed',
);

/// Reads and changes one user session's privacy settings on a server (#1332).
///
/// One serves a whole session: the Privacy page, and whatever else needs a
/// setting. Nothing is stored on the device.
///
/// ## Answers out of order
///
/// A save shows at once and keeps its setting until it is answered, and a
/// second change of that setting is ignored until then. An older answer never
/// undoes a newer one. A save's answer changes its own setting and the
/// server's limits, and no other setting, since two saves can answer in either
/// order. A read's answer leaves alone any setting being saved, or saved since
/// the read began.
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

  /// How often each setting's save has started or succeeded. A read compares
  /// these with what they were as it began.
  final Map<PrivacySetting, int> _saves = {};

  /// How many requests have been made, so that each knows its place.
  int _asked = 0;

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

  /// Saves [patch], which changes one setting. Ignored before the settings are
  /// read, and while that setting is being saved.
  Future<void> change(UserSettingsPatch patch) async {
    final setting = _settingOf(patch);
    if (_over || state.settings == null || state.saving.containsKey(setting)) {
      return;
    }
    final asked = ++_asked;
    _count(setting);
    emit(
      state.copyWith(
        saving: {...state.saving, setting: patch},
        failures: {...state.failures}..remove(setting),
      ),
    );

    UserSettings? answer;
    UserSettingsRemoteException failure = _notConfirmed;
    try {
      if (await _confirmed('Privacy setting not sent') && !_over) {
        answer = await _remote.update(patch);
      }
    } on Object catch (error, stackTrace) {
      failure = _failureOf(
        error,
        stackTrace,
        'Saving a setting failed',
      );
    }
    if (_over) return;

    final saving = {...state.saving}..remove(setting);
    if (answer == null) {
      emit(
        state.copyWith(
          saving: saving,
          failures: {...state.failures, setting: failure},
        ),
      );
      return;
    }
    _count(setting);
    var settings = _take(state.settings!, setting, from: answer);
    if (asked > _limitsFrom) {
      settings = _takeLimits(settings, from: answer);
      _limitsFrom = asked;
    }
    emit(state.copyWith(settings: settings, saving: saving));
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
    UserSettingsRemoteException failure = _notConfirmed;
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
            ),
    );
  }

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

  void _count(PrivacySetting setting) =>
      _saves.update(setting, (count) => count + 1, ifAbsent: () => 1);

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
