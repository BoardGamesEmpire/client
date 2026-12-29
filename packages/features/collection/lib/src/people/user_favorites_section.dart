import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_cubit.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:game_collection/src/people/user_collection_state.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Favorites" section of another person's profile (#1546): the entries
/// of their collection they have marked as a favorite, as far as this viewer
/// may see them, a few, then *Show more* in place. Its rows are the ones the
/// collection section draws under it.
///
/// Read from the server as it is first built, and never stored. Another
/// [remote] or [userId] is a first read again.
///
/// Until the first answer it draws nothing, and it draws nothing for none:
/// most people mark none, and the collection section already says so when
/// there is nothing at all. A read that failed says so, with its own retry,
/// and the heading stays over the loading state while the retry is out.
///
/// ## Keeping keyboard focus
///
/// Try again goes as the read starts, so it hands focus to the heading, which
/// is no Tab stop. *Show more* keeps focus while its page loads, and hands it
/// to the heading once the last page takes it away, since the rows take none.
/// Where the answer, or a read of another remote or user, takes what has focus
/// away with the heading, focus stays at the section's place, which is always
/// there, so that Tab goes on from it.
class UserFavoritesSection extends StatefulWidget {
  const UserFavoritesSection({
    required this.remote,
    required this.userId,
    super.key,
  });

  /// How many entries a page holds.
  static const int pageSize = 5;

  /// Key on the heading.
  static const Key headingKey = Key('user_favorites.heading');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('user_favorites.retry');

  /// Key on the *Show more* button.
  static const Key showMoreKey = Key('user_favorites.show_more');

  final GameCollectionRemoteDataSource remote;
  final String userId;

  @override
  State<UserFavoritesSection> createState() => _UserFavoritesSectionState();
}

class _UserFavoritesSectionState extends State<UserFavoritesSection> {
  late UserCollectionCubit _cubit;

  /// Whether the read that is out is a retry, which keeps the heading. The
  /// cubit says `loading` for a first read and a retry alike.
  bool _retrying = false;

  /// Round the whole section, which takes focus only when sent there.
  final FocusNode _section = FocusNode(
    debugLabel: 'UserFavoritesSection section',
    skipTraversal: true,
  );

  /// On the heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: 'UserFavoritesSection heading',
    skipTraversal: true,
  );

  /// Round *Show more*: it says whether focus is inside it, and takes none
  /// itself.
  final FocusNode _more = FocusNode(
    debugLabel: 'UserFavoritesSection more',
    skipTraversal: true,
    canRequestFocus: false,
  );

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(UserFavoritesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote == oldWidget.remote &&
        widget.userId == oldWidget.userId) {
      return;
    }
    // Everything goes until the new read answers.
    _keepPlace();
    _retrying = false;
    unawaited(_cubit.close());
    _cubit = _read();
  }

  UserCollectionCubit _read() {
    final cubit = UserCollectionCubit(
      remote: widget.remote,
      userId: widget.userId,
      pageSize: UserFavoritesSection.pageSize,
      favorite: true,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    _section.dispose();
    _heading.dispose();
    _more.dispose();
    super.dispose();
  }

  bool _drawsNothing(UserCollectionState state) => switch (state.status) {
    UserCollectionStatus.loading => !_retrying,
    UserCollectionStatus.failed => false,
    UserCollectionStatus.ready => state.rows.isEmpty && state.complete,
  };

  /// Before the frame that takes away the heading, and the buttons under it,
  /// while any of them may have focus.
  void _keepPlace() {
    if (_section.hasFocus) _section.requestFocus();
  }

  void _retry() {
    _heading.requestFocus();
    _retrying = true;
    unawaited(_cubit.load());
  }

  /// Hands focus on from what [state] takes away. Runs before the frame that
  /// does, while it still has it.
  void _follow(BuildContext context, UserCollectionState state) {
    if (state.status != UserCollectionStatus.loading) _retrying = false;
    if (_drawsNothing(state)) {
      _keepPlace();
    } else if (state.complete && _more.hasFocus) {
      handFocusOnAfterFrame(
        context,
        untouched: FocusManager.instance.primaryFocus,
        to: () => _heading,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);

    return Focus(
      focusNode: _section,
      includeSemantics: false,
      child: BlocConsumer<UserCollectionCubit, UserCollectionState>(
        bloc: _cubit,
        listener: _follow,
        builder: (context, state) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_drawsNothing(state)) ...[
              Focus(
                focusNode: _heading,
                child: BgeHeading(
                  l10n.favoritesHeading,
                  key: UserFavoritesSection.headingKey,
                  headingLevel: 2,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const BgeGap.sm(),
              ..._content(l10n, state),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _content(
    GameCollectionLocalizations l10n,
    UserCollectionState state,
  ) {
    switch (state.status) {
      case UserCollectionStatus.loading:
        return [
          Center(child: BgeLoadingState(label: l10n.userFavoritesLoading)),
        ];
      case UserCollectionStatus.failed:
        return [
          BgeInlineBanner(
            tone: BgeBannerTone.error,
            message: l10n.userFavoritesLoadFailed,
            reveal: false,
            action: TextButton(
              key: UserFavoritesSection.retryKey,
              onPressed: _retry,
              child: Text(l10n.userCollectionRetry),
            ),
          ),
        ];
      case UserCollectionStatus.ready:
        break;
    }

    final failed = state.moreStatus == UserCollectionMore.failed;
    return [
      for (final row in state.rows)
        UserCollectionRow(key: ValueKey(row.snapshot.entry.id), item: row),
      if (!state.complete) ...[
        if (state.rows.isNotEmpty) const BgeGap.xs(),
        Focus(
          key: const ValueKey('user_favorites.more'),
          focusNode: _more,
          includeSemantics: false,
          child: BgeLoadMoreFooter(
            label: failed
                ? l10n.userCollectionRetry
                : l10n.userCollectionShowMore,
            loadingLabel: l10n.userCollectionShowingMore,
            loading: state.moreStatus == UserCollectionMore.loading,
            failure: failed ? l10n.userCollectionMoreFailed : null,
            alignment: AlignmentDirectional.centerStart,
            buttonKey: UserFavoritesSection.showMoreKey,
            onPressed: () => unawaited(_cubit.loadMore()),
          ),
        ),
      ],
    ];
  }
}
