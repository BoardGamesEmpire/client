import 'dart:convert';

import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

/// Live-topic events compare by value (#1127), payloads included: each frame
/// is decoded to Maps and Lists of its own, which `==` tells apart.
void main() {
  /// A payload as a frame carries it, decoded anew on every call.
  Object? payload({bool readOnly = true}) => jsonDecode(
    '{"readOnly": $readOnly, "members": [{"id": "u1"}, null], "n": 1}',
  );

  final events = <String, LiveTopicEvent Function(Object? payload)>{
    'LiveTopicJoined': (state) => LiveTopicJoined(state: state, resumed: true),
    'LiveTopicFrame': (data) =>
        LiveTopicFrame(event: 'game:updated', data: data),
    'LiveTopicStateChanged': (state) => LiveTopicStateChanged(state: state),
  };

  for (final MapEntry(key: name, value: make) in events.entries) {
    group(name, () {
      test('two with payloads that read the same are equal', () {
        expect(make(payload()), make(payload()));
        expect(make(payload()).hashCode, make(payload()).hashCode);
      });

      test('two with payloads that differ are not', () {
        expect(make(payload()), isNot(make(payload(readOnly: false))));
        expect(make(payload()), isNot(make(null)));
      });
    });
  }

  test("a frame prints its event's name, and never its payload", () {
    const frame = LiveTopicFrame(
      event: 'chat:message_created',
      data: {'body': 'SECRET'},
    );

    expect('$frame', contains('chat:message_created'));
    expect('$frame', isNot(contains('SECRET')));
  });
}
