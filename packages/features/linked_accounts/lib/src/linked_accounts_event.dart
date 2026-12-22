import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

sealed class LinkedAccountsEvent extends Equatable {
  const LinkedAccountsEvent();

  @override
  List<Object?> get props => const [];
}

/// Loads the list, and retries a failed load (#1051).
final class LinkedAccountsRequested extends LinkedAccountsEvent {
  const LinkedAccountsRequested();
}

/// A write to the server: a link or an unlink. One is out at a time, so the
/// bloc handles them as one stream and drops any that arrive while another is
/// out.
sealed class LinkedAccountWriteRequested extends LinkedAccountsEvent {
  const LinkedAccountWriteRequested();
}

/// Links the BoardGameGeek account named [username] (#1051).
final class BoardGameGeekLinkRequested extends LinkedAccountWriteRequested {
  const BoardGameGeekLinkRequested(this.username);

  final String username;

  @override
  List<Object?> get props => [username];

  /// Leaves the username out, so nothing that prints an event logs it.
  @override
  String toString() => 'BoardGameGeekLinkRequested()';
}

/// Unlinks [account] (#1051).
final class LinkedAccountUnlinkRequested extends LinkedAccountWriteRequested {
  const LinkedAccountUnlinkRequested(this.account);

  final UpstreamAccount account;

  @override
  List<Object?> get props => [account];
}

/// Retires the outcome the screen has shown (#1051).
final class LinkedAccountsOutcomeCleared extends LinkedAccountsEvent {
  const LinkedAccountsOutcomeCleared();
}
