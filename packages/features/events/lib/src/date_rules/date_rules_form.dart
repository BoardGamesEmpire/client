import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/edit_date_rules_state.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:events/src/create/event_create_parts.dart';
import 'package:events/src/create/event_policy_labels.dart';
import 'package:events/src/create/event_rules_section.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:events/src/screens/edit_date_rules_screen.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The form of a date's own rules (#1010): how games get added for the
/// date, and while they are voted on, how a vote is decided and how long it
/// stays open.
///
/// It owns its [FormGroup], built by [buildDateRulesForm] from [original].
/// A valid submit hands [onSubmit] what the form holds ([dateRulesOf]). An
/// invalid one is refused: every error shows, and the first takes the focus.
///
/// [original] and [eventRules] are read once, in `initState`. A later read of
/// the event never replaces what was typed.
///
/// ## What each menu offers
///
/// Its first entry is the event's value, named with it (*Event's (Attendees
/// vote)*), and choosing it leaves the rule to the event: it is sent as a
/// clear. The event's value is [eventRules], the event's own or, where the
/// event stores none, the server's default ([effectiveGamePolicy]). The
/// window is empty for the event's, and says the event's value under it.
///
/// ## What shows
///
/// - **The voting settings** show while the date's games are voted on: the
///   date's own mode, or the event's where it has none, is
///   [GameAdditionMode.requiresVote]. So a date can vote under an event
///   that doesn't, and one that sets a mode of its own to not vote hides
///   the settings the event's vote would have shown. A setting that goes
///   is put back as the page opened with it, so it is neither sent nor
///   checked ([showDateRulesVoting]).
/// - **A number** shows while its own type is the date's, and takes one.
///   Under the event's type it is hidden, and sent with its type's clear, so
///   a date can't leave a number under a type that takes none. But a date
///   that already holds a number under the event's type shows it, so it can
///   be changed, or emptied to take the event's.
///   A date that sets a type but takes the event's number opens with it
///   empty, and says the event's under it; left empty, it stays the
///   event's.
///
/// ## While a save is on its way
///
/// [state] is what became of the last submit. While a submit is [checking],
/// while a save is on its way, and once one is saved and the page is about
/// to close, every field is
/// read-only: nothing takes an edit, but no control is disabled, as on the
/// event's edit form. Save is a direct write (#49): offline it is disabled,
/// and says why.
class DateRulesForm extends StatefulWidget {
  const DateRulesForm({
    required this.original,
    required this.eventRules,
    required this.state,
    required this.onSubmit,
    required this.onEdited,
    this.checking = false,
    super.key,
  });

  /// The rules the date sets for itself, as the page opened with them, or
  /// null for a date that sets none. Read once.
  final EventOccurrencePolicy? original;

  /// What the event holds for each rule the form offers. Read once.
  final EffectiveGamePolicy eventRules;

  /// What became of the last submit. A failure shows directly above Save.
  final EditDateRulesState state;

  /// Whether a submit is still being checked before it is sent: the form is
  /// as busy then as while it is saved, so what it sends is what it shows.
  final bool checking;

  /// Takes what a valid form holds.
  final void Function(DateRulesDraft draft) onSubmit;

  /// Called on every change to the form's values, so the caller can take
  /// down a failure, which is about the values as they were sent.
  final VoidCallback onEdited;

  @override
  State<DateRulesForm> createState() => _DateRulesFormState();
}

class _DateRulesFormState extends State<DateRulesForm> {
  late final FormGroup _form;
  StreamSubscription<Object?>? _editSubscription;
  StreamSubscription<Object?>? _modeSubscription;

  /// Whether the voting settings show, as of the last change of the mode.
  late bool _voting;

  /// Whether a save is on its way, or done with the page about to close.
  bool get _busy =>
      widget.checking ||
      switch (widget.state) {
        EditDateRulesSaving() || EditDateRulesSaved() => true,
        EditDateRulesEditing() || EditDateRulesFailed() => false,
      };

  FormControl<GameAdditionMode?> get _mode =>
      _form.control(DateRulesControls.gameAdditionMode)
          as FormControl<GameAdditionMode?>;

  /// Whether the date's games are voted on: its mode, else the event's.
  bool _votes() =>
      _effectiveMode(_mode.value, widget.eventRules) ==
      GameAdditionMode.requiresVote;

  @override
  void initState() {
    super.initState();
    _form = buildDateRulesForm(widget.original, event: widget.eventRules);
    _voting = _votes();
    showDateRulesVoting(_form, widget.original, voting: _voting);
    // A failure is about the form as it was sent, so any change takes it
    // down. The bloc drops the event unless one is showing.
    _editSubscription = _form.valueChanges.listen((_) {
      if (mounted) widget.onEdited();
    });
    _modeSubscription = _mode.valueChanges.listen((_) => _followMode());
  }

  /// Shows or hides the voting settings as the date's mode now stands.
  void _followMode() {
    final voting = _votes();
    if (voting == _voting || !mounted) return;
    _voting = voting;
    showDateRulesVoting(_form, widget.original, voting: voting);
  }

  @override
  void dispose() {
    unawaited(_editSubscription?.cancel());
    unawaited(_modeSubscription?.cancel());
    _form.dispose();
    super.dispose();
  }

  void _submit() {
    // Saving is a direct write (#49). Returning before the validity check
    // keeps an offline press from marking the form touched, which would
    // show errors the user has not caused.
    if (_busy || BgeConnectivityScope.offlineOf(context)) return;
    if (!_form.valid) {
      _form.rejectSubmit();
      return;
    }
    widget.onSubmit(dateRulesOf(_form));
  }

  /// The outcome of the last submit, while it shows.
  ///
  /// Titled (#211): each message gives only why, such as no connection, and
  /// never says what wasn't saved. The title says that. A save of a date
  /// that is gone shows nothing here, as the page leaves.
  BgeFormFailure? _failure(EventsLocalizations l10n) => switch (widget.state) {
    EditDateRulesFailed(failure: EditDateRulesFailure.gone) => null,
    final EditDateRulesFailed failed => BgeFormFailure(
      key: EditDateRulesScreen.failureKey,
      title: editDateRulesFailureTitle(l10n, failed),
      message: _failureMessage(l10n, failed.failure),
    ),
    EditDateRulesEditing() ||
    EditDateRulesSaving() ||
    EditDateRulesSaved() => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final busy = _busy;
    final event = widget.eventRules;

    return ReactiveForm(
      formGroup: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.eventDateRulesIntro, style: eventCreateQuiet(theme)),
          const BgeGap.lg(),
          BgeDropdownField<GameAdditionMode?>(
            key: EditDateRulesScreen.gameAdditionKey,
            formControlName: DateRulesControls.gameAdditionMode,
            label: l10n.eventCreateGameAddition,
            readOnly: busy,
            items: _items(
              l10n,
              GameAdditionMode.values,
              (mode) => gameAdditionLabel(l10n, mode),
              event.gameAdditionMode,
            ),
          ),
          ReactiveValueListenableBuilder<GameAdditionMode?>(
            formControlName: DateRulesControls.gameAdditionMode,
            builder: (context, mode, _) =>
                _effectiveMode(mode.value, event) ==
                    GameAdditionMode.requiresVote
                ? _Voting(
                    form: _form,
                    original: widget.original,
                    eventRules: event,
                    readOnly: busy,
                  )
                : const SizedBox.shrink(),
          ),
          const BgeGap.lg(),
          BgeFormActions(
            failure: _failure(l10n),
            // Its reason shows under it only while offline.
            action: BgeOnlineOnly(
              enabled: !busy,
              child: BgeSubmitButton(
                key: EditDateRulesScreen.saveKey,
                label: l10n.eventEditSave,
                progressLabel: l10n.eventEditSaving,
                submitting: busy,
                onPressed: BgeConnectivityScope.offlineOf(context)
                    ? null
                    : _submit,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The voting settings of a date whose games are voted on: the threshold,
/// the quorum, and how long voting stays open, each the date's own or the
/// event's.
class _Voting extends StatelessWidget {
  const _Voting({
    required this.form,
    required this.original,
    required this.eventRules,
    required this.readOnly,
  });

  final FormGroup form;

  /// The date's own rules as the page opened with them, by which a number
  /// left empty is the event's.
  final EventOccurrencePolicy? original;
  final EffectiveGamePolicy eventRules;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final hours = eventRules.votingWindowHours;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const BgeGap.md(),
        BgeDropdownField<VoteThresholdType?>(
          key: EditDateRulesScreen.thresholdKey,
          formControlName: DateRulesControls.voteThresholdType,
          label: l10n.eventCreateThreshold,
          readOnly: readOnly,
          items: _items(
            l10n,
            VoteThresholdType.values,
            (type) => voteThresholdLabel(l10n, type),
            eventRules.voteThresholdType,
          ),
        ),
        ReactiveValueListenableBuilder<VoteThresholdType?>(
          formControlName: DateRulesControls.voteThresholdType,
          builder: (context, control, _) => switch (_numberShown(
            control.value,
            thresholdNumberOf,
            stray: thresholdNumberStray(original),
            eventType: eventRules.voteThresholdType,
          )) {
            final number? => EventRulesNumberField(
              key: EditDateRulesScreen.thresholdValueKey,
              controlName: DateRulesControls.voteThresholdValue,
              label: number.percent
                  ? l10n.eventCreateThresholdPercent
                  : l10n.eventCreateThresholdCount,
              helper:
                  thresholdNumberInherited(original, control.value) ||
                      (control.value == null &&
                          thresholdNumberOf(eventRules.voteThresholdType) !=
                              null)
                  ? _eventNumber(l10n, eventRules.voteThresholdValue)
                  : null,
              helperAsHint: true,
              readOnly: readOnly,
            ),
            // The event's type, or one that takes no number.
            null => const SizedBox.shrink(),
          },
        ),
        const BgeGap.md(),
        BgeDropdownField<VoteQuorumType?>(
          key: EditDateRulesScreen.quorumKey,
          formControlName: DateRulesControls.voteQuorumType,
          label: l10n.eventCreateQuorum,
          readOnly: readOnly,
          items: _items(
            l10n,
            VoteQuorumType.values,
            (type) => voteQuorumLabel(l10n, type),
            eventRules.voteQuorumType,
          ),
        ),
        ReactiveValueListenableBuilder<VoteQuorumType?>(
          formControlName: DateRulesControls.voteQuorumType,
          builder: (context, control, _) => switch (_numberShown(
            control.value,
            quorumNumberOf,
            stray: quorumNumberStray(original),
            eventType: eventRules.voteQuorumType,
          )) {
            final number? => EventRulesNumberField(
              key: EditDateRulesScreen.quorumValueKey,
              controlName: DateRulesControls.voteQuorumValue,
              label: number.percent
                  ? l10n.eventCreateQuorumPercent
                  : l10n.eventCreateQuorumCount,
              helper:
                  quorumNumberInherited(original, control.value) ||
                      (control.value == null &&
                          quorumNumberOf(eventRules.voteQuorumType) != null)
                  ? _eventNumber(l10n, eventRules.voteQuorumValue)
                  : null,
              helperAsHint: true,
              readOnly: readOnly,
            ),
            null => const SizedBox.shrink(),
          },
        ),
        EventRulesNumberField(
          key: EditDateRulesScreen.windowKey,
          controlName: DateRulesControls.votingWindowHours,
          label: l10n.eventCreateWindow,
          // Empty is the event's, so what that is stays in view.
          helper: hours == null
              ? l10n.eventDateRulesWindowNone
              : l10n.eventDateRulesWindowHint(hours),
          // The empty field means the event's value, so it is heard.
          helperAsHint: true,
          readOnly: readOnly,
        ),
      ],
    );
  }
}

/// The date's mode, else the event's, which is also what stands in for one
/// this app doesn't know.
GameAdditionMode _effectiveMode(
  GameAdditionMode? mode,
  EffectiveGamePolicy event,
) => mode == null || mode == GameAdditionMode.unknown
    ? event.gameAdditionMode
    : mode;

/// The number field to show for [type], or null for none. A [stray] number,
/// held under the event's type, shows as [eventType] would label it, or as a
/// count where that type takes none.
({bool percent})? _numberShown<T>(
  T? type,
  ({WholeNumberRange range, int start, bool percent})? Function(T? type)
  numberOf, {
  required bool stray,
  required T eventType,
}) {
  if (type == null) {
    return stray ? (percent: numberOf(eventType)?.percent ?? false) : null;
  }
  final number = numberOf(type);
  return number == null ? null : (percent: number.percent);
}

/// What an empty number field takes: the event's [number], or null where
/// the event has none to say.
String? _eventNumber(EventsLocalizations l10n, int? number) =>
    number == null ? null : l10n.eventDateRulesNumberHint(number);

/// The menu's items: the event's value first, which is null and named with
/// what [eventValue] is, then each of [values] that [labelOf] names.
List<BgeDropdownItem<T?>> _items<T extends Enum>(
  EventsLocalizations l10n,
  Iterable<T> values,
  String? Function(T value) labelOf,
  T eventValue,
) {
  final named = labelOf(eventValue);
  return [
    BgeDropdownItem<T?>(
      value: null,
      label: named == null
          ? l10n.eventDateRulesEvents
          : l10n.eventDateRulesEventsValue(named),
    ),
    for (final value in values)
      if (labelOf(value) case final label?)
        BgeDropdownItem<T?>(value: value, label: label),
  ];
}

/// The heading of [failed]: that the rules weren't saved, or, where the
/// server may hold them all the same, that they may not have been. The
/// form's banner shows it above Save, and the page says it alone of a save
/// that failed once the user had left (#464).
String editDateRulesFailureTitle(
  EventsLocalizations l10n,
  EditDateRulesFailed failed,
) => failed.unsettled
    ? l10n.eventDateRulesUnsettledTitle
    : l10n.eventDateRulesFailedTitle;

/// What a failed save's banner says under its title: only why.
String _failureMessage(
  EventsLocalizations l10n,
  EditDateRulesFailure failure,
) => switch (failure) {
  EditDateRulesFailure.offline => l10n.eventEditOffline,
  EditDateRulesFailure.refused => l10n.eventDateRulesRefused,
  EditDateRulesFailure.invalid => l10n.eventDateRulesInvalid,
  EditDateRulesFailure.overScope => l10n.eventDateRulesOverScope,
  EditDateRulesFailure.unknownReference => l10n.eventDateRulesUnknownReference,
  EditDateRulesFailure.unexpected => l10n.eventEditError,
  // Never shown: a save of a date that is gone leaves the page.
  EditDateRulesFailure.gone => l10n.eventEditError,
};
