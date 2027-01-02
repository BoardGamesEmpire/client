import 'package:equatable/equatable.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'plugin_settings.freezed.dart';

/// One unit's settings of a plugin, with what a form needs to draw them
/// (#1241).
///
/// Read from the server every time it is shown and never stored on the device.
@freezed
abstract class PluginSettings with _$PluginSettings {
  const factory PluginSettings({
    /// The JSON Schema of the settings, as the plugin's manifest declares it.
    required Map<String, Object?> schema,

    /// The stored settings document. Empty when none is stored.
    required Map<String, Object?> config,

    /// The secrets the plugin declares, in its own order.
    required List<PluginSecretField> secrets,

    /// Whether a household's or user's first switch-on must bring a settings
    /// document. The server's own settings are saved apart from any switch.
    @Default(false) bool documentRequired,

    /// The hosts the plugin may reach with these settings, each with its port
    /// when only that port is allowed (#1504). Null for a household's or a
    /// user's settings.
    List<String>? outboundHosts,
  }) = _PluginSettings;
}

/// One secret a plugin declares, and whether it is set (#1241). The server
/// never answers a value.
@freezed
abstract class PluginSecretField with _$PluginSecretField {
  const factory PluginSecretField({
    required String name,

    /// The manifest's label and description, in the request's language.
    required String label,

    /// Whether the plugin needs it set. A required secret can be replaced and
    /// not cleared.
    required bool required,
    required bool isSet,
    String? description,

    /// When the value was last set.
    DateTime? updatedAt,
  }) = _PluginSecretField;
}

/// One thing the server says is wrong with a unit's settings or secrets
/// (#1241).
final class PluginSettingsIssue extends Equatable {
  const PluginSettingsIssue({
    required this.keyword,
    required this.path,
    required this.message,
  });

  /// The JSON Schema keyword the setting breaks, or one of the server's own.
  final String keyword;

  /// A setting's JSON pointer, `secrets.<name>` for a secret, or empty for the
  /// settings as a whole.
  final String path;

  /// In the request's language, and shown as it is.
  final String message;

  @override
  List<Object?> get props => [keyword, path, message];
}

/// What a save of a unit's settings sends (#1241).
///
/// Not [Equatable]: [secrets] holds values, which must not be printed.
final class PluginSettingsWrite {
  const PluginSettingsWrite({this.config, this.secrets = const {}});

  /// The whole settings document. Null leaves the stored one as it is.
  final Map<String, Object?>? config;

  /// The secrets that change, by name. A null value clears one, and a name
  /// left out is unchanged.
  final Map<String, String?> secrets;
}
