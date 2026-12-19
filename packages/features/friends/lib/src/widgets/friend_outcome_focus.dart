import 'package:flutter/widgets.dart';
import 'package:ui/ui.dart';

/// What the lists of people add to [BgeOutcomeFocus]: where focus goes when
/// the row that opened a person's profile has gone (#540, #1213).
///
/// A row can leave for an answer given on the profile it opened, such as
/// Accept or Withdraw. It gives no focus back to a neighbour, whose action a
/// second Enter would press. Focus goes to the heading, whether the row left
/// while the profile was open or after Back, with the focus the route gave
/// back still on it ([noteOpener], [handOpenerFocusOn],
/// [handOpenerFocusOnChange]).
mixin FriendOutcomeFocus<W extends StatefulWidget>
    on State<W>, BgeOutcomeFocus<W> {
  /// What had focus as a row opened a person's profile: the row's ink,
  /// which takes focus as it is tapped. Kept while the row is there and the
  /// user hasn't moved on from it, as an answer to an action on the profile
  /// can land after Back.
  FocusNode? _opener;

  /// Notes the control that is opening a person's profile. Call it as a
  /// row's tap runs, before the profile is pushed.
  void noteOpener() => _opener = FocusManager.instance.primaryFocus;

  /// Hands focus to the heading after this frame if the row that opened a
  /// person's profile has gone. Call it as the screen comes back into view.
  ///
  /// The route gives focus back to the control that last had it on the
  /// screen. With the opener gone, that is whatever had it before, which can
  /// be another person's row or button: a second Enter would press it. An
  /// opener still there stays noted, for [handOpenerFocusOnChange].
  void handOpenerFocusOn() {
    final opener = _opener;
    if (opener == null || (opener.context?.mounted ?? false)) return;
    _opener = null;
    _headingIfFocusFellBack();
  }

  /// Hands focus to the heading after this frame if the row that opened a
  /// person's profile leaves with focus still on it. Call it as each state
  /// is heard: before the frame it is built in.
  ///
  /// The answer to an action on the profile, such as Accept, can land after
  /// Back, once the route has given focus back to the row. Focus that has
  /// moved on elsewhere on this page forgets the opener, and stays put.
  void handOpenerFocusOnChange() {
    final opener = _opener;
    if (opener == null) return;
    final focused = FocusManager.instance.primaryFocus;
    if (focused != opener) {
      // Still on the profile, or on its way back: keep the opener noted.
      if (focused != null && _onThisPage(focused)) _opener = null;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(_opener, opener) ||
          (opener.context?.mounted ?? false)) {
        return;
      }
      _opener = null;
      _headingIfFocusFellBack(now: true);
    });
  }

  bool _onThisPage(FocusNode focused) {
    final page = FocusScope.of(context, createDependency: false);
    return focused == page || focused.ancestors.contains(page);
  }

  /// Focuses the heading after this frame, or [now], if focus is on this
  /// page or on nothing: only focus the route, or the framework, gave back.
  void _headingIfFocusFellBack({bool now = false}) {
    void hand() {
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus;
      if (focused == null || _onThisPage(focused)) focusAndShow(headingFocus);
    }

    if (now) {
      hand();
      return;
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => hand())
      ..ensureVisualUpdate();
  }
}
