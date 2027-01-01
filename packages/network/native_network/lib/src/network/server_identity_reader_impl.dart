import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart'
    show ServerIdentityReader, WellKnownClient;

/// Reads the discovery document at [serverUrl] through a [WellKnownClient],
/// which carries no session (#1575).
///
/// The client is built on the first read and kept: most sessions never open
/// the page that reads.
class ServerIdentityReaderImpl implements ServerIdentityReader {
  ServerIdentityReaderImpl({
    required this.serverUrl,
    required this._buildClient,
  });

  final String serverUrl;
  final WellKnownClient Function() _buildClient;
  late final WellKnownClient _client = _buildClient();

  @override
  Future<ServerIdentity> read() => _client.fetchIdentity(serverUrl);
}
