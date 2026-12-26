import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// [child] with [gap] above it, unless [child] has no height: then neither
/// it nor the gap takes any room, so a section that draws nothing, or nothing
/// yet, leaves no strip between its neighbours.
///
/// ```dart
/// BgeGapAboveUnlessEmpty(
///   gap: BgeTokens.of(context).spaceXl,
///   child: section,
/// )
/// ```
///
/// For a child that decides for itself whether it draws anything. Where the
/// caller knows, leave out the child and a `BgeGap` together instead.
///
/// A render object, as a widget can't know before layout whether its child
/// draws anything, and `BgePinnedFooter`'s band does the same with its
/// insets. The child keeps its state as it comes to draw something and stops.
class BgeGapAboveUnlessEmpty extends SingleChildRenderObjectWidget {
  /// Creates [child] with [gap] above it.
  const BgeGapAboveUnlessEmpty({
    required this.gap,
    required super.child,
    super.key,
  });

  /// The room above [child], a spacing token.
  final double gap;

  @override
  RenderBgeGapAboveUnlessEmpty createRenderObject(BuildContext context) =>
      RenderBgeGapAboveUnlessEmpty(gap);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderBgeGapAboveUnlessEmpty renderObject,
  ) => renderObject.gap = gap;
}

/// Lays out a [BgeGapAboveUnlessEmpty].
class RenderBgeGapAboveUnlessEmpty extends RenderShiftedBox {
  /// Creates the render object, with its gap.
  RenderBgeGapAboveUnlessEmpty(this._gap) : super(null);

  /// The room above the child.
  double get gap => _gap;
  double _gap;

  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  /// The child's constraints: the room below the gap.
  BoxConstraints _inner(BoxConstraints constraints) => constraints.copyWith(
    minHeight: 0,
    maxHeight: math.max(0, constraints.maxHeight - _gap),
  );

  /// The size for a child of [child]'s size.
  Size _outer(BoxConstraints constraints, Size child) => constraints.constrain(
    Size(child.width, child.height == 0 ? 0 : child.height + _gap),
  );

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return _outer(constraints, child.getDryLayout(_inner(constraints)));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _withGap(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _withGap(super.computeMaxIntrinsicHeight(width));

  double _withGap(double height) => height == 0 ? 0 : height + _gap;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_inner(constraints), parentUsesSize: true);
    size = _outer(constraints, child.size);
    (child.parentData! as BoxParentData).offset = Offset(
      0,
      child.size.height == 0 ? 0 : _gap,
    );
  }
}
