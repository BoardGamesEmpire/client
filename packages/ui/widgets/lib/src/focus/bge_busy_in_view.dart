import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Keeps a button in view as it goes busy and grows, for the user who pressed
/// it by keyboard (#1395).
///
/// A busy label wraps rather than being cut, so at large text it can take
/// more lines than the label it replaces, and the button grows downward. One
/// at the foot of the view, where Tab leaves it, would push most of that
/// label off the screen. Where the button has focus as [busy] turns true and
/// that changes its size, this shows it on screen again after the frame. In
/// traditional highlight mode only, as Tab does: a touch user's view stays
/// where they put it.
///
/// It reaches a button that disables itself too, which
/// `keepFocusShownAfterFrame` does not: that button can't keep its focus, and
/// the framework or a `BgeFocusPark` round it takes it in the same frame. It
/// moves no focus, adds no focus node, and leaves the view alone where the
/// page has handed focus on for that frame.
///
/// `BgeSubmitButton` and `BgeErrorState`'s Try again have one already. Wrap a
/// button that draws a busy label of its own.
class BgeBusyInView extends StatefulWidget {
  /// Creates the wrapper.
  const BgeBusyInView({required this.busy, required this.child, super.key});

  /// Whether the button shows its busy label.
  final bool busy;

  /// The button.
  final Widget child;

  @override
  State<BgeBusyInView> createState() => _BgeBusyInViewState();
}

class _BgeBusyInViewState extends State<BgeBusyInView> {
  /// Whether the frame being built turns a focused button busy.
  bool _pressed = false;

  /// What [_places] was as that frame laid the button out at a new size, or
  /// null while it hasn't.
  List<FocusNode?>? _atLayout;

  @override
  void didUpdateWidget(BgeBusyInView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Read before the button below is built again, and maybe turned off.
    if (!widget.busy || oldWidget.busy || !_hasFocus) return;
    _pressed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  /// Whether the control that has focus is the button.
  bool get _hasFocus {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused != null &&
        focused.mounted &&
        focused.findAncestorStateOfType<_BgeBusyInViewState>() == this;
  }

  /// The focus nodes round the button, nearest first.
  Iterable<FocusNode> get _around {
    final nearest = Focus.maybeOf(
      context,
      scopeOk: true,
      createDependency: false,
    );
    return [?nearest, ...?nearest?.ancestors];
  }

  /// What each scope round the button has as its focus, nearest first. A
  /// request shows here at once, before the focus itself moves.
  List<FocusNode?> _places() => [
    for (final scope in _around.whereType<FocusScopeNode>()) scope.focusedChild,
  ];

  /// Notes where focus is once the button is built, and turned off if it is
  /// to be, and before any hand-off, which waits for the end of the frame.
  bool _onSizeChanged(SizeChangedLayoutNotification _) {
    if (_pressed) _atLayout = _places();
    return true;
  }

  void _show() {
    final atLayout = _atLayout;
    _pressed = false;
    _atLayout = null;
    if (!mounted ||
        atLayout == null ||
        FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {
      return;
    }
    final places = _places();
    // Focus asked for since then is the asker's to show, unless it was a park
    // round the button, which holds the button's place. A park changes the
    // nearest scope only, and stays that scope's focus when focus is then
    // asked for outside it, so the scopes further out are compared either way.
    final parked = places.isNotEmpty && _around.contains(places.first);
    final skip = parked ? 1 : 0;
    if (!listEquals(places.sublist(skip), atLayout.sublist(skip))) return;
    context.findRenderObject()?.showOnScreen();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: _onSizeChanged,
        child: SizeChangedLayoutNotifier(child: widget.child),
      );
}
