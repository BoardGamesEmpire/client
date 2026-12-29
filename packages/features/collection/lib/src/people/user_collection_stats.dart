import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/values/collection_counts.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Stats" section of another person's profile (#1507): how many games
/// and expansions their collection holds, as the server counts them for this
/// viewer, worded as your own are (#1210).
///
/// Read from the server as it is first built, and never stored. Another
/// [remote] or [userId] is a first read again.
///
/// Until the first answer it draws nothing, and it draws nothing for zero:
/// that can mean "none you may see", so "0 games" could be false. A read that
/// failed says so, with its own retry, and the heading stays over the loading
/// state while the retry is out.
///
/// ## Keeping keyboard focus
///
/// Try again goes as the read starts, so it hands focus to the heading, which
/// is no Tab stop. Where the answer, or a read of another remote or user, then
/// takes what has focus away, focus stays at the section's place, which is
/// always there, so that Tab goes on from it.
class UserCollectionStats extends StatefulWidget {
  const UserCollectionStats({
    required this.remote,
    required this.userId,
    super.key,
  });

  /// Key on the heading.
  static const Key headingKey = Key('user_collection_stats.heading');

  /// Key on the count.
  static const Key countKey = Key('user_collection_stats.count');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('user_collection_stats.retry');

  final GameCollectionRemoteDataSource remote;
  final String userId;

  @override
  State<UserCollectionStats> createState() => _UserCollectionStatsState();
}

class _UserCollectionStatsState extends State<UserCollectionStats> {
  late _UserStatsCubit _cubit;

  /// Round the whole section, which takes focus only when sent there.
  final FocusNode _section = FocusNode(
    debugLabel: 'UserCollectionStats section',
    skipTraversal: true,
  );

  /// On the heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: 'UserCollectionStats heading',
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(UserCollectionStats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote == oldWidget.remote &&
        widget.userId == oldWidget.userId) {
      return;
    }
    // Everything goes until the new read answers.
    _keepPlace();
    unawaited(_cubit.close());
    _cubit = _read();
  }

  _UserStatsCubit _read() {
    final cubit = _UserStatsCubit(
      remote: widget.remote,
      userId: widget.userId,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    _section.dispose();
    _heading.dispose();
    super.dispose();
  }

  /// Before the frame that takes away the heading, and Try again under it,
  /// while either may have focus.
  void _keepPlace() {
    if (_section.hasFocus) _section.requestFocus();
  }

  void _retry() {
    _heading.requestFocus();
    unawaited(_cubit.retry());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);

    return Focus(
      focusNode: _section,
      includeSemantics: false,
      child: BlocConsumer<_UserStatsCubit, _UserStatsState>(
        bloc: _cubit,
        listener: (context, state) {
          if (state.drawsNothing) _keepPlace();
        },
        builder: (context, state) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!state.drawsNothing) ...[
              Focus(
                focusNode: _heading,
                child: BgeHeading(
                  l10n.userStatsHeading,
                  key: UserCollectionStats.headingKey,
                  headingLevel: 2,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const BgeGap.sm(),
              ...switch (state.status) {
                _UserStatsStatus.firstRead => const <Widget>[],
                _UserStatsStatus.retrying => [
                  Center(
                    child: BgeLoadingState(label: l10n.userStatsLoading),
                  ),
                ],
                _UserStatsStatus.failed => [
                  BgeInlineBanner(
                    tone: BgeBannerTone.error,
                    message: l10n.userStatsLoadFailed,
                    reveal: false,
                    action: TextButton(
                      key: UserCollectionStats.retryKey,
                      onPressed: _retry,
                      child: Text(l10n.userCollectionRetry),
                    ),
                  ),
                ],
                _UserStatsStatus.ready => [
                  Text(
                    collectionCountLabel(l10n, state.counts!),
                    key: UserCollectionStats.countKey,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              },
            ],
          ],
        ),
      ),
    );
  }
}

enum _UserStatsStatus { firstRead, retrying, ready, failed }

final class _UserStatsState extends Equatable {
  const _UserStatsState(this.status, {this.counts});

  final _UserStatsStatus status;

  /// What the server answered, when [status] is ready.
  final CollectionCounts? counts;

  bool get drawsNothing =>
      status == _UserStatsStatus.firstRead || counts?.total == 0;

  @override
  List<Object?> get props => [status, counts];
}

/// Reads another user's counts. Nothing is written to the cache: they are the
/// server's answer to this viewer now (#540).
class _UserStatsCubit extends Cubit<_UserStatsState> {
  _UserStatsCubit({required this._remote, required this._userId})
    : super(const _UserStatsState(_UserStatsStatus.firstRead));

  final GameCollectionRemoteDataSource _remote;
  final String _userId;
  final BgeLogger _logger = BgeLogger('bge.collection.people');

  /// Counts the reads, so that an answer to an older one changes nothing.
  int _reads = 0;

  Future<void> load() => _load(_UserStatsStatus.firstRead);

  Future<void> retry() => _load(_UserStatsStatus.retrying);

  Future<void> _load(_UserStatsStatus reading) async {
    if (isClosed) return;
    final read = ++_reads;
    emit(_UserStatsState(reading));

    try {
      final counts = await _remote.fetchUserCollectionStats(_userId);
      if (isClosed || read != _reads) return;
      emit(_UserStatsState(_UserStatsStatus.ready, counts: counts));
    } on Object catch (error, stackTrace) {
      if (isClosed || read != _reads) return;
      _logger.warn(
        "Reading another user's stats failed",
        error: error,
        stackTrace: stackTrace,
      );
      // The server's own failures are expected. Anything else is the caller's
      // bug: it is reported too.
      if (error is! GameCollectionRemoteException) addError(error, stackTrace);
      emit(const _UserStatsState(_UserStatsStatus.failed));
    }
  }
}
