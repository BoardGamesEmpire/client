import 'dart:async';

import 'package:events/src/bloc/chat_mutes_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_event_chat_server.dart';

/// The host mutes of an event's chat (#1128).
void main() {
  late FakeEventChatServer server;
  late List<String?> refused;

  setUp(() {
    server = FakeEventChatServer();
    refused = [];
  });

  ChatMutesCubit open({Future<bool> Function()? confirmSession}) {
    final cubit = ChatMutesCubit(
      eventId: 'e1',
      remote: server,
      confirmSession: confirmSession,
      onRefused: (refusal) => refused.add(refusal.code),
    );
    addTearDown(cubit.close);
    return cubit;
  }

  EventChatRefusedException refusal(String code) =>
      EventChatRefusedException('x', statusCode: 403, code: code);

  test('reads the mutes, once at a time', () async {
    final mute = server.muteOf('att-bo');
    final cubit = open();
    final reads = [cubit.read(), cubit.read()];
    expect(cubit.state.reading, isTrue);
    await reads.wait;

    expect(server.muteReads, 1);
    expect(cubit.state.mutes, [mute]);
    expect(cubit.state.reading, isFalse);
  });

  test('a read that fails says why, and the next can succeed', () async {
    server.muteErrors.add(const EventChatTransientException('x'));
    final cubit = open();
    await cubit.read();
    expect(cubit.state.mutes, isNull);
    expect(cubit.state.readFailure, isA<EventChatTransientException>());
    expect(refused, isEmpty);

    await cubit.read();
    expect(cubit.state.mutes, isEmpty);
    expect(cubit.state.readFailure, isNull);
  });

  test('mute answers the mute as it stands', () async {
    final until = DateTime.utc(2026, 12, 22, 13);
    final cubit = open();
    final muting = cubit.mute('att-bo', until: until);
    expect(cubit.state.writing, {'att-bo'});

    expect((await muting)?.mutedUntil, until);
    expect(server.muted, [(attendeeId: 'att-bo', until: until)]);
    expect(cubit.state.writing, isEmpty);
  });

  test('a write that is refused keeps why, tells of the refusal, and is '
      'forgotten by the next', () async {
    server.muteErrors.add(refusal(EventChatRefusedException.off));
    final cubit = open();
    expect(await cubit.mute('att-bo'), isNull);
    expect(cubit.state.writeFailures.keys, ['att-bo']);
    expect(refused, [EventChatRefusedException.off]);

    cubit.dismissFailure('att-bo');
    expect(cubit.state.writeFailures, isEmpty);
    expect(await cubit.mute('att-bo'), isNotNull);
  });

  test('unmute takes the person off the list, and says who', () async {
    final bo = server.muteOf('att-bo');
    final cy = server.muteOf('att-cy');
    final cubit = open();
    await cubit.read();
    await cubit.unmute(bo);

    expect(server.unmuted, ['att-bo']);
    expect(cubit.state.mutes, [cy]);
    expect(cubit.state.lifted, bo.user);

    server.muteErrors.add(const EventChatTransientException('x'));
    await cubit.unmute(cy);
    expect(cubit.state.mutes, [cy]);
    expect(cubit.state.lifted, isNull);
    expect(cubit.state.writeFailures.keys, ['att-cy']);
  });

  test('with the session gone to someone else, nothing is asked and no '
      'answer used', () async {
    var confirmed = false;
    server.muteOf('att-bo');
    final cubit = open(confirmSession: () async => confirmed);
    await cubit.read();
    await cubit.mute('att-cy');
    expect(server.muteReads, 0);
    expect(server.muted, isEmpty);
    expect(cubit.state.readFailure, isA<EventChatTransientException>());

    confirmed = true;
    final held = Completer<void>();
    server.hold = () => held.future;
    final reading = cubit.read();
    await pumpEventQueue();
    confirmed = false;
    held.complete();
    await reading;
    expect(cubit.state.mutes, isNull);
  });

  test('an answer after the close is dropped', () async {
    final held = Completer<void>();
    server.hold = () => held.future;
    final cubit = open();
    final asked = [cubit.read(), cubit.mute('att-bo')];
    await pumpEventQueue();
    await cubit.close();
    held.complete();
    await asked.wait;
    expect(cubit.state.mutes, isNull);
  });
}
