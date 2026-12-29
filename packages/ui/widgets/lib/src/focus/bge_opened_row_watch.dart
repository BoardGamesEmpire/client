import 'package:flutter/widgets.dart';
import 'package:ui/src/focus/focus_is_free.dart';
import 'package:ui/src/focus/hand_focus_on.dart';

/// What a list says of one of its rows, for a [BgeOpenedRowWatch].
enum BgeRowStanding {
  /// It lists the row.
  listed,

  /// It doesn't list the row any more.
  gone,

  /// It can't say: it is being read, or the read failed. The watch waits.
  unknown,
}

/// The rows to try for focus when [id]'s has gone: [id] itself, then the ids
/// around it in [ids], those after it, nearest first, then those before it,
/// nearest first. [id] alone when [ids] doesn't name it.
List<K> rowsAround<K>(List<K> ids, K id) {
  final index = ids.indexOf(id);
  if (index < 0) return [id];
  return [...ids.skip(index), ...ids.take(index).toList().reversed];
}

/// Watches the row that opened a route over a list, and gives focus a place
/// when the page is back and the row has gone (#1170).
///
/// What a row opens can take the row away: the household it shows is left or
/// deleted, or a section turns out to be refused. Back on the list, the
/// framework gives focus to whatever the page focused before the row, which
/// can be another row that a second Enter would open, or to nothing at all. A
/// screen reader's double tap moves no keyboard focus, so then the page's
/// focus can't even say which row it was. So the list says which row it is
/// opening, and this does the rest:
///
/// - It waits until the route above has gone, its way out included, and then
///   for the list: the read that takes the row away can land after the
///   return.
/// - With the row gone, focus goes where [target] says: a neighbouring row,
///   the page's heading.
/// - With the row still listed, focus is the framework's.
/// - It ends when the user moves focus, even back onto the control that the
///   framework chose (#839), changes what the list shows, or opens another
///   route.
///
/// A page comes back in two ways, and the watch tells the framework's move of
/// focus from the user's in both. After a pop, the framework gives focus back
/// before the next frame. When a router takes the page above away, as `go` and
/// a browser's Back do, it goes in a build, and focus comes back only after
/// that frame. Either way, the first move until the end of the frame that
/// uncovers the page is the framework's, and so is the next one when the
/// control it chose leaves with focus on it. So is focus that leaves with the
/// app, for another window or tab, and comes back with it. Focus that the
/// framework leaves beside the page, as on a navigation rail, is left there.
///
/// A list's `State` owns one, calls [open] as a row is tapped,
/// [didChangeDependencies] and [dispose] from its own, and [listChanged] as its
/// list changes. The admin dashboard, the staff households list, the household
/// list, the friends lists, a collection entry's copies, the invite inbox, your
/// profile's sections of households, events and collection entries, another
/// person's households and the stuck changes use it. So does a person's
/// profile page, whose rows are its sections and its banner (#1507). A list
/// whose row can be taken away by a control the user has gone on to, as "Past
/// copies" has its retry, keeps a watch of its own (#1361). A row that goes
/// while the page is on top with focus in it is the list's own to hand on
/// from, with [rowsAround].
///
/// For a screen that leaves by itself and knows the heading is the place to
/// go, whichever control opened it, see `handFocusToHeadingBeneath`.
class BgeOpenedRowWatch<K extends Object> {
  /// Creates the watch for the list that [page] builds.
  BgeOpenedRowWatch({
    required this.page,
    required this.standingOf,
    required this.target,
    this.focusedRow,
  });

  /// The list's `State`, whose route is the one covered.
  final State<StatefulWidget> page;

  /// What the list says of a row now. Asked as the list changes, and after
  /// the frame that builds it.
  final BgeRowStanding Function(K id) standingOf;

  /// Where focus goes on from a row: given the rows to try, the one that was
  /// opened first, the node to focus. Null for nowhere, or when it has moved
  /// focus itself. Runs after a frame, so a row's control is there to find if
  /// it was built.
  final FocusNode? Function(List<K> candidates) target;

  /// The row the page would give focus back to. With it, a route that covers
  /// the page with no [open] before it, such as a menu's page, has that row
  /// watched as if it had opened the route. Without it, such a route leaves
  /// focus to the framework.
  final K? Function()? focusedRow;

  _OpenedRow<K>? _row;

  /// The page's route.
  ModalRoute<Object?>? _route;

  /// Whether [_route] was its navigator's top one when last built.
  bool _current = true;

  /// [_route]'s secondary animation, which runs as a page route above comes
  /// in and goes. A pop-up runs none.
  Animation<double>? _above;

  bool _following = false;

  /// The row watched, if one is.
  K? get opened => _row?.id;

  /// [id]'s row is opening a route. Call it before the push. [focused] is
  /// whether the row had keyboard focus, which it then gets back if the list
  /// drops it and lists it again before the return.
  ///
  /// Any other row's watch ends.
  void open(K id, {bool focused = false}) {
    end();
    _row = _OpenedRow(id, focused: focused);
  }

  /// Call it from the page's own `didChangeDependencies`: it depends on the
  /// page's route.
  void didChangeDependencies() {
    final route = _route = ModalRoute.of(page.context);
    final above = route?.secondaryAnimation;
    if (!identical(above, _above)) {
      _above?.removeStatusListener(_onAboveChanged);
      _above = above?..addStatusListener(_onAboveChanged);
    }
    final current = route?.isCurrent ?? true;
    if (current == _current) return;
    _current = current;
    if (current) {
      _onUncovered();
    } else {
      _onCovered();
    }
  }

  void _onCovered() {
    // Another route, opened once the last one had been popped.
    if (_row?.uncovered ?? false) end();
    if (_row == null) {
      final id = focusedRow?.call();
      if (id != null) _row = _OpenedRow(id, focused: true);
    }
    _row?.covered = true;
  }

  void _onUncovered() {
    final row = _row;
    if (row == null || !row.covered) return;
    row.uncovered = true;
    if (!_following) _follow(row);
    _settleAfterFrame(row);
  }

  void _onAboveChanged(AnimationStatus status) {
    final row = _row;
    if (row == null || !row.covered) return;
    switch (status) {
      case AnimationStatus.reverse:
        if (_route?.isCurrent ?? false) row.uncovered = true;
        // Before the pop hands focus back: the first change is that.
        _follow(row);
      case AnimationStatus.forward || AnimationStatus.completed:
        if (row.uncovered) {
          // The route above was popped, so this is another one.
          end();
        } else {
          // It has settled back, as when a back gesture is let go of.
          _stopFollowing();
        }
      case AnimationStatus.dismissed:
        if (_isBack(row)) _settleAfterFrame(row);
    }
  }

  /// Whether the page is back from the route [row] opened, and that route has
  /// gone, its way out included.
  bool _isBack(_OpenedRow<K> row) =>
      row.uncovered &&
      (_route?.isCurrent ?? true) &&
      (_above?.isDismissed ?? true);

  void _follow(_OpenedRow<K> row) {
    row
      ..handedBack = null
      ..awaitsHandBack = true;
    if (_following) return;
    _following = true;
    FocusManager.instance.addListener(_onFocusMoved);
  }

  void _stopFollowing() {
    if (!_following) return;
    _following = false;
    FocusManager.instance.removeListener(_onFocusMoved);
  }

  /// Notes where the framework puts focus: the hand-back after the pop, and
  /// where it goes on to when the control it chose leaves with focus on it.
  /// Any other move is the user's, and ends the watch.
  ///
  /// But for the app's: focus is parked on the root scope while the app or
  /// its view has none, as when another window or tab is used, and comes back
  /// on return, to the same control or to the one the page remembers. From
  /// there too, any other move on the page is the user's.
  void _onFocusMoved() {
    final row = _row;
    if (row == null) return;
    final focused = FocusManager.instance.primaryFocus;
    final returning = row.returning;
    if (row.awaitsHandBack) {
      _noteFocus(row);
    } else if (focused == FocusManager.instance.rootScope) {
      // Parked, with the control that had it still there to come back to, or
      // fallen here as that control went.
      if (row.handedBack?.parent == null) row.handedBack = focused;
      row.returning = _remembered;
    } else if (returning == null) {
      if (row.handedBack?.parent == null) {
        _noteFocus(row);
      } else {
        end();
      }
    } else if (focused == row.handedBack ||
        focused == returning ||
        !_isOnPage(focused)) {
      _noteFocus(row);
      // What fell due meanwhile waited for this.
      if (_isBack(row)) _settleAfterFrame(row);
    } else {
      end();
    }
  }

  /// Takes the control that has focus now for the framework's choice.
  void _noteFocus(_OpenedRow<K> row) {
    final focused = FocusManager.instance.primaryFocus;
    row
      ..awaitsHandBack = false
      ..handedBack = focused
      ..returning = focused == FocusManager.instance.rootScope
          ? _remembered
          : null;
  }

  FocusScopeNode get _scope =>
      FocusScope.of(page.context, createDependency: false);

  /// What the page gives focus to when it gets it back.
  FocusNode get _remembered => _scope.focusedChild ?? _scope;

  bool _isOnPage(FocusNode? node) => node?.ancestors.contains(_scope) ?? false;

  /// The list is changing from [before], the ids it listed in order. Call it
  /// once [standingOf] answers for the new list, before the frame that builds
  /// it.
  ///
  /// With [before], a row that has gone has its neighbours to try, and one
  /// listed again by the time the watch settles is the place for focus. For a
  /// list whose focus goes to the same place whichever row went, leave it
  /// out: then a row is tried alone, and one listed again never went, so the
  /// watch waits on.
  ///
  /// [byUser] says that the user changed what the list shows, as with a
  /// filter, which is why a row goes: that ends the watch once the page is
  /// back. Under the route above it is a change like any other, one the user
  /// made before they opened the row.
  void listChanged({List<K>? before, bool byUser = false}) {
    final row = _row;
    if (row == null) return;
    if (before != null && standingOf(row.id) != BgeRowStanding.listed) {
      // A list that can't say has let go of the row's control too. From the
      // last list to name it: a later one may name nothing.
      if (row.candidates == null || before.contains(row.id)) {
        row.candidates = rowsAround(before, row.id);
      }
    }
    if (!_isBack(row)) return;
    if (byUser) {
      end();
    } else {
      _settleAfterFrame(row);
    }
  }

  /// After the next frame, notes where the framework has put focus, and once
  /// the page is back, settles.
  void _settleAfterFrame(_OpenedRow<K> row) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!page.mounted || !identical(row, _row)) return;
        _noteHandBack(row);
        // Noting it may have ended the watch.
        if (identical(row, _row) && _isBack(row)) _settle(row);
      })
      // A post-frame callback asks for no frame.
      ..ensureVisualUpdate();
  }

  /// Notes the hand-back if no change of focus has told of it: a pop-up's
  /// came before this followed focus, and where focus was beside the page all
  /// along there is none. The next change is then the user's.
  ///
  /// A focus change waits on a microtask, and one that the frame's build set
  /// off, as when a router takes the page above away, would come only after
  /// the callbacks that follow it. So it is applied first, and only then: at
  /// any other time it would move focus on from a control that has gone in
  /// this frame before the list's own hand-off finds it free.
  void _noteHandBack(_OpenedRow<K> row) {
    if (row.awaitsHandBack) {
      FocusManager.instance.applyFocusChangesIfNeeded();
      if (row.awaitsHandBack) _noteFocus(row);
    } else if (row.returning != null) {
      // The control it was may have gone in this frame.
      row.returning = _remembered;
    }
  }

  /// Hands focus on from [row] if the list has let it go, or had and lists it
  /// again, and waits if it hasn't or can't say.
  void _settle(_OpenedRow<K> row) {
    // Focus comes back to its control with the app. If the control goes
    // meanwhile, nothing may, and focus is free.
    if (row.returning != null && row.handedBack?.parent != null) return;
    final candidates = row.candidates;
    switch (standingOf(row.id)) {
      case BgeRowStanding.unknown:
        return;
      case BgeRowStanding.listed:
        if (candidates == null) return;
        // The control the framework gave focus to keeps it, unless the row
        // had it before that.
        _handOn(row, candidates, fromHandedBack: row.focused);
      case BgeRowStanding.gone:
        _handOn(row, candidates ?? [row.id], fromHandedBack: true);
    }
  }

  /// Ends the watch, and hands focus to what [target] answers if it is on no
  /// control, or [fromHandedBack], on the one the framework chose on this
  /// page. Focus beside the page, as on a rail, is the user's.
  ///
  /// In this callback and not after another frame, as `handFocusOnAfterFrame`
  /// would, since the watch no longer follows focus.
  void _handOn(
    _OpenedRow<K> row,
    List<K> candidates, {
    required bool fromHandedBack,
  }) {
    final handedBack = row.handedBack;
    final untouched = fromHandedBack && _isOnPage(handedBack)
        ? handedBack
        : null;
    end();
    if (!focusIsFree(page.context, untouched: untouched)) return;
    final to = target(candidates);
    if (to != null) focusAndShow(to);
  }

  /// Ends the watch, with no focus moved.
  void end() {
    _stopFollowing();
    _row = null;
  }

  /// Ends the watch and lets go of the page's route. Call it from the page's
  /// own `dispose`.
  void dispose() {
    end();
    _above?.removeStatusListener(_onAboveChanged);
    _above = null;
  }
}

/// The row one watch is on.
class _OpenedRow<K extends Object> {
  _OpenedRow(this.id, {required this.focused});

  final K id;

  /// Whether it had keyboard focus as it opened the route.
  final bool focused;

  /// Once the list has stopped listing it, the rows to try in its place.
  List<K>? candidates;

  /// Whether the route it opened has covered the page.
  bool covered = false;

  /// Whether that route has been popped, on its way out or gone.
  bool uncovered = false;

  /// Whether the next change of focus is the framework's hand-back. Until the
  /// end of the frame that uncovers the page, at the latest.
  bool awaitsHandBack = false;

  /// While focus is on the root scope, what the page gives it to on return.
  /// Null while focus is anywhere else.
  FocusNode? returning;

  /// Where the framework has put focus since the route above began to go.
  FocusNode? handedBack;
}
