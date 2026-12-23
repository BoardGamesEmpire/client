/// The plugin rows as the server spells them (#238).
///
/// Explicit rather than generated, so the mapping reads only what the models
/// hold. A name this client does not know degrades to its enum's `unknown`,
/// so one odd row does not fail a list.
library;

import 'package:dio_network/src/network/json_reads.dart';
import 'package:models/domain.dart';

/// An inventory entry, from the list or from a plugin's own read, which adds
/// `features`.
InstalledPlugin installedPluginFromJson(Map<String, dynamic> json) {
  final provenance = requireObject(json['provenance'], 'provenance');
  final unit = requireObject(json['unit'], 'unit');
  final pendingUpdate = json['pendingUpdate'] as Map<String, dynamic>?;
  return InstalledPlugin(
    id: json['id'] as String,
    slug: json['slug'] as String,
    category: PluginCategory.fromWire(json['category'] as String),
    scope: PluginScope.fromWire(json['scope'] as String),
    version: json['version'] as String,
    enabled: json['enabled'] as bool,
    installedAt: DateTime.parse(json['installedAt'] as String),
    provenance: PluginProvenance(
      sha256: provenance['sha256'] as String,
      url: provenance['url'] as String?,
      registrySlug: provenance['registrySlug'] as String?,
    ),
    state: PluginUnitState.fromWire(unit['state'] as String),
    displayName: json['displayName'] as String?,
    description: json['description'] as String?,
    manifestUnreadable: json['manifestUnreadable'] as bool,
    restartRequired: json['restartRequired'] as bool,
    restartProcessRoles: [
      for (final role in json['restartProcessRoles'] as List)
        PluginProcessRole.fromWire(role as String),
    ],
    uninstalledAt: dateOrNull(json['uninstalledAt']),
    pendingVersion: pendingUpdate?['version'] as String?,
    needsServerSettings: unit['dormancy'] == 'needs_configuration',
    features: [
      for (final feature in json['features'] as List? ?? const [])
        pluginFeatureFromJson(feature as Map<String, dynamic>),
    ],
  );
}

PluginFeature pluginFeatureFromJson(Map<String, dynamic> json) => PluginFeature(
  name: json['name'] as String,
  displayName: json['displayName'] as String,
  description: json['description'] as String,
);
