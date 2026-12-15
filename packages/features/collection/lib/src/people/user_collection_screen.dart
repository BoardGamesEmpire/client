import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/medium_label.dart';
import 'package:game_collection/src/people/user_collection_cubit.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:game_collection/src/people/user_collection_state.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Another person's whole collection (#540), a page at a time, opened from
/// the preview on their profile.
///
/// Titled with their name, or "Their collection" when the opener has none. A
/// medium filter, with a choice for every medium, narrows the list. The
/// server offers no search or sort here, so none is shown, and the store
/// filter waits for a client list of stores (#1244).
///
/// *Show more* reads the next page. When that fails the rows already shown
/// stay, the button reads *Try again*, and the page's footer says so, as the
/// answer to an action on a list of any length. A read of the first page that
/// fails is the shared error state, with a retry, and is never shown as an
/// empty collection. Nothing to show is the shared empty state, which is
/// announced, as it comes up after a filter is chosen.
///
/// Try again goes as the read starts, and would take focus with it, so it
/// hands focus to the page's title, which is no Tab stop but is always there.
///
/// Nothing is stored: the screen keeps the rows in memory until it is left.
/// Another [remote] or [userId], as after the active server changes, starts
/// over with a fresh read, and the one before is never asked again.
class UserCollectionScreen extends StatefulWidget {
  const UserCollectionScreen({
    required this.remote,
    required this.userId,
    required this.personName,
    super.key,
  });

  /// Key on a medium choice, by its medium; the *All* choice is [allKey].
  static Key mediumKey(GameMedium medium) =>
      Key('user_collection.medium.${medium.name}');

  /// Key on the *All* choice of the medium filter.
  static const Key allKey = Key('user_collection.medium.all');

  /// Key on *Show more*, which reads *Try again* after a page failed.
  static const Key showMoreKey = Key('user_collection.show_more');

  /// Key on the retry button of a failed first page.
  static const Key retryKey = Key('user_collection.retry');

  /// Key on the empty state.
  static const Key emptyKey = Key('user_collection.empty');

  /// Key on the error state of a failed first page.
  static const Key errorKey = Key('user_collection.error');

  /// Key on the footer's banner that says the next page failed.
  static const Key moreFailedKey = Key('user_collection.more_failed');

  /// The debug label of the title's focus node, where a retry leaves focus.
  static const String titleFocusLabel = 'UserCollectionScreen title';

  final GameCollectionRemoteDataSource remote;
  final String userId;

  /// The person's name, or null where the opener has none to give.
  final String? personName;

  @override
  State<UserCollectionScreen> createState() => _UserCollectionScreenState();
}

class _UserCollectionScreenState extends State<UserCollectionScreen> {
  late UserCollectionCubit _cubit;

  /// On the page's title, which takes focus only when sent there.
  final FocusNode _title = FocusNode(
    debugLabel: UserCollectionScreen.titleFocusLabel,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(UserCollectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote == oldWidget.remote &&
        widget.userId == oldWidget.userId) {
      return;
    }
    // Another server's client, or another person: read afresh, and never
    // go on asking the one before.
    unawaited(_cubit.close());
    _cubit = _read();
  }

  UserCollectionCubit _read() {
    final cubit = UserCollectionCubit(
      remote: widget.remote,
      userId: widget.userId,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    _title.dispose();
    super.dispose();
  }

  void _retry() {
    _title.requestFocus();
    unawaited(_cubit.load());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final name = widget.personName;
    final inset = tokens.spaceLg;

    return BlocBuilder<UserCollectionCubit, UserCollectionState>(
      bloc: _cubit,
      builder: (context, state) => BgePage.slivers(
        title: Focus(
          focusNode: _title,
          child: Text(
            name == null
                ? l10n.userCollectionTitleUnnamed
                : l10n.userCollectionTitle(name),
          ),
        ),
        semanticChildCount: state.rows.length,
        // The bottom inset ends the slivers instead. The page would put it
        // around the footer, which would then be a band with nothing in it.
        padding: EdgeInsets.fromLTRB(inset, inset, inset, 0),
        // What a failed next page says: the answer to an action on a list of
        // any length, always built and on screen. On every build, so the page
        // keeps one shape as it comes and goes.
        footer: state.moreStatus == UserCollectionMore.failed
            ? Padding(
                padding: EdgeInsets.only(
                  top: tokens.spaceSm,
                  bottom: tokens.spaceLg,
                ),
                child: BgeInlineBanner(
                  key: UserCollectionScreen.moreFailedKey,
                  tone: BgeBannerTone.error,
                  message: l10n.userCollectionMoreFailed,
                ),
              )
            : const SizedBox.shrink(),
        slivers: [
          SliverToBoxAdapter(
            child: _MediumFilter(
              medium: state.medium,
              onChanged: (medium) => unawaited(_cubit.filterByMedium(medium)),
            ),
          ),
          const SliverToBoxAdapter(child: BgeGap.md()),
          switch (state.status) {
            UserCollectionStatus.loading => BgeStateSliver(
              child: BgeLoadingState(label: l10n.userCollectionLoading),
            ),
            UserCollectionStatus.failed => BgeStateSliver(
              child: BgeErrorState(
                key: UserCollectionScreen.errorKey,
                icon: Icons.cloud_off_outlined,
                title: l10n.userCollectionLoadFailed,
                body: l10n.userCollectionLoadFailedBody,
                retryLabel: l10n.userCollectionRetry,
                retryKey: UserCollectionScreen.retryKey,
                onRetry: _retry,
              ),
            ),
            UserCollectionStatus.ready when state.rows.isEmpty =>
              BgeStateSliver(
                child: BgeEmptyState(
                  key: UserCollectionScreen.emptyKey,
                  title: l10n.userCollectionEmpty,
                ),
              ),
            UserCollectionStatus.ready => BgeKeyedSliverList(
              items: state.rows,
              keyOf: (row) => ValueKey(row.snapshot.entry.id),
              itemBuilder: (context, row) => UserCollectionRow(item: row),
            ),
          },
          if (state.status == UserCollectionStatus.ready && !state.complete)
            SliverToBoxAdapter(
              child: _More(state: state, onPressed: _cubit.loadMore),
            ),
          const SliverToBoxAdapter(child: BgeGap.lg()),
        ],
      ),
    );
  }
}

/// The choices of medium: every medium, then each [GameMedium].
class _MediumFilter extends StatelessWidget {
  const _MediumFilter({required this.medium, required this.onChanged});

  final GameMedium? medium;
  final ValueChanged<GameMedium?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final tokens = BgeTokens.of(context);

    Widget chip(Key key, String label, GameMedium? choice) => ChoiceChip(
      key: key,
      chipAnimationStyle: BgeMotion.chipAnimationStyleOf(context),
      // The label can't wrap in a chip: it scales down to fit instead.
      label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
      selected: medium == choice,
      onSelected: (_) => onChanged(choice),
    );

    return Wrap(
      spacing: tokens.spaceSm,
      runSpacing: tokens.spaceSm,
      children: [
        chip(UserCollectionScreen.allKey, l10n.userCollectionFilterAll, null),
        for (final choice in GameMedium.values)
          chip(
            UserCollectionScreen.mediumKey(choice),
            mediumLabel(l10n, choice),
            choice,
          ),
      ],
    );
  }
}

/// *Show more* under the rows.
///
/// One button throughout, so that it keeps its focus: it reads *Try again*
/// after a failed page, and is inert while a page is read.
class _More extends StatelessWidget {
  const _More({required this.state, required this.onPressed});

  final UserCollectionState state;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final loading = state.moreStatus == UserCollectionMore.loading;
    final label = loading
        ? l10n.userCollectionShowingMore
        : state.moreStatus == UserCollectionMore.failed
        ? l10n.userCollectionRetry
        : l10n.userCollectionShowMore;

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: BgeInertButton(
        inert: loading,
        label: label,
        onPressed: () => unawaited(onPressed()),
        builder: (context, focusNode, onPressed) => OutlinedButton(
          key: UserCollectionScreen.showMoreKey,
          focusNode: focusNode,
          onPressed: onPressed,
          child: Text(label),
        ),
      ),
    );
  }
}
