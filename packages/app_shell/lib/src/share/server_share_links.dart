import 'package:app_shell/src/deep_links/server_link_address.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:flutter/foundation.dart';
import 'package:models/domain.dart';

/// The two links to one of a server's pages (#525, #1577).
///
/// Both are built from the server's own discovery document: its [identity]'s
/// `issuer`, which is the public address it was set up with, and its
/// `serverId`. The address this device saved for the server may be one that
/// nobody else can reach, and the device's own id for it means nothing to
/// anyone else.
@immutable
final class ServerShareLinks {
  const ServerShareLinks(this.identity);

  final ServerIdentity identity;

  /// The address every web link starts with: the issuer without a trailing
  /// slash, its path prefix kept. Null when no web link can be built from the
  /// issuer (see [web]).
  String? get webBase => _base()?.toString();

  /// Whether the issuer names whatever machine reads it: `localhost`, or
  /// another loopback address. The backend's compose file sets that when the
  /// operator sets no address, and a link built from it opens on no other
  /// device.
  bool get loopbackOnly {
    final host = _base()?.host;
    if (host == null) return false;
    return host == 'localhost' ||
        host.endsWith('.localhost') ||
        _loopbackIpv4.hasMatch(host) ||
        _isLoopbackIpv6(host);
  }

  static final _loopbackIpv4 = RegExp(r'^127(\.\d{1,3}){3}$');

  /// Whether [host] is `::1`, however it is written: [Uri] keeps the issuer's
  /// own spelling, as in `0:0:0:0:0:0:0:1`.
  static bool _isLoopbackIpv6(String host) {
    if (!host.contains(':')) return false;
    try {
      final bytes = Uri.parseIPv6Address(host);
      return bytes.last == 1 && bytes.take(15).every((byte) => byte == 0);
    } on FormatException {
      return false;
    }
  }

  /// The `https` link, which opens the server's web client at [page].
  ///
  /// Null unless the issuer is an http or https address with a host, and
  /// with no userinfo, query or fragment.
  Uri? web(SharedPage page) {
    final base = _base();
    if (base == null) return null;
    return base.replace(path: '${base.path}${_pathOf(page)}');
  }

  /// The `bge://` link, which opens [page] in the app.
  ///
  /// It carries the server's address, so that someone who hasn't added the
  /// server is offered to (#971), but only where [web] would give a link.
  /// Any other issuer is left out, and the link still opens for someone who
  /// has the server.
  Uri app(SharedPage page) {
    final base = webBase;
    final address = base == null
        ? ''
        : '?$linkAddressParam=${Uri.encodeQueryComponent(base)}';
    return Uri.parse('bge:/${_pathOf(page)}$address');
  }

  /// `/server/{serverId}/{kind}/{id}`, both ids encoded, so that an id
  /// holding a slash stays one part.
  String _pathOf(SharedPage page) {
    final kind = switch (page) {
      SharedEvent() => 'event',
      SharedGame() => 'game',
    };
    return '/server/${Uri.encodeComponent(identity.serverId)}'
        '/$kind/${Uri.encodeComponent(page.id)}';
  }

  Uri? _base() {
    final issuer = Uri.tryParse(identity.issuer.trim());
    if (issuer == null ||
        !(issuer.isScheme('https') || issuer.isScheme('http')) ||
        issuer.host.isEmpty ||
        issuer.userInfo.isNotEmpty ||
        issuer.hasQuery ||
        issuer.hasFragment) {
      return null;
    }
    var path = issuer.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return Uri(
      scheme: issuer.scheme,
      host: issuer.host,
      port: issuer.hasPort ? issuer.port : null,
      path: path,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ServerShareLinks && other.identity == identity;

  @override
  int get hashCode => identity.hashCode;
}
