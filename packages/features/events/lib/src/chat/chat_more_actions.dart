import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';

/// The app bar's More actions menu, for someone who moderates the chat
/// (#1128): the refresh, which everyone else has a button for, and the people
/// who are muted. In one menu they leave the title the room it has for
/// everyone.
class ChatMoreActions extends StatelessWidget {
  const ChatMoreActions({
    required this.focusNode,
    required this.refreshing,
    required this.onRefresh,
    required this.onMutedPeople,
    super.key,
  });

  /// The button's.
  final FocusNode focusNode;

  /// Whether a refresh the reader asked for is running.
  final bool refreshing;
  final VoidCallback onRefresh;
  final VoidCallback onMutedPeople;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    return MenuAnchor(
      // Without it, and an item's autofocus, the arrows skip the open menu.
      childFocusNode: focusNode,
      // Held to the screen, a long entry wraps at large text.
      crossAxisUnconstrained: false,
      menuChildren: [
        MenuItemButton(
          key: EventChatScreen.refreshKey,
          autofocus: !refreshing,
          overflowAxis: Axis.vertical,
          leadingIcon: const Icon(Icons.refresh),
          onPressed: refreshing ? null : onRefresh,
          child: Text(
            refreshing ? l10n.eventsRefreshInProgress : l10n.eventsChatRefresh,
          ),
        ),
        MenuItemButton(
          key: EventChatScreen.mutedPeopleKey,
          autofocus: refreshing,
          overflowAxis: Axis.vertical,
          leadingIcon: const Icon(Icons.voice_over_off_outlined),
          onPressed: onMutedPeople,
          child: Text(l10n.eventsChatMutedPeople),
        ),
      ],
      builder: (context, controller, _) => MergeSemantics(
        child: Semantics(
          expanded: controller.isOpen,
          value: refreshing ? l10n.eventsRefreshInProgress : null,
          child: IconButton(
            key: EventChatScreen.moreActionsKey,
            focusNode: focusNode,
            icon: refreshing
                ? const BgeSpinner.icon(tint: BgeSpinnerTint.theme)
                : const Icon(Icons.more_vert),
            tooltip: l10n.eventsDetailMoreActions,
            onPressed: controller.isOpen ? controller.close : controller.open,
          ),
        ),
      ),
    );
  }
}
