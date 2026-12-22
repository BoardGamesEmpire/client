import 'package:models/domain.dart';

/// Whether the event's screen offers its chat to the viewer (#1128).
///
/// Only people on the event have a chat to open, whoever else may read the
/// event itself. One a host has turned off is still offered to those who run
/// the event, whose rules turn it on again.
///
/// A viewer who isn't served the event's rules is offered the chat, and its
/// page says what the server does. Rules that don't mention a chat are from a
/// server that has none.
bool offersChat(EventDetail detail, {required String? viewerUserId}) {
  if (detail.snapshot.event.isLocalOnly) return false;
  final viewer = _viewerOn(detail, viewerUserId);
  if (viewer == null) return false;
  final policy = detail.snapshot.policy;
  if (policy == null) return true;
  return switch (policy.chatEnabled) {
    null => false,
    true => true,
    false => _runsChat(viewer.role),
  };
}

/// Whether the viewer's role on the event moderates its chat.
bool moderatesChat(EventDetail? detail, {required String? viewerUserId}) =>
    detail != null && _runsChat(_viewerOn(detail, viewerUserId)?.role);

/// The author of [message], for the viewer, who moderates the chat, to mute
/// (#1128). A mute is set on their row on the event, so there is none for
/// someone the [roster] doesn't name.
///
/// Null too for the viewer, and for those who run the event, whom the server
/// lets nobody mute.
EventAttendee? mutableAttendee(
  ChatMessage message,
  List<EventAttendee> roster, {
  required String? viewerUserId,
}) {
  final author = message.author?.id;
  if (author == null || viewerUserId == null || author == viewerUserId) {
    return null;
  }
  return roster
      .where((row) => row.userId == author && !_runsChat(row.role))
      .firstOrNull;
}

bool _runsChat(EventRole? role) => switch (role) {
  EventRole.host || EventRole.coHost || EventRole.moderator => true,
  _ => false,
};

/// The viewer's own row on the event. The roster can be unread, or a session
/// can name nobody yet, while the cache knows the viewer's row.
EventAttendee? _viewerOn(EventDetail detail, String? viewerUserId) {
  final own = detail.attendance;
  if (viewerUserId == null || own?.userId == viewerUserId) return own;
  return detail.snapshot.attendees
      ?.where((attendee) => attendee.userId == viewerUserId)
      .firstOrNull;
}
