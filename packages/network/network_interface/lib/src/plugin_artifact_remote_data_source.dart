import 'package:interfaces/plugins.dart';
import 'package:models/domain.dart';
import 'package:network_interface/src/plugin_remote_exception.dart';

/// Where a plugin artifact comes from.
sealed class PluginArtifactSource {
  const PluginArtifactSource();
}

/// The server downloads it from [url].
final class PluginArtifactLink extends PluginArtifactSource {
  const PluginArtifactLink(this.url);

  final String url;
}

/// The client sends [file].
final class PluginArtifactUpload extends PluginArtifactSource {
  const PluginArtifactUpload(this.file);

  final PickedPluginArtifact file;
}

/// The risk a permission was shown with, which the install names so the server
/// can refuse one that has changed since.
final class PluginShownRisk {
  const PluginShownRisk({
    required this.permissionSlug,
    required this.riskLevel,
  });

  final String permissionSlug;

  /// Never [RiskLevel.unknown], which can't be sent.
  final RiskLevel riskLevel;
}

/// What an install agrees to.
final class PluginInstallRequest {
  const PluginInstallRequest({
    required this.sha256,
    required this.shownRisks,
    required this.locale,
    this.confirmCriticalSlugs = const [],
    this.acknowledgeForbiddenImports = const [],
    this.acknowledgeAdvisoryPackages = const [],
    this.confirmAdvisorySkip = false,
  });

  final String sha256;

  /// Every permission a server admin decides, with the risk that was shown.
  final List<PluginShownRisk> shownRisks;

  /// The review's own language.
  final String locale;

  /// The critical permissions, the forbidden imports and the packages with
  /// known problems, each retyped.
  final List<String> confirmCriticalSlugs;
  final List<String> acknowledgeForbiddenImports;
  final List<String> acknowledgeAdvisoryPackages;

  /// Whether to install although the advisory check could not run. The server
  /// refuses it where it did not ask.
  final bool confirmAdvisorySkip;
}

/// Remote data source for a plugin that is not installed yet (#236): the
/// server takes a plugin artifact, says what installing it means, and installs
/// it by its checksum.
///
/// Implementations run over a **per-server** authenticated transport, as
/// `PluginRemoteDataSource` does.
///
/// ## Wire contract
///
/// Backend `libs/api/plugin`, all under the `api` global prefix:
///
/// | Method | Path | Body |
/// |---|---|---|
/// | [post] | `POST /api/plugins/artifacts` | the review |
/// | [fetch] | `GET /api/plugins/artifacts/:sha256` | the review |
/// | [recheckAdvisories] | `POST /api/plugins/artifacts/:sha256/advisory-check` | the review |
/// | [install] | `POST /api/plugins/install` | `{ plugin }` |
///
/// The server keeps a posted plugin artifact for a week, and forgets it once
/// installed. Posting one it holds, or installing one it has just installed,
/// is safe to repeat.
///
/// ## Failure classification
///
/// As for `PluginRemoteDataSource`, whose codes these routes add to. A plugin
/// artifact the server doesn't hold is a [PluginRefusedException] with
/// `PluginRefusalCode.artifactNotFound`, not a [PluginNotFoundException]. A
/// 404 without that code is transient, since it says the route is not there.
///
/// A call that cannot produce a valid request throws [ArgumentError]
/// unwrapped.
abstract class PluginArtifactRemoteDataSource {
  /// The largest plugin artifact the server takes.
  static const int maxArtifactBytes = 100 * 1024 * 1024;

  /// Gives the server a plugin artifact, and returns what installing it means.
  ///
  /// [sha256] is the checksum its author published. The server refuses a file
  /// that doesn't have it.
  ///
  /// [onSendProgress] hears how much of the request has gone. A total of zero
  /// or less means it can't be measured.
  ///
  /// Once [cancelled] completes, the call stops reading the file and throws a
  /// [PluginPostCancelledException]. An upload is not being read once this
  /// returns or throws, so its file can be released then. This never releases
  /// it.
  ///
  /// Throws a [PluginArtifactUnreadableException] when the file can't be read,
  /// or is not as long as it was when picked.
  Future<PluginArtifactReview> post(
    PluginArtifactSource source, {
    required String sha256,
    void Function(int sent, int total)? onSendProgress,
    Future<void>? cancelled,
  });

  /// What installing the plugin artifact with [sha256] means now.
  Future<PluginArtifactReview> fetch(String sha256);

  /// Runs the advisory check again, and returns the review with its answer.
  Future<PluginArtifactReview> recheckAdvisories(String sha256);

  /// Installs a posted plugin artifact. The plugin is installed switched off.
  Future<InstalledPlugin> install(PluginInstallRequest request);
}
