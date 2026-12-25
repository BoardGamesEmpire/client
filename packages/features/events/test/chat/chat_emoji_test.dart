import 'package:events/l10n/events_localizations_en.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final l10n = EventsLocalizationsEn();

  test('there are 24, each another character with another name', () {
    expect(ChatEmoji.values, hasLength(24));
    expect(
      {for (final emoji in ChatEmoji.values) emoji.character},
      hasLength(24),
    );
    expect(
      {for (final emoji in ChatEmoji.values) emoji.label(l10n)},
      hasLength(24),
    );
  });

  test(
    'the heart is the one the server takes, with its variation selector',
    () {
      expect(ChatEmoji.of('\u{2764}\u{FE0F}'), ChatEmoji.redHeart);
      expect(ChatEmoji.of('\u{2764}'), isNull);
    },
  );

  test('the menu offers the first six', () {
    expect(ChatEmoji.quick, ChatEmoji.values.take(6));
  });

  test('one that is not of the set is its own name', () {
    expect(ChatEmoji.nameOf(l10n, '\u{1F44D}'), 'thumbs up');
    expect(ChatEmoji.nameOf(l10n, '\u{1F996}'), '\u{1F996}');
  });
}
