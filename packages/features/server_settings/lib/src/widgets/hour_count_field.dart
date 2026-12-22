import 'package:flutter/material.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:server_settings/l10n/server_settings_localizations.dart';
import 'package:server_settings/src/whole_number.dart';
import 'package:ui/ui.dart';

/// The errors an [HourCountField]'s check sets (#1309).
abstract final class HourCountErrors {
  /// On a number of hours that isn't a whole number in the field's range.
  static const hours = 'hours';
}

/// The check for an [HourCountField] that takes [min] to [max] hours.
Validator<dynamic> validHourCount({required int min, required int max}) =>
    Validators.delegate(
      (control) => wholeNumberIn(control.value, min: min, max: max) == null
          ? <String, dynamic>{HourCountErrors.hours: true}
          : null,
    );

/// A text field for a number of hours from [min] to [max], checked by
/// [validHourCount]: the control it names holds the text typed.
class HourCountField extends StatelessWidget {
  const HourCountField({
    required this.fieldKey,
    required this.formControlName,
    required this.label,
    required this.helper,
    required this.min,
    required this.max,
    required this.readOnly,
    this.onSubmitted,
    super.key,
  });

  /// Enough for the longest helper here at 320dp and 2.0 text, which the
  /// theme's cap for a field's messages would cut.
  static const int _helperMaxLines = 40;

  /// The key of the text field.
  final Key fieldKey;
  final String formControlName;
  final String label;

  /// Under the field.
  final String helper;

  /// The range the error names, the one given to [validHourCount].
  final int min;
  final int max;
  final bool readOnly;

  /// Called on the keyboard's done action.
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerSettingsLocalizations.of(context);

    return BgeTextField(
      key: fieldKey,
      formControlName: formControlName,
      label: label,
      helper: helper,
      helperMaxLines: _helperMaxLines,
      keyboardType: TextInputType.number,
      autocorrect: false,
      enableSuggestions: false,
      readOnly: readOnly,
      textInputAction: TextInputAction.done,
      onSubmitted: onSubmitted,
      validationMessages: {
        HourCountErrors.hours: (_) => l10n.settingsHoursInvalid(min, max),
      },
    );
  }
}
