import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Why a save of the user's names did not land.
enum YourNameFailureReason {
  /// Too many attempts (429).
  rateLimited,

  /// The server refused a name (400 or 422).
  rejected,

  /// The server refused the user (403).
  refused,

  /// Nothing answered, or the session could not be confirmed as this user's.
  unreachable,

  /// Anything else.
  failed,
}

/// A save of the user's names that did not land.
final class YourNameFailure extends Equatable {
  const YourNameFailure(this.reason, {this.retryAfter});

  final YourNameFailureReason reason;

  /// How long the server said to wait, for a rate limit that said.
  final Duration? retryAfter;

  @override
  List<Object?> get props => [reason, retryAfter];
}

/// The state of [YourNameCubit]. It holds no name, so none can reach a log
/// through it.
final class YourNameState extends Equatable {
  const YourNameState({this.saving = false, this.saved = false, this.failure});

  /// Whether a save is in flight.
  final bool saving;

  /// Whether the server has the names as last submitted, until the next edit
  /// or save.
  final bool saved;

  /// Why the last save didn't land, until the next edit or save.
  final YourNameFailure? failure;

  @override
  List<Object?> get props => [saving, saved, failure];
}

/// Saves the user's first and last name (#1478).
///
/// - **What is sent.** Names are sent trimmed, and only one that differs from
///   what the server holds is sent. An empty one clears it.
/// - **What the server holds** is what the session had as the page opened,
///   then what each save stored. After a save that got no usable answer it is
///   unknown, so the names in it are sent again even when put back.
/// - **With nothing changed,** both names are sent as they are. The server
///   can hold others by now, as when the read after an earlier save failed or
///   another device changed a name, so neither the session nor an earlier
///   save here is proof that these are saved.
/// - **The session.** [_confirmSession] is asked before a save goes out, as
///   `ProfileBloc` asks it (#432). A no, or a throw, sends nothing.
/// - **Reading the session again.** [_reloadSession] is called once a save
///   lands, so that the session has the new names, and even when the page has
///   closed meanwhile. The save landed whatever that read answers. It is also
///   called after a save that got no usable answer, which may have landed: the
///   page is filled in from the session when it is next opened. And after a
///   401, where it signs the user out if their session is over. Neither
///   changes the failure that shows. Reads can overlap, here and with those of
///   a page opened later: [AuthRepository.getSession] keeps a slow one from
///   putting back the names from before a later save.
class YourNameCubit extends Cubit<YourNameState> {
  YourNameCubit({
    required String? firstName,
    required String? lastName,
    required this._save,
    required this._reloadSession,
    this._confirmSession,
    BgeLogger? logger,
  }) : _firstName = firstName ?? '',
       _lastName = lastName ?? '',
       _logger = logger ?? BgeLogger('bge.profile.your_name'),
       super(const YourNameState());

  final Future<void> Function(OwnNamesPatch patch) _save;
  final Future<void> Function() _reloadSession;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  /// The names the server holds, empty for none and null for unknown.
  String? _firstName;
  String? _lastName;

  /// Saves what differs from what the server holds, or both names with
  /// nothing that does. Does nothing while a save is in flight.
  Future<void> submit({
    required String firstName,
    required String lastName,
  }) async {
    if (isClosed || state.saving) return;
    final first = firstName.trim();
    final last = lastName.trim();
    var patch = OwnNamesPatch(
      firstName: _change(_firstName, first),
      lastName: _change(_lastName, last),
    );
    if (patch.isEmpty) {
      patch = OwnNamesPatch(
        firstName: _valueOf(first),
        lastName: _valueOf(last),
      );
    }

    emit(const YourNameState(saving: true));
    final confirmed = await sessionConfirmed(
      _confirmSession,
      logger: _logger,
      stopped: 'Name save not sent',
    );
    if (!confirmed) {
      return _fail(const YourNameFailure(YourNameFailureReason.unreachable));
    }

    try {
      await _save(patch);
    } on Object catch (error, stackTrace) {
      final refused = _refused(error);
      if (!refused) {
        if (patch.firstName != null) _firstName = null;
        if (patch.lastName != null) _lastName = null;
      }
      // Not one of the repository's answers, so a bug: log it. By its type
      // alone, as the error may quote a name.
      if (error is! AuthException) {
        _logger.error(
          'A name save failed unexpectedly: ${error.runtimeType}',
          stackTrace: stackTrace,
        );
      }
      _fail(_failureOf(error));
      final signedOut = error is AuthServerException && error.statusCode == 401;
      if (signedOut || !refused) await _readSessionAgain();
      return;
    }

    if (patch.firstName != null) _firstName = first;
    if (patch.lastName != null) _lastName = last;
    if (!isClosed) emit(const YourNameState(saved: true));
    await _readSessionAgain();
  }

  /// Retires the last outcome: the user is changing what it describes.
  void edited() {
    if (isClosed || state.saving) return;
    emit(const YourNameState());
  }

  void _fail(YourNameFailure failure) {
    if (!isClosed) emit(YourNameState(failure: failure));
  }

  /// Never throws: the save's own outcome stands whatever the read does.
  Future<void> _readSessionAgain() async {
    try {
      await _reloadSession();
    } on Object catch (error) {
      // The type alone: a session that can't be read may be quoted in the
      // error, names and all.
      _logger.warn(
        'The session could not be read again after a name save',
        context: {'cause': error.runtimeType.toString()},
      );
    }
  }

  static SettingValue<String>? _change(String? held, String typed) {
    return typed == held ? null : _valueOf(typed);
  }

  static SettingValue<String> _valueOf(String typed) =>
      typed.isEmpty ? const SettingValue.clear() : SettingValue.set(typed);

  /// Whether [error] says the server stored nothing: a 4xx.
  static bool _refused(Object error) => switch (error) {
    AuthRateLimitedException() => true,
    AuthServerException(:final statusCode?) =>
      statusCode >= 400 && statusCode < 500,
    _ => false,
  };

  static YourNameFailure _failureOf(Object error) => switch (error) {
    AuthRateLimitedException(:final retryAfter) => YourNameFailure(
      YourNameFailureReason.rateLimited,
      retryAfter: retryAfter,
    ),
    AuthNetworkException() => const YourNameFailure(
      YourNameFailureReason.unreachable,
    ),
    AuthServerException(statusCode: 400 || 422) => const YourNameFailure(
      YourNameFailureReason.rejected,
    ),
    AuthServerException(statusCode: 403) => const YourNameFailure(
      YourNameFailureReason.refused,
    ),
    _ => const YourNameFailure(YourNameFailureReason.failed),
  };
}
