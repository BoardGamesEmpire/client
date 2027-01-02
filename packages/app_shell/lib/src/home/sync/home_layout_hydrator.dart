import 'dart:async';

import 'package:interfaces/repositories.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// What one [HomeLayoutHydrator.hydrate] pass achieved (#1371).
enum HomeLayoutHydrateOutcome {
  /// The server's answer is stored.
  stored,

  /// The pass ended early on a failure, and stored nothing.
  failed,
}

/// Reads the user's home layout and the server's default into this device's
/// store (#1371).
///
/// Which layout then stands is the store's to decide
/// ([HomeLayoutRepository.recordRead]). What this keeps is the order. The
/// store's mark is read before the request goes out, so an answer from before
/// a change that was saved or settled meanwhile doesn't undo it.
///
/// It must never throw, as `EventHydrator` must not: it runs from the start of
/// a user session, where a throw signs the user out. So a failure is in what
/// [hydrate] returns, a store disposed with its session included.
class HomeLayoutHydrator {
  /// `send` sends a change the store queued, and never throws.
  /// `confirmSession` asks whether the session is still the user this store
  /// belongs to, once the answer is here and before it is stored (#432); null,
  /// as on native, is always yes.
  HomeLayoutHydrator({
    required this._repository,
    required this._remote,
    required this._send,
    this._confirmSession,
    BgeLogger? logger,
  }) : _log = logger ?? BgeLogger('bge.home_layout.hydrate');

  final HomeLayoutRepository _repository;
  final HomeLayoutRemoteDataSource _remote;
  final Future<void> Function(QueuedHomeLayout queued) _send;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _log;

  /// Runs one read. Never throws; see the class doc.
  Future<HomeLayoutHydrateOutcome> hydrate() async {
    final QueuedHomeLayout? queued;
    try {
      final mark = await _repository.readMark();
      final read = await _remote.fetch();
      if (!await sessionConfirmed(
        _confirmSession,
        logger: _log,
        stopped: 'Home layout hydrate stopped',
      )) {
        return HomeLayoutHydrateOutcome.failed;
      }
      queued = await _repository.recordRead(read, mark: mark);
    } on Object catch (error, stackTrace) {
      _log.warn(
        'Home layout hydrate stopped on a failure; the stored layouts stay as '
        'they were',
        error: error,
        stackTrace: stackTrace,
      );
      return HomeLayoutHydrateOutcome.failed;
    }
    // A layout saved here before the server kept them. The read has landed
    // whatever becomes of it, so nothing waits for it.
    if (queued != null) unawaited(_send(queued));
    return HomeLayoutHydrateOutcome.stored;
  }
}
