import 'package:dio_network/src/realtime/live_wire.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reading the `live` namespace's server frames (#1127): refusals, which
/// refusals are final, and the live topic a frame names.
void main() {
  group('parseRefusal', () {
    test('reads a refused subscribe', () {
      final refusal = parseRefusal({
        'statusCode': 404,
        'code': 'LIVE_TOPIC_NOT_FOUND',
        'pattern': 'subscribe',
        'correlationId': 'c1',
        'message': 'x',
      });

      expect(refusal, (
        correlationId: 'c1',
        pattern: 'subscribe',
        statusCode: 404,
        code: 'LIVE_TOPIC_NOT_FOUND',
      ));
    });

    test('reads a refusal that carries only its correlation id', () {
      expect(parseRefusal({'correlationId': 'c1'}), (
        correlationId: 'c1',
        pattern: null,
        statusCode: null,
        code: null,
      ));
    });

    test('returns null for data that is not a Map', () {
      expect(parseRefusal('x'), isNull);
      expect(parseRefusal(null), isNull);
      expect(parseRefusal(['c1']), isNull);
    });

    test('returns null for a Map without a String correlationId', () {
      expect(parseRefusal({'statusCode': 404}), isNull);
      expect(parseRefusal({'statusCode': 404, 'correlationId': 7}), isNull);
    });
  });

  group('isFinalRefusal', () {
    for (final status in [400, 403, 404, 409]) {
      test('$status is final', () => expect(isFinalRefusal(status), isTrue));
    }

    // A 401 is the session refused, which the layer retries.
    for (final status in [401, 429, 500, 503, null]) {
      test('$status is retried', () => expect(isFinalRefusal(status), isFalse));
    }
  });

  group('topicOf', () {
    test('reads the topic of a frame, with its whole body', () {
      final body = {'topic': 'game:1', 'data': 7};

      final read = topicOf(body);

      expect(read?.topic, 'game:1');
      expect(read?.body, same(body));
    });

    test('returns null for a List', () {
      expect(topicOf(['game:1']), isNull);
    });

    test('returns null for a topic that is not a String', () {
      expect(topicOf({'topic': 42}), isNull);
    });

    test('returns null for null', () {
      expect(topicOf(null), isNull);
    });
  });
}
