import 'dart:math' as math;

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Someone a chat message can mention.
typedef MentionablePerson = ({String userId, String name, String? username});

/// The people on [roster] a message can mention (#1128): each has an account
/// and a name, and isn't the viewer. None while the roster hasn't been read.
List<MentionablePerson> mentionablePeople(
  List<EventAttendee> roster, {
  required String? viewerUserId,
}) => [
  for (final attendee in roster)
    if ((attendee.userId, attendee.name?.trim())
        case (
          final userId?,
          final name?,
        )
        when userId != viewerUserId && name.isNotEmpty)
      if (ChatDraft.mentionableId.hasMatch(userId))
        (userId: userId, name: name, username: attendee.username),
];

/// The most people suggested at once.
const int maxMentionSuggestions = 5;

/// Those of [people] whose name or username holds [query], whatever its case.
/// One that starts with it comes first.
List<MentionablePerson> matchingPeople(
  List<MentionablePerson> people,
  String query,
) {
  final wanted = query.toLowerCase();
  bool any(MentionablePerson person, bool Function(String word) test) =>
      test(person.name.toLowerCase()) ||
      test(person.username?.toLowerCase() ?? '');
  final starts = people.where((each) => any(each, (w) => w.startsWith(wanted)));
  final holds = people.where(
    (each) =>
        any(each, (w) => w.contains(wanted)) &&
        !any(each, (w) => w.startsWith(wanted)),
  );
  return starts.followedBy(holds).take(maxMentionSuggestions).toList();
}

/// What is typed after an '@' that starts a mention, with where that '@' is,
/// or null when the caret isn't after one. It is the last at the start of
/// [draft] or after white space, on the caret's line, and not yet a mention.
/// White space straight after it says that it stands for itself, as in
/// "Dinner @ Mo's".
({int at, String query})? mentionQuery(
  ChatDraft draft,
  TextSelection selection,
) {
  final caret = selection.baseOffset;
  if (!selection.isCollapsed || caret < 1 || caret > draft.text.length) {
    return null;
  }
  final typed = draft.text.substring(0, caret);
  final at = _starts.allMatches(typed).lastOrNull?.end;
  if (at == null || typed.contains('\n', at)) return null;
  if (typed.startsWith(RegExp(r'\s'), at)) return null;
  if (draft.mentions.any((mention) => at - 1 == mention.start)) return null;
  return (at: at - 1, query: typed.substring(at));
}

final RegExp _starts = RegExp(r'(?:^|(?<=\s))@');

/// The people suggested for the mention being typed, over the field (#1128).
///
/// Focus stays in the field, whose keys move [highlighted] and pick.
class ChatMentionSuggestions extends StatefulWidget {
  const ChatMentionSuggestions({
    required this.people,
    required this.highlighted,
    required this.onPicked,
    super.key,
  });

  static const Key listKey = Key('event_chat.mentions');

  /// Key on the choice of the person with [userId].
  static Key personKey(String userId) => Key('event_chat.mention_$userId');

  final List<MentionablePerson> people;
  final int highlighted;
  final ValueChanged<MentionablePerson> onPicked;

  @override
  State<ChatMentionSuggestions> createState() => _ChatMentionSuggestionsState();
}

class _ChatMentionSuggestionsState extends State<ChatMentionSuggestions> {
  final GlobalKey _row = GlobalKey();

  @override
  void didUpdateWidget(ChatMentionSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlighted == widget.highlighted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _row.currentContext;
      final render = row?.findRenderObject();
      if (row == null || render == null || !mounted) return;
      // This list alone, and not the page around the field.
      Scrollable.of(row).position
        ..ensureVisible(
          render,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        )
        ..ensureVisible(
          render,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final colors = theme.colorScheme;
    // A press leaves the caret, and the keyboard, where they are.
    return TextFieldTapRegion(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: EventsLocalizations.of(context).eventsChatMentions,
        child: Material(
          key: ChatMentionSuggestions.listKey,
          elevation: 3,
          color: colors.surfaceContainerHigh,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            side: BorderSide(color: colors.outline),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, person) in widget.people.indexed)
                  KeyedSubtree(
                    key: index == widget.highlighted ? _row : null,
                    child: _person(
                      context,
                      person,
                      highlighted: index == widget.highlighted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _person(
    BuildContext context,
    MentionablePerson person, {
    required bool highlighted,
  }) {
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final colors = theme.colorScheme;
    final corners = BorderRadius.circular(tokens.radiusMd);
    final username = person.username;
    final color = highlighted ? colors.onSecondaryContainer : colors.onSurface;
    final row = MergeSemantics(
      child: Semantics(
        button: true,
        selected: highlighted,
        child: InkWell(
          key: ChatMentionSuggestions.personKey(person.userId),
          canRequestFocus: false,
          borderRadius: corners,
          onTap: () => widget.onPicked(person),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tokens.minTapTarget),
            child: Ink(
              decoration: BoxDecoration(
                color: highlighted ? colors.secondaryContainer : null,
                borderRadius: corners,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spaceMd,
                vertical: tokens.spaceXs,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    person.name,
                    style: theme.textTheme.titleSmall?.copyWith(color: color),
                  ),
                  if (username != null && username != person.name)
                    Text(
                      username,
                      style: eventDetailQuiet(theme)?.copyWith(
                        color: highlighted ? color : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // The fill alone is too faint to find. It is the ring that focus has, as
    // the keys are on this person though the field has the focus.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: highlighted
            ? Border.all(
                color: BgeChipFocus.ringColor(theme, selected: true),
                width: tokens.focusOutlineWidth,
              )
            : null,
        borderRadius: corners,
      ),
      child: row,
    );
  }
}

/// Lays [suggestions] over [field], from its top edge up, as tall as they need
/// and there is room for. Without any there is only the field: an overlay with
/// nothing in it would still be a semantics node over the whole page, which on
/// the web takes the taps meant for what is under it.
class ChatMentionOverlay extends StatefulWidget {
  const ChatMentionOverlay({
    required this.suggestions,
    required this.field,
    super.key,
  });

  final Widget? suggestions;
  final Widget field;

  @override
  State<ChatMentionOverlay> createState() => _ChatMentionOverlayState();
}

class _ChatMentionOverlayState extends State<ChatMentionOverlay> {
  final OverlayPortalController _portal = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    if (widget.suggestions != null) _portal.show();
  }

  @override
  void didUpdateWidget(ChatMentionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.suggestions != null) == _portal.isShowing) return;
    // It can't be shown or hidden during a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final shows = widget.suggestions != null;
      if (shows == _portal.isShowing) return;
      shows ? _portal.show() : _portal.hide();
    });
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: (context, info) {
      final suggestions = widget.suggestions;
      if (suggestions == null) return const SizedBox.shrink();
      final tokens = BgeTokens.of(context);
      // Clear of the field's label, half of which is drawn over its edge.
      final gap =
          tokens.spaceXs +
          MediaQuery.textScalerOf(context).scale(tokens.spaceSm);
      final field = MatrixUtils.transformPoint(
        info.childPaintTransform,
        Offset.zero,
      );
      final room = field.dy - 2 * gap - MediaQuery.paddingOf(context).top;
      return Stack(
        children: [
          Positioned(
            left: field.dx,
            width: info.childSize.width,
            bottom: info.overlaySize.height - field.dy + gap,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(0, room)),
              child: suggestions,
            ),
          ),
        ],
      );
    },
    child: widget.field,
  );
}
