import 'package:flutter/material.dart';

import 'package:ui/src/buttons/bge_inert_button.dart';
import 'package:ui/src/focus/bge_focus_park.dart';
import 'package:ui/src/states/bge_spinner.dart';

/// A button that opens a menu of choices, and calls back with the one picked
/// (#837).
///
/// A menu rather than a `DropdownMenu`, whose single-line field cut its
/// choice short at 320dp and 2.0 text, or a `SegmentedButton`, whose segments
/// break their words at that size. The button's label wraps instead, and so
/// does a long choice in the menu.
///
/// Opening it from the keyboard puts focus in the menu, on the chosen choice,
/// so the arrows move within the menu, and Escape or a pick gives focus back
/// to the button. A menu needs both its button's node and an autofocused
/// item for that: without them the arrows skip the open menu for the page
/// behind it, and after a pointer pick focus is left on the page.
///
/// A menu that writes what is picked is unavailable while offline and held
/// while its write is out (#1267): see [enabled] and [inert]. A menu that is
/// open as either begins closes, as its choices can do nothing by then. Focus
/// that was in it goes back to the button, or, where that can't take it, to
/// the [BgeFocusPark] of a `BgeOnlineOnly` round the menu (#741).
class BgeChoiceMenu<T> extends StatefulWidget {
  /// A text button, named by [buttonLabel] given the chosen choice's label.
  /// [icon] leads the label; without one, an arrow that turns as the menu
  /// opens follows it.
  const BgeChoiceMenu({
    required this.choices,
    required this.chosen,
    required this.labelOf,
    required String Function(String chosenLabel) this.buttonLabel,
    required this.onChosen,
    this.icon,
    this.fillsWidth = false,
    this.buttonKey,
    this.itemKey,
    this.focusNode,
    this.enabled = true,
    this.inert,
    super.key,
  }) : tooltip = null;

  /// An icon button, named by [tooltip].
  const BgeChoiceMenu.icon({
    required this.choices,
    required this.chosen,
    required this.labelOf,
    required this.onChosen,
    required IconData this.icon,
    required String this.tooltip,
    this.buttonKey,
    this.itemKey,
    this.focusNode,
    this.enabled = true,
    this.inert,
    super.key,
  }) : buttonLabel = null,
       fillsWidth = false;

  /// The choices, in the order the menu lists them.
  final List<T> choices;

  /// The choice the list is under. It need not be among [choices]: opening
  /// then puts focus on the first.
  final T chosen;

  /// The words for a choice, in the menu and inside [buttonLabel].
  final String Function(T choice) labelOf;

  /// A text button's words, given the chosen choice's. Null on an icon
  /// button.
  final String Function(String chosenLabel)? buttonLabel;

  /// Called with a choice other than [chosen], when it is picked, and only
  /// while the menu is still mounted and usable: a menu item's press arrives
  /// after a frame, by when the screen may be gone, or the menu unavailable
  /// or held.
  final ValueChanged<T> onChosen;

  /// The icon on the button, or, on an icon button, its whole face.
  final IconData? icon;

  /// An icon button's name. Null on a text button.
  final String? tooltip;

  /// Whether the button and the menu are as wide as the pane they stand in.
  final bool fillsWidth;

  /// The key on the button that opens the menu.
  final Key? buttonKey;

  /// The key on a choice's item in the menu.
  final Key Function(T choice)? itemKey;

  /// The button's focus node, for a caller that hands focus to it. It is
  /// never disposed here. Without one the menu makes its own, and disposes it.
  final FocusNode? focusNode;

  /// Whether the button can be pressed: false for a reason no press of its own
  /// causes, such as being offline, where a `BgeOnlineOnly` round the menu
  /// says why and holds its focus (#49).
  final bool enabled;

  /// For a menu whose own pick starts work: true holds it, as a
  /// [BgeInertButton] is held, so the button keeps its focus, reads as not
  /// enabled and opens nothing (#607). A text button without an [icon] then
  /// shows a spinner where its arrow was; the caller's [buttonLabel] says what
  /// it is doing. Null for a menu that is never held.
  final bool? inert;

  @override
  State<BgeChoiceMenu<T>> createState() => _BgeChoiceMenuState<T>();
}

class _BgeChoiceMenuState<T> extends State<BgeChoiceMenu<T>> {
  FocusNode? _own;

  final MenuController _controller = MenuController();

  FocusNode get _node =>
      widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'BgeChoiceMenu'));

  bool get _usable => widget.enabled && !(widget.inert ?? false);

  @override
  void didUpdateWidget(BgeChoiceMenu<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Closing rebuilds the anchor, which cannot happen mid-build.
    if (!_usable && _controller.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.isOpen) _closeUnusable();
      });
    }
  }

  /// Closes a menu whose choices can do nothing any more. Closing alone would
  /// drop focus that was in it: the button it returns to may be disabled.
  void _closeUnusable() {
    final focused = FocusManager.instance.primaryFocus;
    // The menu's items are under this state, though not under the button.
    final inMenu =
        focused != _node &&
        focused?.context?.findAncestorStateOfType<_BgeChoiceMenuState<T>>() ==
            this;
    _controller.close();
    if (inMenu) BgeFocusPark.orParked(_node)?.requestFocus();
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.fillsWidth) return _menu(null);
    return LayoutBuilder(
      builder: (context, constraints) => _menu(constraints.maxWidth),
    );
  }

  Widget _menu(double? width) {
    final chosen = widget.chosen;
    // Opening puts focus on the choice made, or, when it isn't offered, on
    // the first, so the arrows always start inside the menu. Asked as
    // whether it is offered, and not by a null for "not found": null can be
    // a choice.
    final offered = widget.choices.contains(chosen);
    final itemKey = widget.itemKey;

    return MenuAnchor(
      controller: _controller,
      // The button's own node, as `BgeDropdownField` passes its field's
      // (#475): the menu gives focus back to it on Escape or a pick.
      childFocusNode: _node,
      // Within the screen, or as wide as the button that opens it. Left
      // unconstrained, the menu takes its widest entry's width and clips past
      // the edge.
      crossAxisUnconstrained: false,
      style: width == null
          ? null
          : MenuStyle(
              minimumSize: WidgetStatePropertyAll(Size(width, 0)),
              maximumSize: WidgetStatePropertyAll(Size(width, double.infinity)),
            ),
      menuChildren: [
        for (final (index, choice) in widget.choices.indexed)
          MenuItemButton(
            key: itemKey?.call(choice),
            // An empty icon on the others keeps their labels in line.
            leadingIcon: Icon(choice == chosen ? Icons.check : null),
            overflowAxis: Axis.vertical,
            autofocus: offered ? choice == chosen : index == 0,
            // The chosen one only closes the menu: asking for it again would
            // read a list over, losing the pages shown. The press arrives
            // after a frame, by when the menu may be gone.
            onPressed: () {
              if (!mounted || !_usable || choice == widget.chosen) return;
              widget.onChosen(choice);
            },
            // The check is only drawn, so the label says it is chosen.
            // Inside the item, where it merges into the item's own node;
            // around it, it would stand as a node of its own.
            child: Semantics(
              selected: choice == chosen,
              child: Text(widget.labelOf(choice)),
            ),
          ),
      ],
      // Wrapped as Flutter's own SubmenuButton is, so assistive tech hears
      // whether the menu is open.
      builder: (context, controller, _) => MergeSemantics(
        child: Semantics(
          expanded: controller.isOpen,
          child: _face(controller),
        ),
      ),
    );
  }

  Widget _face(MenuController controller) {
    final press = widget.enabled
        ? () => controller.isOpen ? controller.close() : controller.open()
        : null;
    final inert = widget.inert;
    if (inert == null) return _button(controller, _node, press);

    return BgeInertButton(
      inert: inert,
      label: widget.tooltip ?? _label,
      expanded: controller.isOpen,
      focusNode: _node,
      onPressed: press,
      builder: (context, focusNode, onPressed) =>
          _button(controller, focusNode, onPressed),
    );
  }

  String get _label => widget.buttonLabel!(widget.labelOf(widget.chosen));

  Widget _button(
    MenuController controller,
    FocusNode focusNode,
    VoidCallback? onPressed,
  ) {
    final held = widget.inert ?? false;
    final style = held ? BgeInertButton.heldStyle(context, muted: false) : null;

    final tooltip = widget.tooltip;
    final icon = widget.icon;
    if (tooltip != null) {
      return IconButton(
        key: widget.buttonKey,
        focusNode: focusNode,
        style: style,
        tooltip: tooltip,
        icon: Icon(icon),
        onPressed: onPressed,
      );
    }

    final label = Text(_label);
    if (icon != null) {
      return OutlinedButton.icon(
        key: widget.buttonKey,
        focusNode: focusNode,
        style: style,
        onPressed: onPressed,
        icon: Icon(icon),
        // The button holds its content at its least width, and the label is
        // what takes the rest when it fills the pane.
        label: widget.fillsWidth
            ? Align(alignment: AlignmentDirectional.centerStart, child: label)
            : label,
      );
    }

    final trailing = held
        ? const BgeSpinner.icon()
        : Icon(
            controller.isOpen ? Icons.arrow_drop_up : Icons.arrow_drop_down,
          );
    return OutlinedButton(
      key: widget.buttonKey,
      focusNode: focusNode,
      style: style,
      onPressed: onPressed,
      child: widget.fillsWidth
          ? Row(
              children: [
                Expanded(child: label),
                trailing,
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: label),
                trailing,
              ],
            ),
    );
  }
}
