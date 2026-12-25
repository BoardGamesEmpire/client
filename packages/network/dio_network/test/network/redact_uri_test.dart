import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const messages = 'https://api.test:8443/api/events/e1/chat/messages';

  test('keeps the scheme, host, port and path, and nothing else', () {
    expect(
      redactUri(Uri.parse('https://me:pw@api.test:8443/api/a%2Fb/c?q=1#x')),
      'https://api.test:8443/api/a%2Fb/c',
    );
    expect(redactUri(Uri.parse('$messages/m1')), '$messages/m1');
    expect(redactUri(Uri.parse('/session')), '/session');
  });

  group("a reaction's emoji is replaced (#1437)", () {
    for (final (form, emoji) in [
      ('percent-encoded', '%E2%9D%A4%EF%B8%8F'),
      ('in lower case', '%e2%9d%a4%ef%b8%8f'),
      ('bare', '\u{2764}\u{FE0F}'),
      ('cut short', '%E2%9D'),
    ]) {
      test(form, () {
        expect(
          redactUri(Uri.parse('$messages/m1/reactions/$emoji?q=1')),
          '$messages/m1/reactions/redacted',
        );
      });
    }

    test('and what surrounds it stays', () {
      expect(
        redactUri(Uri.parse('$messages/m1/reactions/%F0%9F%91%8D/x')),
        '$messages/m1/reactions/redacted/x',
      );
      for (final path in ['reactions', 'reactions/', 'my-reactions/x']) {
        expect(redactUri(Uri.parse('$messages/$path')), '$messages/$path');
      }
    });
  });
}
