import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderSliverMultiBoxAdaptor, ScrollDirection;
import 'package:ui/src/banners/banner_action_layout.dart';
import 'package:ui/src/banners/banner_focus_ring.dart';
import 'package:ui/src/layout/fill_on_phones.dart';
import 'package:ui/src/layout/reveal_watch.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The tone of a [BgeInlineBanner], which selects its color pair and icon.
enum BgeBannerTone {
  /// Something failed and the user needs to know. Uses the error roles.
  error,

  /// Neutral context or explanation.
  info,

  /// Something needs attention but nothing has failed.
  ///
  /// Uses the ember (tertiary) roles. Deliberately distinct from [error] in
  /// hue — the palette holds those ~54° apart precisely so a warning does not
  /// read as a failure. See `BgeColorSchemes`.
  warning,

  /// An action succeeded.
  success,
}

/// An inline message block: a tinted, rounded container with an icon, an
/// optional title, and a message (#165).
///
/// ```dart
/// BgeInlineBanner(
///   tone: BgeBannerTone.error,
///   title: l10n.serverAddErrorTitle,
///   message: failureMessage,
/// )
/// ```
///
/// Replaces three hand-rolled banners that had drifted apart — radius 8 in one
/// place and 12 in another, different padding in each, and one setting a raw
/// `TextStyle(color:)` instead of taking a role from the text theme.
///
/// ## Accessibility
///
/// - The whole banner is a **live region** by default ([announce]), so
///   assistive tech reads it when it appears rather than waiting for the user
///   to navigate onto it. Call sites previously had to remember to wrap this
///   themselves, and inconsistently did.
/// - It merges into **one** semantics node: a screen reader gets "error:
///   this URL is not a BGE server", not a decorative icon followed by two
///   fragments.
/// - **It scrolls itself into view** on appearance ([reveal]), leading with its
///   **top** edge. The live region alone left a sighted user with a submit
///   button that appeared to do nothing while the banner sat outside the
///   viewport (#209). The top edge rather than the whole banner because at 200%
///   text scale a single error string can be taller than the viewport, and a
///   centred reveal would show the middle of a wrapped sentence. Skipped when
///   the banner is already readable where it stands, so it never moves a
///   viewport that was fine.
///
///   Unlike the live region, this is **not** unconditional — it acts on the
///   nearest enclosing vertical scroll view, and does nothing without one.
///   See [reveal].
/// - **It has no height cap, on purpose** (#228). It belongs inside the
///   page's scroll view, where even a banner taller than the viewport never
///   makes anything unreachable: the page scrolls past it, to its [action]
///   and to whatever follows. A cap with a scroll view of its own, the way
///   `BgePage.footer` does it, would stop every page drag that starts on the
///   banner. The footer's cap-and-scroll pair works only because the footer
///   sits *outside* the page's scroll view; inside it, the capped region
///   becomes a dead zone for touch. Truncating instead would hide part of the
///   message from the sighted user, who needs it most: an error is the one
///   text they have to read, and scrolling the page at 200% text scale is
///   ordinary.
///
///   The one exception is an outcome that answers an action on a long list
///   or page, such as a DataGateway's (#457). It sits in the page's
///   `BgePage.footer`, where it is always built and on screen, because inside
///   the list it can be scrolled away before it lands, and at the head of the
///   page it takes the page from the control it answers.
/// - **The icon is not decorative.** Tone here is conveyed by color *and*
///   icon, which is the project's stated answer to color-vision deficiency.
///   A banner that signalled failure by being red alone would be unusable for
///   the users most likely to be reading an error message carefully.
class BgeInlineBanner extends StatefulWidget {
  /// Creates an inline banner.
  const BgeInlineBanner({
    required this.message,
    this.tone = BgeBannerTone.info,
    this.title,
    this.action,
    this.stackOnPhones = true,
    this.announce = true,
    this.reveal = true,
    super.key,
  });

  /// The body text. Already localized — this package takes strings, not keys.
  final String message;

  /// Which color pair and icon to use.
  final BgeBannerTone tone;

  /// Optional bolder heading above [message].
  final String? title;

  /// Optional trailing action, e.g. a retry button.
  ///
  /// On a phone, the [BgeWindowClass.compact] window, it goes under the
  /// message at the banner's full width, where it reads as the banner's next
  /// step (#646), unless [stackOnPhones] is false. In a wider window it sits
  /// beside the message while the message's text keeps at least
  /// [minMessageWidthEms] ems of width, and under it at full width otherwise.
  ///
  /// It is given that width, so pass one button, or two or more in a
  /// `BgeBannerActions`.
  final Widget? action;

  /// Whether the [action] goes under the message on a phone however much room
  /// there is beside it.
  ///
  /// Set false only for a banner above a text field in a `BgePage.footer`,
  /// with one button as its action. The footer takes at most half the body, so
  /// with a keyboard up the height of one more line can push the field out of
  /// it. The action then follows a wider window's rule on a phone too: beside
  /// the message while its text keeps [minMessageWidthEms] ems.
  final bool stackOnPhones;

  /// Whether the banner announces itself on appearance. Leave true unless the
  /// surrounding screen already announces the same information.
  final bool announce;

  /// Whether the banner scrolls itself into view on appearance, and again
  /// whenever its copy changes.
  ///
  /// Leave true for an outcome. Set false for a **persistent** banner — an
  /// offline indicator is furniture rather than news, and one that scrolls
  /// itself into view on every mount fights a restored scroll position.
  ///
  /// A banner built **lazily inside a list** does not need the flag: a row is
  /// never treated as an arriving outcome, whatever this is set to. Relying on
  /// the flag there would mean a forgotten one makes the list unusable rather
  /// than merely unhelpful, so it is detected instead.
  ///
  /// **Precondition.** The reveal acts on the **nearest enclosing vertical
  /// scroll view**, and needs laid-out geometry. Without one it is a silent
  /// no-op — the banner still announces, but nothing scrolls it into view.
  ///
  /// It does not walk outward through *nested* vertical scroll views the way
  /// `Scrollable.ensureVisible` does, so a banner inside an inner vertical
  /// scroller can be revealed within that scroller while the scroller itself
  /// sits off screen in the page. No surface here nests vertical scroll views —
  /// that is what `BgePage.slivers` exists to avoid — but a call site that
  /// introduces one owns keeping the outer page in the right place.
  ///
  /// This is the one guarantee on this widget that depends on its host.
  final bool reveal;

  /// The narrowest the message's text may get beside an [action], in ems of
  /// the body text's scaled font size. Below it the action moves under the
  /// message (#452). On a phone the action is there anyway, so this decides
  /// only in a wider window, for a banner in a narrow part of it or at large
  /// text (#646).
  ///
  /// In ems so that it scales with the text. A threshold in dp holds half as
  /// many characters at 200% text scale as it does at 100%: the 140dp that is
  /// ten ems at 1.0 is only five at 2.0. A rule that stacks only when the
  /// message gets less than half the banner ignores text scale as well. In a
  /// banner 412dp wide at 2.0 the message gets about half and the action stays
  /// beside, and #452 measured that half as a 135dp column nine lines tall.
  ///
  /// Ten ems is 140dp of text at 1.0 and 280dp at 2.0.
  static const double minMessageWidthEms = 10;

  @override
  State<BgeInlineBanner> createState() => _BgeInlineBannerState();
}

class _BgeInlineBannerState extends State<BgeInlineBanner> {
  /// The position a deferred reveal is waiting on, if any.
  ///
  /// Held so the listener can be removed: a reveal skipped during a gesture is
  /// queued, not discarded, and the queue has to be cancellable.
  ScrollPosition? _awaitingIdleOn;

  /// Whether a reveal is queued for after a frame and has not run yet.
  bool _revealQueued = false;

  /// Watches a reveal's animation, and retries one cut short by anything
  /// but the user scrolling (#233).
  late final RevealWatch _revealWatch = RevealWatch(
    stillOwns: (position) =>
        mounted &&
        widget.reveal &&
        Scrollable.maybeOf(context, axis: Axis.vertical)?.position == position,
    // New copy that arrived in this frame has a reveal queued already, and
    // it re-checks everything the retry would. Retrying as well animates
    // twice on the same geometry.
    retry: () {
      if (!_revealQueued) _revealNow();
    },
  );

  @override
  void initState() {
    super.initState();
    _scheduleReveal();
  }

  @override
  void didUpdateWidget(BgeInlineBanner oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!widget.reveal) {
      // Turned off. Cancel queued work: a banner that has become persistent
      // must not act on a reveal it was scheduled for while it was still an
      // outcome, and leaving the listener attached would hold it for the
      // widget's life. A retry waiting on an interrupted reveal is the same
      // kind of queued work.
      _stopAwaitingIdle();
      _revealWatch.stop();
      return;
    }

    // Copy changed under a banner that stayed mounted — a second failure with
    // no edit between. The live region re-announces on exactly this change, so
    // a screen-reader user hears the new message; revealing only on first
    // insertion would leave the sighted user with the stale view.
    //
    // `action` is not on this list: swapping a retry button is not new copy.
    final copyChanged =
        oldWidget.message != widget.message ||
        oldWidget.title != widget.title ||
        oldWidget.tone != widget.tone;

    // `reveal` turning on is itself an appearance — the banner has just become
    // an outcome. Copy is unchanged across such a flip, so the copy path
    // cannot cover it and nothing else would ever schedule the reveal.
    if (copyChanged || !oldWidget.reveal) _scheduleReveal();
  }

  void _scheduleReveal() {
    if (!widget.reveal) return;
    // Post-frame: the reveal needs this banner's laid-out geometry, and on the
    // frame it is inserted there is none yet.
    //
    // Once per frame. Two queued reveals run back to back on the same
    // geometry, both find the banner unreadable, and both animate: the second
    // cuts the first short. The one that runs reads the latest copy, so
    // nothing is lost by dropping the other.
    if (!_revealQueued) {
      _revealQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealQueued = false;
        _revealNow();
      });
    }
    // A post-frame callback does not ask for the frame it waits on. From
    // `initState` and `didUpdateWidget` there is always one coming — they run
    // inside it, and this is a no-op there. The deferral's
    // `_onScrollingChanged` runs outside any build: it re-attempts when a
    // gesture ends, and as a notifier's listener it is called at pointer-up,
    // for one. So it asks for the frame rather than waiting on whatever draws
    // next.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _revealNow() {
    // `reveal` is re-read rather than trusted from schedule time: the flag can
    // be state-derived, and a rebuild between the two would otherwise still
    // scroll for a banner the caller has since declared persistent.
    if (!mounted || !widget.reveal) return;

    // A fresh attempt replaces any reveal before it. The branch that animates
    // releases the old watch itself, in `RevealWatch.animate`. This is for
    // the branches below that don't animate. A watch from an earlier reveal
    // does not outlive the attempt that replaced it, and an earlier animation
    // still in flight is disowned with it: if it is cut short later, its
    // completion finds no current reveal and arms nothing (#233).
    _revealWatch.stop();

    // **Vertical** explicitly. `Scrollable.maybeOf` otherwise returns the
    // nearest scrollable on ANY axis, and the `.dy` reading below against a
    // horizontal viewport is meaningless — a banner inside a horizontal strip
    // would measure as visible and veto the reveal on the page that has to
    // move.
    //
    // Null is a supported arrangement, not a mistake to assert on: the golden
    // suite renders the banner bare, and a call site may host it outside a
    // scroll view. See [reveal] for what that costs.
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    if (scrollable == null) return;
    final position = scrollable.position;

    // Never fight a scroll the USER is driving (#209: "care not to fight a
    // user who has deliberately scrolled elsewhere"). Without this, a banner
    // realized inside a lazily-built list asks for the viewport on every newly
    // built row and pins the drag in place.
    //
    // Deferred, not dropped. A submit's failure can land while the user is
    // flicking the page, and returning outright left the banner off screen
    // until some later copy change — the guarantee lapsing silently, which is
    // the whole defect. The queued attempt re-runs the visibility check when
    // the gesture ends, so a user who happened to scroll to it is left alone.
    //
    // `userScrollDirection` rather than `isScrollingNotifier`, which is true
    // for programmatic scrolls too: focusing a field scrolls it into view, so
    // gating on any scroll at all meant a banner arriving just after the user
    // typed was never revealed — the primary case this widget exists for.
    if (position.userScrollDirection != ScrollDirection.idle) {
      _deferUntilIdle(position);
      return;
    }

    // The queue is NOT released here. Every return below this point leaves the
    // banner unrevealed, and releasing on the way past them dropped a deferred
    // reveal permanently: an attempt that re-ran when a fling settled, then
    // bailed on geometry, detached its listener and was never re-triggered —
    // `didUpdateWidget` reschedules only on a copy change or a `reveal`
    // false-to-true flip, and an unchanged error message is neither. That is
    // the #209 failure mode arriving by a different route. Released instead at
    // the two points that actually settle the question: an accomplished reveal,
    // and the already-visible check that makes one unnecessary.
    final self = context.findRenderObject();
    final viewport = scrollable.context.findRenderObject();
    if (self is! RenderBox ||
        viewport is! RenderBox ||
        !self.hasSize ||
        !viewport.hasSize) {
      return;
    }

    // Breathing room above a revealed banner. `BgePage` puts its content
    // inset inside the scroll view, so aligning the banner's top exactly to
    // the viewport start scrolls that inset away and leaves the banner flush
    // against the app bar — or the safe-area edge on a screen with no app bar,
    // like auth. That reads as a clipped banner rather than a revealed one.
    // A banner built lazily as a **list row** is not an arriving outcome, and
    // must not ask for the viewport: every row realized during a scroll would
    // demand it, and the demands cascade. Measured, a `ListView.builder` with a
    // banner every fifth row ran away to offset 23384 on first layout and
    // could not be scrolled back.
    //
    // Detected structurally rather than left to `reveal: false`, because a
    // forgotten flag there makes the list unusable rather than merely
    // unhelpful — and from inside a leaf widget a lazily realized row and a
    // freshly arrived outcome are otherwise indistinguishable. A banner placed
    // as its own sliver (`SliverToBoxAdapter`) has no adaptor between it and
    // the viewport, so it still reveals.
    for (
      RenderObject? node = self;
      node != null && node != viewport;
      node = node.parent
    ) {
      if (node is RenderSliverMultiBoxAdaptor) {
        // Releases the queue: being a lazily-built row is structural, so no
        // later idle transition changes the answer. Holding the listener would
        // pin it for the widget's life and re-run this walk on every scroll.
        _stopAwaitingIdle();
        return;
      }
    }

    final tokens = BgeTokens.of(context);
    final inset = tokens.spaceMd;

    // Measured in the viewport's own space: positive means below its top edge.
    final top = self.localToGlobal(Offset.zero, ancestor: viewport).dy;

    // Already readable where it stands, in one of two ways: the whole banner
    // is on screen, or it is taller than the viewport and already starts at
    // the top. Testing the top edge alone would call a 10dp sliver above the
    // bottom edge "visible" — which is the shape `BgeFormActions` produces,
    // since its banner lands in the space the submit button occupied.
    final endsOnScreen = top + self.size.height <= viewport.size.height;
    if (top >= 0 && (endsOnScreen || top <= inset)) {
      // Releases the queue: the banner is readable where it stands, which is
      // the outcome the deferral was waiting for. This is the "user scrolled to
      // it themselves during the fling" case — satisfied, not abandoned.
      _stopAwaitingIdle();
      return;
    }

    // Computed rather than delegated to `Scrollable.ensureVisible`, for two
    // reasons. It reveals flush against the viewport edge with no way to keep
    // the inset above; and its `alignmentPolicy` choices are each wrong here —
    // `keepVisibleAtStart` is a no-op for a banner entirely BELOW the viewport
    // (reachable when a form submits from a field's keyboard action rather
    // than a button the user scrolled to), while the default `explicit` policy
    // moves a viewport that was already fine. The visibility check above
    // covers both directions instead.
    // Signed, because the conversion from a viewport coordinate to a scroll
    // offset depends on which way the axis runs. Under AxisDirection.up —
    // a `reverse: true` scroll view — increasing `pixels` moves content the
    // other way, so adding the delta sends an above-viewport banner to a
    // negative target, which clamps at the minimum extent and leaves it
    // hidden. No surface here scrolls in reverse today; the widget is shared.
    final delta = top - inset;
    final target = clampDouble(
      position.axisDirection == AxisDirection.up
          ? position.pixels - delta
          : position.pixels + delta,
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = BgeMotion.durationOf(context, tokens.motionShort);

    // Released immediately BEFORE the scroll, not after it lands, and the
    // ordering is forced rather than incidental: `animateTo` begins a
    // DrivenScrollActivity, whose `isScrolling` flips `isScrollingNotifier`.
    // A listener still attached would therefore fire on this widget's own
    // animation and re-enter — past the gesture guard, because `animateTo`
    // never touches `userScrollDirection` (it only calls `beginActivity`), so
    // a programmatic scroll still reads as idle. The re-entry starts a second
    // animateTo that interrupts the first. Measured: two competing animations
    // for one reveal, the first reporting that it never reached its target.
    //
    // An animation cut short is retried instead from its returned future
    // (#233), and the `isScrollingNotifier` listener stays detached while it
    // runs. The only thing attached during the animation is a latch on the
    // position's moves. It reads the scroll direction into a flag and never
    // re-enters this method, and this widget's own animation leaves the
    // direction idle, so the ordering above still holds.
    //
    // Anything that begins a new scroll activity on this position disposes
    // the DrivenScrollActivity, and a bare TAP is enough: the drag
    // recognizer's `onDown` fires on pointer-down, before arena resolution
    // and before any movement (monodrag.dart `_addPointer`), and calls
    // `position.hold()`. Measured before the retry existed: a tap 4ms in froze
    // the scroll at 354 of a 1184 target and left the banner 845dp down a
    // 480dp viewport, off screen, with nothing queued. Tapping a field, or the
    // submit button a second time, is enough. See `RevealWatch` for how a tap
    // is told apart from a drag, which must not be retried.
    _stopAwaitingIdle();

    // The zero-duration branch is not decoration: `animateTo` builds a
    // DrivenScrollActivity whatever the duration, so under OS reduced motion it
    // would still take a frame to arrive rather than being complete instantly.
    // `ScrollPosition.ensureVisible` splits the same way for the same reason.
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

  void _deferUntilIdle(ScrollPosition position) {
    if (_awaitingIdleOn == position) return;
    _stopAwaitingIdle();
    _awaitingIdleOn = position;
    position.isScrollingNotifier.addListener(_onScrollingChanged);
  }

  void _onScrollingChanged() {
    if (_awaitingIdleOn == null) return;
    // Re-attempt rather than deciding here. `_revealNow` already re-reads the
    // scroll direction and re-defers if the gesture is still running — the
    // ballistic tail of a fling is part of it — so this needs no notion of
    // "is it over yet" of its own, and there is no branch here that the
    // deferral tests cannot reach. The listener stays attached until the reveal
    // is either accomplished or settled as unnecessary — never merely because
    // an attempt was made — so a transition cannot slip through the gap between
    // detaching and re-attaching, and an attempt that bails on geometry stays
    // queued for the next one.
    //
    // Back through the scheduler rather than revealing inline: this fires from
    // a notifier mid-frame, and the reveal needs settled geometry.
    _scheduleReveal();
  }

  void _stopAwaitingIdle() {
    _awaitingIdleOn?.isScrollingNotifier.removeListener(_onScrollingChanged);
    _awaitingIdleOn = null;
  }

  @override
  void dispose() {
    _stopAwaitingIdle();
    _revealWatch.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final (background, foreground, icon) = _resolve(theme.colorScheme);

    // Shared by the message row and the threshold that keeps it readable
    // beside an [action], so that resizing the icon, its gap or the text
    // moves the threshold with it.
    final iconSize = tokens.spaceLg;
    const iconGap = BgeGap.md(axis: Axis.horizontal);
    final bodyStyle = theme.textTheme.bodyMedium;

    // The merge and the live region cover the ICON + TEXT only. [action] is
    // deliberately outside both: merging a button into the banner's node
    // strips its own semantics — a retry control stops being separately
    // focusable and activatable, and a screen-reader user gets one long
    // unactionable string where there was an error and a way out of it.
    // `UnverifiedSessionBanner` scopes it the same way, with its dismiss
    // IconButton outside the merged region.
    final message = MergeSemantics(
      child: Semantics(
        liveRegion: widget.announce,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: foreground, size: iconSize),
            iconGap,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.title != null) ...[
                    Text(
                      widget.title!,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: foreground,
                      ),
                    ),
                    const BgeGap.xs(),
                  ],
                  Text(
                    widget.message,
                    style: bodyStyle?.copyWith(color: foreground),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final action = widget.action;
    final body = action == null
        ? message
        : BannerActionLayout(
            message: message,
            // The action inherits the banner's foreground rather than the
            // ambient one. A plain `TextButton` defaults to `colorScheme
            // .primary`, which is electric blue — 2.92:1 against the dark
            // error container, and it fails the same way on every toned
            // container because each is a saturated mid-dark surface the
            // accent was never solved against.
            //
            // Its keyboard focus ring (#644) is the foreground too, for the
            // same reason: the app's ring is `primary`. The foreground is the
            // colour this container's text is solved against, so it holds
            // there. These themes replace the app's button themes, so they
            // carry the ring themselves, on the app's shape and placement.
            //
            // Applied as a theme rather than a required parameter so callers
            // keep passing an ordinary button: making legibility opt-in is how
            // it gets missed.
            action: TextButtonTheme(
              data: TextButtonThemeData(
                style: withBannerFocusRing(
                  TextButton.styleFrom(
                    foregroundColor: foreground,
                    foregroundBuilder: centredButtonLabel,
                  ),
                  app: theme.textButtonTheme.style,
                  placement: BgeButtonFocusRingPlacement.inside,
                  color: foreground,
                ),
              ),
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: withBannerFocusRing(
                    IconButton.styleFrom(foregroundColor: foreground),
                    app: theme.iconButtonTheme.style,
                    placement: BgeButtonFocusRingPlacement.outside,
                    color: foreground,
                  ),
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: foreground),
                  child: action,
                ),
              ),
            ),
            gap: tokens.spaceSm,
            // The message slot holds the icon and its gap as well as the
            // text, so the minimum counts them too. The text's share is in
            // ems of the body text at the size it is drawn, which is scaled.
            // `BgeTheme` always sets that size. A theme that leaves it unset
            // draws the text at Flutter's default of 14, which is the role's
            // token size, so the token stands in for it.
            minMessageWidth:
                iconSize +
                iconGap.extentOf(context) +
                BgeInlineBanner.minMessageWidthEms *
                    MediaQuery.textScalerOf(context)
                        .scale(bodyStyle?.fontSize ?? BgeTypography.bodyMedium),
            // A property of the one render object, so a window turned while
            // the action has focus only lays it out again (#452).
            alwaysStacked:
                widget.stackOnPhones &&
                BgeWindowClass.of(context) == BgeWindowClass.compact,
          );

    return Container(
      padding: EdgeInsets.all(tokens.spaceMd),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
      ),
      child: body,
    );
  }

  (Color background, Color foreground, IconData icon) _resolve(
    ColorScheme scheme,
  ) => switch (widget.tone) {
    BgeBannerTone.error => (
      scheme.errorContainer,
      scheme.onErrorContainer,
      Icons.error_outline,
    ),
    BgeBannerTone.info => (
      scheme.secondaryContainer,
      scheme.onSecondaryContainer,
      Icons.info_outline,
    ),
    BgeBannerTone.warning => (
      scheme.tertiaryContainer,
      scheme.onTertiaryContainer,
      Icons.warning_amber_outlined,
    ),
    BgeBannerTone.success => (
      scheme.primaryContainer,
      scheme.onPrimaryContainer,
      Icons.check_circle_outline,
    ),
  };
}
