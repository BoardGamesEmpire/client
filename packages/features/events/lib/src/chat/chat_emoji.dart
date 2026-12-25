import 'package:events/l10n/events_localizations.dart';

/// The emoji the chat offers to react with, each with a name of its own
/// (#1437). A message can carry others, which other clients added.
enum ChatEmoji {
  redHeart('\u{2764}\u{FE0F}'),
  thumbsUp('\u{1F44D}'),
  thumbsDown('\u{1F44E}'),
  tearsOfJoy('\u{1F602}'),
  surprised('\u{1F62E}'),
  crying('\u{1F622}'),
  angry('\u{1F621}'),
  partyPopper('\u{1F389}'),
  foldedHands('\u{1F64F}'),
  clapping('\u{1F44F}'),
  fire('\u{1F525}'),
  eyes('\u{1F440}'),
  thinking('\u{1F914}'),
  heartEyes('\u{1F60D}'),
  sunglasses('\u{1F60E}'),
  partying('\u{1F973}'),
  nervousLaugh('\u{1F605}'),
  sobbing('\u{1F62D}'),
  raisedHands('\u{1F64C}'),
  hundredPoints('\u{1F4AF}'),
  checkMark('\u{2705}'),
  crossMark('\u{274C}'),
  dice('\u{1F3B2}'),
  trophy('\u{1F3C6}');

  const ChatEmoji(this.character);

  /// As the server stores it: fully qualified, so the heart has its variation
  /// selector.
  final String character;

  /// Those a message's menu offers at once.
  static const List<ChatEmoji> quick = [
    redHeart,
    thumbsUp,
    thumbsDown,
    tearsOfJoy,
    surprised,
    crying,
  ];

  /// The one that is [character], or null where it isn't one of these.
  static ChatEmoji? of(String character) => _byCharacter[character];

  static final Map<String, ChatEmoji> _byCharacter = {
    for (final emoji in values) emoji.character: emoji,
  };

  /// The words for [character]. One that isn't of the set is given as it is,
  /// and a screen reader has a name of its own for it.
  static String nameOf(EventsLocalizations l10n, String character) =>
      of(character)?.label(l10n) ?? character;

  /// What it is called.
  String label(EventsLocalizations l10n) => switch (this) {
    redHeart => l10n.eventsChatEmojiRedHeart,
    thumbsUp => l10n.eventsChatEmojiThumbsUp,
    thumbsDown => l10n.eventsChatEmojiThumbsDown,
    tearsOfJoy => l10n.eventsChatEmojiTearsOfJoy,
    surprised => l10n.eventsChatEmojiSurprised,
    crying => l10n.eventsChatEmojiCrying,
    angry => l10n.eventsChatEmojiAngry,
    partyPopper => l10n.eventsChatEmojiPartyPopper,
    foldedHands => l10n.eventsChatEmojiFoldedHands,
    clapping => l10n.eventsChatEmojiClapping,
    fire => l10n.eventsChatEmojiFire,
    eyes => l10n.eventsChatEmojiEyes,
    thinking => l10n.eventsChatEmojiThinking,
    heartEyes => l10n.eventsChatEmojiHeartEyes,
    sunglasses => l10n.eventsChatEmojiSunglasses,
    partying => l10n.eventsChatEmojiPartying,
    nervousLaugh => l10n.eventsChatEmojiNervousLaugh,
    sobbing => l10n.eventsChatEmojiSobbing,
    raisedHands => l10n.eventsChatEmojiRaisedHands,
    hundredPoints => l10n.eventsChatEmojiHundredPoints,
    checkMark => l10n.eventsChatEmojiCheckMark,
    crossMark => l10n.eventsChatEmojiCrossMark,
    dice => l10n.eventsChatEmojiDice,
    trophy => l10n.eventsChatEmojiTrophy,
  };
}
