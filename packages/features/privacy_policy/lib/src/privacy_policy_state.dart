import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Where the read of the server's privacy policy stands (#593).
sealed class PrivacyPolicyState extends Equatable {
  const PrivacyPolicyState();

  @override
  List<Object?> get props => [];
}

/// The read is under way.
final class PrivacyPolicyLoading extends PrivacyPolicyState {
  const PrivacyPolicyLoading();
}

/// The server answered with the policy.
///
/// [switchingTo] is the language the reader has asked for, while the policy
/// they are reading stays on screen until it arrives. Null at rest.
final class PrivacyPolicyLoaded extends PrivacyPolicyState {
  const PrivacyPolicyLoaded(this.policy, {this.switchingTo});

  final PrivacyPolicy policy;

  /// The language being read in place of [policy]'s, or null.
  final String? switchingTo;

  @override
  List<Object?> get props => [policy, switchingTo];
}

/// The policy could not be read. One state for every failure: the page says
/// to try again, and a retry reads it again.
///
/// [retrying] is whether that retry is running. The failure stays on screen
/// until it ends, so the button that was pressed is not taken away.
final class PrivacyPolicyFailed extends PrivacyPolicyState {
  const PrivacyPolicyFailed({this.retrying = false});

  final bool retrying;

  @override
  List<Object?> get props => [retrying];
}
