import 'package:equatable/equatable.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';

/// Input to the date rules page (#1010).
sealed class EditDateRulesEvent extends Equatable {
  const EditDateRulesEvent();

  @override
  List<Object?> get props => [];
}

/// Save the form as it stands.
///
/// The draft arrives as the form holds it. The bloc works out what changed on
/// the date's rules.
final class EditDateRulesSubmitted extends EditDateRulesEvent {
  const EditDateRulesSubmitted(this.draft);

  final DateRulesDraft draft;

  @override
  List<Object?> get props => [draft];
}

/// The person changed the form. A failure on show describes the values being
/// replaced, so it goes.
final class EditDateRulesEdited extends EditDateRulesEvent {
  const EditDateRulesEdited();
}
