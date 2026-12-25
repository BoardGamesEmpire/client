import 'package:events/src/create/event_chat_rules.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// Pins the create form filled from a draft (#590): what a parked event's
/// form sends unchanged is the draft it was queued with.
void main() {
  // As the form sends them: in UTC, from local picks.
  DateTime at(int day, [int hour = 19]) =>
      DateTime(2026, 11, day, hour, 30).toUtc();
  EventOccurrenceDraft date(int day, {String? label, int? endHour}) =>
      EventOccurrenceDraft(
        label: label,
        startDate: at(day),
        endDate: endHour == null ? null : at(day, endHour),
      );

  final drafts = <String, EventDraft>{
    'a title only, with its one date': EventDraft(
      title: 'Game night',
      occurrences: [date(14)],
    ),
    'every basic and two named invitees': EventDraft(
      title: 'Game night',
      householdId: 'h_1',
      description: 'Bring a chair.\nWe are short.',
      location: "Ana's place",
      url: 'https://example.com/night',
      type: EventType.strategyNight,
      reach: Reach.friendsOfFriends,
      occurrences: [date(14, endHour: 23)],
      inviteUserIds: const ['u_1', 'u_2'],
      inviteeNames: const {'u_1': 'Ana B', 'u_2': 'Bo C'},
    ),
    'several days with labels': EventDraft(
      title: 'Weekend',
      schedulingMode: EventSchedulingMode.multiDay,
      occurrences: [
        date(14, label: 'Friday'),
        date(15),
        date(16, label: 'Sunday', endHour: 22),
      ],
    ),
    'a poll with three dates': EventDraft(
      title: 'Which night?',
      schedulingMode: EventSchedulingMode.poll,
      occurrences: [date(14), date(21), date(28)],
    ),
    'a vote with numbers of its own': EventDraft(
      title: 'Game night',
      occurrences: [date(14)],
      policy: const EventPolicyDraft(
        gameAdditionMode: GameAdditionMode.requiresVote,
        voteThresholdType: VoteThresholdType.supermajority,
        voteThresholdValue: 80,
        voteQuorumType: VoteQuorumType.fixedCount,
        voteQuorumValue: 4,
        votingWindowHours: 48,
      ),
    ),
    'a chat spectators post in, with both levels narrowed': EventDraft(
      title: 'Game night',
      occurrences: [date(14)],
      policy: const EventPolicyDraft(
        allowMemberInvites: false,
        chatReadAccess: EventChatAccess.maybeOrAttending,
        chatPostAccess: EventChatAccess.attending,
        chatSpectatorsMayPost: true,
      ),
    ),
    'no chat, and games the host adds': EventDraft(
      title: 'Game night',
      occurrences: [date(14)],
      policy: const EventPolicyDraft(
        gameAdditionMode: GameAdditionMode.hostOnly,
        chatEnabled: false,
      ),
    ),
    'an invitee queued with no name': EventDraft(
      title: 'Game night',
      occurrences: [date(14)],
      inviteUserIds: const ['u_1', 'u_2'],
      inviteeNames: const {'u_2': 'Bo C'},
    ),
  };

  for (final MapEntry(key: name, value: draft) in drafts.entries) {
    test('$name: is sent as it was queued, and is valid', () {
      final form = buildEventCreateForm();

      fillEventCreateForm(form, draft);

      expect(form.valid, isTrue);
      expect(draftOf(form), draft);
    });
  }

  // Filled in the other order, narrowing who reads past the default for who
  // posts would read as the form matching it, and say so under the menu.
  test('both chat levels narrowed alike are not a change the form made', () {
    final form = buildEventCreateForm();

    fillEventCreateForm(
      form,
      EventDraft(
        title: 'Game night',
        occurrences: [date(14)],
        policy: const EventPolicyDraft(
          chatReadAccess: EventChatAccess.attending,
          chatPostAccess: EventChatAccess.attending,
        ),
      ),
    );

    final post = form.control(EventCreateControls.chatPost) as ChatPostControl;
    expect(post.value, EventChatAccess.attending);
    expect(post.matchedRead, isFalse);
  });

  test('a draft with no date keeps the one empty row', () {
    final form = buildEventCreateForm();

    fillEventCreateForm(form, const EventDraft(title: 'Game night'));

    final dates = form.control(
      EventCreateControls.dates,
    ) as FormArray<Map<String, Object?>>;
    expect(dates.controls, hasLength(1));
    expect(draftOf(form).occurrences, const [EventOccurrenceDraft()]);
  });
}
