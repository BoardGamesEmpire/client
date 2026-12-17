/// The controls of a date's own rules (#1010), and the update they make.
///
/// A date's game-addition and voting rules lie over its event's: each is the
/// date's own value, or null for the event's. The page that edits them
/// builds its form here, reads it as a [DateRulesDraft], and diffs it
/// against the date's stored rules for the one request it sends.
library;

import 'package:events/src/create/event_create_controls.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// The names of the date rules form's controls (#1010).
abstract final class DateRulesControls {
  static const gameAdditionMode = 'gameAdditionMode';
  static const voteThresholdType = 'voteThresholdType';
  static const voteThresholdValue = 'voteThresholdValue';
  static const voteQuorumType = 'voteQuorumType';
  static const voteQuorumValue = 'voteQuorumValue';
  static const votingWindowHours = 'votingWindowHours';

  /// The controls that matter only while the date's games are voted on: the
  /// ones [showDateRulesVoting] follows.
  static const List<String> voting = [
    voteThresholdType,
    voteThresholdValue,
    voteQuorumType,
    voteQuorumValue,
    votingWindowHours,
  ];
}

/// The rules a date can set for itself, as a person reads them (#1010): a
/// type and its number count as one.
enum DateRule { gameAdditionMode, voteThreshold, voteQuorum, votingWindow }

/// A field of the update, which a failed save remembers to send again.
enum DateRuleField {
  gameAdditionMode,
  voteThresholdType,
  voteThresholdValue,
  voteQuorumType,
  voteQuorumValue,
  votingWindowHours,
}

/// What the date rules form holds, as [dateRulesOf] reads it: each rule is
/// the date's own, or null for the event's.
typedef DateRulesDraft = ({
  GameAdditionMode? gameAdditionMode,
  VoteThresholdType? voteThresholdType,
  int? voteThresholdValue,
  VoteQuorumType? voteQuorumType,
  int? voteQuorumValue,
  int? votingWindowHours,
});

/// The form of [date]'s own rules, filled in with what it sets: a menu is
/// null for the event's value, and a number is empty for it.
///
/// [date] is null for a date whose rules weren't read, which is all the
/// event's. A mode or type this app doesn't know is kept in its control as
/// `unknown`, which no menu item matches, so the field shows none. The draft
/// then says "untouched" apart from "the event's" (null), and
/// [dateRulesUpdateOf] leaves that rule, and its number, alone.
///
/// A date may hold a number under the event's type ([thresholdNumberStray],
/// [quorumNumberStray]). It is shown so it can be changed or emptied, and is
/// checked against the range of the event's type, by [event], only once it
/// is changed: one that no longer fits mustn't block a save of something else.
///
/// - Choosing a type that takes a number starts the number at that type's
///   default, as the event's own form does, and choosing one that takes none
///   empties it.
/// - A number is a whole number in its type's range, checked only while its
///   own type takes one. It may be empty while the date keeps the type it
///   opened with and sets no number of its own, which takes the event's
///   ([thresholdNumberInherited], [quorumNumberInherited]). The window may be
///   empty, for the event's.
FormGroup buildDateRulesForm(
  EventOccurrencePolicy? date, {
  EffectiveGamePolicy? event,
}) {
  final thresholdType = ChoiceControl<VoteThresholdType?>(
    value: date?.voteThresholdType,
  );
  final quorumType = ChoiceControl<VoteQuorumType?>(
    value: date?.voteQuorumType,
  );
  final thresholdValue = FormControl<String>(
    value: _text(date?.voteThresholdValue),
    validators: [
      Validators.delegate(
        (control) => thresholdType.value == null
            ? _checkStray(
                control,
                opened: date?.voteThresholdValue,
                range: event == null
                    ? null
                    : thresholdNumberOf(event.voteThresholdType)?.range,
              )
            : checkWholeNumber(
                control,
                thresholdNumberOf(thresholdType.value)?.range,
                optional: thresholdNumberInherited(date, thresholdType.value),
              ),
      ),
    ],
  );
  final quorumValue = FormControl<String>(
    value: _text(date?.voteQuorumValue),
    validators: [
      Validators.delegate(
        (control) => quorumType.value == null
            ? _checkStray(
                control,
                opened: date?.voteQuorumValue,
                range: event == null
                    ? null
                    : quorumNumberOf(event.voteQuorumType)?.range,
              )
            : checkWholeNumber(
                control,
                quorumNumberOf(quorumType.value)?.range,
                optional: quorumNumberInherited(date, quorumType.value),
              ),
      ),
    ],
  );

  thresholdType.onChange = () => startOver(
    thresholdValue,
    thresholdNumberOf(thresholdType.value)?.start,
  );
  quorumType.onChange = () =>
      startOver(quorumValue, quorumNumberOf(quorumType.value)?.start);

  return FormGroup({
    DateRulesControls.gameAdditionMode: FormControl<GameAdditionMode?>(
      value: date?.gameAdditionMode,
    ),
    DateRulesControls.voteThresholdType: thresholdType,
    DateRulesControls.voteThresholdValue: thresholdValue,
    DateRulesControls.voteQuorumType: quorumType,
    DateRulesControls.voteQuorumValue: quorumValue,
    DateRulesControls.votingWindowHours: FormControl<String>(
      value: _text(date?.votingWindowHours),
      validators: [
        Validators.delegate(
          (control) => checkWholeNumber(control, windowRange, optional: true),
        ),
      ],
    ),
  });
}

/// The check of a number under the event's type: empty, or as it [opened],
/// passes. A changed one is a whole number in [range], the event's type's, or
/// from 1 where that type takes none.
Map<String, dynamic>? _checkStray(
  AbstractControl<dynamic> control, {
  required int? opened,
  required WholeNumberRange? range,
}) => control.value == _text(opened)
    ? null
    : checkWholeNumber(
        control,
        range ?? (min: 1, max: null),
        optional: true,
      );

/// Whether [date] holds a threshold number with no threshold type of its own.
bool thresholdNumberStray(EventOccurrencePolicy? date) =>
    date != null &&
    date.voteThresholdType == null &&
    date.voteThresholdValue != null;

/// [thresholdNumberStray] for [date]'s quorum.
bool quorumNumberStray(EventOccurrencePolicy? date) =>
    date != null && date.voteQuorumType == null && date.voteQuorumValue != null;

/// Whether [date]'s threshold number, under threshold type [type], is the
/// event's: [type] is the type the date set for itself as the form opened,
/// with no number of its own. The server lays the event's number under it
/// (#1010), so the field may stay empty, and an empty one sends nothing.
bool thresholdNumberInherited(
  EventOccurrencePolicy? date,
  VoteThresholdType? type,
) =>
    type != null &&
    type == date?.voteThresholdType &&
    date?.voteThresholdValue == null;

/// [thresholdNumberInherited] for [date]'s quorum under [type].
bool quorumNumberInherited(EventOccurrencePolicy? date, VoteQuorumType? type) =>
    type != null &&
    type == date?.voteQuorumType &&
    date?.voteQuorumValue == null;

/// Shows or hides the voting controls of [form], as [date]'s games are voted
/// on or not (#1010): [voting] is whether the effective mode is
/// [GameAdditionMode.requiresVote], which the page judges, since it holds
/// the event's rules.
///
/// Hiding them takes them out of the form's validity, and puts back each
/// value the host typed or picked as it opened with [date], so a number typed
/// under a vote the date then left is neither sent nor a bad number that
/// blocks a save, with nothing on the page to say why.
///
/// What the host cleared stays cleared. A type set to the event's (null), the
/// number emptied under it, and a window emptied, are the host's choice
/// to take the event's value, which hiding the controls doesn't undo: they
/// would otherwise stay on the date, hidden and listed on its row. A type
/// this app doesn't know that the host left alone is put back, since only
/// choosing the event's takes it off the date.
void showDateRulesVoting(
  FormGroup form,
  EventOccurrencePolicy? date, {
  required bool voting,
}) {
  // Read before anything is put back: putting a type back to the event's
  // empties its number, which is no clear of the host's.
  final cleared = voting
      ? const <String>{}
      : {
          for (final name in DateRulesControls.voting)
            if (_clearedByHost(form, name)) name,
        };
  for (final name in DateRulesControls.voting) {
    final control = form.control(name);
    if (voting) {
      if (control.disabled) control.markAsEnabled();
      continue;
    }
    if (!cleared.contains(name)) {
      // The value before the control is disabled, so the type's follower
      // doesn't start its number over a second time.
      final opened = _openedValue(date, name);
      if (control.value != opened) control.value = opened;
    }
    control.markAsDisabled();
  }
}

/// Whether control [name] of [form] holds the event's value because the host
/// chose it, which hiding the voting controls keeps: a type at null, the
/// number of a type at null, and a window left empty.
bool _clearedByHost(FormGroup form, String name) {
  final value = form.control(name).value;
  return switch (name) {
    DateRulesControls.voteThresholdType ||
    DateRulesControls.voteQuorumType => value == null,
    DateRulesControls.voteThresholdValue =>
      form.control(DateRulesControls.voteThresholdType).value == null &&
          _isEmpty(value),
    DateRulesControls.voteQuorumValue =>
      form.control(DateRulesControls.voteQuorumType).value == null &&
          _isEmpty(value),
    DateRulesControls.votingWindowHours => _isEmpty(value),
    _ => false,
  };
}

/// Whether a number field holding [value] is empty.
bool _isEmpty(Object? value) =>
    value == null || (value as String).trim().isEmpty;

/// What control [name] holds when the form opens over [date], as
/// [buildDateRulesForm] fills it in.
Object? _openedValue(EventOccurrencePolicy? date, String name) =>
    switch (name) {
      DateRulesControls.gameAdditionMode => date?.gameAdditionMode,
      DateRulesControls.voteThresholdType => date?.voteThresholdType,
      DateRulesControls.voteThresholdValue => _text(date?.voteThresholdValue),
      DateRulesControls.voteQuorumType => date?.voteQuorumType,
      DateRulesControls.voteQuorumValue => _text(date?.voteQuorumValue),
      DateRulesControls.votingWindowHours => _text(date?.votingWindowHours),
      _ => throw ArgumentError.value(name, 'name', 'is no date rules control'),
    };

/// What [form] holds: each rule as the date's own, or null for the event's.
///
/// Read it from a valid form. A number is read only while its type takes one,
/// or is the event's, where the field holds only a stray one
/// ([thresholdNumberStray]). So one left behind a type that takes none is no
/// part of the draft.
/// The controls are read directly, since a disabled one is left out of the
/// form's value.
DateRulesDraft dateRulesOf(FormGroup form) {
  T? value<T>(String name) => (form.control(name) as FormControl<T?>).value;
  int? number(String name) => wholeNumberOf(value<String>(name));

  final threshold = value<VoteThresholdType>(
    DateRulesControls.voteThresholdType,
  );
  final quorum = value<VoteQuorumType>(DateRulesControls.voteQuorumType);

  return (
    gameAdditionMode: value<GameAdditionMode>(
      DateRulesControls.gameAdditionMode,
    ),
    voteThresholdType: threshold,
    voteThresholdValue:
        threshold != null && thresholdNumberOf(threshold) == null
        ? null
        : number(DateRulesControls.voteThresholdValue),
    voteQuorumType: quorum,
    voteQuorumValue: quorum != null && quorumNumberOf(quorum) == null
        ? null
        : number(DateRulesControls.voteQuorumValue),
    votingWindowHours: number(DateRulesControls.votingWindowHours),
  );
}

/// What [draft] changes on [original]'s rules (#1010), sent only where it
/// changed. A null [original], a date whose rules weren't read, is all the
/// event's.
///
/// A field is sent when it differs from the original's, or when it is in
/// [resend]. A failed save may have written it, so the original may no
/// longer describe it, as `policyUpdateOf` does for the event's rules.
///
/// - A rule that went from the date's own to the event's is sent as its
///   clear, and a clear is sent again on a resend.
/// - Under the event's type, an empty number is the event's: it is cleared
///   where the original had one. So is the number of a type cleared, which
///   the event's type would otherwise judge. So does a type that takes no
///   number.
/// - A number goes only with a type sent, or alone where it changed.
/// - A type that takes a number is sent with it, changed or not. The number
///   is a share under one type and a count under another, and the server
///   keeps the one left out.
/// - A number that is no whole number from 1, or a type this app doesn't
///   know, is left out rather than sent.
EventOccurrencePolicyUpdate dateRulesUpdateOf(
  EventOccurrencePolicy? original,
  DateRulesDraft draft, {
  Set<DateRuleField> resend = const {},
}) {
  bool sends(DateRuleField field, Object? value, Object? before) =>
      resend.contains(field) || value != before;

  // A mode this app doesn't know is kept by the form, as a type is below.
  final mode = _known(draft.gameAdditionMode, GameAdditionMode.unknown);
  final sendMode =
      !(draft.gameAdditionMode == GameAdditionMode.unknown &&
          original?.gameAdditionMode == GameAdditionMode.unknown) &&
      sends(
        DateRuleField.gameAdditionMode,
        mode,
        original?.gameAdditionMode,
      );

  // A type this app doesn't know is kept by the form as `unknown`, and the
  // draft that still holds it is untouched: the rule is left as it is,
  // number and all. Chosen away from, to the event's or a known type, it
  // differs from the original like any other.
  final leaveThreshold =
      draft.voteThresholdType == VoteThresholdType.unknown &&
      original?.voteThresholdType == VoteThresholdType.unknown;
  final thresholdType = _known(
    draft.voteThresholdType,
    VoteThresholdType.unknown,
  );
  final beforeThreshold = original?.voteThresholdType;
  final threshold = leaveThreshold
      ? _leftAlone<VoteThresholdType>()
      : _typeWithNumber(
          type: thresholdType,
          number: draft.voteThresholdValue,
          typeSent: sends(
            DateRuleField.voteThresholdType,
            thresholdType,
            beforeThreshold,
          ),
          typeResent: resend.contains(DateRuleField.voteThresholdType),
          numberSent: (value) => sends(
            DateRuleField.voteThresholdValue,
            value,
            original?.voteThresholdValue,
          ),
          takesNumber: thresholdNumberOf(thresholdType) != null,
          numberBefore: original?.voteThresholdValue,
          numberResent: resend.contains(DateRuleField.voteThresholdValue),
        );

  final leaveQuorum =
      draft.voteQuorumType == VoteQuorumType.unknown &&
      original?.voteQuorumType == VoteQuorumType.unknown;
  final quorumType = _known(draft.voteQuorumType, VoteQuorumType.unknown);
  final beforeQuorum = original?.voteQuorumType;
  final quorum = leaveQuorum
      ? _leftAlone<VoteQuorumType>()
      : _typeWithNumber(
          type: quorumType,
          number: draft.voteQuorumValue,
          typeSent: sends(
            DateRuleField.voteQuorumType,
            quorumType,
            beforeQuorum,
          ),
          typeResent: resend.contains(DateRuleField.voteQuorumType),
          numberSent: (value) => sends(
            DateRuleField.voteQuorumValue,
            value,
            original?.voteQuorumValue,
          ),
          takesNumber: quorumNumberOf(quorumType) != null,
          numberBefore: original?.voteQuorumValue,
          numberResent: resend.contains(DateRuleField.voteQuorumValue),
        );

  final window = draft.votingWindowHours;
  final sendWindow =
      (window == null || window >= 1) &&
      sends(
        DateRuleField.votingWindowHours,
        window,
        original?.votingWindowHours,
      );

  return EventOccurrencePolicyUpdate(
    gameAdditionMode: sendMode ? mode : null,
    clearGameAdditionMode: sendMode && mode == null,
    voteThresholdType: threshold.type,
    clearVoteThresholdType: threshold.clearType,
    voteThresholdValue: threshold.number,
    clearVoteThresholdValue: threshold.clearNumber,
    voteQuorumType: quorum.type,
    clearVoteQuorumType: quorum.clearType,
    voteQuorumValue: quorum.number,
    clearVoteQuorumValue: quorum.clearNumber,
    votingWindowHours: sendWindow ? window : null,
    clearVotingWindowHours: sendWindow && window == null,
  );
}

/// One type and its number, as [dateRulesUpdateOf] sends them.
typedef _TypeAndNumber<T> = ({
  T? type,
  bool clearType,
  int? number,
  bool clearNumber,
});

/// A rule the update leaves as it is.
_TypeAndNumber<T> _leftAlone<T>() =>
    (type: null, clearType: false, number: null, clearNumber: false);

/// [type] and [number] as one rule of the update: [typeSent] and
/// [typeResent] say whether the type goes, [numberSent] whether the number
/// does on its own, and [numberBefore] is what the date had.
_TypeAndNumber<T> _typeWithNumber<T extends Enum>({
  required T? type,
  required int? number,
  required bool typeSent,
  required bool typeResent,
  required bool Function(int? number) numberSent,
  required bool takesNumber,
  required int? numberBefore,
  required bool numberResent,
}) {
  // The date's number goes with its type, so a type left as it is leaves
  // it, whatever the type is.
  final clearNumber = (typeSent && numberBefore != null) || numberResent;

  final valid = number != null && number >= 1;
  // The event's type. An empty number is the event's too, so one the date
  // had is cleared, or the event's type would judge it.
  if (type == null) {
    return (
      type: null,
      clearType: typeSent,
      number: valid && numberSent(number) ? number : null,
      clearNumber:
          number == null &&
          (numberBefore != null || numberResent || typeResent),
    );
  }
  // A type that takes none, where the date's old one is no use.
  if (!takesNumber) {
    return (
      type: typeSent ? type : null,
      clearType: false,
      number: null,
      clearNumber: clearNumber,
    );
  }
  return (
    type: typeSent ? type : null,
    clearType: false,
    number: valid && (typeSent || numberSent(number)) ? number : null,
    // Emptied after a send that may have written one: the server may still
    // hold it, so it is cleared.
    clearNumber: number == null && numberResent,
  );
}

/// The date's fields [update] sends, a clear included: the ones a failed send
/// may have written.
Set<DateRuleField> dateRuleFieldsSentBy(EventOccurrencePolicyUpdate update) => {
  if (update.gameAdditionMode != null || update.clearGameAdditionMode)
    DateRuleField.gameAdditionMode,
  if (update.voteThresholdType != null || update.clearVoteThresholdType)
    DateRuleField.voteThresholdType,
  if (update.voteThresholdValue != null || update.clearVoteThresholdValue)
    DateRuleField.voteThresholdValue,
  if (update.voteQuorumType != null || update.clearVoteQuorumType)
    DateRuleField.voteQuorumType,
  if (update.voteQuorumValue != null || update.clearVoteQuorumValue)
    DateRuleField.voteQuorumValue,
  if (update.votingWindowHours != null || update.clearVotingWindowHours)
    DateRuleField.votingWindowHours,
};

/// The rules [date] sets for itself (#1010), among the ones this page offers.
/// Empty for a date with none, or whose rules weren't read.
///
/// A type and its number count as one rule. The date's other overrides
/// (capacity, lists) are not among them.
Set<DateRule> ownRulesOf(EventOccurrencePolicy? date) => {
  if (date?.gameAdditionMode != null) DateRule.gameAdditionMode,
  if (date?.voteThresholdType != null || date?.voteThresholdValue != null)
    DateRule.voteThreshold,
  if (date?.voteQuorumType != null || date?.voteQuorumValue != null)
    DateRule.voteQuorum,
  if (date?.votingWindowHours != null) DateRule.votingWindow,
};

/// [value], or null where it is [unknown]: a value from a newer server, which
/// has no label to show and nothing to send.
T? _known<T extends Enum>(T? value, T unknown) =>
    value == unknown ? null : value;

/// [number] as its field shows it, or null for none.
String? _text(int? number) => number?.toString();
