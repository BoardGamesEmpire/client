import 'package:models/domain.dart';

import 'package:network_interface/src/well_known_client.dart';

/// Reads the active server's discovery document afresh, without credentials
/// (#1575).
///
/// Registered on native, where the saved identity is only as new as the day
/// the server was added (#87). The web reads the document on every page load.
abstract interface class ServerIdentityReader {
  /// Throws a [WellKnownException], as [WellKnownClient.fetchIdentity] does.
  Future<ServerIdentity> read();
}
