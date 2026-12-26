import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// The time of the latest message of the first of [chatEntries].
final DateTime latestMessageAt = DateTime.utc(2026, 12, 20, 12);

/// The chat of the event `e<n>`, its latest message [n] minutes before
/// [latestMessageAt].
ChatListEntry chatEntry(
  int n, {
  String? title,
  ChatStanding standing = const ChatStanding(
    lastReadSequence: 1,
    unreadCount: 0,
  ),
  DateTime? lastMessageAt,
  DateTime? cancelledAt,
  DateTime? archivedAt,
}) => ChatListEntry(
  eventId: 'e$n',
  title: title ?? 'Event $n',
  lastMessageAt:
      lastMessageAt ?? latestMessageAt.subtract(Duration(minutes: n)),
  standing: standing,
  cancelledAt: cancelledAt,
  archivedAt: archivedAt,
);

/// The chats of `e0` to `e<count - 1>`, the latest message first.
List<ChatListEntry> chatEntries(int count) => [
  for (var i = 0; i < count; i++) chatEntry(i),
];

/// How many messages [bumpChat] has sent.
int _bumps = 0;

/// A new message in the chat of [eventId], which moves it to the top.
void bumpChat(List<ChatListEntry> chats, String eventId) {
  final index = chats.indexWhere((chat) => chat.eventId == eventId);
  chats[index] = chats[index].copyWith(
    lastMessageAt: latestMessageAt.add(Duration(minutes: ++_bumps)),
  );
}

/// The two things a reader of the list of chats asks of the repository
/// (#1441): it keeps each standing it is handed, and tells its listeners, as
/// the Drift one does.
class StandingsRepository extends Fake implements EventRepository {
  final _standings =
      StreamController<({String eventId, ChatStanding standing})>.broadcast();

  /// Each standing [cacheChatStanding] was handed.
  final List<({String eventId, ChatStanding standing})> saved = [];

  bool get listened => _standings.hasListener;

  /// A standing saved elsewhere, as the chat's own page saves one.
  void hear(String eventId, ChatStanding standing) =>
      _standings.add((eventId: eventId, standing: standing));

  @override
  Future<void> cacheChatStanding(String eventId, ChatStanding standing) async {
    saved.add((eventId: eventId, standing: standing));
    hear(eventId, standing);
  }

  @override
  Stream<({String eventId, ChatStanding standing})> watchChatStandings() =>
      _standings.stream;
}
