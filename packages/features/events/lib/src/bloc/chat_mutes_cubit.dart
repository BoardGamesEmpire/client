import 'package:equatable/equatable.dart';
import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Where the host mutes of an event's chat stand (#1128).
final class ChatMutesState extends Equatable {
  const ChatMutesState({
    this.mutes,
    this.reading = false,
    this.readFailure,
    this.writing = const {},
    this.writeFailures = const {},
    this.lifted,
  });

  /// The mutes, newest first, as they were last read. Null until they are.
  final List<ChatMute>? mutes;

  final bool reading;

  /// Why the last read failed.
  final EventChatException? readFailure;

  /// The attendees a mute is being set on, or lifted from.
  final Set<String> writing;

  /// Why the last write on an attendee failed, by the attendee's id.
  final Map<String, EventChatException> writeFailures;

  /// Whose mute was lifted last.
  final ChatAuthor? lifted;

  ChatMutesState copyWith({
    List<ChatMute>? mutes,
    bool? reading,
    EventChatException? Function()? readFailure,
    Set<String>? writing,
    Map<String, EventChatException>? writeFailures,
    ChatAuthor? Function()? lifted,
  }) => ChatMutesState(
    mutes: mutes ?? this.mutes,
    reading: reading ?? this.reading,
    readFailure: readFailure == null ? this.readFailure : readFailure(),
    writing: writing ?? this.writing,
    writeFailures: writeFailures ?? this.writeFailures,
    lifted: lifted == null ? this.lifted : lifted(),
  );

  @override
  List<Object?> get props => [
    mutes,
    reading,
    readFailure,
    writing,
    writeFailures,
    lifted,
  ];

  /// Leaves out the people's names.
  @override
  String toString() =>
      'ChatMutesState(mutes: $mutes, reading: $reading, '
      'readFailure: $readFailure, writing: $writing, '
      'writeFailures: $writeFailures, lifted: ${lifted?.id})';
}

/// Reads, sets and lifts the host mutes of one event's chat (#1128).
///
/// The live topic tells only the muted person of a mute, so the list is as it
/// was when last read. Whatever shows it makes a cubit of its own, and reads.
///
/// `confirmSession` is asked before each request and before its answer is
/// used, as `EventChatBloc` does.
class ChatMutesCubit extends Cubit<ChatMutesState> {
  ChatMutesCubit({
    required this._eventId,
    required this._remote,
    this._confirmSession,
    this._onRefused,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.chat'),
       super(const ChatMutesState());

  final String _eventId;
  final EventChatRemoteDataSource _remote;
  final Future<bool> Function()? _confirmSession;

  /// Told of each refusal, which can be the chat's as a whole.
  final void Function(EventChatRefusedException refusal)? _onRefused;
  final BgeLogger _logger;

  /// Reads the mutes. A read that is out already serves.
  Future<void> read() async {
    if (isClosed || state.reading) return;
    emit(state.copyWith(reading: true, readFailure: () => null));
    final (mutes, failure) = await _ask(
      () => _remote.fetchMutes(_eventId),
      'Chat mutes not read',
    );
    if (isClosed) return;
    emit(
      state.copyWith(
        mutes: mutes,
        reading: false,
        readFailure: () => failure,
      ),
    );
  }

  /// Mutes the attendee until [until], or until a host lifts it, and answers
  /// the mute as it stands. Null where that failed.
  Future<ChatMute?> mute(String attendeeId, {DateTime? until}) => _write(
    attendeeId,
    () => _remote.mute(_eventId, attendeeId, until: until),
    'Chat mute not set',
  );

  /// Lifts [mute], and takes it off the list.
  Future<void> unmute(ChatMute mute) async {
    final id = mute.attendeeId;
    final lifted = await _write(id, () async {
      await _remote.unmute(_eventId, id);
      return true;
    }, 'Chat mute not lifted');
    if (lifted == null || isClosed) return;
    emit(
      state.copyWith(
        mutes: [
          for (final each in state.mutes ?? const <ChatMute>[])
            if (each.attendeeId != id) each,
        ],
        lifted: () => mute.user,
      ),
    );
  }

  /// Forgets why the last write on the attendee failed.
  void dismissFailure(String attendeeId) {
    if (isClosed || !state.writeFailures.containsKey(attendeeId)) return;
    emit(
      state.copyWith(
        writeFailures: Map.unmodifiable(
          {...state.writeFailures}..remove(attendeeId),
        ),
      ),
    );
  }

  Future<T?> _write<T extends Object>(
    String attendeeId,
    Future<T> Function() request,
    String what,
  ) async {
    if (isClosed || state.writing.contains(attendeeId)) return null;
    emit(
      state.copyWith(
        writing: Set.unmodifiable({...state.writing, attendeeId}),
        writeFailures: Map.unmodifiable(
          {...state.writeFailures}..remove(attendeeId),
        ),
        lifted: () => null,
      ),
    );
    final (answer, failure) = await _ask(request, what);
    if (isClosed) return answer;
    emit(
      state.copyWith(
        writing: Set.unmodifiable({...state.writing}..remove(attendeeId)),
        writeFailures: Map.unmodifiable({
          ...state.writeFailures,
          attendeeId: ?failure,
        }),
      ),
    );
    return answer;
  }

  /// The answer to [request], or why there is none.
  Future<(T?, EventChatException?)> _ask<T extends Object>(
    Future<T> Function() request,
    String what,
  ) async {
    try {
      if (!await _confirmed(what)) throw chatSessionNotConfirmed;
      final answer = await request();
      if (!await _confirmed(what)) throw chatSessionNotConfirmed;
      return (answer, null);
    } on Object catch (error, stackTrace) {
      final failure = chatFailureOf(
        error,
        stackTrace,
        logger: _logger,
        what: what,
      );
      if (failure is EventChatRefusedException && !isClosed) {
        _onRefused?.call(failure);
      }
      return (null, failure);
    }
  }

  Future<bool> _confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);
}
