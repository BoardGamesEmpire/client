import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/people/user_events_cubit.dart';
import 'package:events/src/widgets/event_row.dart';
import 'package:events/src/widgets/event_section_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Upcoming events" section of another person's profile (#1330): the
/// upcoming events they created that the viewer may read, soonest first, a
/// few, then *Show more* in place. Every row opens its event.
///
/// Read from the server as it is first built, and never stored. Another
/// [remote] or [userId], as after the active server changes, is read afresh,
/// and the one before is never asked again. Nothing is read again while the
/// section is up, so an event that ends meanwhile stays listed.
///
/// Empty reads "Nothing to show", which is no error: the person may have
/// none, or share none with this viewer. A read that failed says so, with its
/// own retry, and is never mistaken for empty. While there are more pages,
/// *Show more* shows even where no row does.
///
/// ## Keeping keyboard focus
///
/// Try again goes as the read starts, and would take focus with it, so it
/// hands focus to the section's heading, which is no Tab stop but is always
/// there. *Show more* keeps focus while its page loads, and once it goes hands
/// focus to the first row that page brought, or to the heading where it
/// brought none.
class UserEventsSection extends StatefulWidget {
  const UserEventsSection({
    required this.remote,
    required this.userId,
    required this.onOpen,
    this.now,
    super.key,
  });

  /// How many events a page holds.
  static const int pageSize = 5;

  /// Key on the heading.
  static const Key headingKey = Key('user_events.heading');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('user_events.retry');

  /// Key on the *Show more* button.
  static const Key showMoreKey = Key('user_events.show_more');

  /// Key on the empty state.
  static const Key emptyKey = Key('user_events.empty');

  /// The debug label of the heading's focus node.
  static const String headingFocusLabel = 'UserEventsSection heading';

  /// Key round the row of the event [eventId].
  static Key rowKey(String eventId) => ValueKey('user_events.row_$eventId');

  final EventRemoteDataSource remote;
  final String userId;

  /// Opens one event.
  final void Function(BuildContext context, String eventId) onOpen;

  /// The clock an event has ended by. Defaults to the device's.
  final DateTime Function()? now;

  @override
  State<UserEventsSection> createState() => _UserEventsSectionState();
}

class _UserEventsSectionState extends State<UserEventsSection> {
  late UserEventsCubit _cubit;

  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: UserEventsSection.headingFocusLabel,
    skipTraversal: true,
  );

  /// Round *Show more*: it says whether focus is inside it, and takes none
  /// itself.
  final FocusNode _more = FocusNode(
    debugLabel: 'UserEventsSection more',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round each row, to find the control in it.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'UserEventsSection row',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// How many rows were listed as *Show more* was last pressed.
  int _shownBeforeMore = 0;

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didUpdateWidget(UserEventsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote == oldWidget.remote &&
        widget.userId == oldWidget.userId) {
      return;
    }
    // Another server's client, or another person: read afresh, and never go
    // on asking the one before.
    unawaited(_cubit.close());
    _cubit = _read();
    _rows.keepOnly(() => {for (final row in _cubit.state.rows) row.event.id});
  }

  UserEventsCubit _read() {
    final cubit = UserEventsCubit(
      remote: widget.remote,
      userId: widget.userId,
      pageSize: UserEventsSection.pageSize,
      now: widget.now,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    _heading.dispose();
    _more.dispose();
    _rows.dispose();
    super.dispose();
  }

  void _retry() {
    _heading.requestFocus();
    unawaited(_cubit.load());
  }

  void _showMore() {
    _shownBeforeMore = _cubit.state.rows.length;
    unawaited(_cubit.loadMore());
  }

  /// Hands focus on from *Show more* as the last page lands. Runs before the
  /// frame that takes the button away, while it has the focus.
  void _follow(BuildContext context, UserEventsState state) {
    if (!state.complete || !_more.hasFocus) return;
    final first = state.rows.elementAtOrNull(_shownBeforeMore)?.event.id;
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () =>
          (first == null
              ? null
              : _rows[first]?.traversalDescendants.firstOrNull) ??
          _heading,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);

    return BlocConsumer<UserEventsCubit, UserEventsState>(
      bloc: _cubit,
      listener: _follow,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            focusNode: _heading,
            child: BgeHeading(
              l10n.userEventsHeading,
              key: UserEventsSection.headingKey,
              headingLevel: 2,
              style: theme.textTheme.titleLarge,
            ),
          ),
          const BgeGap.sm(),
          ..._content(l10n, state),
        ],
      ),
    );
  }

  List<Widget> _content(EventsLocalizations l10n, UserEventsState state) {
    switch (state.status) {
      case UserEventsStatus.loading:
        return [EventSectionSpinner(label: l10n.userEventsLoading)];
      case UserEventsStatus.failed:
        return [
          BgeInlineBanner(
            tone: BgeBannerTone.error,
            message: l10n.userEventsLoadFailed,
            reveal: false,
            action: TextButton(
              key: UserEventsSection.retryKey,
              onPressed: _retry,
              child: Text(l10n.userEventsRetry),
            ),
          ),
        ];
      case UserEventsStatus.ready:
        break;
    }

    final rows = state.rows;
    final now = widget.now ?? DateTime.now;
    final failed = state.moreStatus == UserEventsMore.failed;
    return [
      if (rows.isEmpty && state.complete)
        BgeEmptyState(
          key: UserEventsSection.emptyKey,
          title: l10n.userEventsEmpty,
        ),
      for (final row in rows)
        Focus(
          key: UserEventsSection.rowKey(row.event.id),
          focusNode: _rows.of(row.event.id),
          includeSemantics: false,
          child: EventRowTile(
            row: row,
            now: now,
            onOpen: widget.onOpen,
            separated: !identical(row, rows.last),
          ),
        ),
      if (!state.complete) ...[
        if (rows.isNotEmpty) const BgeGap.xs(),
        Focus(
          key: const ValueKey('user_events.more'),
          focusNode: _more,
          includeSemantics: false,
          child: BgeLoadMoreFooter(
            label: failed ? l10n.userEventsRetry : l10n.userEventsShowMore,
            loadingLabel: l10n.userEventsShowingMore,
            loading: state.moreStatus == UserEventsMore.loading,
            failure: failed ? l10n.userEventsMoreFailed : null,
            alignment: AlignmentDirectional.centerStart,
            buttonKey: UserEventsSection.showMoreKey,
            onPressed: _showMore,
          ),
        ),
      ],
    ];
  }
}
