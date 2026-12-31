import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:events/src/bloc/edit_date_rules_event.dart';
import 'package:events/src/bloc/edit_date_rules_state.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Saves a change to the rules one date sets for itself (#1010).
///
/// The change goes straight to the server, never through the sync queue: one
/// `PATCH` carrying only what changed on the date's rules. Sending a field
/// that did not change would overwrite whatever another device wrote since,
/// as the server holds no version to check. Nothing is retried on its own,
/// and a failure leaves the form as typed.
///
/// A submit that changes nothing is saved without asking the session: there
/// is nothing to send. Otherwise the save is under way from the moment it is
/// asked for, and `confirmSession` is asked before the request goes out, so a
/// page left while the session is checked still waits for the outcome (#464).
///
/// The answer is cached before the outcome is emitted, as one date's rules.
/// A cache write that throws or declines is logged, and the outcome stands.
/// An answer with no rules in it, for a viewer who may change them but not
/// read them, is saved with nothing to cache: the detail reads again when the
/// page closes.
///
/// A submit while one is on its way is dropped, so a double tap sends one
/// edit. Saved is final: the page is about to close.
class EditDateRulesBloc extends Bloc<EditDateRulesEvent, EditDateRulesState> {
  EditDateRulesBloc({
    required this._eventId,
    required this._occurrenceId,
    required this._original,
    required this._remote,
    required this._repository,
    this._confirmSession,
    this._onRefused,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.date_rules'),
       super(const EditDateRulesEditing()) {
    on<EditDateRulesSubmitted>(_onSubmitted, transformer: droppable());
    on<EditDateRulesEdited>(_onEdited);
  }

  final String _eventId;
  final String _occurrenceId;

  /// The date's rules as the form opened with them. Null for a date with
  /// none, which every submit is then diffed against as all the event's.
  final EventOccurrencePolicy? _original;
  final EventRemoteDataSource _remote;
  final EventRepository _repository;

  /// Asked before anything is sent, as the detail's writes ask it: on web a
  /// sign-in in another tab moves the session to another user (#432). Null,
  /// as on native, is always yes.
  final Future<bool> Function()? _confirmSession;

  /// Told each time the server refuses a save with a 403, also once the page
  /// has closed: the viewer's role may have changed on another device (#1559).
  /// Null tells nobody.
  final void Function()? _onRefused;
  final BgeLogger _logger;

  /// The fields a failed send carried that the server may hold anyway: its
  /// answer was a success that could not be read, a server failure, or none
  /// at all. The original may no longer describe them, so each is sent on
  /// every later submit, changed or not, until a send of it lands. One put
  /// back as it was would otherwise read as no change and leave the server's
  /// value.
  final Set<DateRuleField> _maybeSaved = {};

  Future<void> _onSubmitted(
    EditDateRulesSubmitted event,
    Emitter<EditDateRulesState> emit,
  ) async {
    if (state is EditDateRulesSaved) return;

    final update = dateRulesUpdateOf(
      _original,
      event.draft,
      resend: Set<DateRuleField>.of(_maybeSaved),
    );
    // The server answers a patch that names nothing with a 400, and there is
    // nothing to save.
    if (update.isEmpty) {
      emit(const EditDateRulesSaved(changed: false));
      return;
    }
    final sent = dateRuleFieldsSentBy(update);

    // Before the session is asked, so a page left meanwhile keeps the bloc
    // until the save settles, and says how it ended.
    emit(const EditDateRulesSaving());

    if (!await _confirmed()) {
      emit(
        EditDateRulesFailed(
          EditDateRulesFailure.unexpected,
          unsettled: _unsettled(sent),
        ),
      );
      return;
    }

    try {
      final answer = await _remote.updateOccurrencePolicy(
        _eventId,
        _occurrenceId,
        update,
      );
      // Saved, whether or not there is an answer to cache.
      if (answer != null) await _cache(answer);
    } on Object catch (error, stackTrace) {
      // Classified, and so logged and a refusal told, even when the page has
      // closed.
      final failure = _failure(error, stackTrace, sent);
      if (failure == EditDateRulesFailure.refused) _onRefused?.call();
      if (isClosed) return;
      emit(EditDateRulesFailed(failure, unsettled: _unsettled(sent)));
      return;
    }
    if (isClosed) return;
    emit(const EditDateRulesSaved());
  }

  /// Whether any of [fields] may be on the server though no send of it
  /// landed, so a failure can't say it wasn't saved.
  bool _unsettled(Set<DateRuleField> fields) =>
      fields.any(_maybeSaved.contains);

  /// Whether the session is still the cache's user's. A throw is a no.
  Future<bool> _confirmed() => sessionConfirmed(
    _confirmSession,
    logger: _logger,
    stopped: 'Date rules not sent',
  );

  /// Caches [answer], and logs a write that throws or declines. The server
  /// has saved it either way, and the detail's next read brings it, so the
  /// outcome stands.
  Future<void> _cache(EventOccurrencePolicy answer) async {
    try {
      final written = await _repository.cacheOccurrencePolicy(
        eventId: _eventId,
        policy: answer,
      );
      if (!written) {
        _logger.info(
          'Date rules saved, but not cached: the event was not cached, or '
          'the sync queue owns it',
        );
      }
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Date rules saved, but their answer was not cached',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// What [error] means for the person, remembering [sent], the fields the
  /// failed request carried, where the server may hold them anyway.
  EditDateRulesFailure _failure(
    Object error,
    StackTrace stackTrace,
    Set<DateRuleField> sent,
  ) {
    switch (error) {
      // A success this device could not read, whichever variant carries it:
      // the server most likely saved it. Sending it again sets the same
      // values.
      case EventRemoteException(statusCode: final status?)
          when status >= 200 && status < 300:
        _logger.warn(
          'Date rules answered $status, but could not be read',
          error: error,
          stackTrace: stackTrace,
        );
        _maybeSaved.addAll(sent);
        return EditDateRulesFailure.unexpected;
      case EventRemoteTransientException(statusCode: 401):
        // The server answered, so "offline" is false, and it turned the edit
        // away before writing it. Whether the session is gone is the session
        // signal's call (#484): it re-reads the session and, if the session
        // is gone, signs the user out, which leaves the form.
        _logger.warn(
          'Date rules refused: the session was rejected',
          error: error,
          stackTrace: stackTrace,
        );
        return EditDateRulesFailure.unexpected;
      case EventRemoteTransientException(:final statusCode):
        // With no answer, or the server's own failure, the edit may have
        // been written before the connection or the server gave out. A 4xx
        // turned it away first.
        if (statusCode == null || statusCode >= 500) _maybeSaved.addAll(sent);
        return EditDateRulesFailure.offline;
      case EventWriteRefusedException():
        return EditDateRulesFailure.refused;
      case EventRemoteNotFoundException():
        return EditDateRulesFailure.gone;
      // Read from the code, never the message.
      case EventWriteConflictException(
        code: EventWriteConflictException.overrideNotAllowed,
      ):
        return EditDateRulesFailure.overScope;
      case EventWriteConflictException(
        code: EventWriteConflictException.unknownReference,
      ):
        return EditDateRulesFailure.unknownReference;
      case EventWriteConflictException():
      case EventRemotePermanentException(statusCode: 400):
        return EditDateRulesFailure.invalid;
      default:
        _logger.warn(
          'Date rules failed',
          error: error,
          stackTrace: stackTrace,
        );
        return EditDateRulesFailure.unexpected;
    }
  }

  /// Retires a failure once the form changes. Every edit arrives here; only
  /// one on top of a failure does anything.
  void _onEdited(
    EditDateRulesEdited event,
    Emitter<EditDateRulesState> emit,
  ) {
    if (state is EditDateRulesFailed) emit(const EditDateRulesEditing());
  }
}
