import 'package:flutter/widgets.dart';
import 'package:ui/src/layout/fill_on_phones.dart';

/// Two or more buttons as one banner's action: a line each on a phone, and
/// together at the end edge in a wider window, for as long as they fit on one
/// line there (#646).
///
/// Pass it as `BgeInlineBanner.action`. The tree is the same in every window,
/// so a button keeps its state and its focus when the window is resized. It
/// keeps them too as another comes or goes, so give a button that does a key.
class BgeBannerActions extends StatelessWidget {
  /// Creates a banner's action from its buttons.
  const BgeBannerActions({required this.children, super.key});

  /// The buttons, in reading order.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    // Where the banner puts an action that sits beside its message. On a
    // phone each button fills its line, so there is nothing to align.
    alignment: WrapAlignment.end,
    children: FillOnPhones.each(children),
  );
}
