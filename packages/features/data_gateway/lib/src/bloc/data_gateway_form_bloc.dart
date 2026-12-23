import 'dart:async';

import 'package:data_gateway/src/access/data_gateway_directory.dart';
import 'package:data_gateway/src/access/read_allowed_since.dart';
import 'package:data_gateway/src/bloc/data_gateway_form_event.dart';
import 'package:data_gateway/src/bloc/data_gateway_form_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Drives the add and edit forms (#41). One form, two modes: an edit is the
/// add form filled from the row, which sends only the fields that changed.
///
/// An edit reads its row afresh rather than taking it from the list, so a
/// deep link and a web reload open the same form a tap does, and the fields
/// it compares against are the server's current values.
///
/// An edit of a plugin's DataGateway has only a name and a description to send
/// (#962), so it is submitted as [DataGatewayFormDetailsSubmitted].
///
/// ## Access
///
/// The save is offered while the caller's access, as the server answers it,
/// says they may save (#456): create for an add, update for an edit. It
/// follows `access` as its answer changes, up or down, while the form is
/// open. While the answer is unknown, and with no `access` to ask, the form
/// opens read-only and reads as unknown, so it says nothing yet about what
/// the caller's role allows.
///
/// An add whose answer is known and doesn't allow create is
/// [DataGatewayFormDenied], and opens once create is allowed. An edit reads
/// its row whatever the answer, and the server's own answer to that read
/// decides whether it opens.
///
/// A refused read is [DataGatewayFormDenied], and reads again once a changed
/// answer allows read: a refusal can come before the server has written a
/// new user's roles (backend#490). A refused read that comes after such an
/// answer, while the read was out, reads again too, once: no change is left
/// to say so by then. A refused save says why on the form, and
/// does not withdraw the save. Both ask `access` again, and the form follows
/// what it answers. The refusal is the server's word that the
/// answer here may be out of date, as when the caller's role changed since
/// it was asked. A save already in flight runs on, whatever access does
/// meanwhile, and answers for itself.
///
/// An edit's read that succeeds while the answer is still unknown asks
/// `access` again too. The first ask can fail with the server up, as on a
/// 502 from a proxy, and nothing else asks again until a rehydrate trigger.
/// The server has just answered this caller, so an ask now is likely to be
/// answered too.
///
/// ## A save with no answer
///
/// A save whose answer never arrives (a timeout, a dropped connection, a
/// proxy's 502, 503 or 504) has an unknown outcome: the server may have kept
/// it (#566). One answered 2xx with a body this device can't read most likely
/// was kept, and is treated the same. The form stays submitting while it reads
/// the server again, as the DataGateway page does after an interview with no
/// answer (#457). An add is saved if some row holds every value that was sent,
/// the name alone being no proof: another DataGateway may have it. An edit is
/// saved if its row holds every changed value. Anything else, the read failing
/// included, is [DataGatewayFormFailure.unconfirmed]. A 500 is an answer, not
/// this: until backend#754 it is how a name already in use arrives.
///
/// An unconfirmed add stays one when access no longer allows create, rather
/// than closing as [DataGatewayFormDenied] as other failed adds do: the add
/// may be on the server, and the user is still sent to the list. The save
/// is withdrawn all the same.
class DataGatewayFormBloc
    extends Bloc<DataGatewayFormEvent, DataGatewayFormState> {
  DataGatewayFormBloc({
    required this._remote,
    this._access,
    this._editingId,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.data_gateway.form'),
       super(const DataGatewayFormLoading()) {
    on<DataGatewayFormStarted>(_onStarted);
    on<DataGatewayFormSubmitted>(_onSubmitted);
    on<DataGatewayFormDetailsSubmitted>(_onDetailsSubmitted);
    on<DataGatewayFormFailureCleared>(_onFailureCleared);
    on<DataGatewayFormAccessChanged>(_onAccessChanged);
    _accessChanges = _access?.changes.listen((_) {
      if (!isClosed) add(const DataGatewayFormAccessChanged());
    });
  }

  final DataGatewayRemoteDataSource _remote;
  final CallerAccessRepository? _access;
  final String? _editingId;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// The access a save needs: create for an add, update for an edit.
  AccessAction get _saveNeeds =>
      _editingId == null ? AccessAction.create : AccessAction.update;

  /// Whether the caller's access lets them save this form now. False while
  /// the answer is unknown, and with no [_access] to ask.
  bool get _maySave =>
      _access?.current.allows(ResourceType.dataGateway, _saveNeeds) ?? false;

  /// Whether the caller's access has answered. False with no [_access] to
  /// ask.
  bool get _accessKnown => _access?.current.isKnown ?? false;

  /// Whether this is an add, and the caller's access is known and doesn't
  /// allow create.
  ///
  /// An add has no read of its own to ask, so it goes by the session's
  /// answer, for as long as it is open. An unknown answer is no refusal: the
  /// add opens read-only until it arrives.
  bool get _addDenied {
    final current = _access?.current;
    return _editingId == null &&
        current != null &&
        current.isKnown &&
        !current.allows(ResourceType.dataGateway, AccessAction.create);
  }

  Future<void> _onStarted(
    DataGatewayFormStarted event,
    Emitter<DataGatewayFormState> emit,
  ) async {
    final id = _editingId;
    if (id == null) {
      if (_addDenied) return emit(const DataGatewayFormDenied());
      return emit(
        DataGatewayFormEditing(maySave: _maySave, accessKnown: _accessKnown),
      );
    }

    final sentUnder = _access?.current;
    emit(const DataGatewayFormLoading());
    try {
      final original = await _remote.fetchOne(id);
      emit(
        DataGatewayFormEditing(
          original: original,
          maySave: _maySave,
          accessKnown: _accessKnown,
        ),
      );
      // The server answered this caller: see Access in the class doc.
      if (_access?.current.isKnown == false) unawaited(_access?.refresh());
    } on DataGatewayForbiddenException {
      unawaited(_access?.refresh());
      emit(const DataGatewayFormDenied());
      // See Access in the class doc.
      if (readAllowedSince(_access, sentUnder) && !isClosed) {
        add(const DataGatewayFormStarted());
      }
    } on DataGatewayNotFoundException {
      emit(const DataGatewayFormMissing());
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'DataGateway read for editing failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(const DataGatewayFormLoadFailed());
    }
  }

  /// The open form, when a save may be sent from it now, or null.
  ///
  /// Access as it is now, not as the form last showed it: a save it no
  /// longer allows is dropped, as from a form built before it fell.
  DataGatewayFormEditing? get _savable => switch (state) {
    final DataGatewayFormEditing editing when !editing.submitting && _maySave =>
      editing,
    _ => null,
  };

  Future<void> _onSubmitted(
    DataGatewayFormSubmitted event,
    Emitter<DataGatewayFormState> emit,
  ) async {
    final editing = _savable;
    if (editing == null) return;

    final original = editing.original;
    await _save(
      editing,
      event.input,
      original == null
          ? null
          : DataGatewayChanges.between(original, event.input),
      emit,
    );
  }

  Future<void> _onDetailsSubmitted(
    DataGatewayFormDetailsSubmitted event,
    Emitter<DataGatewayFormState> emit,
  ) async {
    final editing = _savable;
    final original = editing?.original;
    // An add is never one of these: it has an address to send.
    if (editing == null || original == null) return;

    await _save(
      editing,
      null,
      DataGatewayChanges.detailsBetween(
        original,
        name: event.name,
        description: event.description,
      ),
      emit,
    );
  }

  /// Sends an add's [input], or an edit's [changes] to the row [editing]
  /// holds. An add has no [changes], and an edit of a plugin's row no
  /// [input].
  Future<void> _save(
    DataGatewayFormEditing editing,
    DataGatewayInput? input,
    DataGatewayChanges? changes,
    Emitter<DataGatewayFormState> emit,
  ) async {
    final original = editing.original;
    if (changes != null && changes.isEmpty) {
      return emit(editing.next(failure: DataGatewayFormFailure.nothingChanged));
    }

    emit(editing.next(submitting: true));

    try {
      final result = original == null
          ? await _remote.create(input!)
          : await _remote.update(original.id, changes!);
      emit(DataGatewayFormSaved(result: result, created: original == null));
    } on DataGatewayForbiddenException {
      unawaited(_access?.refresh());
      emit(_unsaved(editing, DataGatewayFormFailure.refused));
    } on DataGatewayNameInUseException {
      emit(_unsaved(editing, DataGatewayFormFailure.nameInUse));
    } on DataGatewayNotFoundException {
      emit(_unsaved(editing, DataGatewayFormFailure.gone));
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'DataGateway save failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(
        _mayHaveSaved(error)
            ? await _readAgain(editing, input, changes)
            : _unsaved(editing, DataGatewayFormFailure.failed),
      );
    }
  }

  /// Whether the server may have kept a save that ended in [error] (#566): it
  /// got no answer from the API, which is no status or a proxy's 502, 503 or
  /// 504, or a 2xx this device couldn't read, whichever variant carries it. A
  /// 500 is an answer.
  static bool _mayHaveSaved(Object error) => switch (error) {
    DataGatewayRemoteException(statusCode: final status?)
        when status >= 200 && status < 300 =>
      true,
    DataGatewayTransientException(statusCode: null || 502 || 503 || 504) =>
      true,
    _ => false,
  };

  /// What a save the server may have kept came to, from reading the server
  /// again (#566). Never throws.
  Future<DataGatewayFormState> _readAgain(
    DataGatewayFormEditing editing,
    DataGatewayInput? input,
    DataGatewayChanges? changes,
  ) async {
    final original = editing.original;
    try {
      if (original == null) {
        final row = await _findAdded(input!);
        if (row != null) {
          return DataGatewayFormSaved(
            result: DataGatewayChangeResult(dataGateway: row),
            created: true,
          );
        }
      } else {
        final row = await _remote.fetchOne(original.id);
        if (changes!.heldBy(row)) {
          return DataGatewayFormSaved(
            result: DataGatewayChangeResult(dataGateway: row),
            created: false,
          );
        }
      }
    } on DataGatewayNotFoundException {
      return _unsaved(editing, DataGatewayFormFailure.gone);
    } on DataGatewayForbiddenException catch (error, stackTrace) {
      // The refusal is the server's word that the access answer here may be
      // out of date: see Access in the class doc. The save stays unconfirmed.
      unawaited(_access?.refresh());
      _logger.warn(
        'DataGateway read after a save with no answer was refused',
        error: error,
        stackTrace: stackTrace,
      );
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'DataGateway read after a save with no answer failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return _unsaved(editing, DataGatewayFormFailure.unconfirmed);
  }

  /// The row an add made, or null if none holds every value [input] sent.
  ///
  /// An add also sends the None auth type (see [DataGatewayInput]), so a row
  /// with credentials was already there.
  ///
  /// Reads every page, as the row may be past the first. The walk ends at the
  /// envelope's last page, and at [dataGatewayListMaxPages] as the list does,
  /// so one that never says it is done can't hold the form.
  Future<DataGateway?> _findAdded(DataGatewayInput input) async {
    for (var page = 1; page <= dataGatewayListMaxPages; page++) {
      // The page size is the largest the server allows.
      final result = await _remote.fetchPage(page: page);
      for (final row in result.items) {
        // A plugin's row was not made by an add, and has no connection
        // fields to compare (#962).
        if (!row.isFromPlugin &&
            row.name.trim() == input.name &&
            row.authType == DataGatewayAuthType.none &&
            DataGatewayChanges.between(row, input).isEmpty) {
          return row;
        }
      }
      if (!result.meta.hasMore || page >= result.meta.totalPages) return null;
    }
    return null;
  }

  /// [editing] after a save that did not happen, or that can't be confirmed
  /// (#566). It offers the save again only if the caller's access still
  /// allows it: access that fell while the save was in flight has withdrawn
  /// it, and has closed an add, unless the add is unconfirmed (see the class
  /// doc).
  DataGatewayFormState _unsaved(
    DataGatewayFormEditing editing,
    DataGatewayFormFailure failure,
  ) => _addDenied && failure != DataGatewayFormFailure.unconfirmed
      ? const DataGatewayFormDenied()
      : editing.next(
          maySave: _maySave,
          accessKnown: _accessKnown,
          failure: failure,
        );

  void _onFailureCleared(
    DataGatewayFormFailureCleared event,
    Emitter<DataGatewayFormState> emit,
  ) {
    final editing = state;
    if (editing is! DataGatewayFormEditing || editing.failure == null) return;
    emit(editing.next());
  }

  /// Keeps the open form in step with the caller's access (#456).
  ///
  /// An add shows access-denied once its answer is known not to allow
  /// create, and opens again once it does; an unconfirmed add keeps saying
  /// so (see the class doc). Any form offers the save as its
  /// answer rises and withdraws it as it falls, and says why it has none once
  /// the answer is known. A save already in flight runs on and answers for
  /// itself.
  void _onAccessChanged(
    DataGatewayFormAccessChanged event,
    Emitter<DataGatewayFormState> emit,
  ) {
    final editing = state;
    if (_editingId != null &&
        editing is DataGatewayFormDenied &&
        (_access?.current.allows(ResourceType.dataGateway, AccessAction.read) ??
            false)) {
      // A refused read tries again: see Access in the class doc.
      if (!isClosed) add(const DataGatewayFormStarted());
      return;
    }
    if (_editingId == null) {
      if (editing is DataGatewayFormDenied && !_addDenied) {
        return emit(
          DataGatewayFormEditing(maySave: _maySave, accessKnown: _accessKnown),
        );
      }
      if (editing is DataGatewayFormEditing &&
          !editing.submitting &&
          editing.failure != DataGatewayFormFailure.unconfirmed &&
          _addDenied) {
        return emit(const DataGatewayFormDenied());
      }
    }
    final maySave = _maySave;
    final accessKnown = _accessKnown;
    if (editing is! DataGatewayFormEditing ||
        (editing.maySave == maySave && editing.accessKnown == accessKnown)) {
      return;
    }
    // A refused save is answered once access changes: by the form's own
    // reason when the save goes, and by the save itself when it comes back.
    final failure = editing.failure == DataGatewayFormFailure.refused
        ? null
        : editing.failure;
    emit(
      editing.next(
        submitting: editing.submitting,
        maySave: maySave,
        accessKnown: accessKnown,
        failure: failure,
      ),
    );
  }

  @override
  Future<void> close() {
    // Not awaited first, so that the bloc reads as closed from the turn this
    // starts in, as the other DataGateway blocs do.
    unawaited(_accessChanges?.cancel());
    return super.close();
  }
}
