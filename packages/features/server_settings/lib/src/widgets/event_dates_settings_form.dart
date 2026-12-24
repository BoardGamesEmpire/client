import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:server_settings/l10n/server_settings_localizations.dart';
import 'package:server_settings/src/whole_number.dart';
import 'package:server_settings/src/widgets/hour_count_field.dart';
import 'package:server_settings/src/widgets/settings_group_binding.dart';
import 'package:server_settings/src/widgets/settings_group_form.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The Event dates group of the server settings (#1309): how many hours a
/// live date lasts when no host ends it, and how many hours before the start
/// attendees can check themselves in.
///
/// A [SettingsGroupForm], which says how it takes new values from the server
/// and what a role that may not save sees. The patch [binding] gets is what
/// changed, against the settings the form last took: each setting only when it
/// changed.
class EventDatesSettingsForm extends StatelessWidget {
  const EventDatesSettingsForm({
    required this.binding,
    super.key,
  });

  static const Key autoEndFieldKey = Key('event_dates_settings_form.auto_end');
  static const Key selfCheckInFieldKey = Key(
    'event_dates_settings_form.self_check_in',
  );
  static const Key saveKey = Key('event_dates_settings_form.save');
  static const Key savedKey = Key('event_dates_settings_form.saved');
  static const Key failureKey = Key('event_dates_settings_form.failure');

  static const String _autoEnd = 'autoEnd';
  static const String _selfCheckIn = 'selfCheckIn';

  static const int _minAutoEnd =
      SystemSettingsRemoteDataSource.minLiveDateHours;
  static const int _maxAutoEnd =
      SystemSettingsRemoteDataSource.maxLiveDateHours;
  static const int _minSelfCheckIn =
      SystemSettingsRemoteDataSource.minSelfCheckInHours;
  static const int _maxSelfCheckIn =
      SystemSettingsRemoteDataSource.maxSelfCheckInHours;

  final SettingsGroupBinding binding;

  static FormGroup _buildForm(Map<String, Object?> values) => FormGroup({
    _autoEnd: FormControl<String>(
      value: values[_autoEnd] as String?,
      validators: [validHourCount(min: _minAutoEnd, max: _maxAutoEnd)],
    ),
    _selfCheckIn: FormControl<String>(
      value: values[_selfCheckIn] as String?,
      validators: [validHourCount(min: _minSelfCheckIn, max: _maxSelfCheckIn)],
    ),
  });

  static Map<String, Object?> _valuesOf(SystemSettings settings) => {
    _autoEnd: '${settings.liveDateAutoEndHours}',
    _selfCheckIn: '${settings.selfCheckInHoursBeforeStart}',
  };

  /// Asked only of a valid form, so both fields hold whole numbers.
  static SystemSettingsPatch _patchOf(SystemSettings base, FormGroup form) {
    final autoEnd = wholeNumber(form.control(_autoEnd).value)!;
    final selfCheckIn = wholeNumber(form.control(_selfCheckIn).value)!;
    return SystemSettingsPatch(
      liveDateAutoEndHours: autoEnd == base.liveDateAutoEndHours
          ? null
          : autoEnd,
      selfCheckInHoursBeforeStart:
          selfCheckIn == base.selfCheckInHoursBeforeStart ? null : selfCheckIn,
    );
  }

  static String _lastField(FormGroup _) => _selfCheckIn;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerSettingsLocalizations.of(context);

    return SettingsGroupForm(
      binding: binding,
      buildForm: _buildForm,
      valuesOf: _valuesOf,
      patchOf: _patchOf,
      lastField: _lastField,
      labels: SettingsGroupLabels(
        saveKey: saveKey,
        saveLabel: l10n.eventDatesSave,
        savingLabel: l10n.eventDatesSaving,
        savedKey: savedKey,
        savedMessage: l10n.eventDatesSaved,
        failureKey: failureKey,
        failureTitle: l10n.eventDatesNotSavedTitle,
      ),
      fields: _fields,
    );
  }

  Widget _fields(
    BuildContext context, {
    required bool readOnly,
    required VoidCallback submit,
  }) {
    final l10n = ServerSettingsLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HourCountField(
          fieldKey: autoEndFieldKey,
          formControlName: _autoEnd,
          label: l10n.eventDatesAutoEndLabel,
          helper: l10n.eventDatesAutoEndHelper(_minAutoEnd, _maxAutoEnd),
          min: _minAutoEnd,
          max: _maxAutoEnd,
          readOnly: readOnly,
          onSubmitted: binding.maySave ? submit : null,
        ),
        const BgeGap.md(),
        HourCountField(
          fieldKey: selfCheckInFieldKey,
          formControlName: _selfCheckIn,
          label: l10n.eventDatesSelfCheckInLabel,
          helper: l10n.eventDatesSelfCheckInHelper(
            _minSelfCheckIn,
            _maxSelfCheckIn,
          ),
          min: _minSelfCheckIn,
          max: _maxSelfCheckIn,
          readOnly: readOnly,
          onSubmitted: binding.maySave ? submit : null,
        ),
      ],
    );
  }
}
