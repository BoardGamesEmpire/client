import 'package:flutter/widgets.dart';

/// Whether [node]'s widget is in the tree (#1170). A node keeps its context
/// after its widget is gone, and still says then that it could take focus.
///
/// Ask this of a control whose place is what matters, not whether it can hold
/// focus: one that is disabled for now is built. Ask [nodeTakesFocus] before
/// focusing one.
bool nodeIsBuilt(FocusNode? node) => node?.context?.mounted ?? false;

/// Whether [node] is built ([nodeIsBuilt]) and can take focus (#1170).
///
/// For a hand-off that picks among controls, some of which may have gone or
/// been disabled, and for one that asks whether the focused control stayed.
/// Not the same as `hasFocus`, which a control that the last frame disabled
/// keeps a moment longer.
bool nodeTakesFocus(FocusNode? node) =>
    node != null && nodeIsBuilt(node) && node.canRequestFocus;
