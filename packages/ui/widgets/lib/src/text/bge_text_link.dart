import 'package:flutter/material.dart';
import 'package:ui/src/focus/bge_focus_ring.dart';
import 'package:ui/src/focus/bge_pointer_focus.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Words that are a link, on a line of their own, and not a heading: a
/// security advisory's title (#236), an event's venue and its link (#526).
/// A title that opens a page of the app is a `BgeTitleLink` instead.
///
/// The words are `primary` and underlined, so they read as a link by their
/// line as well as their colour. In high contrast they are `onSurface`, as
/// `primary` falls short of 7:1 there.
///
/// Every line the words wrap to is one target, at least
/// [BgeTokens.minTapTarget] each way and no wider than the words need,
/// however wide the room it is given. Enter, a tap and a screen reader's
/// activation all call [onOpen]. A [BgeFocusRing] rings it from the keyboard;
/// a mouse's or a trackpad's press draws neither the ring nor the ink's
/// focus tint ([BgePointerFocus]). The ring goes outside the words at their
/// sides, so the link needs that much room there.
///
/// It is one semantics node: a link, its words, and [semanticsHint] where
/// given, which says where the link goes when that isn't in the words.
class BgeTextLink extends StatefulWidget {
  /// Creates the link [text], which calls [onOpen].
  const BgeTextLink({
    required this.text,
    required this.onOpen,
    this.semanticsHint,
    this.style,
    this.linkKey,
    super.key,
  });

  /// The words of the link.
  final String text;

  /// Opens what the link leads to.
  final VoidCallback onOpen;

  /// What a screen reader hears after the words, saying where they lead.
  final String? semanticsHint;

  /// The words' style, which the link colours and underlines. Where null,
  /// the style of the text around it.
  final TextStyle? style;

  /// A key on the link's target itself.
  final Key? linkKey;

  @override
  State<BgeTextLink> createState() => _BgeTextLinkState();
}

class _BgeTextLinkState extends State<BgeTextLink>
    with BgePointerFocus<BgeTextLink> {
  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(tokens.radiusSm);
    final color = MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : scheme.primary;
    // Read here, above the link's Material, which sets a default of its own.
    final style = widget.style ?? DefaultTextStyle.of(context).style;

    // A tight width, as an Expanded gives, would stretch the target and the
    // ring across the row: the Align lets them take only what the words need.
    return Align(
      alignment: AlignmentDirectional.topStart,
      widthFactor: 1,
      heightFactor: 1,
      child: MergeSemantics(
        child: Semantics(
          link: true,
          hint: widget.semanticsHint,
          child: BgeFocusRing(
            borderRadius: radius,
            suppressed: pointerFocus,
            // The words run to the box's sides.
            outsideSides: true,
            builder: (context, onFocusChange) => Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: widget.linkKey,
                onTapDown: (details) => notePointerPress(details.kind),
                onTap: widget.onOpen,
                onFocusChange: onFocusChange,
                focusColor: pointerFocusColor,
                borderRadius: radius,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: tokens.minTapTarget,
                    minWidth: tokens.minTapTarget,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      widget.text,
                      // Words that wrap would otherwise take the whole row.
                      textWidthBasis: TextWidthBasis.longestLine,
                      style: style.copyWith(
                        color: color,
                        decoration: TextDecoration.underline,
                        decorationColor: color,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
