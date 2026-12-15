import 'package:flutter/widgets.dart';
import 'package:ui/ui.dart';

/// Where focus goes on a list of people as an action on a row lands, and as
/// the outcome banner it brings is dismissed (#1213). The household invite
/// lists do the same; this feature can't import theirs.
///
/// An action such as Withdraw or Accept can take its row away: the row moves
/// to another list, or leaves every list. Where a control with focus goes,
/// the framework's focus history, or the control beside it, can be another
/// person's, and a second Enter would press it. So:
///
/// - focus on a row's action that the answer takes away, with its row or not,
///   goes to the outcome's Dismiss ([handRowFocusOn]);
/// - focus on that Dismiss as it is pressed goes to the page's heading
///   ([handDismissFocusOn]), which is no Tab stop: the next Tab goes on from
///   there;
/// - a row that opened a person's profile and left, as after Accept or
///   Withdraw there, gives no focus back to a neighbour: focus goes to the
///   heading, whether the row left while the profile was open or after Back,
///   with the focus the route gave back still on it ([noteOpener],
///   [handOpenerFocusOn], [handOpenerFocusOnChange]; #540).
mixin FriendOutcomeFocus<W extends StatefulWidget> on State<W> {
  /// The screen's name, for its nodes' debug labels.
  @protected
  String get focusLabel;

  /// On the outcome banner's Dismiss.
  late final FocusNode dismissFocus = FocusNode(
    debugLabel: '$focusLabel.dismiss',
  );

  /// On the page's title, which takes focus only when sent there.
  late final FocusNode headingFocus = FocusNode(
    debugLabel: '$focusLabel.heading',
    skipTraversal: true,
  );

  /// What had focus as a row opened a person's profile: the row's ink,
  /// which takes focus as it is tapped. Kept while the row is there and the
  /// user hasn't moved on from it, as an answer to an action on the profile
  /// can land after Back.
  FocusNode? _opener;

  @override
  void dispose() {
    dismissFocus.dispose();
    headingFocus.dispose();
    super.dispose();
  }

  /// Hands focus held in a [RowWidget], which the state just heard may take
  /// away, to the Dismiss. Call it as an action's outcome is heard: before
  /// the frame it is built in.
  ///
  /// A row's action that is still there keeps its focus, and a user who has
  /// gone on stays where they are.
  void handRowFocusOn<RowWidget extends Widget>() {
    final control = FocusManager.instance.primaryFocus?.context;
    if (control == null ||
        !control.mounted ||
        control.findAncestorWidgetOfExactType<RowWidget>() == null) {
      return;
    }
    handFocusOnAfterFrame(
      context,
      // The outcome can have gone again by then.
      to: () => (dismissFocus.context?.mounted ?? false) ? dismissFocus : null,
    );
  }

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

  /// Hands focus on the Dismiss to the heading after the frame that takes the
  /// banner away. Call it as the Dismiss is pressed. A press with focus
  /// elsewhere, such as a touch or a screen reader's, leaves focus there.
  ///
  /// [shows] is whether an outcome shows by then: another row's answer can
  /// land before that frame, and the banner then stays, with the Dismiss and
  /// its focus.
  void handDismissFocusOn({required bool Function() shows}) {
    if (!dismissFocus.hasPrimaryFocus) return;
    handFocusOnAfterFrame(
      context,
      untouched: dismissFocus,
      to: () => shows() ? null : headingFocus,
    );
  }
}
