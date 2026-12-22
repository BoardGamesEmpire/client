import 'package:events/src/chat/chat_draft.dart';
import 'package:flutter/widgets.dart';

/// The text of a chat message being typed, with the people it names (#1128).
///
/// Whatever changes the text, [draft] follows it. The names that name someone
/// are drawn bold, so that one that has become plain text can be told from
/// them.
class ChatDraftController extends TextEditingController {
  ChatDraft _draft = const ChatDraft('');

  ChatDraft get draft => _draft;

  @override
  set value(TextEditingValue next) {
    final selection = next.selection;
    _draft = _draft.withText(
      next.text,
      caret: selection.isCollapsed ? selection.baseOffset : null,
    );
    super.value = next;
  }

  /// Puts [draft] in the field, with the caret at [caret], or else at its end.
  void write(ChatDraft draft, {int? caret}) {
    _draft = draft;
    super.value = TextEditingValue(
      text: draft.text,
      selection: TextSelection.collapsed(offset: caret ?? draft.text.length),
    );
  }

  /// Tells the listeners of the text again. A field given another controller
  /// starts its undo history with the next change it hears of, and so with
  /// the text as it was given only once told of it.
  void retell() => notifyListeners();

  /// Leaves out what was typed.
  @override
  String toString() => 'ChatDraftController($_draft)';

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    final mentions = _draft.mentions;
    final composing = value.composing;
    if (mentions.isEmpty || _draft.text != text) {
      return super.buildTextSpan(
        context: context,
        withComposing: withComposing,
        style: style,
      );
    }
    final underlines =
        withComposing && value.isComposingRangeValid && composing.isValid;
    final cuts = {
      0,
      text.length,
      for (final mention in mentions) ...[mention.start, mention.end],
      if (underlines) ...[composing.start, composing.end],
    }.toList()..sort();
    return TextSpan(
      style: style,
      children: [
        for (var i = 1; i < cuts.length; i++)
          TextSpan(
            text: text.substring(cuts[i - 1], cuts[i]),
            style: TextStyle(
              fontWeight:
                  mentions.any(
                    (each) => each.start <= cuts[i - 1] && cuts[i] <= each.end,
                  )
                  ? FontWeight.bold
                  : null,
              decoration:
                  underlines &&
                      composing.start <= cuts[i - 1] &&
                      cuts[i] <= composing.end
                  ? TextDecoration.underline
                  : null,
            ),
          ),
      ],
    );
  }
}
