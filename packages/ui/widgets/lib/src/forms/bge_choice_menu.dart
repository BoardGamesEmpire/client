import 'package:flutter/material.dart';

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
  /// while the menu is still mounted: a menu item's press arrives after a
  /// frame, by when the screen may be gone.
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

  @override
  State<BgeChoiceMenu<T>> createState() => _BgeChoiceMenuState<T>();
}

class _BgeChoiceMenuState<T> extends State<BgeChoiceMenu<T>> {
  FocusNode? _own;

  FocusNode get _button =>
      widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'BgeChoiceMenu'));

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
      // The button's own node, as `BgeDropdownField` passes its field's
      // (#475): the menu gives focus back to it on Escape or a pick.
      childFocusNode: _button,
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
              if (!mounted || choice == widget.chosen) return;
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
    void toggle() => controller.isOpen ? controller.close() : controller.open();

    final tooltip = widget.tooltip;
    final icon = widget.icon;
    if (tooltip != null) {
      return IconButton(
        key: widget.buttonKey,
        focusNode: _button,
        tooltip: tooltip,
        icon: Icon(icon),
        onPressed: toggle,
      );
    }

    final label = Text(
      widget.buttonLabel!(widget.labelOf(widget.chosen)),
    );
    if (icon != null) {
      return OutlinedButton.icon(
        key: widget.buttonKey,
        focusNode: _button,
        onPressed: toggle,
        icon: Icon(icon),
        // The button holds its content at its least width, and the label is
        // what takes the rest when it fills the pane.
        label: widget.fillsWidth
            ? Align(alignment: AlignmentDirectional.centerStart, child: label)
            : label,
      );
    }

    final arrow = Icon(
      controller.isOpen ? Icons.arrow_drop_up : Icons.arrow_drop_down,
    );
    return OutlinedButton(
      key: widget.buttonKey,
      focusNode: _button,
      onPressed: toggle,
      child: widget.fillsWidth
          ? Row(
              children: [
                Expanded(child: label),
                arrow,
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: label),
                arrow,
              ],
            ),
    );
  }
}
