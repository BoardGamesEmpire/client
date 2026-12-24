/// Why the server refused a plugin request, as it codes it (#238).
///
/// The client words a refusal from its [code]. The server's own message is not
/// read (#499).
final class PluginRefusal {
  const PluginRefusal({
    required this.code,
    this.reason,
    this.names = const [],
    this.subject,
    this.issues = const [],
  });

  final PluginRefusalCode code;

  /// Which of a code's cases this is, where the server says.
  final String? reason;

  /// What the refusal is about, where it names several things.
  final List<String> names;

  /// What the refusal is about, where it names one.
  final String? subject;

  /// What is wrong with the plugin manifest, where the refusal lists it.
  final List<PluginManifestIssue> issues;
}

/// The refusals the client words.
enum PluginRefusalCode {
  /// A refusal whose code this client has no words for.
  unknown,
}

/// One thing wrong with a plugin manifest. Data about the manifest, so it is
/// shown as sent, in English.
final class PluginManifestIssue {
  const PluginManifestIssue({
    required this.code,
    required this.path,
    required this.message,
  });

  final String code;

  /// Where in the manifest it is.
  final String path;
  final String message;
}
