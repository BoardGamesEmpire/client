import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:linked_accounts/src/linked_accounts_event.dart';
import 'package:linked_accounts/src/linked_accounts_state.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// The state behind the Linked accounts screen (#1051): the user's upstream
/// accounts, and how the last link or unlink ended.
///
/// A write settles without a second request where its answer is certain,
/// because the server limits how often a route may be asked. Where it isn't,
/// such as a link whose answer was lost, the list is read again and what it
/// holds decides. Such a re-read never takes the screen off its loaded list.
///
/// Nothing asks whether the session is still this user's: on web the remote
/// it is given already does (#587).
class LinkedAccountsBloc
    extends Bloc<LinkedAccountsEvent, LinkedAccountsState> {
  LinkedAccountsBloc({
    required this._remote,
    required this._acceptLanguage,
  }) : super(const LinkedAccountsState(status: LinkedAccountsStatus.loading)) {
    // One read at a time: a second retry added before the screen rebuilds
    // would otherwise race the first.
    on<LinkedAccountsRequested>(_onRequested, transformer: droppable());
    // One handler for both writes, so droppable gates them together: a link
    // and an unlink added before the screen rebuilds can't both go out.
    on<LinkedAccountWriteRequested>(_onWrite, transformer: droppable());
    on<LinkedAccountsOutcomeCleared>(
      (_, emit) => emit(state.copyWith(outcome: () => null)),
    );
  }

  final UpstreamAccountRemoteDataSource _remote;
  final String? Function() _acceptLanguage;

  Future<void> _onRequested(
    LinkedAccountsRequested event,
    Emitter<LinkedAccountsState> emit,
  ) async {
    // With the write guard below, an older list never lands over a write's
    // result.
    if (state.linking || state.unlinking != null) return;
    emit(state.copyWith(status: LinkedAccountsStatus.loading));
    final read = await _read();
    if (emit.isDone) return;
    emit(
      read == null
          ? state.copyWith(status: LinkedAccountsStatus.loadFailed)
          : state.copyWith(
              status: LinkedAccountsStatus.loaded,
              accounts: read,
            ),
    );
  }

  /// The list, or null when it couldn't be read. An Error is a bug and
  /// escapes.
  Future<UpstreamAccounts?> _read() async {
    try {
      return await _remote.fetch(acceptLanguage: _acceptLanguage());
    } on UpstreamAccountRemoteException {
      return null;
    }
  }

  Future<void> _onWrite(
    LinkedAccountWriteRequested event,
    Emitter<LinkedAccountsState> emit,
  ) async {
    if (state.status != LinkedAccountsStatus.loaded) return;
    try {
      await switch (event) {
        BoardGameGeekLinkRequested() => _onLink(event, emit),
        LinkedAccountUnlinkRequested() => _onUnlink(event, emit),
      };
    } on Object {
      // An Error is a bug: let the page stop being busy, then let it escape.
      if (!emit.isDone) {
        emit(state.copyWith(linking: false, unlinking: () => null));
      }
      rethrow;
    }
  }

  Future<void> _onLink(
    BoardGameGeekLinkRequested event,
    Emitter<LinkedAccountsState> emit,
  ) async {
    emit(state.copyWith(linking: true, outcome: () => null));
    final UpstreamAccount account;
    try {
      account = await _remote.linkBoardGameGeek(event.username);
    } on UpstreamAccountRemoteException catch (error) {
      if (emit.isDone) return;
      await _onLinkFailed(error, emit);
      return;
    }
    if (emit.isDone) return;
    _linkEnded(
      emit,
      AccountLinked(account),
      accounts: _with(account),
    );
  }

  Future<void> _onLinkFailed(
    UpstreamAccountRemoteException error,
    Emitter<LinkedAccountsState> emit,
  ) async {
    switch (error) {
      case UpstreamAccountUnknownUsernameException():
        _linkRefused(emit, LinkFailureReason.unknownUsername);
      case UpstreamAccountThrottledException(:final retryAfter):
        _linkRefused(
          emit,
          LinkFailureReason.throttled,
          retryAfter: retryAfter,
        );
      case UpstreamAccountUnreachableException():
        _linkRefused(emit, LinkFailureReason.unreachable);
      case UpstreamAccountForbiddenException():
        _linkRefused(emit, LinkFailureReason.forbidden);
      // The list held is out of date: what the server offers, or what the user
      // has, changed since it was read.
      case UpstreamAccountNotLinkableException():
        await _rereadAndRefuse(emit, LinkFailureReason.notLinkable);
      case UpstreamAccountAlreadyLinkedException():
        await _rereadAndRefuse(emit, LinkFailureReason.alreadyLinked);
      // Nothing says whether the account was linked. A link answers no "not
      // found".
      case UpstreamAccountTransientException():
      case UpstreamAccountPermanentException():
      case UpstreamAccountNotFoundException():
        await _rereadAfterLink(emit);
    }
  }

  Future<void> _rereadAndRefuse(
    Emitter<LinkedAccountsState> emit,
    LinkFailureReason reason,
  ) async {
    final read = await _read();
    if (emit.isDone) return;
    _linkRefused(emit, reason, accounts: read);
  }

  Future<void> _rereadAfterLink(Emitter<LinkedAccountsState> emit) async {
    final read = await _read();
    if (emit.isDone) return;
    if (read == null) {
      _linkRefused(emit, LinkFailureReason.unconfirmed);
      return;
    }
    final account = _accountAt(read, UpstreamKeys.boardGameGeek);
    if (account == null) {
      _linkRefused(emit, LinkFailureReason.generic, accounts: read);
    } else {
      _linkEnded(emit, AccountLinked(account), accounts: read);
    }
  }

  /// The link is over, for [reason]. [accounts] replaces the list held, which
  /// stays as it is when null.
  void _linkRefused(
    Emitter<LinkedAccountsState> emit,
    LinkFailureReason reason, {
    Duration? retryAfter,
    UpstreamAccounts? accounts,
  }) => _linkEnded(
    emit,
    AccountLinkFailed(reason, retryAfter: retryAfter),
    accounts: accounts,
  );

  void _linkEnded(
    Emitter<LinkedAccountsState> emit,
    LinkedAccountsOutcome outcome, {
    UpstreamAccounts? accounts,
  }) => emit(
    state.copyWith(
      accounts: accounts,
      linking: false,
      outcome: () => outcome,
    ),
  );

  Future<void> _onUnlink(
    LinkedAccountUnlinkRequested event,
    Emitter<LinkedAccountsState> emit,
  ) async {
    final account = event.account;
    emit(
      state.copyWith(unlinking: () => account.upstream, outcome: () => null),
    );
    try {
      await _remote.unlink(account.upstream);
    } on UpstreamAccountNotFoundException {
      // Already unlinked, from another device say: what the user asked for.
    } on UpstreamAccountForbiddenException {
      if (emit.isDone) return;
      _unlinkEnded(emit, const AccountUnlinkFailed(unconfirmed: false));
      return;
    } on UpstreamAccountRemoteException {
      if (emit.isDone) return;
      await _rereadAfterUnlink(account, emit);
      return;
    }
    if (emit.isDone) return;
    _unlinkEnded(
      emit,
      AccountUnlinked(account),
      accounts: _without(account.upstream),
    );
  }

  Future<void> _rereadAfterUnlink(
    UpstreamAccount account,
    Emitter<LinkedAccountsState> emit,
  ) async {
    final read = await _read();
    if (emit.isDone) return;
    if (read == null) {
      _unlinkEnded(emit, const AccountUnlinkFailed(unconfirmed: true));
      return;
    }
    _unlinkEnded(
      emit,
      _accountAt(read, account.upstream) == null
          ? AccountUnlinked(account)
          : const AccountUnlinkFailed(unconfirmed: false),
      accounts: read,
    );
  }

  void _unlinkEnded(
    Emitter<LinkedAccountsState> emit,
    LinkedAccountsOutcome outcome, {
    UpstreamAccounts? accounts,
  }) => emit(
    state.copyWith(
      accounts: accounts,
      unlinking: () => null,
      outcome: () => outcome,
    ),
  );

  static UpstreamAccount? _accountAt(UpstreamAccounts read, String upstream) {
    for (final account in read.upstreamAccounts) {
      if (account.upstream == upstream) return account;
    }
    return null;
  }

  /// The list held, with [account] in place of any at its upstream. Writes
  /// only go out over a loaded list.
  UpstreamAccounts _with(UpstreamAccount account) {
    final held = _without(account.upstream);
    return held.copyWith(
      upstreamAccounts: [...held.upstreamAccounts, account],
    );
  }

  UpstreamAccounts _without(String upstream) {
    final held = state.accounts!;
    return held.copyWith(
      upstreamAccounts: [
        for (final account in held.upstreamAccounts)
          if (account.upstream != upstream) account,
      ],
    );
  }
}
