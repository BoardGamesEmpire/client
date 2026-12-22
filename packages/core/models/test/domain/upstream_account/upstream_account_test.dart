import 'package:models/domain.dart';
import 'package:test/test.dart';

UpstreamAccount _account({String? displayName, String? profileUrl}) =>
    UpstreamAccount(
      upstream: UpstreamKeys.boardGameGeek,
      externalId: 'bgfan',
      displayName: displayName,
      profileUrl: profileUrl,
      verified: false,
      linkedAt: DateTime.utc(2026, 11, 19),
    );

UpstreamPrivacyPolicy _policy(String url) => UpstreamPrivacyPolicy(
  url: url,
  language: 'en',
  updatedAt: DateTime.utc(2026, 11, 18),
);

void main() {
  group('UpstreamAccount (#1051)', () {
    test('name falls back to the external id', () {
      expect(_account().name, 'bgfan');
      expect(_account(displayName: '').name, 'bgfan');
      expect(_account(displayName: 'BGFan').name, 'BGFan');
    });

    test('profileUri takes only http and https', () {
      Uri? uriOf(String? url) => _account(profileUrl: url).profileUri;

      expect(
        uriOf('https://boardgamegeek.com/user/BGFan'),
        Uri.parse('https://boardgamegeek.com/user/BGFan'),
      );
      expect(
        uriOf('http://boardgamegeek.com/user/BGFan'),
        Uri.parse('http://boardgamegeek.com/user/BGFan'),
      );
      expect(uriOf('javascript:alert(1)'), isNull);
      expect(uriOf('/user/x'), isNull);
      expect(uriOf('https:'), isNull);
      expect(uriOf('https://user:pass@boardgamegeek.com/x'), isNull);
      expect(uriOf('https://[broken'), isNull);
      expect(uriOf(null), isNull);
    });
  });

  group('UpstreamPrivacyPolicy (#1051)', () {
    test('endpointOrNull keeps only a root-relative path', () {
      expect(
        _policy('/api/privacy-policy').endpointOrNull,
        '/api/privacy-policy',
      );
      expect(_policy('https://x.test/p').endpointOrNull, isNull);
      expect(_policy('//x.test/p').endpointOrNull, isNull);
      expect(_policy('').endpointOrNull, isNull);
    });
  });

  group('UpstreamAccounts (#1051)', () {
    test('parses the list answer, an unknown upstream among it', () {
      final accounts = UpstreamAccounts.fromJson({
        'upstreamAccounts': [
          {
            'upstream': 'boardgamegeek',
            'externalId': 'BGFan',
            'displayName': 'BGFan',
            'profileUrl': 'https://boardgamegeek.com/user/BGFan',
            'verified': false,
            'linkedAt': '2026-11-19T10:00:00.000Z',
          },
          {
            'upstream': 'newsite',
            'externalId': '42',
            'displayName': null,
            'profileUrl': null,
            'verified': true,
            'linkedAt': '2026-11-20T10:00:00.000Z',
          },
        ],
        'linkableUpstreams': ['boardgamegeek', 'newsite'],
        'privacyPolicy': {
          'url': '/api/privacy-policy',
          'language': 'en',
          'updatedAt': '2026-11-18T00:00:00.000Z',
        },
      });

      expect(accounts.upstreamAccounts.map((a) => a.upstream), [
        UpstreamKeys.boardGameGeek,
        'newsite',
      ]);
      expect(accounts.upstreamAccounts.first.name, 'BGFan');
      expect(accounts.upstreamAccounts.first.verified, isFalse);
      expect(
        accounts.upstreamAccounts.first.linkedAt,
        DateTime.utc(2026, 11, 19, 10),
      );
      expect(accounts.linkableUpstreams, ['boardgamegeek', 'newsite']);
      expect(accounts.privacyPolicy.url, '/api/privacy-policy');
      expect(accounts.privacyPolicy.language, 'en');
      expect(accounts.privacyPolicy.updatedAt, DateTime.utc(2026, 11, 18));
    });
  });
}
