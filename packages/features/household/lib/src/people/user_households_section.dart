import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:household/src/people/user_households_cubit.dart';
import 'package:household/src/widgets/household_row.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Households" section of another person's profile (#1330): their
/// households that the viewer may read, a few, then *Show more* in place.
///
/// Read from the server as it is first built, and never stored. Another
/// [remote] or [userId], as after the active server changes, is read afresh,
/// and the one before is never asked again.
///
/// Empty reads "Nothing to show", which is no error: the person may belong to
/// none, or share none with this viewer. A read that failed says so, with its
/// own retry, and is never mistaken for empty.
///
/// A household the viewer belongs to, as [ownHouseholds] has it, opens. Any
/// other is content: no tap, no focus stop, and nothing that says why. It
/// becomes a button if the viewer joins it while the section is up.
///
/// ## Keeping keyboard focus
///
/// Focus goes to the section's heading, which is no Tab stop but is always
/// there, when Try again goes as the read starts, and when the viewer leaves
/// the household whose row has it, or whose page the row opened
/// ([BgeOpenedRowWatch]). *Show more* keeps focus while its page
/// loads, and once it goes hands focus to the first row that page brought, or
/// to the heading where that row takes none.
class UserHouseholdsSection extends StatefulWidget {
  const UserHouseholdsSection({
    required this.remote,
    required this.userId,
    required this.ownHouseholds,
    required this.onOpen,
    super.key,
  });

  /// How many households a page holds.
  static const int pageSize = 5;

  /// Key on the heading.
  static const Key headingKey = Key('user_households.heading');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('user_households.retry');

  /// Key on the *Show more* button.
  static const Key showMoreKey = Key('user_households.show_more');

  /// Key on the empty state.
  static const Key emptyKey = Key('user_households.empty');

  /// The debug label of the heading's focus node.
  static const String headingFocusLabel = 'UserHouseholdsSection heading';

  /// Key on the row of the household [householdId].
  static Key rowKey(String householdId) =>
      ValueKey('user_households.row_$householdId');

  final HouseholdRemoteDataSource remote;
  final String userId;

  /// Makes a stream of the viewer's own households. Read with [remote] and
  /// [userId], and only then.
  final Stream<List<Household>> Function() ownHouseholds;

  /// Opens one household the viewer belongs to.
  final void Function(BuildContext context, String householdId) onOpen;

  @override
  State<UserHouseholdsSection> createState() => _UserHouseholdsSectionState();
}

class _UserHouseholdsSectionState extends State<UserHouseholdsSection> {
  late UserHouseholdsCubit _cubit;

  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: UserHouseholdsSection.headingFocusLabel,
    skipTraversal: true,
  );

  /// Round *Show more*: it says whether focus is inside it, and takes none
  /// itself.
  final FocusNode _more = FocusNode(
    debugLabel: 'UserHouseholdsSection more',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round each row, as [_more] is round the button.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'UserHouseholdsSection row',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// On the row that opened a household's page, which can take the button
  /// away: the viewer may leave the household there.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) {
      final state = _cubit.state;
      if (state.status != UserHouseholdsStatus.ready) {
        return BgeRowStanding.unknown;
      }
      return state.own.contains(id) &&
              state.households.any((household) => household.id == id)
          ? BgeRowStanding.listed
          : BgeRowStanding.gone;
    },
    target: (_) => _heading,
  );

  /// The households whose rows the last build made buttons.
  Set<String> _openable = const {};

  /// How many rows were listed as *Show more* was last pressed.
  int _shownBeforeMore = 0;

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(UserHouseholdsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote == oldWidget.remote &&
        widget.userId == oldWidget.userId) {
      return;
    }
    // Another server's client, or another person: read afresh, and never go
    // on asking the one before.
    unawaited(_cubit.close());
    _cubit = _read();
    _rows.keepOnly(
      () => {for (final household in _cubit.state.households) household.id},
    );
  }

  UserHouseholdsCubit _read() {
    final cubit = UserHouseholdsCubit(
      remote: widget.remote,
      userId: widget.userId,
      ownHouseholds: widget.ownHouseholds(),
      pageSize: UserHouseholdsSection.pageSize,
    );
    unawaited(cubit.load());
    return cubit;
  }

  @override
  void dispose() {
    _watch.dispose();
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
    _shownBeforeMore = _cubit.state.households.length;
    unawaited(_cubit.loadMore());
  }

  void _open(BuildContext context, String householdId) {
    _watch.open(householdId);
    widget.onOpen(context, householdId);
  }

  /// Hands focus on from a control that [state] takes away. Runs before the
  /// frame that does, while the control still has it.
  void _follow(BuildContext context, UserHouseholdsState state) {
    _watch.listChanged();
    final row = _rows.focused;
    // A row that never was a button has nothing to lose, though directional
    // navigation gives it focus too.
    if (row != null && _openable.contains(row) && !state.own.contains(row)) {
      handFocusOnAfterFrame(
        context,
        // A row that stops being a button keeps focus until after the frame.
        untouched: FocusManager.instance.primaryFocus,
        to: () => _cubit.state.own.contains(row) ? null : _heading,
      );
    } else if (state.complete && _more.hasFocus) {
      final first = state.households.elementAtOrNull(_shownBeforeMore)?.id;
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
  }

  @override
  Widget build(BuildContext context) {
    final l10n = HouseholdLocalizations.of(context);
    final theme = Theme.of(context);

    return BlocConsumer<UserHouseholdsCubit, UserHouseholdsState>(
      bloc: _cubit,
      listener: _follow,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            focusNode: _heading,
            child: BgeHeading(
              l10n.userHouseholdsHeading,
              key: UserHouseholdsSection.headingKey,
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

  List<Widget> _content(
    HouseholdLocalizations l10n,
    UserHouseholdsState state,
  ) {
    switch (state.status) {
      case UserHouseholdsStatus.loading:
        return [
          Center(child: BgeLoadingState(label: l10n.userHouseholdsLoading)),
        ];
      case UserHouseholdsStatus.failed:
        return [
          BgeInlineBanner(
            tone: BgeBannerTone.error,
            message: l10n.userHouseholdsLoadFailed,
            reveal: false,
            action: TextButton(
              key: UserHouseholdsSection.retryKey,
              onPressed: _retry,
              child: Text(l10n.userHouseholdsRetry),
            ),
          ),
        ];
      case UserHouseholdsStatus.ready:
        break;
    }

    final households = state.households;
    _openable = state.own;
    final failed = state.moreStatus == UserHouseholdsMore.failed;
    return [
      if (households.isEmpty && state.complete)
        BgeEmptyState(
          key: UserHouseholdsSection.emptyKey,
          title: l10n.userHouseholdsEmpty,
        ),
      for (final household in households)
        Focus(
          key: ValueKey(household.id),
          focusNode: _rows.of(household.id),
          includeSemantics: false,
          child: HouseholdRow(
            key: UserHouseholdsSection.rowKey(household.id),
            household: household,
            onOpen: state.own.contains(household.id) ? _open : null,
          ),
        ),
      if (!state.complete) ...[
        if (households.isNotEmpty) const BgeGap.xs(),
        Focus(
          key: const ValueKey('user_households.more'),
          focusNode: _more,
          includeSemantics: false,
          child: BgeLoadMoreFooter(
            label: failed
                ? l10n.userHouseholdsRetry
                : l10n.userHouseholdsShowMore,
            loadingLabel: l10n.userHouseholdsShowingMore,
            loading: state.moreStatus == UserHouseholdsMore.loading,
            failure: failed ? l10n.userHouseholdsMoreFailed : null,
            alignment: AlignmentDirectional.centerStart,
            buttonKey: UserHouseholdsSection.showMoreKey,
            onPressed: _showMore,
          ),
        ),
      ],
    ];
  }
}
