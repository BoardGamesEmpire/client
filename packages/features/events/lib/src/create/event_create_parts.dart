import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';

// The pieces the create form's sections share (#499), so each is built, and
// its reasons given, once.

/// A note's style on the create form: body text in the theme's quieter
/// color, so it reads as said about the fields rather than as one of them.
TextStyle? eventCreateQuiet(ThemeData theme) => theme.textTheme.bodyMedium
    ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

/// What the form calls [user]: their name, or that there is none to show,
/// as for one queued without it (#590).
String inviteeLabel(EventsLocalizations l10n, UserSummary user) =>
    user.label.trim().isEmpty ? l10n.eventCreateInviteeUnnamed : user.label;

/// One of the create form's menus, bound to [formControlName] or to
/// [formControl], with [label] on its field. [hint] shows while it holds
/// nothing, as a default the server applies to a choice left untouched.
///
/// Its field takes the form's width and wraps a long choice whole. At 320dp
/// and 2.0 text, a menu sized to its longest choice overflowed, and a dense
/// one cut "Anyone attending adds them" to "Anyone" (measured).
class EventCreateMenu<T> extends StatelessWidget {
  const EventCreateMenu({
    required this.label,
    required this.items,
    required this.readOnly,
    this.formControlName,
    this.formControl,
    this.hint,
    this.onPicked,
    this.validationMessages = const {},
    super.key,
  });

  final String label;
  final List<BgeDropdownItem<T>> items;

  /// Whether nothing here takes an edit: the menu doesn't open.
  final bool readOnly;

  final String? formControlName;
  final FormControl<T>? formControl;
  final String? hint;

  /// See [BgeDropdownField.onPicked].
  final ValueChanged<T>? onPicked;

  /// The error text for each validation error key.
  final Map<String, String Function(Object)> validationMessages;

  @override
  Widget build(BuildContext context) => BgeDropdownField<T>(
    formControlName: formControlName,
    formControl: formControl,
    readOnly: readOnly,
    label: label,
    hint: hint,
    onPicked: onPicked,
    items: items,
    validationMessages: validationMessages,
  );
}

/// A menu item for each of [values] that [labelOf] names, in their order.
/// `unknown` has no label, so it is never offered.
List<BgeDropdownItem<T>> eventCreateMenuItems<T>(
  Iterable<T> values,
  String? Function(T value) labelOf,
) => [
  for (final value in values)
    if (labelOf(value) case final label?)
      BgeDropdownItem(value: value, label: label),
];
