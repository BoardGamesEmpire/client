import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/server/root_relative_path.dart';

part 'upstream_account.freezed.dart';
part 'upstream_account.g.dart';

/// The keys the server names upstreams by (#1051). A newer server can answer
/// one that isn't here.
abstract final class UpstreamKeys {
  static const String boardGameGeek = 'boardgamegeek';
  static const String igdb = 'igdb';
  static const String steam = 'steam';
}

/// One of the signed-in user's upstream accounts, as the server lists it
/// (#1051).
///
/// Online-only: read whenever the page opens and never stored on the device.
@freezed
abstract class UpstreamAccount with _$UpstreamAccount {
  const factory UpstreamAccount({
    /// The upstream's key, such as [UpstreamKeys.boardGameGeek]. An account is
    /// unlinked by it, and a user has at most one per upstream.
    required String upstream,

    /// The account's id at the upstream: a SteamID, a BoardGameGeek username.
    required String externalId,

    /// Whether the upstream itself vouched for the account.
    required bool verified,
    required DateTime linkedAt,

    /// The name the upstream shows for the account, when it is known.
    String? displayName,

    /// The address of the account's profile at the upstream. Read it through
    /// [profileUri].
    String? profileUrl,
  }) = _UpstreamAccount;
  const UpstreamAccount._();

  factory UpstreamAccount.fromJson(Map<String, dynamic> json) =>
      _$UpstreamAccountFromJson(json);

  /// What to call the account.
  String get name => switch (displayName) {
    final name? when name.isNotEmpty => name,
    _ => externalId,
  };

  /// [profileUrl] when it is an absolute http or https address with a host and
  /// no user info, else null. Anything else is never offered to open.
  Uri? get profileUri {
    final url = profileUrl;
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }
}

/// The privacy policy the server offers before a link: where to read it, and
/// which language and date the reader would get (#1051).
@freezed
abstract class UpstreamPrivacyPolicy with _$UpstreamPrivacyPolicy {
  const factory UpstreamPrivacyPolicy({
    /// Read it through [endpointOrNull].
    required String url,
    required String language,

    /// When the policy in [language] last changed, as midnight UTC, so show it
    /// as a date in UTC.
    required DateTime updatedAt,
  }) = _UpstreamPrivacyPolicy;
  const UpstreamPrivacyPolicy._();

  factory UpstreamPrivacyPolicy.fromJson(Map<String, dynamic> json) =>
      _$UpstreamPrivacyPolicyFromJson(json);

  /// [url] when it is a root-relative path, else null.
  String? get endpointOrNull => rootRelativePathOrNull(url);
}

/// The user's upstream accounts, with what the server can link now (#1051).
@freezed
abstract class UpstreamAccounts with _$UpstreamAccounts {
  const factory UpstreamAccounts({
    required UpstreamPrivacyPolicy privacyPolicy,

    /// One per upstream at most.
    @Default(<UpstreamAccount>[]) List<UpstreamAccount> upstreamAccounts,

    /// The upstreams anyone on this server can link now, by key. It still
    /// names one the user already has an account at.
    @Default(<String>[]) List<String> linkableUpstreams,
  }) = _UpstreamAccounts;

  factory UpstreamAccounts.fromJson(Map<String, dynamic> json) =>
      _$UpstreamAccountsFromJson(json);
}
