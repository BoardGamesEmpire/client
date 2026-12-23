import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:ui/src/focus/bge_focus_ring.dart';
import 'package:ui/src/focus/bge_pointer_focus.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A link inside a line of Markdown, as `BgeMarkdown` draws one (#1391): one
/// keyboard stop, ringed by a [BgeFocusRing], which Enter, a tap or a screen
/// reader's activation opens. A click draws no ring ([BgePointerFocus]).
///
/// It is a box in the line, so it never shares its lines with the text
/// around it: a link too long for what is left of a line starts on the next
/// one, and its own words wrap inside it.
///
/// Not exported: `BgeMarkdown` places it.
class MarkdownLink extends StatefulWidget {
  /// Creates the link that draws [text] and calls [onOpen].
  const MarkdownLink({
    required this.text,
    required this.style,
    required this.strutStyle,
    required this.onOpen,
    required this.sortKey,
    required this.textAlign,
    this.textDirection,
    this.semanticsLabel,
    super.key,
  });

  /// The link's words, their sizes already scaled with the text.
  final InlineSpan text;

  /// The style of the paragraph around the link.
  final TextStyle style;

  /// The strut of the text around the link, so that its lines are as tall.
  final StrutStyle strutStyle;

  /// Opens the link.
  final VoidCallback onOpen;

  /// The side the words keep to where they wrap.
  final TextAlign textAlign;

  /// The direction of the words, or null for the app's.
  final TextDirection? textDirection;

  /// The link's place in the reading of the text around it.
  final SemanticsSortKey sortKey;

  /// The link's name, for one that holds no words to name it.
  final String? semanticsLabel;

  @override
  State<MarkdownLink> createState() => _MarkdownLinkState();
}

class _MarkdownLinkState extends State<MarkdownLink>
    with BgePointerFocus<MarkdownLink> {
  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(BgeTokens.of(context).radiusSm);
    return MergeSemantics(
      child: Semantics(
        link: true,
        label: widget.semanticsLabel,
        sortKey: widget.sortKey,
        child: BgeFocusRing(
          borderRadius: radius,
          suppressed: pointerFocus,
          // The words run to the box's sides.
          outsideSides: true,
          builder: (context, onFocusChange) => Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTapDown: (details) => notePointerPress(details.kind),
              onTap: widget.onOpen,
              onFocusChange: onFocusChange,
              focusColor: pointerFocusColor,
              borderRadius: radius,
              child: Text.rich(
                widget.text,
                textScaler: TextScaler.noScaling,
                style: widget.style,
                strutStyle: widget.strutStyle,
                textAlign: widget.textAlign,
                textDirection: widget.textDirection,
                // The ring and the ink hug the words, not the line.
                textWidthBasis: TextWidthBasis.longestLine,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
