import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What the review page is showing (#236).
sealed class PluginReviewState extends Equatable {
  const PluginReviewState();

  @override
  List<Object?> get props => const [];
}

/// The review is being read, with nothing to show meanwhile.
final class PluginReviewLoading extends PluginReviewState {
  const PluginReviewLoading();
}

/// The caller may not install plugins.
final class PluginReviewDenied extends PluginReviewState {
  const PluginReviewDenied();
}

/// The read failed. Retryable.
final class PluginReviewFailed extends PluginReviewState {
  const PluginReviewFailed([this.refusal]);

  /// Why the server refused, when it answered: the plugin's manifest or
  /// permissions no longer pass there, or its code scanner is broken. Null
  /// when no answer said why.
  final PluginRefusal? refusal;

  @override
  List<Object?> get props => [refusal];
}

/// The server holds no plugin artifact with this checksum: it expired, it is
/// installed already, or it never came.
final class PluginReviewGone extends PluginReviewState {
  const PluginReviewGone();
}

/// What is under way on a review that is on screen.
enum PluginReviewActivity {
  none,

  /// The review is being read again.
  reading,

  /// The advisory check is running again.
  checking,

  installing,

  /// The plugin is installed, and the page is about to leave.
  installed,
}

/// What the last press came to, when the page stays.
sealed class PluginReviewOutcome {
  const PluginReviewOutcome();
}

/// The install got no answer, and may have gone through.
final class PluginReviewUnanswered extends PluginReviewOutcome {
  const PluginReviewUnanswered();
}

/// The review asks for something else than the one before it, which the server
/// may have called out of date. This is the new one.
final class PluginReviewChanged extends PluginReviewOutcome {
  const PluginReviewChanged();
}

/// The review couldn't be read again. This is still the old one.
final class PluginReviewReadFailed extends PluginReviewOutcome {
  const PluginReviewReadFailed();
}

/// The server refused the install and said why.
final class PluginReviewRefused extends PluginReviewOutcome {
  const PluginReviewRefused(this.refusal);

  final PluginRefusal refusal;
}

/// The caller may not install plugins, or not any more.
final class PluginReviewForbidden extends PluginReviewOutcome {
  const PluginReviewForbidden();
}

/// The install failed for a reason that sending it again won't change.
final class PluginReviewInstallFailed extends PluginReviewOutcome {
  const PluginReviewInstallFailed();
}

/// The advisory check couldn't be run again.
final class PluginReviewCheckFailed extends PluginReviewOutcome {
  const PluginReviewCheckFailed();
}

/// The server refused to run the advisory check again and said why.
final class PluginReviewCheckRefused extends PluginReviewOutcome {
  const PluginReviewCheckRefused(this.refusal);

  final PluginRefusal refusal;
}

/// The review.
final class PluginReviewReady extends PluginReviewState {
  const PluginReviewReady(
    this.review, {
    this.activity = PluginReviewActivity.none,
    this.outcome,
  });

  final PluginArtifactReview review;
  final PluginReviewActivity activity;
  final PluginReviewOutcome? outcome;

  /// Whether what is typed and ticked can't be changed now.
  bool get held => activity != PluginReviewActivity.none;

  @override
  List<Object?> get props => [review, activity, outcome];
}

/// Why a plugin can't be installed, whatever is confirmed.
sealed class PluginInstallBlocker {
  const PluginInstallBlocker();

  /// Everything that stops an install of [review].
  static List<PluginInstallBlocker> of(PluginArtifactReview review) => [
    if (review.installState == PluginInstallState.installed)
      const PluginAlreadyInstalled(),
    if (review.dataGatewayNameConflict case final name?)
      PluginDataGatewayNameTaken(name),
    for (final permission in review.permissions)
      if (permission.consentScope == PluginConsentScope.server &&
          permission.riskLevel == RiskLevel.unknown)
        PluginPermissionUnknown(permission.slug),
  ];
}

/// A plugin with its slug is on the server.
final class PluginAlreadyInstalled extends PluginInstallBlocker {
  const PluginAlreadyInstalled();
}

/// Another DataGateway has the name this plugin's would take.
final class PluginDataGatewayNameTaken extends PluginInstallBlocker {
  const PluginDataGatewayNameTaken(this.name);

  final String name;
}

/// It asks the server for a permission nobody can rate, so the install can't
/// say what risk was agreed to.
final class PluginPermissionUnknown extends PluginInstallBlocker {
  const PluginPermissionUnknown(this.slug);

  final String slug;
}
