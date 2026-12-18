import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerCancelEvent,
        PointerDownEvent,
        PointerEvent,
        PointerUpEvent;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyEvent, KeyUpEvent;
import 'package:flutter/widgets.dart';

/// Runs the scroll animation that reveals a widget, and asks for the reveal
/// again when something other than the user going elsewhere cut it short
/// (#233).
///
/// Anything that begins a new scroll activity on the position disposes the
/// animation, and a bare TAP is enough: the drag recognizer's `onDown` fires
/// on pointer-down, before arena resolution and before any movement
/// (monodrag.dart `_addPointer`), and calls `position.hold()`. Measured on
/// `BgeInlineBanner` before it retried: a tap 4ms in froze the scroll at 354
/// of a 1184 target and left the banner 845dp down a 480dp viewport, off
/// screen, with nothing queued. See [_afterReveal] for how a tap is told
/// apart from a drag, which must not be retried.
///
/// `BgeInlineBanner` and `BgeLoadMoreFooter` reveal through it. The owner
/// [stop]s it when it goes away or no longer wants the reveal.
class RevealWatch {
  RevealWatch({required this.stillOwns, required this.retry});

  /// Whether a reveal that ran on the position is still the owner's to
  /// finish: it is mounted, still wants to be revealed, and that position is
  /// still its page's. Asked when the animation ends.
  final bool Function(ScrollPosition position) stillOwns;

  /// Asks for the reveal again, once an interruption that was not the user
  /// scrolling has ended. The watch has stopped by then, so a reveal that
  /// animates starts a new one.
  ///
  /// It runs after a frame's layout, so the geometry is settled. The owner
  /// re-checks whether anything needs moving: a widget the interruption
  /// happened to leave in view is not moved again.
  final VoidCallback retry;

  /// The position a reveal is animating on, or was cut short on, while it is
  /// watched: for the user scrolling it from the moment the animation starts,
  /// and once the animation is found cut short, for the interaction that did
  /// it to end.
  ///
  /// Held so that the watch can be cancelled when the owner goes away or no
  /// longer wants the reveal.
  ScrollPosition? _watchedOn;

  /// The reveal being watched on [_watchedOn]. An animation's completion acts
  /// only while its own reveal is still this one.
  Object? _watchedReveal;

  /// Whether the user has scrolled [_watchedOn], or pressed a key, since the
  /// watched reveal started — the one thing that turns a retry into fighting
  /// them (#233).
  bool _userScrolledSinceReveal = false;

  /// The pointers down on the screen since the watched reveal started.
  ///
  /// A held pointer is an interaction that has not ended, whether or not the
  /// page reads as scrolling, and a retry waits for it to lift.
  final Set<int> _pointersDown = {};

  /// Whether the watched reveal was found cut short and waits to settle.
  bool _awaitingSettle = false;

  /// Animates [position] to [target], and watches the animation.
  ///
  /// A reveal before it is replaced: its watch ends, and if its animation is
  /// cut short later, its completion finds no current reveal and arms
  /// nothing.
  ///
  /// The caller releases any listener of its own on the position's
  /// `isScrollingNotifier` first. `animateTo` begins a DrivenScrollActivity,
  /// whose `isScrolling` flips that notifier, so a listener still attached
  /// would fire on this animation. The only thing attached here during the
  /// animation is a latch on the position's moves, which reads the scroll
  /// direction into a flag and never retries, and this animation leaves the
  /// direction idle.
  void animate(
    ScrollPosition position,
    double target, {
    required Duration duration,
    required Curve curve,
  }) {
    final reveal = _startWatching(position);
    unawaited(
      position
          .animateTo(target, duration: duration, curve: curve)
          .then((_) => _afterReveal(position, target, reveal)),
    );
  }

  /// Ends the watch, and any retry it was waiting to make.
  void stop() {
    if (_watchedOn != null) {
      HardwareKeyboard.instance.removeHandler(_onWatchedKey);
      GestureBinding.instance.pointerRouter.removeGlobalRoute(
        _onWatchedPointer,
      );
    }
    _watchedOn?.removeListener(_onWatchedMove);
    _watchedOn?.isScrollingNotifier.removeListener(
      _onInterruptionScrollingChanged,
    );
    _watchedOn = null;
    _watchedReveal = null;
    _userScrolledSinceReveal = false;
    _pointersDown.clear();
    _awaitingSettle = false;
  }

  /// Starts watching [position] for the user scrolling it, ahead of a reveal
  /// animation on it, and returns the identity of that reveal.
  Object _startWatching(ScrollPosition position) {
    stop();
    _watchedOn = position;
    // Latched from the start of the animation rather than from the moment it
    // is found cut short. A mouse-wheel tick sets the direction, moves the
    // page, goes idle and drops the direction again inside one event, before
    // the animation's future has even completed. A watch that began only then
    // read a wheel scroll as a tap and retried over it, undoing the user's
    // scroll on desktop and web.
    position.addListener(_onWatchedMove);
    // A key pressed while the reveal runs is the user as well, and the
    // scroll it makes leaves the direction idle. PageDown and the arrow keys
    // scroll through `ScrollAction`, which calls `moveTo`. Tab moves focus,
    // and the newly focused field is scrolled into view with
    // `ensureVisible`. To the position both are programmatic scrolls, the
    // same as the scroll that follows a tap on a field, which is retried.
    // Without the key, a retry took a keyboard user back to the banner, away
    // from where they had scrolled or tabbed to.
    HardwareKeyboard.instance.addHandler(_onWatchedKey);
    // Every pointer, from the start of the animation, and not only once it is
    // found cut short: the future completes a microtask after the pointer-down
    // that cut it, and a press that lands in that microtask would be missed.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onWatchedPointer);
    return _watchedReveal = Object();
  }

  void _onWatchedMove() {
    final position = _watchedOn;
    if (position != null &&
        position.userScrollDirection != ScrollDirection.idle) {
      _userScrolledSinceReveal = true;
    }
  }

  bool _onWatchedKey(KeyEvent event) {
    // Not a release: the key that submitted the form can come up after the
    // reveal has started.
    if (event is! KeyUpEvent) _userScrolledSinceReveal = true;
    // Watched, never handled: the key still goes on to whatever it does.
    return false;
  }

  void _onWatchedPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _pointersDown.add(event.pointer);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      // A pointer that went down before the watch began is not in the set,
      // and its release changes nothing.
      if (!_pointersDown.remove(event.pointer)) return;
      // The last one lifting can end an interruption without the page ever
      // reporting it: a hold that a field's recognizer took from the page
      // never read as scrolling, so its end never notifies.
      if (_pointersDown.isEmpty && _awaitingSettle) {
        _onInterruptionScrollingChanged();
      }
    }
  }

  /// Runs when a reveal's animation ends, whether it arrived or was cut short.
  void _afterReveal(ScrollPosition position, double target, Object reveal) {
    // Superseded or released: a newer attempt started, or the owner went
    // away or stopped wanting the reveal. Only the current reveal's
    // completion may act on the watch. A superseded animation's shortfall is
    // the owner's own doing, not an interaction, and without this check it
    // would act on whatever watch is current: arming the newer reveal's
    // settle check while that reveal still animates, or releasing it outright
    // if the owner had moved to another scroll view. A defence rather than a
    // fix: measured on the banner with it removed, no case in its suite
    // changes outcome, because the settle check's one-frame wait already
    // absorbs an early arm.
    if (!identical(reveal, _watchedReveal)) return;

    // Each of these settles the reveal: the owner went away or stopped
    // wanting it, the page it was revealed in is no longer its page, or the
    // animation arrived.
    if (!stillOwns(position) ||
        (position.pixels - target).abs() <= precisionErrorTolerance) {
      stop();
      return;
    }

    // Cut short, and the question is by what (#233). A drag, a wheel or a key
    // is the user deliberately going elsewhere and must be left alone; a tap, a
    // long press or a programmatic scroll (focusing a field) means nothing of
    // the kind, and leaving the widget wherever the animation froze is #209's
    // failure reached through the reveal itself.
    //
    // The answer is not known yet. The future completes at POINTER-DOWN —
    // the hold that disposes the animation is the drag recognizer's `onDown`
    // — before the finger has moved, so here a tap, a long press and the
    // start of a drag all read as idle. Retrying now would take the page
    // back from a user who is just beginning to drag it. So the decision
    // waits for the interaction to end, and the latch keeps running through
    // it: a direction seen at ANY point since the animation started marks the
    // user scrolling.
    _watchInterruption(position);
  }

  void _watchInterruption(ScrollPosition position) {
    _awaitingSettle = true;
    // Removed before it is added: `ChangeNotifier` keeps duplicate listeners
    // and removal takes only one of each, so a second report for the same
    // watch would otherwise leak one.
    position.isScrollingNotifier
      ..removeListener(_onInterruptionScrollingChanged)
      ..addListener(_onInterruptionScrollingChanged);

    // An interruption that was over before this ran never notifies again: a
    // `jumpTo` disposes the animation and ends in the same call, and the
    // future only completes a microtask later. So it is checked once after
    // the next frame. That frame needs no asking for: the animation being
    // interrupted had already requested it for its next tick, and the request
    // outlives the animation. Measured, a frame is pending at the moment of
    // the interruption even for a tap whose down and up arrive together.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _onInterruptionScrollingChanged(),
    );
  }

  void _onInterruptionScrollingChanged() {
    final position = _watchedOn;
    // A touch on a page whose reveal was animating reaches only the scroll
    // view's drag recognizer — the animation ignores pointers, so no field or
    // button competes — and the arena hands it the pointer a microtask after
    // it lands. So the position reads as scrolling until the finger lifts,
    // whether or not it moved, except for one instant at pointer-down: the
    // `hold()` that stops the scroll comes before the drag starts, and reads
    // as not scrolling. False here is the interaction ending, or that instant.
    if (position == null || position.isScrollingNotifier.value) return;

    // The latch sees the user only when the page moves, and a drag into the
    // edge the page already rests on is overscroll: the page never moves. So
    // the direction is read here too, and folded into the latch. It still
    // holds the drag's direction at this point because
    // `ScrollPosition.beginActivity` sets `isScrollingNotifier` before
    // `ScrollPositionWithSingleContext` resets the direction to idle. If that
    // ordering ever changes, this read finds idle and the check degrades to
    // the latch alone. Read now, not when the decision below is made: by the
    // next frame the reset has happened. Measured reading it there, the drag
    // into the edge was retried again.
    if (position.userScrollDirection != ScrollDirection.idle) {
      _userScrolledSinceReveal = true;
    }

    // The decision waits a frame, to tell the two apart: by then a drag has
    // taken over from the hold, and the page reads as scrolling again.
    // Decided on the spot, a touch during a programmatic scroll that had cut
    // the reveal short read as settled, and the retry started under the
    // finger and took the page out from under it. The frame is asked for:
    // from a finger lifting, or from the settle check after a jump, nothing
    // else need be coming. Measured without the request, the jump case never
    // settled.
    //
    // The frame does not settle a hold the arena has NOT resolved, because a
    // field's recognizer is still competing with the page for the pointer.
    // That hold reads as not scrolling at the frame and for as long as the
    // finger stays down, so the settle check also waits for every pointer to
    // lift. Measured before it did, a press held on a field let the retry
    // carry the page from 100 to 1184 under the finger, and the field took it
    // back to 196 on release.
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleInterruption());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _settleInterruption() {
    final position = _watchedOn;
    // The watch ended in the meantime, or the page is scrolling again — the
    // touch became a drag — or a finger is still down, and the watch goes on
    // to the next time it stops or the last finger lifts.
    if (position == null ||
        position.isScrollingNotifier.value ||
        _pointersDown.isNotEmpty) {
      return;
    }

    final userScrolled = _userScrolledSinceReveal;
    // Detached before the retry starts: the retry's own animation would flip
    // `isScrollingNotifier` and re-enter the watch.
    stop();
    if (userScrolled) return;
    // Now, not queued for the next frame. This runs after a frame's layout,
    // so the geometry is settled. Queued, the retry left a frame in which
    // nothing watched the page. A wheel tick or a key in that frame went
    // unseen, and the retry scrolled back over it.
    retry();
  }
}
