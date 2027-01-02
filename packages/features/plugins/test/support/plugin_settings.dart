import 'package:models/domain.dart';

/// Settings as a read answers them.
PluginSettings pluginSettings({
  Map<String, Object?>? properties,
  Map<String, Object?>? schema,
  List<String> required = const [],
  Map<String, Object?> config = const {},
  List<PluginSecretField> secrets = const [],
  bool documentRequired = false,
  List<String>? outboundHosts,
}) => PluginSettings(
  schema:
      schema ??
      {
        'type': 'object',
        'properties': properties ?? <String, Object?>{},
        'required': required,
      },
  config: config,
  secrets: secrets,
  documentRequired: documentRequired,
  outboundHosts: outboundHosts,
);

PluginSecretField pluginSecret(
  String name, {
  String? label,
  String? description,
  bool required = false,
  bool isSet = true,
}) => PluginSecretField(
  name: name,
  label: label ?? name,
  description: description,
  required: required,
  isSet: isSet,
  updatedAt: isSet ? DateTime.utc(2026, 12) : null,
);
