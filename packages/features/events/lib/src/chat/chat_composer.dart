import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/chat/chat_draft_controller.dart';
import 'package:events/src/chat/chat_mention_suggestions.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// An edit being made in the composer: whether it is on its way, and whether
/// its message has been deleted meanwhile.
typedef ComposerEdit = ({bool saving, bool deleted});

/// Writes a message in an event's chat, or with [edit] changes one (#1128).
///
/// Typing '@' suggests [people] to mention. While they show, the arrows move
/// among them, Enter and Tab pick, and Escape closes them.
///
/// Enter sends and Shift+Enter starts a line, on a keyboard with keys. While
/// an input method is composing, Enter is its own: it picks a word. An
/// on-screen keyboard's Enter starts a line, and the button sends. The browser
/// of a phone or a tablet doesn't say which keyboard an Enter is from, so there
/// each one starts a line.
///
/// When posting isn't allowed, or editing during an edit, the field stays,
/// read-only, with what was typed in it, and says why.
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    required this.controller,
    required this.focusNode,
    required this.permission,
    required this.names,
    required this.onSend,
    required this.onCancelReply,
    required this.onCancelEdit,
    this.people = const [],
    this.replyTo,
    this.edit,
    this.occurrenceId,
    this.onTyping,
    this.inputMethodComposing,
    this.inBrowser = kIsWeb,
    super.key,
  });

  static const Key fieldKey = Key('event_chat.field');
  static const Key sendKey = Key('event_chat.send');
  static const Key cancelReplyKey = Key('event_chat.cancel_reply');
  static const Key cancelEditKey = Key('event_chat.cancel_edit');
  static const Key counterKey = Key('event_chat.counter');
  static const Key noteKey = Key('event_chat.composer_note');

  /// The most people one message may mention.
  static const int maxMentions = 20;

  /// How long a message is when the counter first shows.
  static const int countsFrom = 3800;

  /// The most lines the field shows at once.
  static const int maxLines = 5;

  final ChatDraftController controller;
  final FocusNode focusNode;

  /// Whether the viewer may do what the composer is for: post, or edit.
  final ChatPermission permission;

  final ChatNames names;

  /// Whom a message can mention.
  final List<MentionablePerson> people;

  /// Sends the text, trimmed, or with [edit] saves it. The field is emptied
  /// after it for a message, and keeps an edit until it is made.
  final ValueChanged<ChatDraft> onSend;

  final VoidCallback onCancelReply;

  /// Gives the edit up: by its button, or by Escape.
  final VoidCallback onCancelEdit;

  /// Told as the viewer changes the text of a new message, while it isn't
  /// blank. Never of what the app writes into the field.
  final VoidCallback? onTyping;

  /// The message being answered.
  final ChatQuote? replyTo;

  /// The edit being made, or null for a new message.
  final ComposerEdit? edit;

  /// The date the message will be about.
  final String? occurrenceId;

  /// Whether the platform says an input method is composing. The field's own
  /// composing range says it too, except on the web with semantics on.
  final bool Function()? inputMethodComposing;

  /// Whether the app runs in a browser. For tests, which don't.
  final bool inBrowser;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  final FocusNode _send = FocusNode(debugLabel: 'ChatComposer.send');
  final FocusNode _cancel = FocusNode(debugLabel: 'ChatComposer.cancel');

  /// How soon after a composition ends an Enter is still the one that ended
  /// it. Safari reports the end first, and the key after.
  static const Duration _composedLately = Duration(milliseconds: 100);

  bool _composing = false;

  /// Runs for [_composedLately] after a composition ends.
  Timer? _composed;

  /// Whom to suggest for the mention being typed. While there are any, the
  /// list of them is open.
  List<MentionablePerson> _suggested = const [];
  int _highlighted = 0;

  /// Whether the arrows have moved [_highlighted] since the list last changed.
  bool _moved = false;

  /// The mention being typed as [_suggested] answers it.
  ({int at, String query})? _query;

  /// Where the '@' is whose suggestions were closed.
  int? _closedAt;

  @override
  void initState() {
    super.initState();
    _listen(widget);
  }

  @override
  void didUpdateWidget(ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode) {
      _stopListening(oldWidget);
      _listen(widget);
    }
    if (oldWidget.controller != widget.controller) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.retell();
      });
    }
    // Whether the field takes text, or the roster, can have changed.
    _suggest();
  }

  void _listen(ChatComposer to) {
    to.controller.addListener(_onTyped);
    to.focusNode.addListener(_onTyped);
  }

  void _stopListening(ChatComposer to) {
    to.controller.removeListener(_onTyped);
    to.focusNode.removeListener(_onTyped);
  }

  /// The text, the caret or the focus has changed.
  void _onTyped() => setState(() {
    _watchComposing();
    _suggest();
  });

  bool get _readOnly =>
      !widget.permission.allowed ||
      (widget.edit?.saving ?? false) ||
      (widget.edit?.deleted ?? false);

  void _suggest() {
    final controller = widget.controller;
    final query = widget.focusNode.hasFocus && !_readOnly
        ? mentionQuery(controller.draft, controller.selection)
        : null;
    if (query?.at != _closedAt) _closedAt = null;
    final suggested = query == null || _closedAt != null
        ? const <MentionablePerson>[]
        : matchingPeople(widget.people, query.query);
    if (query != _query || !listEquals(suggested, _suggested)) {
      _highlighted = 0;
      _moved = false;
    }
    _query = query;
    _suggested = suggested;
  }

  void _pick(MentionablePerson person) {
    final controller = widget.controller;
    final query = _query;
    if (query == null) return;
    final draft = controller.draft.withMention(
      at: query.at,
      end: controller.selection.baseOffset,
      userId: person.userId,
      name: person.name,
    );
    // Past a space, where the next word goes.
    final end = query.at + 1 + person.name.length;
    final spaced = draft.text.startsWith(RegExp(r'\s'), end)
        ? draft
        : draft.withText(
            draft.text.replaceRange(end, end, ' '),
            caret: end + 1,
          );
    controller.write(spaced, caret: end + 1);
  }

  void _closeSuggestions() => setState(() {
    _closedAt = _query?.at;
    _suggest();
  });

  void _watchComposing() {
    final composing = widget.controller.value.composing.isValid;
    if (_composing && !composing) {
      _composed?.cancel();
      _composed = Timer(_composedLately, () => _composed = null);
    }
    _composing = composing;
  }

  @override
  void dispose() {
    _stopListening(widget);
    _composed?.cancel();
    _send.dispose();
    _cancel.dispose();
    super.dispose();
  }

  /// What would be sent.
  ChatDraft get _draft => widget.controller.draft.trimmed();

  bool get _maySend {
    final draft = _draft;
    return !_readOnly &&
        !BgeConnectivityScope.offlineOf(context) &&
        !draft.isEmpty &&
        draft.people <= ChatComposer.maxMentions &&
        serverStringLength(draft.toBody()) <=
            EventChatRemoteDataSource.maxBodyLength;
  }

  /// The viewer changed the text: what the app writes into the field isn't
  /// told of here.
  void _onChanged(String text) {
    if (widget.edit == null && text.trim().isNotEmpty) widget.onTyping?.call();
  }

  void _submit() {
    if (!_maySend) return;
    final draft = _draft;
    // Before the button is disabled for an empty field.
    if (_send.hasFocus) widget.focusNode.requestFocus();
    // What is done with it may have the field hold something else.
    final editing = widget.edit != null;
    widget.onSend(draft);
    if (!editing) widget.controller.clear();
  }

  /// Whether an Enter is from a keyboard with keys, as far as can be told.
  ///
  /// A browser hands on the Enter of an on-screen keyboard as any other. So
  /// can Android, but with no scan code, and so with a physical key of its
  /// own. iOS makes no key event of one.
  bool _isFromKeys(KeyEvent enter) => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => !widget.inBrowser,
    TargetPlatform.android =>
      !widget.inBrowser &&
          (enter.physicalKey == PhysicalKeyboardKey.enter ||
              enter.physicalKey == PhysicalKeyboardKey.numpadEnter),
    _ => true,
  };

  /// Whether an input method has the keys.
  bool get _inputMethodHasKeys =>
      _composing ||
      _composed != null ||
      (widget.inputMethodComposing?.call() ?? false);

  /// Escape from anywhere in the composer leaves an edit.
  KeyEventResult _onEscape(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        widget.edit == null ||
        _inputMethodHasKeys) {
      return KeyEventResult.ignored;
    }
    _cancelEdit();
    return KeyEventResult.handled;
  }

  void _cancelEdit() {
    // What was asked for may be done by now, so it can't be taken back.
    if (widget.edit?.saving != true) widget.onCancelEdit();
  }

  /// The keys in the field: the input method's first, then those of an open
  /// list of suggestions, then Enter.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (isEnter && !_isFromKeys(event)) return KeyEventResult.ignored;
    if (event is! KeyUpEvent &&
        _suggested.isNotEmpty &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !_inputMethodHasKeys &&
        _onSuggestionKey(event)) {
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent ||
        !isEnter ||
        HardwareKeyboard.instance.isShiftPressed ||
        _inputMethodHasKeys) {
      return KeyEventResult.ignored;
    }
    // A held key sends once, and starts no lines either.
    if (event is KeyDownEvent) _submit();
    return KeyEventResult.handled;
  }

  /// Whether [event] was for the list of suggestions, and is done.
  bool _onSuggestionKey(KeyEvent event) {
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _highlight(_highlighted + 1);
      case LogicalKeyboardKey.arrowUp:
        _highlight(_highlighted - 1);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.tab:
        // Not again for a key that is held.
        if (event is KeyDownEvent) _pick(_suggested[_highlighted]);
      case LogicalKeyboardKey.escape:
        _closeSuggestions();
      default:
        return false;
    }
    return true;
  }

  void _highlight(int index) => setState(() {
    _highlighted = index % _suggested.length;
    _moved = true;
  });

  void _cancelReply() {
    if (_cancel.hasFocus) widget.focusNode.requestFocus();
    widget.onCancelReply();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final replyTo = widget.replyTo;
    final edit = widget.edit;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onEscape,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (edit != null) ...[
            _editing(context, l10n, saving: edit.saving),
            const _LabelRoom(),
          ],
          if (replyTo != null)
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    child: ChatQuoteBlock(
                      quote: replyTo,
                      names: widget.names,
                      answering: true,
                    ),
                  ),
                ),
                IconButton(
                  key: ChatComposer.cancelReplyKey,
                  focusNode: _cancel,
                  icon: const Icon(Icons.close),
                  tooltip: l10n.eventsChatCancelReply,
                  onPressed: _cancelReply,
                ),
              ],
            ),
          if (replyTo != null) const _LabelRoom(),
          _field(context, l10n, _note(context, l10n)),
        ],
      ),
    );
  }

  /// The line under the field.
  String? _note(BuildContext context, EventsLocalizations l10n) {
    final edit = widget.edit;
    if (edit != null && edit.deleted) return l10n.eventsChatEditDeleted;

    final permission = widget.permission;
    if (!permission.allowed) {
      final until = permission.mutedUntil;
      return chatPostingRefusal(
            l10n,
            permission.refusal,
            until: until == null ? null : widget.names.when(context, until),
          ) ??
          (edit == null
              ? l10n.eventsChatPostNotAllowed
              : l10n.eventsChatEditNotAllowed);
    }
    if (edit != null) return edit.saving ? l10n.eventsChatSaving : null;
    final date = widget.occurrenceId;
    return date == null
        ? null
        : l10n.eventsChatSendingFor(widget.names.date(context, date));
  }

  /// What the field is for during an edit, and the way out of it.
  Widget _editing(
    BuildContext context,
    EventsLocalizations l10n, {
    required bool saving,
  }) => Row(
    children: [
      Expanded(
        child: BgeNoteText(
          l10n.eventsChatEditing,
          // The field says it as it takes focus.
          live: false,
        ),
      ),
      BgeInertButton(
        inert: saving,
        label: l10n.eventsChatCancelEdit,
        focusNode: _cancel,
        onPressed: _cancelEdit,
        builder: (context, focusNode, onPressed) => TextButton(
          key: ChatComposer.cancelEditKey,
          focusNode: focusNode,
          style: saving ? BgeInertButton.heldStyle(context) : null,
          onPressed: onPressed,
          child: Text(l10n.eventsChatCancelEdit),
        ),
      ),
    ],
  );

  Widget _field(BuildContext context, EventsLocalizations l10n, String? note) {
    const max = EventChatRemoteDataSource.maxBodyLength;
    final draft = _draft;
    final length = serverStringLength(draft.toBody());
    final maySend = _maySend;
    final edit = widget.edit;
    final saving = edit?.saving ?? false;
    final submit = edit == null
        ? l10n.eventsChatSend
        : saving
        ? l10n.eventsChatSaving
        : l10n.eventsChatSaveEdit;
    final hint = [if (edit != null) l10n.eventsChatEditing, ?note].join('\n');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                // Two nodes, or the suggestions would be the field's children.
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: ChatMentionOverlay(
                    suggestions: _suggested.isEmpty
                        ? null
                        : ChatMentionSuggestions(
                            people: _suggested,
                            highlighted: _highlighted,
                            onPicked: _pick,
                          ),
                    field: Semantics(
                      container: true,
                      // A line under a field isn't read as it takes focus.
                      hint: hint.isEmpty ? null : hint,
                      child: TextField(
                        key: ChatComposer.fieldKey,
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        readOnly: _readOnly,
                        onChanged: _onChanged,
                        minLines: 1,
                        maxLines: ChatComposer.maxLines,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: l10n.eventsChatField,
                          errorText: length > max
                              ? l10n.eventsChatTooLong(max)
                              : draft.people > ChatComposer.maxMentions
                              ? l10n.eventsChatTooManyPeople(
                                  ChatComposer.maxMentions,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const BgeGap.xs(axis: Axis.horizontal),
            BgeOnlineOnly(
              enabled: maySend || saving,
              showNote: false,
              child: BgeInertButton(
                inert: saving,
                label: submit,
                focusNode: _send,
                onPressed: maySend || saving ? _submit : null,
                builder: (context, focusNode, onPressed) => IconButton.filled(
                  key: ChatComposer.sendKey,
                  focusNode: focusNode,
                  icon: saving
                      ? const BgeSpinner.icon()
                      : Icon(edit == null ? Icons.send : Icons.check),
                  tooltip: submit,
                  onPressed: onPressed,
                ),
              ),
            ),
          ],
        ),
        // The list itself never has focus.
        Semantics(
          container: true,
          child: LiveErrorRegion(
            message: _suggested.isEmpty
                ? null
                : _moved
                ? l10n.eventsChatMentionAt(
                    _suggested[_highlighted].name,
                    _highlighted + 1,
                    _suggested.length,
                  )
                : l10n.eventsChatMentionMatches(_suggested.length),
          ),
        ),
        if (BgeConnectivityScope.offlineOf(context)) const BgeOnlineOnlyNote(),
        if (length >= ChatComposer.countsFrom)
          BgeNoteText(
            l10n.eventsChatCounter(length, max),
            // Read at every key otherwise.
            live: false,
            textKey: ChatComposer.counterKey,
          ),
        if (note != null)
          // Heard as it changes, such as when a host mutes the viewer.
          BgeNoteText(note, textKey: ChatComposer.noteKey),
      ],
    );
  }
}

/// The room over the field for its label, half of which is drawn over its
/// edge, and a gap above that.
class _LabelRoom extends StatelessWidget {
  const _LabelRoom();

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return SizedBox(
      height:
          tokens.spaceSm +
          MediaQuery.textScalerOf(context).scale(tokens.spaceSm),
    );
  }
}
