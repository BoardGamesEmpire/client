import 'package:freezed_annotation/freezed_annotation.dart';

part 'privacy_policy.freezed.dart';
part 'privacy_policy.g.dart';

/// Whose text a [PrivacyPolicy] is (#593).
enum PrivacyPolicySource {
  /// The standard privacy policy the server ships, unchanged.
  standard,

  /// The operator's own privacy policy, which replaces the standard one for
  /// this language.
  operator,

  /// A source this client does not know, or none at all.
  unknown,
}

/// The server's privacy policy in one language (#593).
///
/// Online-only: read whenever the page opens and never stored on the device.
/// `fromJson` reads the inner object of the server's `{ privacyPolicy: … }`
/// answer; the remote unwraps it.
@freezed
abstract class PrivacyPolicy with _$PrivacyPolicy {
  const factory PrivacyPolicy({
    /// The language tag the text is served in. It can differ from the one the
    /// reader asked for, when the server has no text in that language.
    required String language,

    /// The policy text as Markdown.
    required String markdown,

    /// When this text last changed. The server serves a policy file's date as
    /// midnight UTC, so show it as a date in UTC.
    required DateTime updatedAt,
    @Default(PrivacyPolicySource.unknown)
    @JsonKey(unknownEnumValue: PrivacyPolicySource.unknown)
    PrivacyPolicySource source,

    /// Every language tag the policy can be read in, sorted.
    @Default(<String>[]) List<String> availableLanguages,
  }) = _PrivacyPolicy;

  factory PrivacyPolicy.fromJson(Map<String, dynamic> json) =>
      _$PrivacyPolicyFromJson(json);
}
