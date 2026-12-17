import 'package:flutter/widgets.dart';

/// One focus node for each row of a list, by the row's id, for a screen whose
/// focus hand-offs have to find a row or the control in it (#875).
///
/// A hand-off needs a handle on rows that come and go: which one has focus as
/// it leaves, and which of its neighbours takes it. So a screen's `State`
/// keeps one of these per kind of control, gives each row its node with [of]
/// as it builds it, calls [keepOnly] as its list changes, and calls [dispose]
/// from its own.
///
/// A node is either on the row's own control, or on a `Focus` around a
/// control that takes no node of its own, such as a `PopupMenuButton`; that
/// one can't take focus itself, so it is made with `canRequestFocus: false`.
///
/// A node outlives its row until the end of the frame that [keepOnly] waits
/// on, since the row's `Focus` holds it until then. So a hand-off run after
/// that frame may still find a node for a row that has gone: it has to ask
/// whether the row is listed, or whether its control is built, as
/// `nodeIsBuilt` does, and not whether there is a node.
class BgeFocusNodeRegistry<K extends Object> {
  /// Creates a registry whose nodes are labelled `<debugLabel> <id>`, and
  /// take the two flags as [FocusNode] does.
  BgeFocusNodeRegistry({
    required this.debugLabel,
    this.canRequestFocus = true,
    this.skipTraversal = false,
  });

  /// What each node's debug label starts with.
  final String debugLabel;

  /// Whether the nodes can take focus themselves.
  final bool canRequestFocus;

  /// Whether Tab passes over the nodes.
  final bool skipTraversal;

  final Map<K, FocusNode> _nodes = {};

  bool _disposed = false;

  /// [id]'s node, made the first time it is asked for. For the build of
  /// [id]'s row: a hand-off looks one up with `[]` instead.
  FocusNode of(K id) {
    assert(!_disposed, 'A BgeFocusNodeRegistry was used after its dispose.');
    return _nodes.putIfAbsent(
      id,
      () => FocusNode(
        debugLabel: '$debugLabel $id',
        canRequestFocus: canRequestFocus,
        skipTraversal: skipTraversal,
      ),
    );
  }

  /// [id]'s node if one was made. Never makes one.
  FocusNode? operator [](K id) => _nodes[id];

  /// The id whose node has focus, itself or on a descendant, if any does.
  K? get focused {
    for (final MapEntry(:key, :value) in _nodes.entries) {
      if (value.hasFocus) return key;
    }
    return null;
  }

  /// Every node made and not dropped yet.
  Iterable<FocusNode> get nodes => _nodes.values;

  /// Drops, after the next frame, each node whose id [listed] doesn't name by
  /// then, and asks for that frame. Call it as the list changes, before the
  /// frame that takes the rows down.
  ///
  /// [listed] is called after that frame, not now, so a row that goes and is
  /// back by then keeps its node, and its focus with it (#692). It isn't
  /// called at all after [dispose].
  void keepOnly(Set<K> Function() listed) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_disposed) return;
        final ids = listed();
        _nodes.removeWhere((id, node) {
          if (ids.contains(id)) return false;
          node.dispose();
          return true;
        });
      })
      // A post-frame callback asks for no frame.
      ..ensureVisualUpdate();
  }

  /// Disposes every node. Call it from the `State`'s own dispose.
  void dispose() {
    _disposed = true;
    for (final node in _nodes.values) {
      node.dispose();
    }
    _nodes.clear();
  }
}
