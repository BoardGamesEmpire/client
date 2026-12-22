import 'package:events/src/chat/chat_offer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/chat_harness.dart';
import '../support/event_list_items.dart';

/// Who is offered an event's chat (#1128).
void main() {
  EventPolicy policy({bool? chat}) => EventPolicy(
    id: 'p1',
    eventId: 'e1',
    allowMemberInvites: true,
    allowGuestInvites: false,
    restrictToGameCategories: false,
    requireHostApprovalToJoin: false,
    allowSpectators: false,
    strictCapacity: false,
    gameAdditionMode: GameAdditionMode.requiresVote,
    restrictToAttendeePool: false,
    voteThresholdType: VoteThresholdType.supermajority,
    voteThresholdValue: 75,
    voteQuorumType: VoteQuorumType.percentOfAttendees,
    voteQuorumValue: 40,
    votingWindowHours: 48,
    voteEligibility: VoteEligibility.allAttendees,
    interestedWeight: InterestedWeight.asAbstain,
    chatEnabled: chat,
    createdAt: kItemInstant,
    updatedAt: kItemInstant,
  );

  EventDetail detail({
    EventRole role = EventRole.participant,
    EventPolicy? rules,
  }) {
    final event = chatEvent(role: role);
    return EventDetail(
      snapshot: event.snapshot.copyWith(policy: rules),
      attendance: event.attendance,
    );
  }

  group('offersChat', () {
    for (final (role, chat, offered) in [
      (EventRole.participant, true, true),
      (EventRole.spectator, true, true),
      (EventRole.host, true, true),
      (EventRole.participant, false, false),
      (EventRole.organizer, false, false),
      (EventRole.unknown, false, false),
      (EventRole.host, false, true),
      (EventRole.coHost, false, true),
      (EventRole.moderator, false, true),
      (EventRole.participant, null, false),
      (EventRole.host, null, false),
    ]) {
      test(
        '${role.name}, with the chat ${switch (chat) {
          true => 'on',
          false => 'off',
          null => 'one the server has none of',
        }}: $offered',
        () {
          expect(
            offersChat(
              detail(
                role: role,
                rules: policy(chat: chat),
              ),
              viewerUserId: 'me',
            ),
            offered,
          );
        },
      );
    }

    test('without the rules, which not everyone is served, it does', () {
      expect(offersChat(detail(), viewerUserId: 'me'), isTrue);
    });

    test('not to someone who can see the event but is not on it', () {
      final event = detail(rules: policy(chat: true));
      final notOnIt = EventDetail(snapshot: event.snapshot);

      expect(offersChat(notOnIt, viewerUserId: 'owner'), isFalse);
      expect(offersChat(notOnIt, viewerUserId: null), isFalse);
      // The cached row is the session's own, so another's doesn't count.
      expect(offersChat(event, viewerUserId: 'owner'), isFalse);
    });

    test("reads the viewer's own row while the roster is unread, or the "
        'session names nobody yet', () {
      final event = detail(rules: policy(chat: true));
      final unread = EventDetail(
        snapshot: event.snapshot.copyWith(attendees: null),
        attendance: event.attendance,
      );

      expect(offersChat(unread, viewerUserId: 'me'), isTrue);
      expect(offersChat(event, viewerUserId: null), isTrue);
    });

    test("not for an event the server doesn't know yet", () {
      final event = detail(rules: policy(chat: true));
      final local = EventDetail(
        snapshot: event.snapshot.copyWith(
          event: event.snapshot.event.copyWith(isLocalOnly: true),
        ),
        attendance: event.attendance,
      );
      expect(offersChat(local, viewerUserId: 'me'), isFalse);
    });
  });

  test('moderatesChat is the roles that run the event', () {
    expect(
      {
        for (final role in EventRole.values)
          if (moderatesChat(detail(role: role), viewerUserId: 'me')) role,
      },
      {EventRole.host, EventRole.coHost, EventRole.moderator},
    );
    expect(moderatesChat(null, viewerUserId: 'me'), isFalse);
  });
}
