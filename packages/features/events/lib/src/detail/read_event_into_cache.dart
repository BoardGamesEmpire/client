import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Reads the event [eventId] and writes it to the cache, for a page that needs
/// it there and shows no state of its own about the read, as a chat does
/// (#1441). Says whether it was read and written, and never throws: a failure,
/// a 404 included, is logged.
///
/// [markedStanding] says where a mark of the chat was last answered that the
/// user stands (#1439). It is asked just before the write, and where its read
/// position is further on than the read's own, it is written in its place: the
/// read was sent before the mark, and a mark saves nothing for an event the
/// cache doesn't hold yet. A read at least as far on, which may count what has
/// arrived since, is written as it came, and so is one with no standing.
///
/// [onRead] is told of the event as it was read, without that mark, just before
/// the write: where the user stood, which the cache may never say.
///
/// The session is confirmed before the request, and again before its answer is
/// written (#432). The answer goes under the ticket taken before the request,
/// so a copy the cache has a newer one of is skipped (#589).
///
/// `EventDetailBloc` has a read of its own, which also settles its screen.
Future<bool> readEventIntoCache({
  required EventRepository repository,
  required EventRemoteDataSource remote,
  required String eventId,
  Future<bool> Function()? confirmSession,
  ChatStanding? Function()? markedStanding,
  void Function(EventSnapshot read)? onRead,
  BgeLogger? logger,
}) async {
  final log = logger ?? BgeLogger('bge.events.read_into_cache');
  const stopped = 'Event not read into the cache';
  Future<bool> confirmed() =>
      sessionConfirmed(confirmSession, logger: log, stopped: stopped);

  try {
    if (!await confirmed()) return false;
    final ticket = repository.readTicket();
    final snapshot = await remote.fetchEvent(eventId);
    if (!await confirmed()) return false;
    onRead?.call(snapshot);
    return await repository.cacheEvent(
      _withMarked(snapshot, markedStanding?.call()),
      source: EventAccessSource.read,
      ticket: ticket,
    );
  } on Object catch (error, stackTrace) {
    log.warn(stopped, error: error, stackTrace: stackTrace);
    return false;
  }
}

/// [read], with [marked] for where the user stands in its chat where that is
/// further on than what it says.
EventSnapshot _withMarked(EventSnapshot read, ChatStanding? marked) {
  final attendance = read.attendance;
  final standing = attendance?.chat;
  if (attendance == null ||
      standing == null ||
      marked == null ||
      marked.lastReadSequence <= standing.lastReadSequence) {
    return read;
  }
  return read.copyWith(attendance: attendance.copyWith(chat: marked));
}
