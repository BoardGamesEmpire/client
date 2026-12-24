import 'package:events/l10n/events_localizations_en.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

void main() {
  final l10n = EventsLocalizationsEn();

  String copy(
    String? code, {
    int? max,
    ChatRequest request = ChatRequest.send,
  }) => chatRefusalCopy(
    l10n,
    EventChatRefusedException(
      'SECRET',
      statusCode: 400,
      code: code,
      max: max,
    ),
    request: request,
  );

  test('every code the source names has words of its own', () {
    final said = {
      for (final code in [
        EventChatRefusedException.off,
        EventChatRefusedException.readNotAllowed,
        EventChatRefusedException.notFound,
        EventChatRefusedException.readOnly,
        EventChatRefusedException.postNotAllowed,
        EventChatRefusedException.muted,
        EventChatRefusedException.messageEmpty,
        EventChatRefusedException.tooManyMentions,
        EventChatRefusedException.replyNotFound,
        EventChatRefusedException.occurrenceNotFound,
        EventChatRefusedException.editNotAllowed,
        EventChatRefusedException.notAuthor,
        EventChatRefusedException.deleteNotAllowed,
        EventChatRefusedException.messageNotFound,
        EventChatRefusedException.messageDeleted,
        EventChatRefusedException.muteNotAllowed,
        EventChatRefusedException.attendeeNotFound,
        EventChatRefusedException.attendeeNotMutable,
        EventChatRefusedException.muteEndPast,
      ])
        copy(code),
    };

    expect(said, hasLength(19));
    expect(said, isNot(contains(l10n.eventsChatFailed)));
  });

  test(
    "says how many mentions a message takes, and never the server's words",
    () {
      expect(
        copy(EventChatRefusedException.tooManyMentions, max: 20),
        contains('20'),
      );
      expect(copy('EVENT_CHAT_NEW_CODE'), l10n.eventsChatFailed);
      expect(copy(null), l10n.eventsChatFailed);
    },
  );

  test('says before a retry what it leaves out', () {
    expect(
      copy(EventChatRefusedException.replyNotFound),
      contains('Trying again'),
    );
    expect(
      copy(EventChatRefusedException.occurrenceNotFound),
      contains('Trying again'),
    );
  });

  test('a read of a date that is gone offers no send', () {
    final read = copy(
      EventChatRefusedException.occurrenceNotFound,
      request: ChatRequest.read,
    );
    expect(read, l10n.eventsChatReadDateNotFound);
    expect(read, isNot(contains('sends')));
  });
}
