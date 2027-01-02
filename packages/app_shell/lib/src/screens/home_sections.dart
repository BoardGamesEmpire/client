import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One of Home's sections, already built, with the id that names it in a
/// layout (#1369), such as `core.stats`, and what the user knows it as.
@immutable
class HomeSection {
  const HomeSection({
    required this.id,
    required this.label,
    required this.child,
  });

  /// The section's id, unique among the sections Home is given.
  final String id;

  /// The section's name, for saying that it has gone (#1505).
  final String label;

  /// The section.
  final Widget child;
}

/// The home page's sections, in the order given (#613, #1369). One column at
/// every width (#669): the events row moves side to side, and beside stats it
/// would show a card and a half. A section whose child draws nothing, such as
/// a blank stats card or a refused shelf, takes no gap (#674): the gap goes
/// only between sections with height, and comes or goes in the same frame as
/// the section does.
///
/// Each section is keyed by its id, so that it keeps its state when it moves,
/// and so that a section leaving can't hand its state to the one after it,
/// which that position would otherwise give it. Events and stats come from
/// different packages, and the two shelves share a type, so without a key a
/// section could take on its neighbour's blocs, scroll offset and focus.
///
/// It says which sections draw and which one focus is in, and does nothing
/// about either: the page looks after focus when a section goes (#1505),
/// because this goes too once the last section leaves the list.
class HomeSections extends StatelessWidget {
  HomeSections({
    required this.sections,
    required this.onDrawnChanged,
    required this.onFocusInside,
    required this.nodeOf,
    super.key,
  }) : assert(
         sections.map((section) => section.id).toSet().length ==
             sections.length,
         'Each section id is given once.',
       );

  /// The sections, top to bottom.
  final List<HomeSection> sections;

  /// Told the ids of the sections that have height, just after each frame
  /// that changes which do, while that frame's lost focus has yet to land.
  final void Function(Set<String> drawn) onDrawnChanged;

  /// Told a section's id as focus comes inside it.
  final void Function(String id) onFocusInside;

  /// Gives the node to put round the section with this id, the same one each
  /// time. The caller owns it. It takes no focus and is no Tab stop.
  final FocusNode Function(String id) nodeOf;

  @override
  Widget build(BuildContext context) => _SectionColumn(
    gap: BgeTokens.of(context).spaceXl,
    ids: [for (final section in sections) section.id],
    onDrawnChanged: onDrawnChanged,
    children: [
      for (final section in sections)
        Focus(
          key: ValueKey(section.id),
          focusNode: nodeOf(section.id),
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onFocusChange: (inside) {
            if (inside) onFocusInside(section.id);
          },
          child: section.child,
        ),
    ],
  );
}

/// The sections top to bottom at full width, with [gap] only between two that
/// have height (#674). A `Column` can't do this: it, and its `spacing`, put a
/// gap beside a child of no height too, and a section that draws nothing still
/// sits in its slot.
class _SectionColumn extends MultiChildRenderObjectWidget {
  const _SectionColumn({
    required this.gap,
    required this.ids,
    required this.onDrawnChanged,
    required super.children,
  });

  final double gap;

  /// The id of each of [children], in their order.
  final List<String> ids;

  /// As [HomeSections.onDrawnChanged].
  final void Function(Set<String> drawn) onDrawnChanged;

  @override
  _RenderSectionColumn createRenderObject(BuildContext context) =>
      _RenderSectionColumn(
        gap: gap,
        ids: ids,
        onDrawnChanged: onDrawnChanged,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSectionColumn renderObject,
  ) {
    renderObject
      ..gap = gap
      ..ids = ids
      ..onDrawnChanged = onDrawnChanged;
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty('gap', gap));
  }
}

class _SectionParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderSectionColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SectionParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SectionParentData> {
  _RenderSectionColumn({
    required this._gap,
    required this._ids,
    required this.onDrawnChanged,
  });

  double get gap => _gap;
  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  List<String> get ids => _ids;
  List<String> _ids;
  set ids(List<String> value) {
    if (listEquals(value, _ids)) return;
    _ids = value;
    markNeedsLayout();
  }

  /// Told [_drawn] after the frame whose layout changed it.
  void Function(Set<String> drawn) onDrawnChanged;

  /// The ids of the children with height, as of the last layout. Null before
  /// the first.
  Set<String>? _drawn;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SectionParentData) {
      child.parentData = _SectionParentData();
    }
  }

  /// Each section takes the column's width and as much height as it needs.
  static BoxConstraints _childConstraints(BoxConstraints constraints) {
    assert(constraints.hasBoundedWidth, 'The sections need a bounded width.');
    return BoxConstraints.tightFor(width: constraints.maxWidth);
  }

  /// Stacks the children, each sized by [childHeight], and returns the
  /// column's height. [onChild] is told each child's top, and returns false
  /// to stop the walk there.
  double _stack(
    double Function(RenderBox child) childHeight, [
    bool Function(RenderBox child, double top)? onChild,
  ]) {
    var y = 0.0;
    var drawn = false;
    var child = firstChild;
    while (child != null) {
      final height = childHeight(child);
      if (height > 0) {
        if (drawn) y += gap;
        drawn = true;
      }
      if (onChild?.call(child, y) == false) return y;
      y += height;
      child = childAfter(child);
    }
    return y;
  }

  @override
  void performLayout() {
    final childConstraints = _childConstraints(constraints);
    final drawn = <String>{};
    var index = 0;
    final height = _stack(
      (child) => ChildLayoutHelper.layoutChild(child, childConstraints).height,
      (child, top) {
        (child.parentData! as _SectionParentData).offset = Offset(0, top);
        if (child.size.height > 0) drawn.add(ids[index]);
        index++;
        return true;
      },
    );
    size = constraints.constrain(Size(constraints.maxWidth, height));
    _report(drawn);
  }

  /// Tells [onDrawnChanged] of [drawn] once this frame is over, if it is not
  /// what the last layout found. Not now: what hears it may build.
  void _report(Set<String> drawn) {
    if (setEquals(drawn, _drawn)) return;
    _drawn = drawn;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      // Only the last of a frame's layouts has anything to say.
      if (attached && identical(drawn, _drawn)) onDrawnChanged(drawn);
    }, debugLabel: 'HomeSections.drawn');
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final childConstraints = _childConstraints(constraints);
    final height = _stack(
      (child) =>
          ChildLayoutHelper.dryLayoutChild(child, childConstraints).height,
    );
    return constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final childConstraints = _childConstraints(constraints);
    double? first;
    _stack(
      (child) =>
          ChildLayoutHelper.dryLayoutChild(child, childConstraints).height,
      (child, top) {
        final distance = child.getDryBaseline(childConstraints, baseline);
        if (distance == null) return true;
        first = top + distance;
        return false;
      },
    );
    return first;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _stack((child) => child.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _stack((child) => child.getMaxIntrinsicHeight(width));

  // The children are laid out with no height limit, so their widths are
  // asked the same way.
  @override
  double computeMinIntrinsicWidth(double height) =>
      _widest((child) => child.getMinIntrinsicWidth(double.infinity));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _widest((child) => child.getMaxIntrinsicWidth(double.infinity));

  double _widest(double Function(RenderBox child) childWidth) {
    var widest = 0.0;
    var child = firstChild;
    while (child != null) {
      widest = math.max(widest, childWidth(child));
      child = childAfter(child);
    }
    return widest;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty('gap', gap));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
