import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:observability/observability.dart';

/// Sends a home layout change right after it is queued (#1371).
///
/// The change is stored and queued before it gets here, so whatever goes wrong
/// costs only time: the session's queue drain sends it later.
class HomeLayoutSaver {
  /// `sender` answers the session's sender, or null where it has none. It is
  /// asked for each send, since the sender is registered after this is.
  HomeLayoutSaver(this._sender, {BgeLogger? logger})
    : _log = logger ?? BgeLogger('bge.home_layout.save');

  final SyncOperationSender? Function() _sender;
  final BgeLogger _log;

  /// Sends [queued], and returns once the send is over. Never throws.
  Future<void> send(QueuedHomeLayout queued) async {
    try {
      await _sender()?.sendNow(
        queued.entryId,
        queued.operation,
        onClaimFailed: _notSent,
      );
    } on Object catch (error, stackTrace) {
      // A scope that ended with its session, in practice.
      _notSent(error, stackTrace);
    }
  }

  void _notSent(Object error, StackTrace stackTrace) => _log.warn(
    'Could not send a home layout change; it stays queued',
    error: error,
    stackTrace: stackTrace,
  );
}
