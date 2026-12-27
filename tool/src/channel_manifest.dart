import 'dart:convert';

/// The manifest can't be updated: it isn't in the shape this expects, or the
/// new entry is wrong. Its caller must leave the manifest as it is.
final class ManifestException implements Exception {
  ManifestException(this.message);

  final String message;

  @override
  String toString() => 'ManifestException: $message';
}

final _version = RegExp(r'^(\d+)\.(\d+)\.(\d+)$');

final _sha256 = RegExp(r'^[0-9a-f]{64}$');

final _utcSecond = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');

/// One platform's newest release on a channel, as the release manifest
/// lists it (#827).
final class ManifestEntry {
  /// Throws a [ManifestException] that names the field when a value isn't
  /// one an app could use.
  ManifestEntry({
    required this.version,
    required this.buildNumber,
    required this.url,
    required this.sha256,
    required this.notesUrl,
    required this.publishedAt,
  }) {
    void check(String field, Object value, {required bool valid}) {
      if (!valid) {
        throw ManifestException('The entry has a bad $field: "$value".');
      }
    }

    check('version', version, valid: _parts(version) != null);
    check('buildNumber', buildNumber, valid: buildNumber >= 1);
    check('url', url, valid: _isHttps(url));
    check('sha256', sha256, valid: _sha256.hasMatch(sha256));
    check('notesUrl', notesUrl, valid: _isHttps(notesUrl));
    check('publishedAt', publishedAt, valid: _utcSecond.hasMatch(publishedAt));
  }

  /// `major.minor.patch`, with no build number.
  final String version;

  /// What the platform compares to tell a newer build: Android's
  /// `versionCode`.
  final int buildNumber;

  /// Where the file is downloaded from.
  final String url;

  /// The file's SHA-256, in lowercase hex.
  final String sha256;

  /// The release's page, which holds its notes.
  final String notesUrl;

  /// When the release was published, in UTC, as `2026-12-25T11:44:47Z`.
  final String publishedAt;

  Map<String, Object> _toJson() => {
    'version': version,
    'buildNumber': buildNumber,
    'url': url,
    'sha256': sha256,
    'notesUrl': notesUrl,
    'publishedAt': publishedAt,
  };
}

bool _isHttps(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && uri.isScheme('https') && uri.host.isNotEmpty;
}

/// The release manifest's text once [entry] is [platform]'s newest release
/// on [channel], or null when [current] should stay as it is.
///
/// [current] is null only when there is no manifest yet. It stays as it is
/// when it already says this, or names a higher version: a channel never
/// moves back, so re-running an old release changes nothing. The same
/// version is replaced, because a re-run can rebuild the file and change its
/// checksum. Everything else in [current] is kept, whether or not this knows
/// what it means.
///
/// Throws a [ManifestException] when [current] isn't a manifest, rather
/// than start a new one and lose what it held.
String? updateManifest({
  required String? current,
  required String channel,
  required String platform,
  required ManifestEntry entry,
}) {
  final Object? decoded;
  try {
    decoded = current == null
        ? <String, Object?>{'channels': <String, Object?>{}}
        : jsonDecode(current);
  } on FormatException catch (e) {
    throw ManifestException('The manifest is not valid JSON: ${e.message}');
  }

  final root = _object(decoded, 'The manifest');
  final channels = _object(root['channels'], '"channels"');
  final platforms = channels.containsKey(channel)
      ? _object(channels[channel], '"$channel"')
      : channels[channel] = <String, Object?>{};

  final entryJson = entry._toJson();
  if (platforms.containsKey(platform)) {
    final name = '"$channel" "$platform"';
    final previous = _object(platforms[platform], name);
    final version = previous['version'];
    final parts = version is String ? _parts(version) : null;
    if (parts == null) {
      throw ManifestException(
        '$name has no major.minor.patch version, but "$version".',
      );
    }
    final order = _compare(_parts(entry.version)!, parts);
    if (order < 0 || jsonEncode(previous) == jsonEncode(entryJson)) return null;
  }

  platforms[platform] = entryJson;
  return '${const JsonEncoder.withIndent('  ').convert(root)}\n';
}

Map<String, Object?> _object(Object? value, String name) {
  if (value is Map<String, Object?>) return value;
  throw ManifestException('$name is not a JSON object.');
}

/// The numbers of a `major.minor.patch` string, or null when it isn't one or
/// a number is too large to hold. Compared as numbers: as text, 0.10.0 would
/// sort below 0.9.0.
List<int>? _parts(String version) {
  final m = _version.firstMatch(version);
  if (m == null) return null;
  final parts = [
    for (var i = 1; i <= 3; i++) ?int.tryParse(m.group(i)!),
  ];
  return parts.length == 3 ? parts : null;
}

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}
