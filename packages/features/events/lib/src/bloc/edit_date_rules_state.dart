import 'package:equatable/equatable.dart';

/// Why a date's rules were not saved (#1010).
enum EditDateRulesFailure {
  /// The server could not be reached, or answered with something a later
  /// attempt can survive.
  offline,

  /// The server refused this user the change.
  refused,

  /// The event or its date no longer exists on the server.
  gone,

  /// The server did not accept the rules' values.
  invalid,

  /// The server holds the date's rules to the event's, and these go past
  /// them (`EVENT_OCCURRENCE_OVERRIDE_NOT_ALLOWED`).
  overScope,

  /// The rules name something the server doesn't know
  /// (`EVENT_POLICY_UNKNOWN_REFERENCE`).
  unknownReference,

  /// Anything else.
  unexpected,
}

/// Where the date rules page stands (#1010).
sealed class EditDateRulesState extends Equatable {
  const EditDateRulesState();

  @override
  List<Object?> get props => [];
}

/// Nothing saved yet, or a failure the person has edited past.
final class EditDateRulesEditing extends EditDateRulesState {
  const EditDateRulesEditing();
}

/// A save is on its way.
final class EditDateRulesSaving extends EditDateRulesState {
  const EditDateRulesSaving();
}

/// The rules are saved. When nothing had [changed], nothing was sent, and the
/// page closes without saying they were updated.
final class EditDateRulesSaved extends EditDateRulesState {
  const EditDateRulesSaved({this.changed = true});

  final bool changed;

  @override
  List<Object?> get props => [changed];
}

/// The rules were not saved, for [failure]. The form keeps what was typed, to
/// fix or send again.
///
/// With [unsettled], what failed may be on the server all the same: a send of
/// it, now or in an earlier round, had an answer that could not be read, a
/// server failure, or none at all. Saving again sends the same values.
final class EditDateRulesFailed extends EditDateRulesState {
  const EditDateRulesFailed(this.failure, {this.unsettled = false});

  final EditDateRulesFailure failure;
  final bool unsettled;

  @override
  List<Object?> get props => [failure, unsettled];
}
