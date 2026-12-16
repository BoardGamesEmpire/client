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

/// The section of another person's profile that previews their collection
/// (#540): how many games it holds, the first few, and *See all* when there
/// are more.
///
/// Read from the server as it is first built, and never stored: each visit
/// to the profile reads it afresh. Another [remote] or [userId], as after the
/// active server changes, is read afresh too, and the one before is never
/// asked again.
///
/// Empty reads "Nothing to show", which is no error: the person may own
/// nothing, or share nothing with this viewer. A read that failed says so,
/// with its own retry, and is never mistaken for empty.
///
/// Try again goes as the read starts, and would take focus with it, so it
/// hands focus to the section's heading, which is no Tab stop but is always
/// there.
///
/// Creates its own cubit, so it works under any profile page.
class UserCollectionPreview extends StatefulWidget {
  const UserCollectionPreview({
    required this.remote,
    required this.userId,
    required this.onSeeAll,
    super.key,
  });

  /// How many entries the preview shows.
  static const int previewCount = 5;

  /// Key on the heading.
  static const Key headingKey = Key('user_collection_preview.heading');

  /// Key on the *See all* button.
  static const Key seeAllKey = Key('user_collection_preview.see_all');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('user_collection_preview.retry');

  /// Key on the empty state.
  static const Key emptyKey = Key('user_collection_preview.empty');

  /// The debug label of the heading's focus node, where a retry leaves focus.
  static const String headingFocusLabel = 'UserCollectionPreview heading';

  final GameCollectionRemoteDataSource remote;
  final String userId;

  /// Opens the person's whole collection.
  final VoidCallback onSeeAll;

  @override
  State<UserCollectionPreview> createState() => _UserCollectionPreviewState();
}

class _UserCollectionPreviewState extends State<UserCollectionPreview> {
  late UserCollectionCubit _cubit;

  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: UserCollectionPreview.headingFocusLabel,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(UserCollectionPreview oldWidget) {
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
      pageSize: UserCollectionPreview.previewCount,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    _heading.dispose();
    super.dispose();
  }

  void _retry() {
    _heading.requestFocus();
    unawaited(_cubit.load());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);

    return BlocBuilder<UserCollectionCubit, UserCollectionState>(
      bloc: _cubit,
      builder: (context, state) {
        final total = state.total;
        final rows = state.rows.take(UserCollectionPreview.previewCount);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              focusNode: _heading,
              child: BgeHeading(
                l10n.userCollectionHeading,
                key: UserCollectionPreview.headingKey,
                headingLevel: 2,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const BgeGap.sm(),
            ...switch (state.status) {
              UserCollectionStatus.loading => [
                Center(
                  child: BgeLoadingState(label: l10n.userCollectionLoading),
                ),
              ],
              UserCollectionStatus.failed => [
                BgeInlineBanner(
                  tone: BgeBannerTone.error,
                  message: l10n.userCollectionLoadFailed,
                  reveal: false,
                  action: TextButton(
                    key: UserCollectionPreview.retryKey,
                    onPressed: _retry,
                    child: Text(l10n.userCollectionRetry),
                  ),
                ),
              ],
              UserCollectionStatus.ready when rows.isEmpty => [
                BgeEmptyState(
                  key: UserCollectionPreview.emptyKey,
                  title: l10n.userCollectionEmpty,
                ),
              ],
              UserCollectionStatus.ready => [
                if (total != null) ...[
                  Text(
                    l10n.userCollectionCount(total),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const BgeGap.sm(),
                ],
                for (final row in rows)
                  UserCollectionRow(
                    key: ValueKey(row.snapshot.entry.id),
                    item: row,
                  ),
                if (total != null &&
                    total > UserCollectionPreview.previewCount) ...[
                  const BgeGap.xs(),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton(
                      key: UserCollectionPreview.seeAllKey,
                      onPressed: widget.onSeeAll,
                      child: Text(l10n.userCollectionSeeAll),
                    ),
                  ),
                ],
              ],
            },
          ],
        );
      },
    );
  }
}
