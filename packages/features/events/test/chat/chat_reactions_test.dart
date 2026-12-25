import 'package:events/src/chat/chat_reactions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

const _up = '\u{1F44D}';
const _heart = '\u{2764}\u{FE0F}';
const _dice = '\u{1F3B2}';

ChatMessage _message(List<ChatReaction>? reactions, {bool deleted = false}) =>
    ChatMessage(
      id: 'm1',
      eventId: 'e1',
      sequence: 1,
      revision: 1,
      mentions: const [],
      reactions: reactions,
      createdAt: DateTime.utc(2026, 12, 20),
      deletedAt: deleted ? DateTime.utc(2026, 12, 21) : null,
    );

void main() {
  const served = [
    ChatReaction(emoji: _up, userIds: ['ada', 'me']),
    ChatReaction(emoji: _heart, userIds: ['me']),
    ChatReaction(emoji: _dice, userIds: ['bo']),
  ];

  List<ChatReaction>? shown(
    Map<String, bool> wished, {
    List<ChatReaction>? of = served,
    String? viewerId = 'me',
    bool deleted = false,
  }) => shownReactions(
    _message(of, deleted: deleted),
    viewerId: viewerId,
    reacting: {
      for (final MapEntry(key: emoji, value: on) in wished.entries)
        (messageId: 'm1', emoji: emoji): on,
    },
  );

  test('one added to an emoji that is there joins it', () {
    expect(shown({_dice: true}), const [
      ChatReaction(emoji: _up, userIds: ['ada', 'me']),
      ChatReaction(emoji: _heart, userIds: ['me']),
      ChatReaction(emoji: _dice, userIds: ['bo', 'me']),
    ]);
  });

  test('a new emoji goes last', () {
    expect(shown({'\u{1F525}': true}), const [
      ...served,
      ChatReaction(emoji: '\u{1F525}', userIds: ['me']),
    ]);
  });

  test('one taken back goes, and its emoji with its last user', () {
    expect(shown({_heart: false, _up: false}), const [
      ChatReaction(emoji: _up, userIds: ['ada']),
      ChatReaction(emoji: _dice, userIds: ['bo']),
    ]);
  });

  test('one the server has as wished changes nothing', () {
    expect(shown({_up: true, _dice: false, '\u{1F525}': false}), served);
  });

  test("another message's, and an unknown viewer's, change nothing", () {
    expect(
      shownReactions(
        _message(served),
        viewerId: 'me',
        reacting: {(messageId: 'm2', emoji: _dice): true},
      ),
      served,
    );
    expect(shown({_dice: true}, viewerId: null), served);
  });

  test('a message served without any stays so, and a deleted one has none', () {
    expect(shown({_up: true}, of: null), isNull);
    expect(shown({_up: true}, deleted: true), isEmpty);
  });
}
