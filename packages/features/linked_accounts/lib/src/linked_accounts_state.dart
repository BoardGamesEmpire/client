import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

enum LinkedAccountsStatus { loading, loaded, loadFailed }

/// Why an account wasn't linked, for the screen to word (#1051).
enum LinkFailureReason {
  unknownUsername,
  throttled,
  unreachable,
  notLinkable,
  alreadyLinked,
  forbidden,

  /// The link failed, and the list, read again, has no account.
  generic,

  /// Nothing says whether the account was linked: the link got no answer, and
  /// the list couldn't be read again.
  unconfirmed,
}

/// How the last link or unlink ended. It carries reasons, never text.
sealed class LinkedAccountsOutcome extends Equatable {
  const LinkedAccountsOutcome();
}

/// The account is now linked.
final class AccountLinked extends LinkedAccountsOutcome {
  const AccountLinked(this.account);

  final UpstreamAccount account;

  @override
  List<Object?> get props => [account];
}

/// The account is no longer linked.
final class AccountUnlinked extends LinkedAccountsOutcome {
  const AccountUnlinked(this.account);

  final UpstreamAccount account;

  @override
  List<Object?> get props => [account];
}

/// A link was refused or failed.
final class AccountLinkFailed extends LinkedAccountsOutcome {
  const AccountLinkFailed(this.reason, {this.retryAfter});

  final LinkFailureReason reason;

  /// The wait a throttled link was given, when it named one.
  final Duration? retryAfter;

  @override
  List<Object?> get props => [reason, retryAfter];
}

/// An unlink was refused or failed.
final class AccountUnlinkFailed extends LinkedAccountsOutcome {
  const AccountUnlinkFailed({required this.unconfirmed});

  /// Whether nothing says if the account was unlinked.
  final bool unconfirmed;

  @override
  List<Object?> get props => [unconfirmed];
}

final class LinkedAccountsState extends Equatable {
  const LinkedAccountsState({
    required this.status,
    this.accounts,
    this.linking = false,
    this.unlinking,
    this.outcome,
  });

  final LinkedAccountsStatus status;

  /// The last list read, with the writes since. Null before the first read.
  final UpstreamAccounts? accounts;

  /// Whether a link is out.
  final bool linking;

  /// The upstream whose unlink is out, by key, or null.
  final String? unlinking;

  final LinkedAccountsOutcome? outcome;

  /// Whether to offer a BoardGameGeek link: the server can link one now, and
  /// the user has no account there. What the server offers is the same for
  /// everyone, so it still names BoardGameGeek for a user who has one.
  bool get canLinkBoardGameGeek {
    final accounts = this.accounts;
    return accounts != null &&
        accounts.linkableUpstreams.contains(UpstreamKeys.boardGameGeek) &&
        !accounts.upstreamAccounts.any(
          (account) => account.upstream == UpstreamKeys.boardGameGeek,
        );
  }

  /// This state with the fields given changed. [unlinking] and [outcome] are
  /// given as a function so each can be set back to null.
  LinkedAccountsState copyWith({
    LinkedAccountsStatus? status,
    UpstreamAccounts? accounts,
    bool? linking,
    String? Function()? unlinking,
    LinkedAccountsOutcome? Function()? outcome,
  }) => LinkedAccountsState(
    status: status ?? this.status,
    accounts: accounts ?? this.accounts,
    linking: linking ?? this.linking,
    unlinking: unlinking == null ? this.unlinking : unlinking(),
    outcome: outcome == null ? this.outcome : outcome(),
  );

  @override
  List<Object?> get props => [status, accounts, linking, unlinking, outcome];
}
