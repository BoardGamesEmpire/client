import 'package:app_shell/src/deep_links/deep_link_normalizer.dart';
import 'package:app_shell/src/deep_links/server_link_address.dart';
import 'package:app_shell/src/share/server_share_links.dart';
import 'package:app_shell/src/share/shared_page.dart';
import 'package:bge_test_support/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ServerShareLinks linksFor(String issuer, {String serverId = 'srv-1'}) =>
      ServerShareLinks(
        testServerIdentity().copyWith(issuer: issuer, serverId: serverId),
      );

  /// The server link the app itself reads out of [app].
  ServerDeepLink accepted(Uri app) {
    final result = normalizeDeepLink(app);
    expect(result, isA<DeepLinkNormalized>());
    return (result as DeepLinkNormalized).link as ServerDeepLink;
  }

  group('web', () {
    test('points at the event under the issuer', () {
      final links = linksFor('https://bge.example');

      expect(
        links.web(const SharedEvent('e-1')).toString(),
        'https://bge.example/server/srv-1/event/e-1',
      );
    });

    test('points at the game, with its id encoded', () {
      final links = linksFor('https://bge.example');

      expect(
        links.web(const SharedGame('a/b')).toString(),
        'https://bge.example/server/srv-1/game/a%2Fb',
      );
    });

    test('encodes the server id', () {
      final links = linksFor('https://bge.example', serverId: 'a b/c');

      expect(
        links.web(const SharedGame('g1')).toString(),
        'https://bge.example/server/a%20b%2Fc/game/g1',
      );
    });

    test("keeps the issuer's path prefix, with one slash between parts", () {
      for (final issuer in const [
        'https://host.example/bge',
        'https://host.example/bge/',
        'https://host.example/bge//',
      ]) {
        expect(
          linksFor(issuer).web(const SharedGame('g1')).toString(),
          'https://host.example/bge/server/srv-1/game/g1',
          reason: issuer,
        );
      }
    });

    test('a trailing slash on a bare issuer adds no second slash', () {
      expect(
        linksFor('https://bge.example/').web(const SharedGame('g1')).toString(),
        'https://bge.example/server/srv-1/game/g1',
      );
    });

    test("keeps the issuer's port", () {
      expect(
        linksFor(
          'http://localhost:3000',
        ).web(const SharedEvent('e-1')).toString(),
        'http://localhost:3000/server/srv-1/event/e-1',
      );
    });

    for (final issuer in const [
      'not a url',
      '',
      'https://',
      'ftp://bge.example',
      'bge.example',
      'https://user:pass@bge.example',
      'https://user@bge.example',
      'https://bge.example?x=1',
      'https://bge.example#x',
    ]) {
      test('gives no link for the issuer "$issuer"', () {
        final links = linksFor(issuer);

        expect(links.web(const SharedGame('g1')), isNull);
        expect(links.webBase, isNull);
        expect(
          links.app(const SharedGame('g1')).toString(),
          'bge://server/srv-1/game/g1',
        );
      });
    }
  });

  group('app', () {
    test('is a link the app accepts, carrying the issuer once', () {
      final links = linksFor('https://bge.example');

      final app = links.app(const SharedEvent('e-1'));
      final link = accepted(app);

      expect(link.serverId, 'srv-1');
      expect(link.location, startsWith('/server/srv-1/event/e-1?'));
      expect(link.address, 'https://bge.example');
      expect(app.queryParametersAll[linkAddressParam], hasLength(1));
      expect(app.queryParametersAll, hasLength(1));
      expect(
        app.toString(),
        'bge://server/srv-1/event/e-1?address=https%3A%2F%2Fbge.example',
      );
    });

    test('carries the path prefix without its trailing slash', () {
      final app = linksFor(
        'https://host.example/bge/',
      ).app(const SharedGame('g1'));

      expect(accepted(app).address, 'https://host.example/bge');
      expect(accepted(app).location, startsWith('/server/srv-1/game/g1?'));
    });

    test('encodes both ids, and the app decodes the server id back', () {
      final app = linksFor(
        'https://bge.example',
        serverId: 'a b/c',
      ).app(const SharedGame('x/y?z'));

      expect(app.path, '/a%20b%2Fc/game/x%2Fy%3Fz');
      expect(accepted(app).serverId, 'a b/c');
    });
  });

  group('loopbackOnly', () {
    for (final issuer in const [
      'http://localhost:33333',
      'http://LOCALHOST',
      'http://bge.localhost/prefix',
      'http://127.0.0.1:33333',
      'http://127.8.0.1',
      'http://[::1]:33333',
      'http://[0:0:0:0:0:0:0:1]:33333',
      'http://[::0001]',
    ]) {
      test('is true of $issuer', () {
        expect(linksFor(issuer).loopbackOnly, isTrue);
      });
    }

    for (final issuer in const [
      'https://bge.example',
      'http://192.168.1.10:33333',
      'http://10.0.0.1',
      'http://[::2]:33333',
      'http://[2001:db8::1]',
      'https://localhost.example',
      'https://127.example',
      'https://127.0.0.1.example',
      'not a url',
      '',
    ]) {
      test('is false of "$issuer"', () {
        expect(linksFor(issuer).loopbackOnly, isFalse);
      });
    }
  });

  test('links are equal by identity', () {
    final identity = testServerIdentity();

    expect(ServerShareLinks(identity), ServerShareLinks(identity));
    expect(
      ServerShareLinks(identity).hashCode,
      ServerShareLinks(identity).hashCode,
    );
    expect(
      ServerShareLinks(identity),
      isNot(ServerShareLinks(identity.copyWith(issuer: 'https://other'))),
    );
  });
}
