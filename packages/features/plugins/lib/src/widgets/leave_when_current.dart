import 'package:flutter/widgets.dart';

/// Leaves a page once what it was for is done and its route is the one on
/// top (#236).
///
/// That is at once when the page is in view. While another page covers it,
/// leaving would act on that one, so this waits until the user comes back. A
/// page that is on its way out is never on top again, so this then does
/// nothing: the user has already left.
class LeaveWhenCurrent extends StatefulWidget {
  const LeaveWhenCurrent({required this.onLeave, super.key});

  /// Run after the frame, since leaving is a navigation.
  final void Function(BuildContext context) onLeave;

  @override
  State<LeaveWhenCurrent> createState() => _LeaveWhenCurrentState();
}

class _LeaveWhenCurrentState extends State<LeaveWhenCurrent> {
  bool _left = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // This depends on whether the route is on top, so it runs again once the
    // route is.
    if (_left || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    _left = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ModalRoute.isCurrentOf(context) ?? true) {
        widget.onLeave(context);
      } else {
        _left = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
