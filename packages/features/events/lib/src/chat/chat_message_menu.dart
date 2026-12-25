import 'dart:math' as math;

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_emoji_button.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_one_press.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One thing the viewer can do to a message, as its menu lists it (#1128).
final class ChatRowAction {
  const ChatRowAction({
    required this.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.onlineOnly = false,
    this.enabled = true,
  });

  /// Key on the menu's item.
  final Key key;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  /// Whether it asks the server at once, and so waits for a connection.
  final bool onlineOnly;

  /// False while something else that is under way has to end first.
  final bool enabled;
}

/// The button that opens a message's menu, and the menu: a few emoji to react
/// with over what else can be done to it (#1437).
class ChatMessageMenu extends StatelessWidget {
  const ChatMessageMenu({
    required this.messageId,
    required this.label,
    required this.emoji,
    required this.actions,
    required this.controller,
    required this.anchorKey,
    required this.focusNode,
    required this.updating,
    super.key,
  });

  final String messageId;
  final String label;

  /// Null where nobody can react, or nobody knows who the viewer is.
  final ChatEmojiRow? emoji;
  final List<ChatRowAction> actions;
  final MenuController controller;

  /// Key on what a position to open the menu at is measured from.
  final GlobalKey anchorKey;
  final FocusNode? focusNode;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final offline = BgeConnectivityScope.offlineOf(context);
    final emoji = this.emoji;
    bool pressable(ChatRowAction action) =>
        action.enabled && !(action.onlineOnly && offline);
    final emojiFirst = emoji != null && !offline && _EmojiRow.canPress(emoji);
    final first = actions.indexWhere(pressable);
    return BgeOnlineOnlyMenu(
      controller: controller,
      builder: (context, controller) => MenuAnchor(
        key: anchorKey,
        controller: controller,
        // Without it, and the item's autofocus, the arrows skip the open menu.
        childFocusNode: focusNode,
        menuChildren: [
          if (emoji != null)
            ChatOnePress(
              child: _EmojiRow(
                key: ChatMessageRow.emojiRowKey(messageId),
                messageId: messageId,
                emoji: emoji,
                controller: controller,
              ),
            ),
          for (final (index, action) in actions.indexed)
            ChatOnePress(
              child: MenuItemButton(
                key: action.key,
                autofocus: !emojiFirst && index == math.max(0, first),
                leadingIcon: Icon(action.icon),
                onPressed: pressable(action) ? action.onPressed : null,
                child: action.onlineOnly
                    ? BgeOnlineOnlyLabel(action.label)
                    : Text(action.label),
              ),
            ),
        ],
        builder: (context, controller, _) => BgeInertButton(
          inert: updating,
          label: label,
          expanded: controller.isOpen,
          focusNode: focusNode,
          onPressed: controller.isOpen ? controller.close : controller.open,
          builder: (context, focusNode, onPressed) => IconButton(
            key: ChatMessageRow.menuKey(messageId),
            focusNode: focusNode,
            icon: updating
                ? const BgeSpinner.icon()
                : const Icon(Icons.more_vert),
            tooltip: label,
            onPressed: onPressed,
          ),
        ),
      ),
    );
  }
}

/// The few emoji offered at once, and the way to the rest.
class _EmojiRow extends StatelessWidget {
  const _EmojiRow({
    required this.messageId,
    required this.emoji,
    required this.controller,
    super.key,
  });

  final String messageId;
  final ChatEmojiRow emoji;
  final MenuController controller;

  /// The first of the buttons that takes a press, online: null for the one
  /// that leads to the rest.
  static ChatEmoji? _firstOf(ChatEmojiRow emoji) =>
      ChatEmoji.quick.where((each) => emoji.takes(each.character)).firstOrNull;

  static bool canPress(ChatEmojiRow emoji) =>
      emoji.hasMore || _firstOf(emoji) != null;

  /// Closes the menu, and then does [act], once focus is back on the menu's
  /// button: as [MenuItemButton] does.
  void _pick(VoidCallback act) {
    controller.close();
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        FocusManager.instance.applyFocusChangesIfNeeded();
        act();
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final first = _firstOf(emoji);
    final width = math.min(
      // The menu gives its items all the width they ask for, and cuts off
      // what is past its own: the screen's, less this much on each side.
      MediaQuery.sizeOf(context).width - 2 * tokens.spaceSm,
      // One line of them.
      (ChatEmoji.quick.length + 1) * tokens.minTapTarget + 2 * tokens.spaceXs,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: tokens.spaceXs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final each in ChatEmoji.quick)
                  ChatEmojiButton(
                    buttonKey: ChatMessageRow.emojiKey(
                      messageId,
                      each.character,
                    ),
                    emoji: each,
                    row: emoji,
                    autofocus: !offline && each == first,
                    onPressed: () => _pick(
                      () => emoji.onToggle(
                        each.character,
                        on: !emoji.own.contains(each.character),
                      ),
                    ),
                  ),
                BgeOnlineOnly(
                  enabled: emoji.hasMore,
                  showNote: false,
                  child: IconButton(
                    key: ChatMessageRow.moreEmojiKey(messageId),
                    autofocus: !offline && first == null,
                    style: ChatEmojiButton.styleOf(context),
                    tooltip: EventsLocalizations.of(context)
                        .eventsChatMoreEmoji,
                    onPressed: offline || !emoji.hasMore
                        ? null
                        : () => _pick(emoji.onMore),
                    icon: const Icon(Icons.add_reaction_outlined),
                  ),
                ),
              ],
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: tokens.spaceSm),
              child: ChatEmojiNote(row: emoji),
            ),
          ],
        ),
      ),
    );
  }
}
