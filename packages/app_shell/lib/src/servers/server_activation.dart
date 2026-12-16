import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/bootstrap/failure_kind.dart';
import 'package:interfaces/orchestration.dart';
import 'package:models/domain.dart';

/// Makes [serverId] the active server: switches to it when it is already
/// connected, otherwise connects it and makes it active. Whatever the
/// orchestrator throws propagates, except one overlap: see below.
///
/// When another caller connects the same server while this call waits its
/// turn, the connect fails as "already connected" although the server is
/// now there to switch to; that case switches instead of failing.
Future<void> activateServer(
  ServerOrchestrator orchestrator,
  String serverId,
) async {
  if (orchestrator.getContext(serverId) != null) {
    await orchestrator.switchActiveServer(serverId);
    return;
  }

  try {
    await orchestrator.connectServer(serverId, makeActive: true);
    // Lifecycle calls queue behind one another (#174), so a second caller
    // reads "not connected" before the first finishes connecting, then fails
    // here with "already connected". A context now means the first caller
    // won; a StateError with none is a real failure.
    //
    // The orchestrator throws StateError for other faults too, and which
    // one this is doesn't matter. A connect registers a context only once
    // it has succeeded, so one that is there now was put there by another
    // caller: the server is connected, and switching to it is what was
    // asked for. A fault that stops every command, such as a disposed
    // orchestrator, fails the switch as it failed the connect.
    // ignore: avoid_catching_errors
  } on StateError {
    if (orchestrator.getContext(serverId) == null) rethrow;
    await orchestrator.switchActiveServer(serverId);
  }
}

/// The bar for a failed [activateServer]: the capacity limit when the
/// device is full, the install-a-newer-version text when [classify] says the
/// server's local data was saved by a newer app (#55), otherwise [fallback].
///
/// `persist` is true for the newer-app text only. It is long, and it is the
/// one place that says what to do, so the bar stays until it is closed
/// rather than going after a few seconds.
///
/// [classify] is the platform's, so a missed wiring cannot read as the
/// generic text: the parameter has no default.
({String message, bool persist}) serverActivationFailure(
  ShellLocalizations l10n,
  Object error, {
  required String fallback,
  required FailureKind Function(Object error) classify,
}) {
  if (error is ServerCapacityExceededException) {
    return (
      message: l10n.shellServerCapacityReached(error.maxCapacity),
      persist: false,
    );
  }
  if (classify(error) case LocalDataTooNew(:final onDisk, :final supported)) {
    return (
      message: l10n.shellServerDataTooNew(onDisk, supported),
      persist: true,
    );
  }
  return (message: fallback, persist: false);
}
