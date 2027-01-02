import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_poll_state.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:events/src/detail/event_status_now.dart';
import 'package:events/src/screens/event_detail_screen.dart';
import 'package:events/src/widgets/event_date_poll.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:events/src/widgets/event_outside_lines.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The top of an event's detail (#498): its title, as the page's heading,
/// then what kind of event it is and where it stands, whose it is, who may
/// see it, where, its link and description, and what the viewer is at it.
///
/// Where it stands is worked out from its dates as of [now]
/// ([eventStatusAt]), since the cached status goes stale as they pass
/// (#502). A cancelled event says so in a sentence of its own, with the
/// reason under it where one was given, so that the cancel is read in
/// words and not only in the status word beside the type. An archived event
/// that was cancelled first says so too, beside its Archived status.
///
/// A line with nothing to say is left out. An unknown type, status, reach
/// or role is a value a newer server sent, and a guess at it is worse than
/// no line. The household is named only where the user's own cached
/// households name it, so a friend or a public reader who isn't a member
/// sees no household line (#498).
///
/// The venue opens in a maps app and the link outside the app, each with a
/// Copy button beside it ([EventVenueLine], [EventLinkLine], #526). Like
/// every icon line, they wrap within the width their row leaves them, a long
/// address with no spaces included.
class EventDetailHeader extends StatelessWidget {
  const EventDetailHeader({
    required this.event,
    required this.occurrences,
    required this.now,
    this.householdName,
    this.role,
    this.onOpenChat,
    this.unread = 0,
    super.key,
  });

  final Event event;

  /// The event's cached dates, which its status is worked out from.
  final List<EventOccurrence> occurrences;

  /// The clock the status is worked out at.
  final DateTime Function() now;

  /// The event's household, by name, or null where the cache has none.
  final String? householdName;

  /// The viewer's role at the event, from their own row on the roster.
  final EventRole? role;

  /// Opens the event's chat (#1128), or null where the viewer has none.
  final VoidCallback? onOpenChat;

  /// How many of the chat's messages the viewer hasn't read (#1439), which
  /// the button that opens it says.
  final int unread;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);

    final status = eventStatusAt(event, occurrences, now: now());
    final kind = [
      ?eventTypeLabel(l10n, event.type),
      ?eventStatusLabel(l10n, status),
    ];
    // An archive keeps the cancel's time and reason, so an archived event
    // that was cancelled still says so, as its row does, and a dateless one
    // has no other place to show why. Only a write moves an event in or out
    // of either status, so the cached one is the one shown.
    final cancelled = wasCancelled(event);
    final cancelReason = cancelled ? _present(event.cancelReason) : null;
    final household = _present(householdName);
    final reach = eventReachLabel(l10n, event.reach);
    final location = _present(event.location);
    final url = _present(event.url);
    final description = _present(event.description);
    final role = this.role;
    final rolePhrase = role == null ? null : eventRolePhrase(l10n, role);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        BgeHeading(
          event.title,
          headingLevel: 2,
          style: theme.textTheme.headlineSmall,
        ),
        if (kind.isNotEmpty)
          // Joined differently for the eye and the ear, as the row's detail
          // line is: a screen reader would read the symbol out.
          Text(
            kind.join(l10n.eventsDetailSeparator),
            semanticsLabel: kind.join(l10n.eventsDetailSpokenSeparator),
            style: eventDetailQuiet(theme),
          ),
        if (cancelled)
          // The note and why, read as one.
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.eventsDetailCancelledNote,
                  style: theme.textTheme.bodyLarge,
                ),
                if (cancelReason != null)
                  Text(
                    l10n.eventsDateCancelReason(cancelReason),
                    style: eventDetailQuiet(theme),
                  ),
              ],
            ),
          ),
        // Keyed, since lines come and go, and the household's name may land
        // after the rest: unkeyed, the venue and the link would each take
        // another line's place, and lose the focus and the press they hold
        // (#526).
        if (household != null)
          _IconLine(
            key: const ValueKey('household'),
            icon: Icons.groups_outlined,
            child: Text(household),
          ),
        if (reach != null)
          _IconLine(
            key: const ValueKey('reach'),
            icon: Icons.visibility_outlined,
            child: Text(reach),
          ),
        if (location != null)
          _IconLine(
            key: const ValueKey('venue'),
            icon: Icons.place_outlined,
            besideTarget: true,
            child: EventVenueLine(venue: location),
          ),
        if (url != null)
          _IconLine(
            key: const ValueKey('link'),
            icon: Icons.link,
            besideTarget: true,
            child: EventLinkLine(url: url),
          ),
        if (description != null)
          Padding(
            padding: EdgeInsets.only(top: tokens.spaceSm),
            child: Text(description, style: theme.textTheme.bodyLarge),
          ),
        if (rolePhrase != null)
          _IconLine(
            key: const ValueKey('role'),
            icon: Icons.badge_outlined,
            child: Text(
              key: EventDetailScreen.roleKey,
              l10n.eventsDetailYourRole(rolePhrase),
            ),
          ),
        if (onOpenChat != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: EventDetailScreen.chatKey,
              onPressed: onOpenChat,
              icon: const Icon(Icons.forum_outlined),
              label: Text(
                unread > 0
                    ? l10n.eventsChatOpenUnread(unread)
                    : l10n.eventsChatOpen,
              ),
            ),
          ),
      ],
    );
  }
}

/// When the event happens: each cached date in the server's order, with its
/// end, its status and its own place where it has one (#498), and why a
/// cancelled one was called off where it says (#506).
///
/// With no dates, the row's copy for an undated event: a poll is choosing
/// one, and any other event has none set.
///
/// The controls (#506) are the caller's to offer: a menu beside each date
/// that [actionsFor] gives any action, and *Add a date* under the dates
/// where there is an [onAdd]. A date with nothing to offer has no menu, not
/// an empty one.
///
/// Where there is a [poll] (#507), each Proposed date shows it under the
/// date, and what it says of the whole poll sits above the dates. A date's
/// answer chips and its *Confirm this date* go while the page is open: as the
/// date passes (#654), and as it is settled elsewhere. Focus on one that goes
/// is handed to the section's heading, whose next Tab goes on into the dates.
///
/// Where [ownRulesOf] is given (#1010), a date that sets rules of its own
/// names them in a line under its others. The line is part of the date's one
/// semantics node, and none of its menu's.
class EventDatesSection extends StatefulWidget {
  const EventDatesSection({
    required this.occurrences,
    required this.schedulingMode,
    required this.now,
    this.actionsFor,
    this.onAdd,
    this.onAction,
    this.onOpen,
    this.poll,
    this.ownRulesOf,
    this.enabled = true,
    super.key,
  });

  final List<EventOccurrence> occurrences;
  final EventSchedulingMode schedulingMode;

  /// The clock, which decides whether a date is this year's and whether a
  /// proposed one has passed.
  final DateTime Function() now;

  /// What a date's menu offers as of `now`, the instant the section read
  /// [now] at, so the menu and the date's status agree on whether it has
  /// passed. Null shows no menus.
  final Set<EventAction> Function(EventOccurrence occurrence, DateTime now)?
  actionsFor;

  /// Opens *Add a date*. Null shows no button.
  final VoidCallback? onAdd;

  /// Runs what was picked from a date's menu, and the poll's *Confirm this
  /// date*. Null shows no menus.
  final void Function(EventOccurrence occurrence, EventAction action)? onAction;

  /// Opens a Confirmed date's own page (#1302), from *Check-in* under it.
  /// Null shows no button. Nor does a date whose live state isn't known: a
  /// server that says nothing of it has no check-ins either, and its 404 for
  /// them would read as the date being gone.
  final void Function(EventOccurrence occurrence)? onOpen;

  /// The availability poll on the Proposed dates (#507). Null shows none.
  final DatesPollView? poll;

  /// The rules a date sets for itself (#1010), among the ones its rules page
  /// offers. Null where the dates' rules weren't read, which shows no line
  /// on any date; a date with none shows none.
  final Set<DateRule> Function(EventOccurrence occurrence)? ownRulesOf;

  /// Whether the controls may be pressed now. While they may not, they stay
  /// in place, disabled, as Delete does in the app bar's menu.
  final bool enabled;

  @override
  State<EventDatesSection> createState() => _EventDatesSectionState();
}

class _EventDatesSectionState extends State<EventDatesSection> {
  /// On the heading, which takes focus only when sent there.
  final FocusNode _headingFocus = FocusNode(
    debugLabel: 'EventDatesSection.heading',
    skipTraversal: true,
  );

  /// Round the poll on each date, by the date's id: each says whether focus
  /// is inside it, and takes none itself. Kept while the section is, as a
  /// date's is still in the tree when an update takes the date away.
  final Map<String, FocusNode> _pollAreas = {};

  FocusNode _pollArea(String id) => _pollAreas.putIfAbsent(
    id,
    () => FocusNode(
      debugLabel: 'EventDatesSection.poll',
      skipTraversal: true,
      canRequestFocus: false,
    ),
  );

  @override
  void didUpdateWidget(EventDatesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Before the frame that may take the control away. The hand-off does
    // nothing where focus is still on a control after it, so which of them go
    // needn't be worked out here. The nodes are asked, not the tree: what has
    // focus elsewhere on the page can have left it earlier in this build.
    if (!_pollAreas.values.any((area) => area.hasFocus)) return;
    handFocusOnAfterFrame(
      context,
      to: () => nodeIsBuilt(_headingFocus) ? _headingFocus : null,
    );
  }

  @override
  void dispose() {
    _headingFocus.dispose();
    for (final area in _pollAreas.values) {
      area.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final occurrences = widget.occurrences;
    final enabled = widget.enabled;
    final at = widget.now();
    final onAdd = widget.onAdd;
    final poll = widget.poll;

    return EventDetailSection(
      key: EventDetailScreen.datesKey,
      title: l10n.eventsDetailDates,
      headingFocus: _headingFocus,
      children: [
        if (occurrences.isEmpty)
          EventDetailNote(
            widget.schedulingMode == EventSchedulingMode.poll
                ? l10n.eventsDateBeingChosen
                : l10n.eventsNoDateYet,
          ),
        if (poll != null) _PollStatus(poll: poll),
        for (final occurrence in occurrences) _entryFor(occurrence, at),
        if (onAdd != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BgeOnlineOnly(
              enabled: enabled,
              child: TextButton.icon(
                key: EventDetailScreen.addDateKey,
                onPressed: enabled && !BgeConnectivityScope.offlineOf(context)
                    ? onAdd
                    : null,
                icon: const Icon(Icons.add),
                label: Text(l10n.eventsDateAdd),
              ),
            ),
          ),
      ],
    );
  }

  Widget _entryFor(EventOccurrence occurrence, DateTime now) {
    final actions =
        widget.actionsFor?.call(occurrence, now) ?? const <EventAction>{};
    final onAction = widget.onAction;
    final onOpen = widget.onOpen;
    final poll = widget.poll;
    final enabled = widget.enabled;

    return _OccurrenceEntry(
      // Dates come and go: unkeyed, one that goes would leave its place, and
      // the focus in it, to the next (#741).
      key: ValueKey(occurrence.id),
      occurrence: occurrence,
      now: now,
      ownRules: widget.ownRulesOf?.call(occurrence) ?? const <DateRule>{},
      menu: onAction == null || actions.isEmpty
          ? null
          : _DateMenu(
              occurrence: occurrence,
              actions: actions,
              onAction: onAction,
              enabled: enabled,
              now: now,
            ),
      onOpen:
          onOpen == null ||
              occurrence.status != OccurrenceStatus.confirmed ||
              occurrence.liveState == OccurrenceLiveState.unknown
          ? null
          : () => onOpen(occurrence),
      poll: poll == null || occurrence.status != OccurrenceStatus.proposed
          ? null
          : Focus(
              focusNode: _pollArea(occurrence.id),
              includeSemantics: false,
              child: DatePollBlock(
                occurrence: occurrence,
                poll: poll,
                now: now,
                enabled: enabled,
                // As the menu's Confirm does, so through the same dialog.
                onConfirm:
                    onAction != null &&
                        actions.contains(EventAction.confirmDate)
                    ? () => onAction(occurrence, EventAction.confirmDate)
                    : null,
              ),
            ),
    );
  }
}

/// What the poll says above the dates (#507): that the viewer's answers
/// don't count while they aren't attending, the way to who answered, and a
/// read the server refused or that failed.
///
/// A refused read says so and offers nothing: the same read would be
/// refused again, and so would the who-answered page's. A failed one keeps
/// its banner and retry while the next read runs, so a retry that has focus
/// keeps it ([PollRetryButton]), and the banner, whose copy doesn't change,
/// isn't announced again when the retry fails too.
class _PollStatus extends StatelessWidget {
  const _PollStatus({required this.poll});

  final DatesPollView poll;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final hidden = poll.load == EventPollLoad.hidden;
    // Nowhere to go: the page would say the same. A gone event says nothing
    // itself, since the event's own read is about to.
    final whoAnswered = hidden || poll.load == EventPollLoad.gone
        ? null
        : poll.onWhoAnswered;
    final retry = poll.onRetry;

    final children = [
      // Only to someone with answers to give.
      if (!poll.counts && poll.canVoteOn != null)
        EventDetailNote(l10n.eventsPollNotCounting),
      if (whoAnswered != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: EventDetailScreen.whoAnsweredKey,
            onPressed: whoAnswered,
            icon: const Icon(Icons.grid_view),
            label: Text(l10n.eventsPollWhoAnswered),
          ),
        ),
      if (hidden) EventDetailNote(l10n.eventsPollHidden),
      if (poll.failed)
        BgeInlineBanner(
          tone: BgeBannerTone.warning,
          message: l10n.eventsPollLoadFailed,
          // It says so when it appears, but the dates under it still show,
          // and the page stays where the user has it.
          reveal: false,
          action: retry == null
              ? null
              : PollRetryButton(
                  key: EventDetailScreen.pollRetryKey,
                  busy: poll.retrying,
                  onRetry: retry,
                ),
        ),
    ];
    if (children.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: BgeTokens.of(context).spaceXs,
      children: children,
    );
  }
}

/// A date's menu (#506): what [actions] offers of it, in a fixed order: the
/// one of open, end and reopen that fits it (#1302), then the rest, the
/// changes that can't be undone last. Never empty: a date with nothing to
/// offer has no menu.
class _DateMenu extends StatelessWidget {
  const _DateMenu({
    required this.occurrence,
    required this.actions,
    required this.onAction,
    required this.enabled,
    required this.now,
  });

  final EventOccurrence occurrence;
  final Set<EventAction> actions;
  final void Function(EventOccurrence occurrence, EventAction action) onAction;

  /// Whether an item may be pressed now. When it may not, it stays in the
  /// menu, disabled, as Delete does.
  final bool enabled;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    // A date's changes are direct writes, so they wait for a connection
    // (#49).
    final online = !BgeConnectivityScope.offlineOf(context);
    final items = {
      EventAction.openDate: l10n.eventsDateOpen,
      EventAction.endLiveDate: l10n.eventsDateEnd,
      EventAction.reopenDate: l10n.eventsDateReopen,
      EventAction.confirmDate: l10n.eventsDateConfirm,
      EventAction.editDate: l10n.eventsDateEdit,
      EventAction.editDateRules: l10n.eventsDateEditRules,
      EventAction.declineDate: l10n.eventsDateDecline,
      EventAction.cancelDate: l10n.eventsDateCancel,
      EventAction.removeDate: l10n.eventsDateRemove,
    };

    return BgeOnlineOnlyMenu(
      builder: (context, menu) => MenuAnchor(
        controller: menu,
        // Left unconstrained, the panel sits in a hard-clipped box as wide as
        // its widest entry, which at 2.0 text runs past a phone's edge. Held
        // to the screen, the entries wrap instead.
        crossAxisUnconstrained: false,
        menuChildren: [
          for (final MapEntry(key: action, value: label) in items.entries)
            if (actions.contains(action))
              MenuItemButton(
                key: EventDetailScreen.dateActionKey(occurrence.id, action),
                overflowAxis: Axis.vertical,
                // Nobody else can check in once a date ends (#1302).
                style: action == EventAction.endLiveDate
                    ? MenuItemButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                      )
                    : null,
                onPressed: enabled && online
                    ? () => onAction(occurrence, action)
                    : null,
                child: BgeOnlineOnlyLabel(label),
              ),
        ],
        builder: (context, controller, _) => MergeSemantics(
          child: Semantics(
            expanded: controller.isOpen,
            child: IconButton(
              key: EventDetailScreen.dateMenuKey(occurrence.id),
              icon: const Icon(Icons.more_vert),
              // Every date has one, so the name says whose it is to a screen
              // reader moving from button to button.
              tooltip: l10n.eventsDateActions(
                eventDateName(context, occurrence, now: now),
              ),
              onPressed: controller.isOpen ? controller.close : controller.open,
            ),
          ),
        ),
      ),
    );
  }
}

/// One date, as one semantics node.
///
/// Its menu, where it has one, sits beside that node and outside it, so a
/// screen reader reaches it as a control of its own rather than as part of
/// the date's label, as a household member's does (#480). Its venue, a link
/// (#526), *Check-in* (#1302) and its poll (#507) sit under both, outside the
/// node too, for the same reason: a link inside it would make the whole date
/// the link.
class _OccurrenceEntry extends StatelessWidget {
  const _OccurrenceEntry({
    required this.occurrence,
    required this.now,
    this.ownRules = const <DateRule>{},
    this.menu,
    this.onOpen,
    this.poll,
    super.key,
  });

  final EventOccurrence occurrence;
  final DateTime now;

  /// The rules the date sets for itself (#1010), which a line names.
  final Set<DateRule> ownRules;

  /// The date's menu, or null for none.
  final Widget? menu;

  /// Opens the date's page (#1302), or null for no *Check-in*.
  final VoidCallback? onOpen;

  /// The poll on the date, or null for none.
  final Widget? poll;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final label = _present(occurrence.label);
    final start = occurrence.startDate;
    final end = occurrence.endDate;
    // In words, so the colour of a live one only adds to them (#1302).
    final status = occurrenceStandingLabel(context, occurrence, now: now);
    final reason = occurrence.status == OccurrenceStatus.cancelled
        ? _present(occurrence.cancelReason)
        : null;
    final location = _present(occurrence.location);
    final quiet = eventDetailQuiet(theme);
    final menu = this.menu;
    final poll = this.poll;

    final entry = EventDetailEntry(
      children: [
        // Not a title role: those are the display face, which here would
        // read as one more section heading.
        if (label != null) Text(label, style: theme.textTheme.labelLarge),
        Text(
          start == null
              ? l10n.eventsNoDateYet
              : eventWhenLabel(context, start, now: now),
          style: theme.textTheme.bodyLarge,
        ),
        if (end != null)
          Text(
            l10n.eventsDetailUntil(
              eventMomentLabel(context, end, day: start, now: now),
            ),
          ),
        if (status != null)
          Text(
            status,
            style: isLiveAt(occurrence, now)
                ? quiet?.copyWith(color: theme.colorScheme.primary)
                : quiet,
          ),
        if (reason != null)
          Text(l10n.eventsDateCancelReason(reason), style: quiet),
        if (ownRules.isNotEmpty)
          Text(
            l10n.eventsDateOwnRules(
              [
                for (final rule in DateRule.values)
                  if (ownRules.contains(rule)) dateRuleLabel(l10n, rule),
              ].join(l10n.eventsDateOwnRulesSeparator),
            ),
            style: quiet,
          ),
      ],
    );

    final row = menu == null
        ? entry
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: entry),
              menu,
            ],
          );
    final onOpen = this.onOpen;
    // A column even round the row alone: Check-in and the poll come and go
    // with the date's status, and the menu keeps its place, and its focus.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        // Keyed: the row above changes shape as its menu goes, and Check-in
        // may go with it, as when the event is cancelled (#526).
        if (location != null)
          EventVenueLine(
            key: const ValueKey('venue'),
            venue: location,
            style: quiet,
          ),
        if (onOpen != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            // It only opens a page, so it stays pressable offline and while
            // the event is read.
            child: TextButton.icon(
              key: EventDetailScreen.dateCheckInKey(occurrence.id),
              onPressed: onOpen,
              icon: const Icon(Icons.how_to_reg_outlined),
              label: Text(
                l10n.eventsDateCheckIn,
                semanticsLabel: l10n.eventsDateCheckInFor(
                  eventDateName(context, occurrence, now: now),
                ),
              ),
            ),
          ),
        ?poll,
      ],
    );
  }
}

/// Who's coming, in the roster's three states (#498): not read yet, not
/// visible to this user, or the people on it.
///
/// An empty roster is the server saying this user may not read it, not that
/// nobody is coming, so it says so rather than "nobody".
///
/// The viewer's own answer, where they may give one, sits under the heading
/// above whichever of the three shows (#508): it needs only their own row,
/// not a roster they may read. The caller's [inviteButton] sits under it,
/// over the roster, and needs none either: someone who isn't on the event,
/// and is shown no roster, may still invite to it (#1119).
///
/// Each row the viewer may act on (#510) gets a menu beside it, as each date
/// does: the answers [reach] lets them set for that person, through
/// [onAnswer], then *Remove from event* where it lets them remove them,
/// through [onRemove]. A row with nothing to offer has no menu, not an empty
/// one, and the viewer's own row ([viewerAttendeeId]) never has one: their
/// chips answer for them, and leaving is #512's.
///
/// With [onOpenPerson], a row with an account opens that person's profile
/// when tapped, on their avatar or their name (#540). A guest's row has no
/// profile to open, and stays as it was. The viewer's own row opens too:
/// the caller sends it to their own profile.
class EventAttendeesSection extends StatelessWidget {
  const EventAttendeesSection({
    required this.attendees,
    this.controls,
    this.reach = AttendeeReach.none,
    this.viewerAttendeeId,
    this.enabled = false,
    this.onAnswer,
    this.onRemove,
    this.inviteButton,
    this.onOpenPerson,
    super.key,
  });

  /// Null where no read has carried a roster, empty where the read carried
  /// one this user may not see.
  final List<EventAttendee>? attendees;

  /// The viewer's answer to the invitation, or null where none is offered.
  final Widget? controls;

  /// How far the viewer reaches over other people's rows, which decides
  /// which rows have a menu and what each offers. None shows no menus.
  final AttendeeReach reach;

  /// The viewer's own row's id, or null where they have none.
  final String? viewerAttendeeId;

  /// Whether the menus' items may be pressed now. While they may not, they
  /// stay in the menus, disabled, as a date's do.
  final bool enabled;

  /// Sets a row's answer, as picked from its menu. Null offers no answers.
  final void Function(EventAttendee row, EventParticipationStatus answer)?
  onAnswer;

  /// Removes a row, as picked from its menu. Null offers no Remove.
  final void Function(EventAttendee row)? onRemove;

  /// A control under the heading and the viewer's answer, held to its own
  /// width, an inter-control step above the roster. Null shows none.
  final Widget? inviteButton;

  /// Opens a person's profile, with the row's context and what the roster
  /// knows of them (#540). Null leaves every row without a tap.
  final void Function(BuildContext context, UserProfileSeed person)?
  onOpenPerson;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final controls = this.controls;
    final inviteButton = this.inviteButton;

    return EventDetailSection(
      key: EventDetailScreen.attendeesKey,
      title: l10n.eventsDetailAttendees,
      children: [
        if (controls != null) ...[controls, const BgeGap.md()],
        if (inviteButton != null) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: inviteButton,
          ),
          const BgeGap.md(),
        ],
        ...switch (attendees) {
          null => [EventDetailNote(l10n.eventsDetailAttendeesNotLoaded)],
          [] => [EventDetailNote(l10n.eventsDetailAttendeesHidden)],
          // A gap between the groups, so each heading reads as the start of
          // its group and not as a line of the row above it.
          final attendees => [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: BgeTokens.of(context).spaceMd,
              children: [
                for (final MapEntry(key: status, value: group) in _grouped(
                  l10n,
                  attendees,
                ).entries)
                  // By answer, so a group keeps its rows, and the focus on
                  // one, when a group above it empties and goes (#549).
                  _AttendeeGroup(
                    key: EventDetailScreen.attendeeGroupKey(status),
                    status: status,
                    attendees: group,
                    menuFor: _menuFor,
                    onOpenPerson: onOpenPerson,
                    viewerAttendeeId: viewerAttendeeId,
                  ),
              ],
            ),
          ],
        },
      ],
    );
  }

  /// [row]'s menu, or null where [reach] lets the viewer neither set its
  /// answer nor remove it.
  Widget? _menuFor(EventAttendee row) {
    final onAnswer = this.onAnswer;
    final onRemove = this.onRemove;
    final answers =
        onAnswer != null &&
        canSetAnswerFor(reach, row, viewerAttendeeId: viewerAttendeeId);
    final removes =
        onRemove != null &&
        canRemoveAttendee(reach, row, viewerAttendeeId: viewerAttendeeId);
    if (!answers && !removes) return null;

    return _AttendeeMenu(
      attendee: row,
      enabled: enabled,
      onAnswer: answers ? (answer) => onAnswer(row, answer) : null,
      onRemove: removes ? () => onRemove(row) : null,
    );
  }
}

/// The order the groups come in. A status this client doesn't know goes last.
const List<EventParticipationStatus> _groupOrder = [
  EventParticipationStatus.attending,
  EventParticipationStatus.maybe,
  EventParticipationStatus.invited,
  EventParticipationStatus.notAttending,
  EventParticipationStatus.unknown,
];

/// [attendees] by answer, in [_groupOrder], each group in the roster's order
/// and none empty. A row that would show nothing is left out, so no heading
/// counts someone it doesn't show.
Map<EventParticipationStatus, List<EventAttendee>> _grouped(
  EventsLocalizations l10n,
  List<EventAttendee> attendees,
) {
  final byStatus = <EventParticipationStatus, List<EventAttendee>>{};
  for (final attendee in attendees) {
    if (_showsNothing(l10n, attendee)) continue;
    (byStatus[attendee.status] ??= []).add(attendee);
  }
  return {for (final status in _groupOrder) status: ?byStatus[status]};
}

/// [attendee]'s role and answer, as their row names them. Either is left
/// out where this client has no word for it.
List<String> _attendeeDetails(
  EventsLocalizations l10n,
  EventAttendee attendee,
) => [
  if (attendee.role case final role?) ?eventRoleLabel(l10n, role),
  ?eventRsvpLabel(l10n, attendee.status),
];

/// Whether [attendee]'s row would show nothing: no name, no role or answer
/// with a word, and no note. Only a status this client doesn't know has no
/// word, so only an Other answers row can.
bool _showsNothing(EventsLocalizations l10n, EventAttendee attendee) =>
    attendee.name == null &&
    _attendeeDetails(l10n, attendee).isEmpty &&
    _noteOf(attendee) == null;

/// [attendee]'s note as their row shows it: trimmed, or null where that
/// leaves nothing. The server keeps a note as it was sent, and another
/// client can send spaces.
String? _noteOf(EventAttendee attendee) {
  final note = attendee.notes?.trim();
  return note == null || note.isEmpty ? null : note;
}

/// The people who gave one answer: a heading with their count, over their
/// rows in the roster's order, each with its menu from [menuFor].
class _AttendeeGroup extends StatelessWidget {
  const _AttendeeGroup({
    required this.status,
    required this.attendees,
    required this.menuFor,
    this.onOpenPerson,
    this.viewerAttendeeId,
    super.key,
  });

  final EventParticipationStatus status;
  final List<EventAttendee> attendees;

  /// A row's menu, or null for none.
  final Widget? Function(EventAttendee row) menuFor;

  /// [EventAttendeesSection.onOpenPerson].
  final void Function(BuildContext context, UserProfileSeed person)?
  onOpenPerson;

  /// [EventAttendeesSection.viewerAttendeeId].
  final String? viewerAttendeeId;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final count = attendees.length;
    final heading = switch (status) {
      EventParticipationStatus.attending => l10n.eventsAttendeesGoing(count),
      EventParticipationStatus.maybe => l10n.eventsAttendeesMaybe(count),
      EventParticipationStatus.invited => l10n.eventsAttendeesNotAnswered(
        count,
      ),
      EventParticipationStatus.notAttending => l10n.eventsAttendeesNotGoing(
        count,
      ),
      EventParticipationStatus.unknown => l10n.eventsAttendeesOther(count),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgeHeading(
          heading,
          headingLevel: 3,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final attendee in attendees)
          // By id, so a row keeps its menu, and the focus on it, when a row
          // above it in its group leaves. Keyed groups keep it when a group
          // above goes. A row whose answer moves it to another group is
          // built anew there (#549).
          _AttendeeEntry(
            key: ValueKey(attendee.id),
            attendee: attendee,
            menu: menuFor(attendee),
            onOpen: onOpenPerson,
            isViewer: attendee.id == viewerAttendeeId,
          ),
      ],
    );
  }
}

/// A roster row's menu (#510): Going, Maybe and Not going where [onAnswer]
/// offers them, then *Remove from event* where [onRemove] does. Never
/// empty: a row with nothing to offer has no menu.
///
/// The row's current answer stays in the menu, checked and disabled, so the
/// menu says what it is and offers only a change. Invited is never offered:
/// nobody is put back to not having answered (#508).
class _AttendeeMenu extends StatelessWidget {
  const _AttendeeMenu({
    required this.attendee,
    required this.enabled,
    this.onAnswer,
    this.onRemove,
  });

  final EventAttendee attendee;

  /// Whether an item may be pressed now. When it may not, it stays in the
  /// menu, disabled, as a date's do.
  final bool enabled;

  final void Function(EventParticipationStatus answer)? onAnswer;
  final VoidCallback? onRemove;

  /// The answers the menu offers, in its order, with their items' names.
  static const List<(EventParticipationStatus, String)> _answers = [
    (EventParticipationStatus.attending, 'going'),
    (EventParticipationStatus.maybe, 'maybe'),
    (EventParticipationStatus.notAttending, 'notGoing'),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    // Each is a direct write, so it waits for a connection (#49). The
    // button stays enabled, so the menu can be opened to read why.
    final pressable = enabled && !BgeConnectivityScope.offlineOf(context);
    final id = attendee.id;
    final onAnswer = this.onAnswer;
    final onRemove = this.onRemove;

    return BgeOnlineOnlyMenu(
      builder: (context, menu) => MenuAnchor(
        controller: menu,
        // Left unconstrained, the panel sits in a hard-clipped box as wide as
        // its widest entry, which at 2.0 text runs past a phone's edge. Held
        // to the screen, the entries wrap instead.
        crossAxisUnconstrained: false,
        menuChildren: [
          if (onAnswer != null)
            for (final (answer, item) in _answers)
              _answerItem(
                l10n,
                answer,
                item,
                onPressed: pressable ? () => onAnswer(answer) : null,
              ),
          if (onRemove != null)
            MenuItemButton(
              key: EventDetailScreen.attendeeActionKey(id, 'remove'),
              // An empty icon, in line with the answers' labels.
              leadingIcon: const Icon(null),
              overflowAxis: Axis.vertical,
              onPressed: pressable ? onRemove : null,
              child: BgeOnlineOnlyLabel(l10n.eventsAttendeeRemove),
            ),
        ],
        builder: (context, controller, _) => MergeSemantics(
          child: Semantics(
            expanded: controller.isOpen,
            child: IconButton(
              key: EventDetailScreen.attendeeMenuKey(id),
              icon: const Icon(Icons.more_vert),
              // Every row the viewer may act on has one, so the name says
              // whose it is to a screen reader moving from button to button.
              tooltip: l10n.eventsAttendeeActions(
                attendee.name ?? l10n.eventsAttendeeSomeone,
              ),
              onPressed: controller.isOpen ? controller.close : controller.open,
            ),
          ),
        ),
      ),
    );
  }

  /// [answer]'s item, keyed [item]. The row's current answer is checked and
  /// disabled.
  Widget _answerItem(
    EventsLocalizations l10n,
    EventParticipationStatus answer,
    String item, {
    required VoidCallback? onPressed,
  }) {
    final current = attendee.status == answer;

    return MenuItemButton(
      key: EventDetailScreen.attendeeActionKey(attendee.id, item),
      // An empty icon on the others keeps their labels in line.
      leadingIcon: Icon(current ? Icons.check : null),
      overflowAxis: Axis.vertical,
      onPressed: current ? null : onPressed,
      // The check is only drawn, so the label says it is the answer given.
      // Inside the item, where it merges into the item's own node; around
      // it, it would stand as a node of its own.
      child: Semantics(
        selected: current,
        // The RSVP chips' words, so the viewer's answers and others' read
        // alike.
        child: BgeOnlineOnlyLabel(eventRsvpLabel(l10n, answer)!),
      ),
    );
  }
}

/// One person on the roster, with their role and their answer and, under
/// them, the note they left, as one semantics node. Never one of whom it
/// would show nothing: [_grouped] leaves them out.
///
/// Their menu, where they have one (#510), sits beside that node and outside
/// it, as a date's does, so a screen reader reaches it as a control of its
/// own rather than as part of the person's label.
///
/// With [onOpen], the avatar and the words of a person with an account are
/// one tap target that opens their profile (#540), and the node is a button
/// saying so. The row takes focus before it opens, so Back hands focus back
/// to it, after a screen reader's tap too, which moves no focus of its own.
/// The menu stays outside the target. A guest's row, and any row without
/// [onOpen], is as it was: no ink, no tap.
class _AttendeeEntry extends StatelessWidget {
  const _AttendeeEntry({
    required this.attendee,
    this.menu,
    this.onOpen,
    this.isViewer = false,
    super.key,
  });

  final EventAttendee attendee;

  /// Whether the row is the viewer's own, which opens their own profile.
  final bool isViewer;

  /// The row's menu, or null for none.
  final Widget? menu;

  /// Opens the person's profile, or null where the row opens nothing.
  final void Function(BuildContext context, UserProfileSeed person)? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final name = attendee.name;
    final note = _noteOf(attendee);
    final details = _attendeeDetails(l10n, attendee);
    final menu = this.menu;
    final onOpen = this.onOpen;
    final userId = attendee.userId;

    final entry = EventDetailEntry(
      children: [
        if (name != null) Text(name, style: theme.textTheme.bodyLarge),
        if (details.isNotEmpty)
          Text(
            details.join(l10n.eventsDetailSeparator),
            semanticsLabel: details.join(l10n.eventsDetailSpokenSeparator),
            style: eventDetailQuiet(theme),
          ),
        if (note != null) Text(note, style: eventDetailQuiet(theme)),
      ],
    );

    // The avatar is decorative, and the name is what a screen reader reads
    // (#603).
    final avatar = Padding(
      padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceSm),
      child: BgeAvatar(
        initials: personInitials(name),
        imageUrl: attendee.avatarUrl,
      ),
    );

    if (onOpen == null || userId == null) {
      // The avatar sits outside the merged entry.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          avatar,
          const BgeGap.md(axis: Axis.horizontal),
          Expanded(child: entry),
          ?menu,
        ],
      );
    }

    final seed = UserProfileSeed(
      userId: userId,
      username: attendee.username,
      displayName: attendee.displayName,
      avatarUrl: attendee.avatarUrl,
    );
    // One node: the ink's tap and focus, the entry's words, and the button
    // flag and hint, merged. The avatar excludes its own semantics.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              button: true,
              hint: isViewer
                  ? l10n.eventsAttendeeOpensOwnProfile
                  : l10n.eventsAttendeeOpensProfile,
              child: BgeRowFocusRing(
                focusOnTap: true,
                builder: (context, row) => InkWell(
                  focusNode: row.focusNode,
                  onFocusChange: row.onFocusChange,
                  focusColor: row.focusColor,
                  borderRadius: BgeOutlinedRow.borderRadiusOf(context),
                  onTap: row.onTap(() => onOpen(context, seed)),
                  // At least a tap target tall, however short the words.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: BgeTokens.of(context).minTapTarget,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        avatar,
                        const BgeGap.md(axis: Axis.horizontal),
                        Expanded(child: entry),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ?menu,
      ],
    );
  }
}

/// A section of an event's detail: its heading, announced as one, over its
/// content. The dates, who's coming and the invites (#1119) share it, so
/// they are headed and spaced alike.
///
/// [headingFocus] goes on the heading, for a section that sends focus there
/// when the control that had it leaves: a node Tab skips, so the next Tab
/// goes on into the section.
class EventDetailSection extends StatelessWidget {
  const EventDetailSection({
    required this.title,
    required this.children,
    this.headingFocus,
    super.key,
  });

  final String title;
  final List<Widget> children;

  /// On the heading, or null for a heading that never takes focus.
  final FocusNode? headingFocus;

  @override
  Widget build(BuildContext context) {
    final headingFocus = this.headingFocus;
    final heading = BgeHeading(
      title,
      headingLevel: 2,
      style: Theme.of(context).textTheme.titleMedium,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (headingFocus == null)
          heading
        else
          Focus(focusNode: headingFocus, child: heading),
        const BgeGap.xs(),
        ...children,
      ],
    );
  }
}

/// One date, one person or one invite: its lines, read as one semantics
/// node.
class EventDetailEntry extends StatelessWidget {
  const EventDetailEntry({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// A section's single line where it has nothing to list.
class EventDetailNote extends StatelessWidget {
  const EventDetailNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceSm),
    child: Text(text, style: eventDetailQuiet(Theme.of(context))),
  );
}

/// A header line after an icon that says what it is. The icon is the eye's
/// alone: the words carry the meaning, so it has no label of its own.
class _IconLine extends StatelessWidget {
  const _IconLine({
    required this.icon,
    required this.child,
    this.besideTarget = false,
    super.key,
  });

  final IconData icon;
  final Widget child;

  /// Whether [child] is a tap target, whose words sit in the middle of its
  /// height where they are one line. The icon then sits in the middle of the
  /// same height, level with them.
  final bool besideTarget;

  @override
  Widget build(BuildContext context) {
    final drawn = Icon(
      icon,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (besideTarget)
          SizedBox(
            height: BgeTokens.of(context).minTapTarget,
            child: Center(widthFactor: 1, child: drawn),
          )
        else
          drawn,
        const BgeGap.sm(axis: Axis.horizontal),
        Expanded(child: child),
      ],
    );
  }
}

/// [text], or null where there is nothing in it to show.
String? _present(String? text) =>
    text == null || text.trim().isEmpty ? null : text;

/// A secondary line's style in an event's detail: body text in the theme's
/// quieter color.
TextStyle? eventDetailQuiet(ThemeData theme) =>
    theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
