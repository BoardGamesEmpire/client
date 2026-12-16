import 'package:app_shell/src/bootstrap/failure_kind.dart';
import 'package:flutter/foundation.dart';
import 'package:models/domain.dart';

/// States emitted by `AppBootstrapCubit`.
///
/// The router maps each state to a location:
///
/// | State                       | Location      |
/// |-----------------------------|---------------|
/// | [AppBootstrapInitializing]  | `/` (splash)  |
/// | [AppBootstrapFailed]        | `/error`      |
/// | [AppBootstrapNeedsServer]   | `/server-add` |
/// | [AppBootstrapNeedsAuth]     | `/auth`       |
/// | [AppBootstrapReady]         | `/home`       |
///
/// In this issue's scope the cubit never emits [AppBootstrapReady] from
/// bootstrap: a registered server routes to the auth leg unconditionally,
/// and the authenticated → home transition is owned by the auth wiring
/// issue (#37), which feeds real auth state into the same redirect seam.
@immutable
sealed class AppBootstrapState {
  const AppBootstrapState();
}

/// Bootstrap is running; the splash screen is shown.
final class AppBootstrapInitializing extends AppBootstrapState {
  const AppBootstrapInitializing();
}

/// Bootstrap threw. Always retryable; the destructive recovery action is
/// offered after repeated failures on platforms that support it, or at once
/// for local data saved by a newer app (#55).
final class AppBootstrapFailed extends AppBootstrapState {
  const AppBootstrapFailed({
    required this.error,
    required this.attemptCount,
    required this.canOfferReset,
    this.failure = const OtherFailure(),
  });

  /// The error thrown by the failing attempt.
  final Object error;

  /// Consecutive failed attempts since the last success or reset.
  final int attemptCount;

  /// Whether the UI may offer the delete-local-data recovery action:
  /// the failures that count toward it have reached the configured
  /// threshold, or this one is [LocalDataTooNew], which no retry can fix
  /// (#55), **and** the platform supports reset. A failure to compose
  /// server-add neither offers it nor counts toward it (#218), so this can
  /// stay false at an `attemptCount` past the threshold. Deletion itself
  /// still requires explicit user confirmation — the shell never destroys
  /// the meta database on its own.
  final bool canOfferReset;

  /// What the platform made of an attempt's [error] (#55): a retry that
  /// fails otherwise reads [OtherFailure]. A failed reset is the exception.
  /// Its own error says nothing about the data, so it keeps the kind of the
  /// failure the reset was offered for.
  final FailureKind failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppBootstrapFailed &&
          other.error == error &&
          other.attemptCount == attemptCount &&
          other.canOfferReset == canOfferReset &&
          other.failure == failure;

  @override
  int get hashCode => Object.hash(error, attemptCount, canOfferReset, failure);

  @override
  String toString() =>
      'AppBootstrapFailed(attemptCount: $attemptCount, '
      'canOfferReset: $canOfferReset, failure: $failure, error: $error)';
}

/// No server is registered on this device — route to server-add (#24/#36).
final class AppBootstrapNeedsServer extends AppBootstrapState {
  const AppBootstrapNeedsServer();
}

/// A server is registered (or implied by the web origin) — route to auth.
final class AppBootstrapNeedsAuth extends AppBootstrapState {
  const AppBootstrapNeedsAuth({this.recoveredServers = const []});

  /// Servers whose database was rebuilt while the platform started
  /// (`BootstrapResult.recoveredServers`, #428), which the shell tells the
  /// user about. Only the state a successful bootstrap emits carries any;
  /// a rebuilt server is a registered one, so it is always this state.
  final List<ServerConfig> recoveredServers;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppBootstrapNeedsAuth &&
          listEquals(other.recoveredServers, recoveredServers);

  @override
  int get hashCode => Object.hashAll(recoveredServers);

  @override
  String toString() =>
      'AppBootstrapNeedsAuth(recoveredServers: ${recoveredServers.length})';
}

/// Fully ready — route to home. Reached via #37's auth wiring, not from
/// bootstrap itself in this issue's scope.
final class AppBootstrapReady extends AppBootstrapState {
  const AppBootstrapReady();
}
