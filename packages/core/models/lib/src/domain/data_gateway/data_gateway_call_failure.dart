/// Why the server's connect, disconnect or interview of a DataGateway did not
/// succeed, when the server names a cause an admin can fix (#962).
///
/// Only a plugin's DataGateway has one. A failure the server names no cause
/// for has none.
enum DataGatewayCallFailure {
  /// The plugin is switched off, uninstalled, failed to load, or is no longer
  /// a DataGateway plugin.
  pluginNotServed,

  /// The plugin is installed and switched on, but the server hasn't loaded it.
  pluginNotLoaded,

  /// A code this client doesn't know.
  unknown;

  /// The failure the server's [code] names, or null when there is no code.
  static DataGatewayCallFailure? fromWire(String? code) => switch (code) {
    null => null,
    'DATA_GATEWAY_PLUGIN_NOT_SERVED' => pluginNotServed,
    'DATA_GATEWAY_PLUGIN_NOT_LOADED' => pluginNotLoaded,
    _ => unknown,
  };
}
