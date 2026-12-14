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
        'error': 'Not Found',
        'message': 'x',
      });

      expect(refusal, (
        correlationId: 'c1',
        pattern: 'subscribe',
        statusCode: 404,
        code: 'LIVE_TOPIC_NOT_FOUND',
        isFinal: true,
      ));
    });

    test('reads a refusal that carries only its correlation id', () {
      expect(parseRefusal({'correlationId': 'c1'}), (
        correlationId: 'c1',
        pattern: null,
        statusCode: null,
        code: null,
        isFinal: false,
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

  // Read by the rules a refused REST request is, and the socket's search.
  group('isFinal', () {
    bool? isFinal(int? status, [Map<String, Object?> fields = const {}]) =>
        parseRefusal({
          ...fields,
          'statusCode': ?status,
          'error': 'Refused',
          'message': 'refused',
          'correlationId': 'c1',
        })?.isFinal;

    for (final status in [400, 403, 404, 409]) {
      test('a $status is final', () => expect(isFinal(status), isTrue));
    }

    // A 401 is the session refused, which the layer retries.
    for (final status in [401, 407, 408, 429, 500, 503, null]) {
      test('a $status is retried', () => expect(isFinal(status), isFalse));
    }

    test('a 409 the server says to retry is retried', () {
      expect(isFinal(409, {'retryable': true}), isFalse);
      expect(isFinal(409, {'retryable': false}), isTrue);
    });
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
