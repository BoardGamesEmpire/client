import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_check_ins_state.dart';
import 'package:events/src/screens/event_date_screen.dart';
import 'package:events/src/widgets/event_date_poll.dart' show PollRetryButton;
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:events/src/widgets/event_section_states.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// How a [DateActionButton] is drawn.
enum DateActionStyle {
  /// The page's main action: *Check me in*.
  primary,

  /// Every other action.
  secondary,

  /// One that stops something for everybody: *End date*.
  destructive,

  /// One on a row of the list: *Undo*.
  row,
}

/// One control of a date's page (#1302): a direct write, so it waits for a
/// connection and says why under itself while offline (#49).
///
/// While its own write is out ([busy]) it stays enabled and inert, says so
/// with [busyLabel], and keeps its focus (#607). While something else holds
/// it (not [enabled]) it is disabled, and `BgeOnlineOnly` keeps the place of
/// whoever was on it (#741).
///
/// The page looks for this widget round the focus, to know that focus it is
/// about to lose was on one of its controls.
class DateActionButton extends StatelessWidget {
  const DateActionButton({
    required this.buttonKey,
    required this.label,
    required this.onPressed,
    this.style = DateActionStyle.secondary,
    this.icon,
    this.semanticLabel,
    this.busy = false,
    this.busyLabel,
    this.enabled = true,
    this.showNote = true,
    super.key,
  });

  /// On the button itself.
  final Key buttonKey;
  final String label;
  final VoidCallback onPressed;
  final DateActionStyle style;
  final IconData? icon;

  /// What a screen reader hears for [label], where the words alone don't say
  /// whose the button is.
  final String? semanticLabel;

  /// Whether the button's own write is on its way.
  final bool busy;

  /// What the button says while [busy], instead of [label].
  final String? busyLabel;

  /// Whether it may be pressed now, the connection apart.
  final bool enabled;

  /// Whether to draw the reason under the button while offline.
  final bool showNote;

  @override
  Widget build(BuildContext context) {
    final offline = BgeConnectivityScope.offlineOf(context);
    final inert = busy && !offline;
    final shown = inert ? busyLabel ?? label : label;
    final said = inert ? shown : semanticLabel ?? label;

    return BgeOnlineOnly(
      enabled: enabled || inert,
      showNote: showNote,
      child: BgeInertButton(
        inert: inert,
        label: said,
        onPressed: (enabled && !offline) || inert ? onPressed : null,
        builder: (context, focusNode, onPressed) {
          final text = Text(shown);
          final icon = inert
              ? const BgeSpinner()
              : this.icon == null
              ? null
              : Icon(this.icon);
          final held = inert
              ? BgeInertButton.heldStyle(context, muted: false)
              : null;
          final error = Theme.of(context).colorScheme.error;
          return switch (style) {
            DateActionStyle.primary => FilledButton.icon(
              key: buttonKey,
              focusNode: focusNode,
              onPressed: onPressed,
              style: held,
              icon: icon,
              label: text,
            ),
            DateActionStyle.secondary => OutlinedButton.icon(
              key: buttonKey,
              focusNode: focusNode,
              onPressed: onPressed,
              style: held,
              icon: icon,
              label: text,
            ),
            DateActionStyle.destructive => OutlinedButton.icon(
              key: buttonKey,
              focusNode: focusNode,
              onPressed: onPressed,
              style: held ?? OutlinedButton.styleFrom(foregroundColor: error),
              icon: icon,
              label: text,
            ),
            DateActionStyle.row => TextButton.icon(
              key: buttonKey,
              focusNode: focusNode,
              onPressed: onPressed,
              style: held,
              icon: icon,
              label: text,
            ),
          };
        },
      ),
    );
  }
}

/// Who's here, on a date's page (#1302): everyone checked in to the date, in
/// the order they arrived, each with when.
///
/// A sliver, whose rows are a [BgeKeyedSliverList]: they come and go, and one
/// that stays keeps its focus. Over them, the heading, what the read has to
/// say and the button are keyed, so none loses its focus to another's coming
/// or going. The page counts the rows in its `semanticChildCount`.
///
/// The rows show once the whole list has been read, and its count with them.
/// Before that the section says it is loading, or that it couldn't load. A
/// read that fails later keeps the rows, under a warning that they may be
/// out of date. Its retry stays while the next read runs, so it keeps its
/// focus. A list the server won't show says so, with no rows.
///
/// A row opens nothing. It names somebody removed from the event since as it
/// named them before, and a person with no name to show as "Someone".
///
/// With [notSynced], the event isn't on the server yet, so there is no list
/// to read, and the section says that instead.
///
/// [onUndo] puts *Undo* under each row, for a host while the date takes it.
/// [onCheckInSomeone] puts *Check someone in* over the rows, once they are
/// known: until then nobody can say who is left.
class WhosHereSection extends StatelessWidget {
  const WhosHereSection({
    required this.state,
    required this.now,
    required this.onRetry,
    this.notSynced = false,
    this.checkingSomeoneIn = false,
    this.onCheckInSomeone,
    this.onUndo,
    super.key,
  });

  final EventCheckInsState state;

  /// The clock the arrival times are said against.
  final DateTime now;

  /// Reads the list again after a read that failed.
  final VoidCallback onRetry;

  /// Whether the event is only on this device.
  final bool notSynced;

  /// Whether a check-in a host made for someone is on its way.
  final bool checkingSomeoneIn;

  /// Opens the people to check in, or null where the viewer checks in only
  /// themselves, or nobody.
  final VoidCallback? onCheckInSomeone;

  /// Asks to undo a check-in, or null where the viewer can't.
  final void Function(EventCheckIn checkIn)? onUndo;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final rows = state.rows;
    final checkIn = onCheckInSomeone;

    final status = notSynced
        ? EventDetailNote(l10n.eventsCheckInNotSynced)
        : switch (state.load) {
            CheckInsLoad.loading => EventSectionSpinner(
              label: l10n.eventsWhosHereLoading,
            ),
            CheckInsLoad.forbidden => EventDetailNote(
              l10n.eventsWhosHereHidden,
            ),
            CheckInsLoad.gone => EventDetailNote(l10n.eventsDateGone),
            CheckInsLoad.failed => BgeInlineBanner(
              tone: BgeBannerTone.warning,
              message: rows == null
                  ? l10n.eventsWhosHereFailed
                  : l10n.eventsWhosHereStale,
              // It says so when it appears, but the page stays where the
              // user has it.
              reveal: false,
              action: PollRetryButton(
                key: EventDateScreen.whosHereRetryKey,
                busy: state.reading,
                onRetry: onRetry,
              ),
            ),
            CheckInsLoad.ready => null,
          };

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: EventDetailSection(
            key: EventDateScreen.whosHereKey,
            title: rows == null
                ? l10n.eventsWhosHere
                : l10n.eventsWhosHereCount(rows.length),
            children: [
              if (status != null)
                KeyedSubtree(key: const ValueKey('status'), child: status),
              if (rows != null && checkIn != null)
                Padding(
                  key: const ValueKey('check_someone_in'),
                  padding: EdgeInsets.symmetric(
                    vertical: BgeTokens.of(context).spaceSm,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DateActionButton(
                      buttonKey: EventDateScreen.checkInSomeoneKey,
                      label: l10n.eventsCheckInSomeone,
                      busyLabel: l10n.eventsCheckInSomeoneInProgress,
                      busy: checkingSomeoneIn,
                      icon: Icons.person_add_alt_1_outlined,
                      onPressed: checkIn,
                    ),
                  ),
                ),
              if (rows != null && rows.isEmpty)
                EventDetailNote(
                  l10n.eventsWhosHereEmpty,
                  key: const ValueKey('empty'),
                ),
            ],
          ),
        ),
        BgeKeyedSliverList<EventCheckIn>(
          items: rows ?? const [],
          // By the attendee, whose row stands for them however often they
          // are checked in.
          keyOf: (row) => EventDateScreen.checkInRowKey(row.attendeeId),
          itemBuilder: (context, row) => _CheckInRow(
            checkIn: row,
            now: now,
            busy: state.busy.contains(row.attendeeId),
            onUndo: onUndo,
          ),
        ),
      ],
    );
  }
}

/// One person who is here: their picture, their name and when they arrived,
/// the words read as one node, and a host's *Undo* under them, outside it.
class _CheckInRow extends StatelessWidget {
  const _CheckInRow({
    required this.checkIn,
    required this.now,
    required this.busy,
    required this.onUndo,
  });

  final EventCheckIn checkIn;
  final DateTime now;

  /// Whether an undo of it is on its way.
  final bool busy;
  final void Function(EventCheckIn checkIn)? onUndo;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final name = checkIn.attendee?.name;
    final undo = onUndo;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Decorative: the name is what a screen reader reads (#603).
        Padding(
          padding: EdgeInsets.symmetric(
            vertical: BgeTokens.of(context).spaceSm,
          ),
          child: BgeAvatar(
            initials: personInitials(name),
            imageUrl: checkIn.attendee?.avatarUrl,
          ),
        ),
        const BgeGap.md(axis: Axis.horizontal),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              EventDetailEntry(
                children: [
                  Text(
                    name ?? l10n.eventsCheckInNoName,
                    style: theme.textTheme.bodyLarge,
                  ),
                  Text(
                    l10n.eventsCheckInArrived(
                      eventMomentLabel(
                        context,
                        checkIn.checkedInAt,
                        day: now,
                        now: now,
                      ),
                    ),
                    style: eventDetailQuiet(theme),
                  ),
                ],
              ),
              if (undo != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DateActionButton(
                    buttonKey: EventDateScreen.undoKey(checkIn.id),
                    style: DateActionStyle.row,
                    label: l10n.eventsCheckInUndo,
                    semanticLabel: l10n.eventsCheckInUndoFor(
                      name ?? l10n.eventsAttendeeSomeone,
                    ),
                    busy: busy,
                    busyLabel: l10n.eventDateInProgress,
                    // One reason for the whole page is enough: a host's
                    // other controls draw it.
                    showNote: false,
                    onPressed: () => undo(checkIn),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
