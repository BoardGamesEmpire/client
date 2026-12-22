import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:ui/src/focus/bge_focus_park.dart';
import 'package:ui/src/focus/bge_focus_ring.dart';
import 'package:ui/src/focus/bge_pointer_focus.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A title as the link to its game's page (#798, #1279): a pop-up's, or the
/// body title of a page whose app bar has none (#1207). Drawn in the primary
/// colour and underlined, so it reads as a link by its line as
/// well as its colour, and heard as the heading and as a link. Wherever a
/// screen names a game and would offer a button to open the game's page,
/// the title is this link and there is no button (`STYLE_GUIDE.md` §4,
/// *Links*).
///
/// In high contrast its words take `onSurface`, as `primary` falls short of
/// 7:1 as text on a pop-up's container; the underline still says it is a
/// link.
///
/// iOS and Android read the heading and the link from one node. Elsewhere,
/// on the web and the desktops, a node has one role and a heading wins over
/// a link, which would leave no way to the page: there a level-1 heading
/// holds the link, as HTML's `<h1><a>` does. A pop-up is a page of its own,
/// so its title is 1, as is the body title of a page whose app bar has none
/// (#1101). The desktops don't voice the level yet, so
/// there the link is heard without the heading. [semanticsHint], where
/// given, says where the link goes.
///
/// The whole title, every line it wraps to, is one target at least
/// [BgeTokens.minTapTarget] each way. Enter or a tap opens the page, as a
/// screen reader's activation does. The target is moved back into the
/// margin before the words, where the ring reaches, but that strip, about
/// [BgeTokens.spaceSm] wide, takes no press: hit testing stops at the
/// link's own box, so a press there misses the link. However wide the room
/// it is given, the target hugs the words. The target is that
/// much wider than the minimum, so what does take a press still meets it.
/// A [BgeFocusRing] rings it from the keyboard; a mouse's or a trackpad's
/// press draws neither the ring nor the ink's focus tint
/// ([BgePointerFocus]).
///
/// It takes no focus from a tap: over a pop-up, the page it opens removes the
/// pop-up, so focus goes back to what opened that, never to the title.
///
/// With no [onOpen] it is a disabled link, for a page that can't open for now,
/// as while a removal is about to close the screen (#1207): it stays in place,
/// in the disabled colour and still underlined, takes no press, and reads as
/// not enabled. A [BgeFocusPark] keeps the focus it had in its place until it
/// is available again. Where there is no page to open at all, the title is
/// plain text instead.
class BgeTitleLink extends StatefulWidget {
  /// Creates the link [title], which calls [onOpen].
  const BgeTitleLink({
    required this.title,
    required this.onOpen,
    this.style,
    this.semanticsHint,
    this.linkKey,
    super.key,
  });

  /// The words of the title.
  final String title;

  /// The heading's style, which the link colours and underlines. Where null,
  /// the style of the text around it.
  final TextStyle? style;

  /// Opens the game's page, or null while it can't be opened for now.
  final VoidCallback? onOpen;

  /// What a screen reader hears after the title, saying where it goes.
  final String? semanticsHint;

  /// A key on the link's target itself.
  final Key? linkKey;

  /// The room between the ring and the words, which it would otherwise run
  /// through. A layout that sets the title beside something counts it out
  /// of the room there.
  static EdgeInsets insetOf(BgeTokens tokens) => EdgeInsets.symmetric(
    horizontal: tokens.spaceSm,
    vertical: tokens.spaceXs,
  );

  @override
  State<BgeTitleLink> createState() => _BgeTitleLinkState();
}

class _BgeTitleLinkState extends State<BgeTitleLink>
    with BgePointerFocus<BgeTitleLink> {
  final _focusNode = FocusNode(debugLabel: 'BgeTitleLink');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final open = widget.onOpen;
    final colour = open == null
        ? Theme.of(context).disabledColor
        : MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : scheme.primary;
    // Read here, above the link's Material, which sets a default of its own.
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    final radius = BorderRadius.circular(tokens.radiusSm);
    final inset = BgeTitleLink.insetOf(tokens);
    // The target is moved back by that room at its start, so the words
    // start where a plain title's do, in line with the text under them, and
    // the ring goes out into the margin before them, as a browser's focus
    // outline does.
    final start = switch (Directionality.of(context)) {
      TextDirection.ltr => -inset.left,
      TextDirection.rtl => inset.right,
    };

    // One node for the words, the link and the ink's tap and focus; a
    // heading too where it can sit beside the link. There the level is what
    // makes it one: iOS and Android take the heading trait from the level
    // alone, and read the header flag only for scrolling and lists.
    final link = MergeSemantics(
      child: Semantics(
        header: !_headingHoldsLink,
        headingLevel: _headingHoldsLink ? null : 1,
        link: true,
        // Disabled, the merged node says so itself, for the text-contrast
        // check (#1123).
        enabled: open == null ? false : null,
        hint: widget.semanticsHint,
        child: BgeFocusPark(
          child: BgeFocusRing(
            borderRadius: radius,
            suppressed: pointerFocus,
            builder: (context, onFocusChange) => Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: widget.linkKey,
                focusNode: _focusNode,
                // Null too while disabled: the ink counts it as a handler, and
                // would stay a focus stop for it.
                onTapDown: open == null
                    ? null
                    : (details) => notePointerPress(details.kind),
                onTap: open,
                onFocusChange: onFocusChange,
                // The theme's tint, with no strength while the focus is a
                // pointer's.
                focusColor: pointerFocusColor,
                borderRadius: radius,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    // The strip moved into the margin takes no press, so it
                    // comes on top of the width that does.
                    minWidth: tokens.minTapTarget + inset.left,
                    minHeight: tokens.minTapTarget,
                  ),
                  child: Padding(
                    padding: inset,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: 1,
                      child: Text(
                        widget.title,
                        // The ring and the ink hug the words, not the line.
                        textWidthBasis: TextWidthBasis.longestLine,
                        style: style.copyWith(
                          color: colour,
                          decoration: TextDecoration.underline,
                          decorationColor: colour,
                        ),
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

    // A layout that hands the title a fixed width, as an Expanded beside a
    // cover does, would stretch the target across it: the Align lets the
    // target take only what the words need. Its box is also where hit
    // testing stops, which a Transform alone doesn't do, so the strip moved
    // out of it takes no press whatever holds it.
    return Align(
      alignment: AlignmentDirectional.topStart,
      widthFactor: 1,
      heightFactor: 1,
      child: Transform.translate(
        offset: Offset(start, 0),
        // Inside the move, so a screen reader's outline is where the ring
        // is.
        child: _headingHoldsLink
            // No label of its own: the link names it. A level, not the
            // header flag, which on a node with children is a banner on the
            // web.
            ? Semantics(container: true, headingLevel: 1, child: link)
            : link,
      ),
    );
  }

  /// Whether a heading node holds the link node, rather than one node
  /// being both: everywhere but iOS and Android.
  static bool get _headingHoldsLink =>
      // No VM test can reach the web arm: tests run with kIsWeb false.
      // ACCESSIBILITY_AUDIT's manual script, step 8, checks it by hand.
      kIsWeb ||
      switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => false,
        _ => true,
      };
}
