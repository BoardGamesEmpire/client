import 'dart:math' as math;

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/screens/home_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The authenticated landing surface (#129): a real home, replacing the
/// temporary placeholder screen (#37).
///
/// Presentation-only. The navigation menu is not the page's: the navigation
/// shell hosts it above every signed-in page (#414). The button that opens
/// it is the navigation rail's where the rail shows, at medium and up with
/// two or more destinations, and otherwise this page's, in its app bar.
///
/// The page's content is the sections (#613), each built in its own feature
/// package and handed in already built, in the order the user's layout puts
/// them (#1369). What shows in their place:
///
/// - **[sections] null:** nothing. The layout isn't known yet, and drawing
///   the default order or the welcome line first would flash something the
///   user's layout then takes away.
/// - **[everySectionHidden]:** a line saying the user hid every section, with
///   a button to customize the page when [onCustomize] is given.
/// - **No sections, not every one hidden:** a welcome line, for a composition
///   that can offer none of them.
/// - **Sections that all draw nothing,** such as a refused shelf beside
///   nothing to play: the welcome line takes their place (#1107). Whether a
///   section draws is known only at layout, so that line sits at the top of
///   the sections' measure rather than centred, and goes in the same frame a
///   section starts drawing.
///
/// ## A section that goes with focus inside it
///
/// A section can stop drawing under its own button, as a shelf whose retry is
/// refused does, or leave the list (#1505). Focus then goes to the first
/// control of the next section that has one, which moves up into its place.
/// With none after it, focus goes to the nearest section before it that has
/// one, and then to the header's Customize button. With none of those, it is
/// left to the framework. A line above the content, a live region, says by
/// name that the section is no longer shown, whatever took it away, until
/// focus next moves.
///
/// Focus that has gone anywhere else meanwhile stays there, and nothing is
/// said.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    this.notice,
    this.sections = const [],
    this.everySectionHidden = false,
    this.onCustomize,
    this.headerAction,
    super.key,
  });

  /// Shown above the page's content when given: the notice that leads to
  /// the changes that couldn't sync (#190), which draws nothing while none
  /// are stuck.
  final Widget? notice;

  /// The sections, top to bottom, each id once. Null while the user's layout
  /// isn't known yet, which draws no sections and no welcome line.
  final List<HomeSection>? sections;

  /// Whether the user has hidden every section they could see (#1369). Only
  /// read when [sections] is empty.
  final bool everySectionHidden;

  /// Opens the Customize home page screen (#1369). When given, the header has
  /// an action for it, and so does the line a page with every section hidden
  /// shows.
  final VoidCallback? onCustomize;

  /// A control the app adds at the end of the header, such as the
  /// notifications bell (#475). Last, after the screen's own actions.
  final Widget? headerAction;

  /// Key on the sections' column, which is absent with no sections.
  static const Key sectionsKey = Key('home_sections');

  /// Key on the header's Customize home page action.
  static const Key customizeButtonKey = Key('home.customize');

  /// Key on the Customize button under the line a page with every section
  /// hidden shows.
  static const Key emptiedCustomizeKey = Key('home.emptied.customize');

  /// Key on the text saying that a section has gone, absent while there is
  /// nothing to say.
  static const Key statusKey = Key('home.status');

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// A section with focus inside it, and the list it was last in, for its name
/// and its place.
typedef _Holder = ({String id, List<HomeSection> among});

class _HomeScreenState extends State<HomeScreen> {
  final FocusNode _customizeNode = FocusNode(
    debugLabel: 'HomeScreen.customize',
  );

  /// Round each section, by its id. Kept until the page goes, since a section
  /// can come back.
  final Map<String, FocusNode> _nodes = {};

  /// The sections with height, as last reported.
  Set<String> _drawn = const {};

  /// The section that focus is inside, or was inside when it was last on
  /// anything. Null once focus is on a control outside every section.
  ///
  /// Kept while focus is on nothing: a section can take away the control that
  /// had focus before it goes itself. A control that focus is on counts however
  /// focus got there, so one the framework sent the lost focus back to keeps
  /// it, as one the user moved to does.
  _Holder? _holder;

  String _status = '';
  int _statusToken = 0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusMove);
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sections = widget.sections;
    if (sections == null) {
      // Another user's page is on its way. What went was the last one's.
      _holder = null;
      _statusToken++;
      _status = '';
      return;
    }
    final holder = _holder;
    if (holder == null) return;
    if (sections.any((section) => section.id == holder.id)) {
      _holder = (id: holder.id, among: sections);
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handFocusOn();
      }, debugLabel: 'HomeScreen.handFocusOn');
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusMove);
    _customizeNode.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _nodeOf(String id) => _nodes.putIfAbsent(
    id,
    () => FocusNode(
      debugLabel: 'HomeScreen $id',
      canRequestFocus: false,
      skipTraversal: true,
    ),
  );

  void _onDrawnChanged(Set<String> drawn) {
    _drawn = drawn;
    _handFocusOn();
  }

  void _onFocusInside(String id) =>
      _holder = (id: id, among: widget.sections ?? const []);

  void _onFocusMove() {
    if (_status.isNotEmpty) setState(() => _status = '');
    if (_holder == null || focusIsFree(context)) return;
    if (!_nodes.values.any((node) => node.hasFocus)) _holder = null;
  }

  /// Hands on the focus of the section that held it, if that section has gone,
  /// and says that it went.
  ///
  /// Runs as the frame that took the section away ends, and not a frame later
  /// as `handFocusOnAfterFrame` would from here. The framework sends the lost
  /// focus to whatever the page focused before, wherever that is, once the
  /// frame is over, and a request made now replaces that one.
  void _handFocusOn() {
    final holder = _holder;
    if (holder == null || _draws(holder.id)) return;
    _holder = null;
    final target = _controlNear(holder);
    if (target != null) focusAndShow(target);
    final gone = holder.among.firstWhere((section) => section.id == holder.id);
    _say(ShellLocalizations.of(context).homeSectionGone(gone.label));
  }

  bool _draws(String id) =>
      _drawn.contains(id) &&
      (widget.sections?.any((section) => section.id == id) ?? false);

  /// Where focus goes from [holder]: the first control of the nearest section
  /// that has one, of those after its place and then of those before it, or
  /// else the header's Customize button. Null with none of them.
  FocusNode? _controlNear(_Holder holder) {
    final ids = [
      for (final section in widget.sections ?? const <HomeSection>[])
        section.id,
    ];
    final int place;
    if (ids.contains(holder.id)) {
      place = ids.indexOf(holder.id);
      ids.removeAt(place);
    } else {
      // Behind whatever is left of the sections that were before it.
      final before = {
        for (final section in holder.among.takeWhile(
          (section) => section.id != holder.id,
        ))
          section.id,
      };
      place = ids.lastIndexWhere(before.contains) + 1;
    }
    return [
          ...ids.skip(place),
          ...ids.take(place).toList().reversed,
        ].map(_firstControlIn).nonNulls.firstOrNull ??
        (nodeTakesFocus(_customizeNode) ? _customizeNode : null);
  }

  /// The first control of the section [id] in reading order, or null when it
  /// has none that can take focus, or has no height: a section can hide and
  /// keep its controls built. A heading that takes focus only when sent there,
  /// and is no Tab stop, isn't one.
  ///
  /// The height is the section's own, not [_drawn], which has yet to hear of
  /// this frame when a section leaves the list.
  FocusNode? _firstControlIn(String id) {
    final section = _nodeOf(id);
    if (!nodeIsBuilt(section)) return null;
    final box = section.context!.findRenderObject();
    if (box is! RenderBox || box.size.height == 0) return null;
    final controls = [
      for (final node in section.traversalDescendants)
        if (node is! FocusScopeNode && nodeTakesFocus(node)) node,
    ];
    return ReadingOrderTraversalPolicy.sort(controls).firstOrNull;
  }

  /// Says [message] above the content. A live region speaks only when its
  /// text changes, so the line is emptied for a frame first, and the same
  /// message twice is said twice. Focus moved during that frame doesn't stop
  /// it: nothing else says that the section went.
  void _say(String message) {
    final token = ++_statusToken;
    setState(() => _status = '');
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _statusToken) return;
      setState(() => _status = message);
    }, debugLabel: 'HomeScreen.say');
  }

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    final onCustomize = widget.onCustomize;
    final hasSections = sections != null && sections.isNotEmpty;
    // While the layout isn't known, the page is laid out as for sections,
    // so that the notice stays where it is when they arrive.
    final sectionMeasure = sections == null || hasSections;

    final Widget? content;
    if (sections == null) {
      content = null;
    } else if (hasSections) {
      content = _OrWhenBlank(
        fallback: const _WelcomeLine(),
        child: HomeSections(
          key: HomeScreen.sectionsKey,
          sections: sections,
          onDrawnChanged: _onDrawnChanged,
          onFocusInside: _onFocusInside,
          nodeOf: _nodeOf,
        ),
      );
    } else if (widget.everySectionHidden) {
      content = _EmptiedLine(onCustomize: onCustomize);
    } else {
      content = const _WelcomeLine();
    }

    return BgePage(
      width: sectionMeasure ? BgePageWidth.pane : BgePageWidth.form,
      centerVertically: !sectionMeasure,
      title: Text(ShellLocalizations.of(context).homeTitle),
      actions: [
        if (onCustomize != null)
          _CustomizeAction(focusNode: _customizeNode, onPressed: onCustomize),
        ?widget.headerAction,
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: sectionMeasure
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          ?widget.notice,
          // Outside what gives way to the welcome line, which goes by the
          // sections having no height.
          _StatusLine(
            _status,
            textAlign: sectionMeasure ? TextAlign.start : TextAlign.center,
          ),
          ?content,
        ],
      ),
    );
  }
}

/// Says what became of a section, above the page's content (#1505).
///
/// A live region, not an announcement (#191). It takes no room while it has
/// nothing to say.
class _StatusLine extends StatelessWidget {
  const _StatusLine(this.text, {required this.textAlign});

  final String text;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: text.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceLg),
            child: Text(
              text,
              key: HomeScreen.statusKey,
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: textAlign,
            ),
          ),
  );
}

/// The header's way to the Customize home page screen (#1369).
///
/// Named by its icon's label, with the tooltip kept out of the semantics
/// tree, so a screen reader reads the name once, as the bell beside it does.
class _CustomizeAction extends StatelessWidget {
  const _CustomizeAction({required this.focusNode, required this.onPressed});

  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = ShellLocalizations.of(context).homeCustomizeAction;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: IconButton(
        key: HomeScreen.customizeButtonKey,
        focusNode: focusNode,
        onPressed: onPressed,
        icon: Icon(Icons.dashboard_customize_outlined, semanticLabel: label),
      ),
    );
  }
}

/// What the page shows when the user has hidden every section (#1369): not
/// the welcome line, which is for a page with nothing to offer, but a way
/// back to the sections.
class _EmptiedLine extends StatelessWidget {
  const _EmptiedLine({required this.onCustomize});

  final VoidCallback? onCustomize;

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    final onCustomize = this.onCustomize;
    return BgeEmptyState(
      icon: Icons.visibility_off_outlined,
      title: l10n.homeEmptiedTitle,
      body: l10n.homeEmptiedBody,
      action: onCustomize == null
          ? null
          : FilledButton(
              key: HomeScreen.emptiedCustomizeKey,
              onPressed: onCustomize,
              child: Text(l10n.homeEmptiedAction),
            ),
    );
  }
}

/// What the page shows with no sections to show.
class _WelcomeLine extends StatelessWidget {
  const _WelcomeLine();

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.dashboard_customize_outlined,
          size: 48,
          color: theme.colorScheme.primary,
        ),
        const BgeGap.md(),
        BgeHeading(
          l10n.homeEmptyStateTitle,
          headingLevel: 2,
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const BgeGap.sm(),
        Text(
          l10n.homeEmptyStateBody,
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// `child`, or `fallback` in its place while `child` lays out with no height
/// (#1107): the home sections, or the welcome line when none of them draws.
///
/// A section's state lives in it whether it draws or not, so `child` stays
/// mounted, laid out, hit-tested and in the semantics tree throughout, and
/// `fallback` is laid out, painted, hit-tested, offered to screen readers and
/// onstage for finders only while it shows, as an `IndexedStack`'s other
/// children are. The choice is made at layout, in the same frame a section
/// starts or stops drawing.
///
/// **`fallback` is in text selection only while it shows (#1156).** A
/// selection container sorts its text into screen order by position, and
/// `fallback`'s text, mounted but not laid out while the sections draw, has
/// none: the sort threw `RenderBox was not laid out` on every Home with a
/// section that drew. So `fallback` registers its text with a gate rather
/// than with the selection container above, and the gate passes it on only
/// while `fallback` shows. Layout closes the gate in the same pass that
/// finds the sections have height, and opens it only once `fallback` is laid
/// out. Closing also clears any selection on `fallback`, just after the
/// frame, so none comes back with it. The gate's scope is there whether or
/// not a selection container is above, so `fallback`'s widget tree doesn't
/// change shape when one comes or goes, as `BgeSelectionPage` keeps a page's.
class _OrWhenBlank extends StatefulWidget {
  const _OrWhenBlank({required this.child, required this.fallback});

  /// What shows while it has height.
  final Widget child;

  /// What shows in [child]'s place while it has none.
  final Widget fallback;

  @override
  State<_OrWhenBlank> createState() => _OrWhenBlankState();
}

class _OrWhenBlankState extends State<_OrWhenBlank> {
  final _gate = _GatedRegistrar();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _gate.parent = SelectionContainer.maybeOf(context);
  }

  @override
  void dispose() {
    _gate.open = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _OrWhenBlankLayout(
    gate: _gate,
    fallback: SelectionRegistrarScope(
      registrar: _gate,
      child: widget.fallback,
    ),
    child: widget.child,
  );
}

/// Where [_OrWhenBlank]'s fallback registers its text: with [parent] while
/// [open], and nowhere otherwise (#1156).
///
/// Keeps every [Selectable] registered with it whether open or not, so that
/// opening, closing or a new [parent] moves them all at once.
class _GatedRegistrar implements SelectionRegistrar {
  final Set<Selectable> _selectables = {};

  /// The selection container above, if any.
  SelectionRegistrar? get parent => _parent;
  SelectionRegistrar? _parent;
  set parent(SelectionRegistrar? value) {
    if (identical(value, _parent)) return;
    if (_open) _pass(to: false);
    _parent = value;
    if (_open) _pass(to: true);
  }

  /// Whether the text registered here is passed on to [parent].
  bool get open => _open;
  bool _open = false;
  set open(bool value) {
    if (value == _open) return;
    _open = value;
    _pass(to: value);
  }

  /// Adds everything registered here to [parent], or removes it from there.
  void _pass({required bool to}) {
    final parent = _parent;
    if (parent == null) return;
    final selected = <Selectable>[];
    for (final selectable in _selectables) {
      if (to) {
        parent.add(selectable);
      } else {
        parent.remove(selectable);
        if (selectable.value.status != SelectionStatus.none) {
          selected.add(selectable);
        }
      }
    }
    if (selected.isNotEmpty) _clearAfterFrame(selected);
  }

  /// Clears the selection on [selected], which has just left [parent].
  ///
  /// [parent] clears only what it holds, so a selection kept here would show
  /// again, stale, when the fallback came back. Not at once: the gate closes
  /// during layout, where clearing a text's selection reads a size that
  /// only the text's parent may read then. After the frame, and before the
  /// fallback can next paint, for whatever is still registered here.
  void _clearAfterFrame(List<Selectable> selected) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      for (final selectable in selected) {
        if (_selectables.contains(selectable)) {
          selectable.dispatchSelectionEvent(const ClearSelectionEvent());
        }
      }
    }, debugLabel: '_GatedRegistrar.clear');
  }

  @override
  void add(Selectable selectable) {
    if (_selectables.add(selectable) && _open) _parent?.add(selectable);
  }

  @override
  void remove(Selectable selectable) {
    if (_selectables.remove(selectable) && _open) _parent?.remove(selectable);
  }
}

class _OrWhenBlankLayout extends MultiChildRenderObjectWidget {
  _OrWhenBlankLayout({
    required this.gate,
    required Widget fallback,
    required Widget child,
  }) : super(children: [child, fallback]);

  /// Opened while the fallback shows, and closed otherwise.
  final _GatedRegistrar gate;

  @override
  MultiChildRenderObjectElement createElement() => _OrWhenBlankElement(this);

  @override
  _RenderOrWhenBlank createRenderObject(BuildContext context) =>
      _RenderOrWhenBlank(gate);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOrWhenBlank renderObject,
  ) => renderObject.gate = gate;
}

class _OrWhenBlankElement extends MultiChildRenderObjectElement {
  _OrWhenBlankElement(_OrWhenBlankLayout super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    visitor(children.first);
    if ((renderObject as _RenderOrWhenBlank)._blank) visitor(children.last);
  }
}

class _OrWhenBlankParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderOrWhenBlank extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _OrWhenBlankParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _OrWhenBlankParentData> {
  _RenderOrWhenBlank(this.gate);

  /// What the fallback's text registers with: open while the fallback shows.
  _GatedRegistrar gate;

  RenderBox get _child => firstChild!;
  RenderBox get _fallback => lastChild!;

  /// Whether [_fallback] shows, as of the last layout.
  bool _blank = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _OrWhenBlankParentData) {
      child.parentData = _OrWhenBlankParentData();
    }
  }

  @override
  void performLayout() {
    var laidOut = ChildLayoutHelper.layoutChild(_child, constraints);
    final blank = laidOut.height == 0;
    if (blank) {
      laidOut = ChildLayoutHelper.layoutChild(_fallback, constraints);
      // Only now that the fallback's text has a position (#1156).
      gate.open = true;
    } else {
      gate.open = false;
    }
    if (blank != _blank) {
      _blank = blank;
      markNeedsSemanticsUpdate();
    }
    size = constraints.constrain(laidOut);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final dry = ChildLayoutHelper.dryLayoutChild(_child, constraints);
    return constraints.constrain(
      dry.height == 0
          ? ChildLayoutHelper.dryLayoutChild(_fallback, constraints)
          : dry,
    );
  }

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final dry = ChildLayoutHelper.dryLayoutChild(_child, constraints);
    return (dry.height == 0 ? _fallback : _child).getDryBaseline(
      constraints,
      baseline,
    );
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      (_blank ? _fallback : _child).getDistanceToActualBaseline(baseline);

  double _height(double Function(RenderBox box) height) {
    final child = height(_child);
    return child > 0 ? child : height(_fallback);
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _height((box) => box.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _height((box) => box.getMaxIntrinsicHeight(width));

  // Which of the two shows isn't known without a layout, so the widths are
  // the wider of the two's.
  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _child.getMinIntrinsicWidth(height),
    _fallback.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => math.max(
    _child.getMaxIntrinsicWidth(height),
    _fallback.getMaxIntrinsicWidth(height),
  );

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(_child, offset);
    if (_blank) context.paintChild(_fallback, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      (_blank && _fallback.hitTest(result, position: position)) ||
      _child.hitTest(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_child);
    if (_blank) visitor(_fallback);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty('blank', value: _blank, ifTrue: 'blank'));
  }
}
