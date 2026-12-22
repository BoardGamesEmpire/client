import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/screens/event_date_screen.dart';
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens the people a host can check in to a date (#1302), and answers with
/// the one picked, or null for none.
///
/// [attendees] is the event's cached roster: null where no read has carried
/// one, and empty where the server doesn't show it to this user. Each says so
/// in place of the people. Those in [checkedIn], by attendee id, and
/// [viewerAttendeeId] are left out: the viewer checks themselves in with a
/// button of their own, whose rules differ.
///
/// A pop-up ([showBgePopup]), named by its heading.
Future<EventAttendee?> showCheckInPeople(
  BuildContext context, {
  required List<EventAttendee>? attendees,
  required Set<String> checkedIn,
  String? viewerAttendeeId,
}) => showBgePopup<EventAttendee>(
  context,
  semanticLabel: EventsLocalizations.of(context).eventsCheckInSomeone,
  builder: (_) => _PeoplePopup(
    attendees: attendees,
    people: checkInCandidates(
      attendees ?? const [],
      checkedIn: checkedIn,
      viewerAttendeeId: viewerAttendeeId,
    ),
    viewerAttendeeId: viewerAttendeeId,
  ),
);

/// Who of [attendees] is left to check in: those going first, then by answer
/// as the roster groups them, each in the roster's order.
List<EventAttendee> checkInCandidates(
  List<EventAttendee> attendees, {
  required Set<String> checkedIn,
  String? viewerAttendeeId,
}) => [
  for (final status in const [
    EventParticipationStatus.attending,
    EventParticipationStatus.maybe,
    EventParticipationStatus.invited,
    EventParticipationStatus.notAttending,
    EventParticipationStatus.unknown,
  ])
    for (final attendee in attendees)
      if (attendee.status == status &&
          attendee.id != viewerAttendeeId &&
          !checkedIn.contains(attendee.id))
        attendee,
];

class _PeoplePopup extends StatelessWidget {
  const _PeoplePopup({
    required this.attendees,
    required this.people,
    required this.viewerAttendeeId,
  });

  final List<EventAttendee>? attendees;
  final List<EventAttendee> people;
  final String? viewerAttendeeId;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final note = switch (attendees) {
      null => l10n.eventsCheckInPeopleNotLoaded,
      [] => l10n.eventsDetailAttendeesHidden,
      _ when people.isNotEmpty => null,
      // The viewer is left out of the people, and may not be in themselves.
      final everyone when everyone.every((a) => a.id == viewerAttendeeId) =>
        l10n.eventsCheckInPeopleOnlyViewer,
      _ => l10n.eventsCheckInPeopleNone,
    };

    // Scrolls once the people outgrow the screen, as at 200% text.
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.spaceLg),
            child: BgeHeading(
              l10n.eventsCheckInSomeone,
              headingLevel: 1,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const BgeGap.sm(),
          if (note != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: tokens.spaceLg),
              child: EventDetailNote(note),
            ),
          for (final person in people)
            _PersonRow(
              key: EventDateScreen.personKey(person.id),
              person: person,
            ),
        ],
      ),
    );
  }
}

/// One person to check in: a tap picks them and closes the pop-up.
class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, super.key});

  final EventAttendee person;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final name = person.name;
    final answer = eventRsvpLabel(l10n, person.status);

    return MergeSemantics(
      child: BgeRowFocusRing(
        builder: (context, row) => ListTile(
          focusNode: row.focusNode,
          onFocusChange: row.onFocusChange,
          focusColor: row.focusColor,
          leading: BgeAvatar(
            initials: personInitials(name),
            imageUrl: person.avatarUrl,
          ),
          title: Text(name ?? l10n.eventsCheckInNoName),
          subtitle: answer == null ? null : Text(answer),
          onTap: row.onTap(() => Navigator.of(context).pop(person)),
        ),
      ),
    );
  }
}
