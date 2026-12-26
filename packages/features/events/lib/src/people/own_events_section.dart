import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_overview_bloc.dart';
import 'package:events/src/bloc/event_overview_event.dart';
import 'package:events/src/bloc/event_overview_state.dart';
import 'package:events/src/overview/event_groups.dart';
import 'package:events/src/widgets/event_row.dart';
import 'package:events/src/widgets/event_section_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Upcoming events" section of your own profile (#1477): the upcoming
/// events you created, soonest first, how many of them are set to Private,
/// and *See all* when there are more than it shows.
///
/// These are the ones a visitor to your profile is served. Events you only
/// attend, cancelled ones and ones with no confirmed date are left out.
///
/// ## The states
///
/// Read from this device's cache, so it works offline. The overview's bloc
/// (`EventOverviewBloc`) drives it, so the first fill, the clock and the
/// retry behave as they do on Home, and a row leaves as its event ends.
///
/// - **A spinner** until the cache answers, and while it holds none of your
///   upcoming events and no pass has landed to say there are none.
/// - **The rows**, as they land, with no number beside them during a first
///   fill. When a pass failed before any had landed, a banner over them says
///   they may be out of date, with the failed read's retry. They are counted
///   under it: nothing here remembers an earlier session's pass (#771), so an
///   offline start over a full cache reads the same as a first fill that
///   failed part way, and is far the likelier.
/// - **"Nothing to show"** once a pass has confirmed there are none.
/// - **The failed read**, with a retry where a pass can run, when the cache
///   couldn't be read, or when a pass failed before any had landed and there
///   is nothing of yours to show. It is never mistaken for empty. The retry
///   keeps its place while the pass runs, and hands focus to the section's
///   heading if it had it when it goes. A retry over a cache that no pass has
///   landed in, holding nothing of yours, returns to the spinner instead, as
///   a first fill does.
///
/// ## Keeping keyboard focus
///
/// A row's event can leave the section while the page its row opened is up, as
/// when it is cancelled or deleted there ([BgeOpenedRowWatch]), or while the
/// row has focus here, as when it ends. Focus then goes to the row after it,
/// else the nearest before it, else the heading.
///
/// [repository] and [userId] make the section's bloc, and new ones make a new
/// bloc. [households], [hydration], [onRetry] and [now] are read with them.
class OwnEventsSection extends StatefulWidget {
  const OwnEventsSection({
    required this.repository,
    required this.userId,
    required this.onOpen,
    required this.onSeeAll,
    this.households,
    this.hydration,
    this.onRetry,
    this.now,
    super.key,
  });

  /// How many events the section shows.
  static const int previewCount = 5;

  /// Key on the heading.
  static const Key headingKey = Key('own_events.heading');

  /// Key on the line saying how many events are set to Private.
  static const Key privateKey = Key('own_events.private');

  /// Key on the *See all* button.
  static const Key seeAllKey = Key('own_events.see_all');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('own_events.retry');

  /// The debug label of the heading's focus node, where a retry leaves focus.
  static const String headingFocusLabel = 'OwnEventsSection heading';

  /// Key on the row of the event [eventId].
  static Key rowKey(String eventId) => ValueKey('own_events.row_$eventId');

  /// The user-session event repository. Read-only here.
  final EventRepository repository;

  /// The signed-in user, whose own events are listed.
  final String userId;

  /// Makes a stream of the cached households, for each row's household name.
  /// Null shows no names.
  final Stream<List<Household>>? Function()? households;

  /// What the events' hydrate is doing, when this composition runs one. Null
  /// reads as settled rather than as loading forever.
  final Stream<Hydration>? hydration;

  /// Runs one more hydrate pass, for the failed read's retry. Null offers no
  /// button.
  final Future<void> Function()? onRetry;

  /// Opens one event.
  final void Function(BuildContext context, String eventId) onOpen;

  /// Opens the events screen.
  final VoidCallback onSeeAll;

  /// The clock the events are grouped against. Defaults to the device's.
  final DateTime Function()? now;

  @override
  State<OwnEventsSection> createState() => _OwnEventsSectionState();
}

class _OwnEventsSectionState extends State<OwnEventsSection> {
  late EventOverviewBloc _bloc;

  /// What the hydrate last said, noted on its way to the bloc: its states
  /// don't say whether a pass has ever landed.
  Hydration? _hydration;

  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: OwnEventsSection.headingFocusLabel,
    skipTraversal: true,
  );

  /// Round the failed read's banner: it says whether focus is inside it, and
  /// takes none itself.
  final FocusNode _retryArea = FocusNode(
    debugLabel: 'OwnEventsSection retry',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Round each row: it says whether focus is inside it, and takes none
  /// itself.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'OwnEventsSection row',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// On the event whose row opened the page above.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) {
      final shown = _shownIds(_bloc.state);
      if (shown == null) return BgeRowStanding.unknown;
      return shown.contains(id) ? BgeRowStanding.listed : BgeRowStanding.gone;
    },
    target: _firstShown,
  );

  /// The events whose rows the last build drew, in order.
  List<String> _listed = const [];

  @override
  void initState() {
    super.initState();
    _bloc = _read();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(OwnEventsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository == oldWidget.repository &&
        widget.userId == oldWidget.userId) {
      return;
    }
    unawaited(_bloc.close());
    _hydration = null;
    _bloc = _read();
  }

  EventOverviewBloc _read() {
    final OwnEventsSection(:repository, :userId) = widget;
    return EventOverviewBloc(
      repository: repository,
      logger: BgeLogger('bge.events.own'),
      items: () => repository.watchAttendingEventListItems().map(
        (items) => [
          for (final item in items)
            if (item.event.createdById == userId) item,
        ],
      ),
      households: widget.households?.call(),
      hydration: widget.hydration?.map((hydration) => _hydration = hydration),
      onRetry: widget.onRetry,
      now: widget.now,
    );
  }

  @override
  void dispose() {
    _watch.dispose();
    unawaited(_bloc.close());
    _heading.dispose();
    _retryArea.dispose();
    _rows.dispose();
    super.dispose();
  }

  /// Whether a pass has landed, so that an empty list is an answer.
  bool get _confirmed =>
      widget.hydration == null || (_hydration?.everRefreshed ?? false);

  /// The failed read [state] shows, with whether its retry is running, or
  /// null where it shows none.
  ({bool retrying})? _failedRead(EventOverviewState state) => switch (state) {
    EventOverviewError(:final retrying) => (retrying: retrying),
    EventOverviewReady(
      :final groups,
      refreshFailed: true,
      :final refreshing,
    )
        when groups.stillHappening.isEmpty && !_confirmed =>
      (retrying: refreshing),
    _ => null,
  };

  /// The banner over the rows [state] shows after a pass failed with none
  /// landed, so that they may be part of the list, with whether its retry is
  /// running. Null where there is none.
  ({bool retrying})? _outdated(EventOverviewState state) => switch (state) {
    EventOverviewReady(
      :final groups,
      refreshFailed: true,
      :final refreshing,
    )
        when groups.stillHappening.isNotEmpty && !_confirmed =>
      (retrying: refreshing),
    _ => null,
  };

  /// The events [state] shows a row for, or null where it can't say: they are
  /// being read, or the read failed.
  List<String>? _shownIds(EventOverviewState state) {
    if (_failedRead(state) != null) return null;
    final rows = switch (state) {
      EventOverviewReady(:final groups) => groups.stillHappening,
      _ => const <EventRow>[],
    };
    if (rows.isEmpty) {
      return state is EventOverviewReady && !state.firstFill && _confirmed
          ? const []
          : null;
    }
    return [
      for (final row in rows.take(OwnEventsSection.previewCount)) row.event.id,
    ];
  }

  /// The first of [candidates] whose row is shown, else the heading.
  FocusNode _firstShown(List<String> candidates) {
    final shown = _shownIds(_bloc.state) ?? const [];
    for (final id in candidates) {
      if (!shown.contains(id)) continue;
      final row = _rows[id]?.traversalDescendants.firstOrNull;
      if (row != null) return row;
    }
    return _heading;
  }

  /// Hands focus on from a control that [state] takes away. Runs before the
  /// frame that does, while the control still has it.
  void _follow(BuildContext context, EventOverviewState state) {
    _watch.listChanged(before: _listed);
    if (_retryArea.hasFocus &&
        _failedRead(state) == null &&
        _outdated(state) == null) {
      handFocusOnAfterFrame(
        context,
        untouched: FocusManager.instance.primaryFocus,
        to: () => (_heading.context?.mounted ?? false) && !_retryArea.hasFocus
            ? _heading
            : null,
      );
      return;
    }
    final row = _rows.focused;
    if (row == null || (_shownIds(state)?.contains(row) ?? false)) return;
    final candidates = rowsAround(_listed, row);
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _firstShown(candidates),
    );
  }

  /// Opens [eventId], and keeps watch on its row.
  void _open(BuildContext context, String eventId) {
    _watch.open(eventId, focused: _rows[eventId]?.hasFocus ?? false);
    widget.onOpen(context, eventId);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);

    return BlocConsumer<EventOverviewBloc, EventOverviewState>(
      bloc: _bloc,
      listener: _follow,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            focusNode: _heading,
            child: BgeHeading(
              l10n.ownEventsHeading,
              key: OwnEventsSection.headingKey,
              headingLevel: 2,
              style: theme.textTheme.titleLarge,
            ),
          ),
          const BgeGap.sm(),
          ..._content(l10n, theme, state),
        ],
      ),
    );
  }

  List<Widget> _content(
    EventsLocalizations l10n,
    ThemeData theme,
    EventOverviewState state,
  ) {
    _listed = _shownIds(state) ?? const [];
    Widget banner(String message, {required bool retrying}) => Focus(
      focusNode: _retryArea,
      child: BgeRefreshBanner(
        retryKey: OwnEventsSection.retryKey,
        failedMessage: message,
        inProgressLabel: l10n.eventsRefreshInProgress,
        retryLabel: l10n.eventsRefreshRetry,
        refreshing: retrying,
        onRetry: _bloc.canRetry
            ? () => _bloc.add(const EventOverviewRetryRequested())
            : null,
      ),
    );
    if (_failedRead(state) case (:final retrying)) {
      return [banner(l10n.ownEventsLoadFailed, retrying: retrying)];
    }

    final rows = switch (state) {
      EventOverviewReady(:final groups) => groups.stillHappening,
      _ => const <EventRow>[],
    };
    if (rows.isEmpty) {
      return [
        if (state is EventOverviewReady && !state.firstFill && _confirmed)
          BgeEmptyState(title: l10n.ownEventsEmpty)
        else
          EventSectionSpinner(label: l10n.eventsLoading),
      ];
    }

    final firstFill = state is EventOverviewReady && state.firstFill;
    final private = rows
        .where((row) => row.event.reach == Reach.private)
        .length;
    final shown = rows.take(OwnEventsSection.previewCount).toList();
    final now = widget.now ?? DateTime.now;
    return [
      if (_outdated(state) case (:final retrying)) ...[
        banner(l10n.eventsRefreshFailed, retrying: retrying),
        const BgeGap.sm(),
      ],
      if (!firstFill && private > 0) ...[
        Text(
          l10n.ownEventsPrivate(private, l10n.eventsReachPrivate),
          key: OwnEventsSection.privateKey,
          style: theme.textTheme.bodyMedium,
        ),
        const BgeGap.sm(),
      ],
      for (final row in shown)
        Focus(
          key: ValueKey(row.event.id),
          focusNode: _rows.of(row.event.id),
          includeSemantics: false,
          child: KeyedSubtree(
            key: OwnEventsSection.rowKey(row.event.id),
            child: EventRowTile(
              row: row,
              now: now,
              onOpen: _open,
              separated: !identical(row, shown.last),
            ),
          ),
        ),
      if (rows.length > OwnEventsSection.previewCount) ...[
        const BgeGap.xs(),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: OwnEventsSection.seeAllKey,
            onPressed: widget.onSeeAll,
            child: Text(l10n.ownEventsSeeAll),
          ),
        ),
      ],
    ];
  }
}
