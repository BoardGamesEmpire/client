import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox, ScrollDirection;
import 'package:ui/src/banners/bge_inline_banner.dart';
import 'package:ui/src/buttons/bge_inert_button.dart';
import 'package:ui/src/layout/reveal_watch.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The end of a list the server has more of: the button that reads the next
/// page, and above it the failure to read the last one (#874).
///
/// The button is a [BgeInertButton] round an `OutlinedButton`: while a page
/// is read, or [held] for another read, it stays enabled and keeps its focus
/// and its place, and its node says it is not available. A disabled button
/// drops keyboard focus, and one that gave way to a spinner would take its
/// focus with it (#607). Its text and its name are the same string, [label],
/// or [loadingLabel] while it [loading]. A press while it is inert sends
/// nothing.
///
/// The button is not a live region: its new name is read while focus is on
/// it, and one that said it twice would say it over the banner.
///
/// A [failure] is an error `BgeInlineBanner` directly above the button, a
/// `spaceMd` apart. The button keeps its element, and so its focus, as the
/// banner comes and goes. The banner sits in the list and not in the page's
/// footer only because it is the failure of reading the next page, above the
/// button that tries again; see STYLE_GUIDE, "Error and outcome surfaces". A
/// page whose footer already says this failure leaves [failure] null.
///
/// ## Where the failure takes the page
///
/// The footer is built however far from the view it is, so a failure can
/// land while the user has scrolled up to read the rows. The banner does not
/// reveal itself ([BgeInlineBanner.reveal] is off), because that would pull
/// the page down to the end, where the user is not. The footer decides:
///
/// - If the button was on screen when the failure arrived, the footer (the
///   banner and the button under it) is brought into view once it has been
///   laid out. The banner pushes the button down, and the focus on it must
///   not go off screen. It moves the least it must: the button's bottom to
///   the view's bottom, even where the banner is then cut at the top. The
///   move takes no time under reduced motion.
/// - If it was not, nothing moves. The rows stay where the user put them,
///   and the banner is there, and announced, when they come back to the end.
///
/// A failure that follows a retry counts as arriving again. The scroll acts
/// on the nearest vertical scroll view, and without one nothing moves.
///
/// A tap, a long press or a programmatic scroll that cuts the move short
/// does not leave the button below the view: once it ends, the footer is
/// brought into view again. A drag, a wheel or a key that cuts it short is
/// the user going elsewhere, and the page stays where they take it (#233).
///
/// It adds no padding round itself. Each list keeps its own.
class BgeLoadMoreFooter extends StatefulWidget {
  const BgeLoadMoreFooter({
    required this.label,
    required this.loadingLabel,
    required this.loading,
    required this.onPressed,
    this.held = false,
    this.failure,
    this.failureKey,
    this.buttonKey,
    this.alignment = Alignment.center,
    super.key,
  });

  /// The button's words at rest, already localized. A caller whose last page
  /// failed passes its retry words.
  final String label;

  /// The button's words while a page is read, already localized.
  final String loadingLabel;

  /// Whether the next page is being read.
  final bool loading;

  /// Reads the next page. Not called while [loading] or [held].
  final VoidCallback onPressed;

  /// Whether the button is inert for another read, such as a refresh of the
  /// list. The label stays [label].
  final bool held;

  /// The words for the failure to read the last page, or null for none.
  final String? failure;

  /// Key on the failure's banner.
  final Key? failureKey;

  /// Key on the `OutlinedButton`.
  final Key? buttonKey;

  /// Where the button sits across the footer's width.
  final AlignmentGeometry alignment;

  @override
  State<BgeLoadMoreFooter> createState() => _BgeLoadMoreFooterState();
}

class _BgeLoadMoreFooterState extends State<BgeLoadMoreFooter> {
  /// On the button's slot, to ask where the button is before the banner
  /// moves it.
  final GlobalKey _buttonSlot = GlobalKey(debugLabel: 'BgeLoadMoreFooter');

  bool _revealQueued = false;

  /// Watches the move's animation, and makes it again when anything but the
  /// user scrolling cut it short.
  late final RevealWatch _revealWatch = RevealWatch(
    stillOwns: (position) =>
        mounted && widget.failure != null && _scrollable?.position == position,
    // A failure that arrived again in this frame has a move queued
    // already, and it measures everything the retry would.
    retry: () {
      if (!_revealQueued) _reveal();
    },
  );

  @override
  void didUpdateWidget(BgeLoadMoreFooter oldWidget) {
    super.didUpdateWidget(oldWidget);

    final failure = widget.failure;
    // Gone: a move it had begun, or a retry of one, is not wanted.
    if (failure == null) _revealWatch.stop();
    final arrives =
        failure != null &&
        (oldWidget.failure != failure ||
            (oldWidget.loading && !widget.loading));
    // Asked now, before this frame's layout: the button is where the user
    // saw it, and not yet where the banner will push it.
    if (arrives && !_revealQueued && _buttonIsOnScreen()) {
      _revealQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealQueued = false;
        if (mounted) _reveal();
      });
    }
  }

  ScrollableState? get _scrollable =>
      Scrollable.maybeOf(context, axis: Axis.vertical);

  bool _buttonIsOnScreen() {
    final box = _buttonSlot.currentContext?.findRenderObject();
    final viewport = _scrollable?.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.hasSize ||
        !viewport.hasSize) {
      return false;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    return top < viewport.size.height && top + box.size.height > 0;
  }

  @override
  void dispose() {
    _revealWatch.stop();
    super.dispose();
  }

  /// Scrolls the footer into the view, by the least that shows the button.
  void _reveal() {
    // A move before this one is replaced, whether or not this one moves.
    _revealWatch.stop();
    final scrollable = _scrollable;
    final self = context.findRenderObject();
    final viewport = scrollable?.context.findRenderObject();
    if (scrollable == null ||
        self is! RenderBox ||
        viewport is! RenderBox ||
        !self.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final position = scrollable.position;
    // Never fights a scroll the user is driving.
    if (position.userScrollDirection != ScrollDirection.idle) return;

    final tokens = BgeTokens.of(context);
    final inset = tokens.spaceMd;
    final top = self.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final bottom = top + self.size.height;
    final height = viewport.size.height;

    // The button is the end of the footer, and what has focus: its bottom
    // goes to the view's bottom, less a margin, even when the footer is taller
    // than the view and the banner's top is left behind. A footer that
    // starts above the view and fits in it goes back to its top.
    final double delta;
    if (bottom > height) {
      delta = bottom + inset - height;
    } else if (top < 0 && self.size.height + inset <= height) {
      delta = top - inset;
    } else {
      return;
    }
    final target = clampDouble(
      position.axisDirection == AxisDirection.up
          ? position.pixels - delta
          : position.pixels + delta,
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;

    final duration = BgeMotion.durationOf(context, tokens.motionShort);
    if (duration == Duration.zero) {
      position.jumpTo(target);
    } else {
      _revealWatch.animate(
        position,
        target,
        duration: duration,
        curve: BgeMotion.enter,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final widget = this.widget;
    final name = widget.loading ? widget.loadingLabel : widget.label;
    final failure = widget.failure;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A slot of its own, filled or not, so that the button below it is
        // the same child, and keeps its element and its focus, as a banner
        // comes and goes.
        if (failure == null)
          const SizedBox.shrink()
        else
          Padding(
            padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceMd),
            // The footer reveals itself, and only when the user is there:
            // see the class doc.
            child: BgeInlineBanner(
              key: widget.failureKey,
              tone: BgeBannerTone.error,
              message: failure,
              reveal: false,
            ),
          ),
        Align(
          key: _buttonSlot,
          alignment: widget.alignment,
          child: BgeInertButton(
            inert: widget.loading || widget.held,
            label: name,
            onPressed: widget.onPressed,
            builder: (context, focusNode, onPressed) => OutlinedButton(
              key: widget.buttonKey,
              focusNode: focusNode,
              onPressed: onPressed,
              child: Text(name),
            ),
          ),
        ),
      ],
    );
  }
}
