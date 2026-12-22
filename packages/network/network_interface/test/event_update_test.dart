import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

void main() {
  group('EventUpdate', () {
    test('is equal by its fields, with its text trimmed', () {
      // The bloc event that carries it compares by its props (#500).
      expect(
        EventUpdate(title: ' Game night ', clearUrl: true, reach: Reach.public),
        EventUpdate(title: 'Game night', clearUrl: true, reach: Reach.public),
      );
      expect(
        EventUpdate(title: 'Game night').hashCode,
        EventUpdate(title: 'Game night').hashCode,
      );
      expect(EventUpdate(title: 'a'), isNot(EventUpdate(location: 'a')));
    });

    test('a blank value is refused', () {
      expect(() => EventUpdate(title: '  '), throwsArgumentError);
      expect(() => EventUpdate(description: ''), throwsArgumentError);
      expect(() => EventUpdate(location: ' '), throwsArgumentError);
      expect(() => EventUpdate(url: ''), throwsArgumentError);
    });

    test('a value and its own clear flag are refused together', () {
      expect(
        () => EventUpdate(url: 'https://x.test', clearUrl: true),
        throwsArgumentError,
      );
      expect(
        () => EventUpdate(description: 'd', clearDescription: true),
        throwsArgumentError,
      );
      expect(
        () => EventUpdate(location: 'l', clearLocation: true),
        throwsArgumentError,
      );
    });

    test('an unknown type or reach is refused', () {
      expect(() => EventUpdate(type: EventType.unknown), throwsArgumentError);
      expect(() => EventUpdate(reach: Reach.unknown), throwsArgumentError);
    });

    test('isEmpty is true for the bare constructor only', () {
      expect(EventUpdate().isEmpty, isTrue);
      expect(EventUpdate(clearLocation: true).isEmpty, isFalse);
      expect(EventUpdate(reach: Reach.friends).isEmpty, isFalse);
    });
  });

  group('EventPolicyUpdate', () {
    test('is equal by its fields', () {
      expect(
        EventPolicyUpdate(voteThresholdValue: 75, clearVotingWindowHours: true),
        EventPolicyUpdate(voteThresholdValue: 75, clearVotingWindowHours: true),
      );
      expect(
        EventPolicyUpdate(voteQuorumValue: 2).hashCode,
        EventPolicyUpdate(voteQuorumValue: 2).hashCode,
      );
      expect(
        EventPolicyUpdate(voteQuorumValue: 2),
        isNot(EventPolicyUpdate(voteThresholdValue: 2)),
      );
    });

    test('an unknown enum is refused', () {
      expect(
        () => EventPolicyUpdate(gameAdditionMode: GameAdditionMode.unknown),
        throwsArgumentError,
      );
      expect(
        () => EventPolicyUpdate(voteThresholdType: VoteThresholdType.unknown),
        throwsArgumentError,
      );
      expect(
        () => EventPolicyUpdate(voteQuorumType: VoteQuorumType.unknown),
        throwsArgumentError,
      );
    });

    test('a window and its clear flag are refused together', () {
      expect(
        () => EventPolicyUpdate(
          votingWindowHours: 4,
          clearVotingWindowHours: true,
        ),
        throwsArgumentError,
      );
    });

    test('a number below 1 is refused', () {
      expect(
        () => EventPolicyUpdate(voteThresholdValue: 0),
        throwsArgumentError,
      );
      expect(() => EventPolicyUpdate(voteQuorumValue: -1), throwsArgumentError);
      expect(
        () => EventPolicyUpdate(votingWindowHours: 0),
        throwsArgumentError,
      );
    });

    test('isEmpty is true for the bare constructor only', () {
      expect(EventPolicyUpdate().isEmpty, isTrue);
      expect(EventPolicyUpdate(clearVotingWindowHours: true).isEmpty, isFalse);
      expect(EventPolicyUpdate(voteQuorumValue: 1).isEmpty, isFalse);
    });

    test('allowMemberInvites alone is a change, either way, compared by '
        'value', () {
      // Off and back on are each a change: on is no default here.
      expect(EventPolicyUpdate(allowMemberInvites: false).isEmpty, isFalse);
      expect(EventPolicyUpdate(allowMemberInvites: true).isEmpty, isFalse);
      expect(
        EventPolicyUpdate(allowMemberInvites: false),
        EventPolicyUpdate(allowMemberInvites: false),
      );
      expect(
        EventPolicyUpdate(allowMemberInvites: false).hashCode,
        EventPolicyUpdate(allowMemberInvites: false).hashCode,
      );
      expect(
        EventPolicyUpdate(allowMemberInvites: false),
        isNot(EventPolicyUpdate(allowMemberInvites: true)),
      );
    });

    test('each chat setting alone is a change, compared by value', () {
      final updates = <String, EventPolicyUpdate Function()>{
        'chatEnabled': () => EventPolicyUpdate(chatEnabled: false),
        'chatReadAccess': () => EventPolicyUpdate(
          chatReadAccess: EventChatAccess.attending,
        ),
        'chatPostAccess': () => EventPolicyUpdate(
          chatPostAccess: EventChatAccess.attending,
        ),
        'chatSpectatorsMayPost': () =>
            EventPolicyUpdate(chatSpectatorsMayPost: true),
      };

      for (final MapEntry(key: field, value: update) in updates.entries) {
        expect(update().isEmpty, isFalse, reason: field);
        expect(update(), update(), reason: field);
        expect(update().hashCode, update().hashCode, reason: field);
        expect(update(), isNot(EventPolicyUpdate()), reason: field);
      }
    });

    test('an unknown level reads as unknown, and an update refuses to send '
        'it', () {
      final unknown = EventChatAccess.fromWire('SomeFutureLevel');

      expect(unknown, EventChatAccess.unknown);
      expect(
        () => EventPolicyUpdate(chatReadAccess: unknown),
        throwsArgumentError,
      );
      expect(
        () => EventPolicyUpdate(chatPostAccess: unknown),
        throwsArgumentError,
      );
    });
  });

  group('EventOccurrencePolicyUpdate', () {
    test('is equal by its fields', () {
      expect(
        EventOccurrencePolicyUpdate(
          voteThresholdValue: 75,
          clearVotingWindowHours: true,
        ),
        EventOccurrencePolicyUpdate(
          voteThresholdValue: 75,
          clearVotingWindowHours: true,
        ),
      );
      expect(
        EventOccurrencePolicyUpdate(voteQuorumValue: 2).hashCode,
        EventOccurrencePolicyUpdate(voteQuorumValue: 2).hashCode,
      );
      expect(
        EventOccurrencePolicyUpdate(voteQuorumValue: 2),
        isNot(EventOccurrencePolicyUpdate(clearVoteQuorumValue: true)),
      );
    });

    test('throws for a value with its clear flag', () {
      expect(
        () => EventOccurrencePolicyUpdate(
          gameAdditionMode: GameAdditionMode.hostOnly,
          clearGameAdditionMode: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          voteThresholdType: VoteThresholdType.simpleMajority,
          clearVoteThresholdType: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          voteThresholdValue: 2,
          clearVoteThresholdValue: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          voteQuorumType: VoteQuorumType.fixedCount,
          clearVoteQuorumType: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          voteQuorumValue: 2,
          clearVoteQuorumValue: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          votingWindowHours: 4,
          clearVotingWindowHours: true,
        ),
        throwsArgumentError,
      );
    });

    test('throws for unknown', () {
      expect(
        () => EventOccurrencePolicyUpdate(
          gameAdditionMode: GameAdditionMode.unknown,
        ),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(
          voteThresholdType: VoteThresholdType.unknown,
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            EventOccurrencePolicyUpdate(voteQuorumType: VoteQuorumType.unknown),
        throwsArgumentError,
      );
    });

    test('throws for 0', () {
      expect(
        () => EventOccurrencePolicyUpdate(voteThresholdValue: 0),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(voteQuorumValue: 0),
        throwsArgumentError,
      );
      expect(
        () => EventOccurrencePolicyUpdate(votingWindowHours: 0),
        throwsArgumentError,
      );
    });

    test('isEmpty is true only with nothing set', () {
      expect(EventOccurrencePolicyUpdate().isEmpty, isTrue);
      expect(
        EventOccurrencePolicyUpdate(clearGameAdditionMode: true).isEmpty,
        isFalse,
      );
      expect(
        EventOccurrencePolicyUpdate(
          voteThresholdType: VoteThresholdType.simpleMajority,
        ).isEmpty,
        isFalse,
      );
      expect(
        EventOccurrencePolicyUpdate(votingWindowHours: 1).isEmpty,
        isFalse,
      );
    });
  });
}
