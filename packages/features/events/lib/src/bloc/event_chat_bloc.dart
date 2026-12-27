import 'dart:async';
import 'dart:math' as math;

import 'package:events/src/bloc/event_chat_event.dart';
import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/bloc/session_checked_reads.dart';
import 'package:events/src/chat/chat_reactions.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Follows one event's chat live, reads its history, sends to it, edits and
/// deletes messages in it (#1128), reacts to them (#1437), and tells who is
/// typing (#1438).
///
/// Nothing is stored on the device, and nothing here logs a message's text or
/// what anyone reacted with.
///
/// ## Reads
///
/// Opening follows the live topic and reads the newest messages at once. What
/// was missed since is read in one pass forward from the oldest message held,
/// which brings the edits and deletes as well as what is new:
///
/// - at each join. After an interruption that is the live layer's cue to catch
///   up. The first join needs it too: the first read went out before the
///   server took the subscribe, and nothing told of what came between.
/// - at a refresh.
///
/// A message missing between two held is read too, forward from the hole, once
/// it has been missing for [gapWait].
///
/// A pass is at most [maxForwardPages] pages, as the server takes 20 requests
/// a minute for one route. With more left than that, what is held is dropped
/// for the newest page ([EventChatState.restarted]): rows that weren't read
/// again could still show text that has been deleted.
///
/// One read is out at a time, the reads of older messages included, so none
/// brings a copy from before a pass that has finished. A cue that comes
/// during a pass runs one more after it.
///
/// A date chosen starts afresh, without waiting for the reads of the last one.
/// Their answers add no rows, but the deletes they tell of are kept.
///
/// ## Sends
///
/// They go one at a time, in the order pressed. One whose answer was lost may
/// be in the chat, so a retry repeats its key, and a message of the viewer's
/// with that key settles it, however it arrives.
///
/// ## Edits and deletes
///
/// They go at once, one at a time for each message. The answer is a copy of
/// the message like any other, so the newest revision holds, whichever comes
/// first. One whose answer was lost may have been made ([chatMayBeDone]), and
/// can be made again: the server changes nothing twice.
///
/// ## Reactions
///
/// One is shown as the viewer wishes it at once: [EventChatState.reacting]
/// holds the wish, over what the server has, until a request settles it. Each
/// message and emoji has one request out at a time, and a wish changed
/// meanwhile is sent after it, so the last one wins. A failure drops the wish,
/// which shows the reaction as the server last had it.
///
/// A request can outlast the chat it was made in, when that closes and opens
/// again. The next edit or delete of its message, or the next request for its
/// reaction, still waits for it: one that reached the server late would undo
/// it.
///
/// ## Typing
///
/// Another's frame shows them in [EventChatState.typing] for [typingShown]
/// from then, as nothing says that they stopped, or until a message of theirs
/// arrives. Nobody is shown while the live topic isn't live.
///
/// The viewer's own is signalled on the live topic, at most once in
/// [typingEvery], while that is live and says that they may post. The server
/// answers only to refuse it, and no one is told of that.
///
/// ## Access
///
/// A refusal that says there is no chat for this reader closes it: nothing of
/// anyone's messages is kept, the viewer's unsent ones included, as they
/// quote. A refresh then opens it again. The live topic can refuse a reader
/// whom REST still serves, so its [EventChatRefusedException.readNotAllowed]
/// only cues a read, which decides.
///
/// ## The session
///
/// On web a sign-in in another tab moves the session to another user (#432),
/// so `confirmSession` is asked before each request and before its answer is
/// used. A no fails the read or the send.
class EventChatBloc extends Bloc<EventChatEvent, EventChatState> {
  EventChatBloc({
    required this._eventId,
    required this._remote,
    required this._viewerUserId,
    required this._moderatesByRole,
    this._liveTopics,
    this._confirmSession,
    String? occurrenceId,
    this._now = DateTime.now,
    this._newKey = uuidV4,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.chat'),
       super(
         EventChatState(
           occurrenceId: occurrenceId,
           // Until the first event has run, "none" would be said aloud.
           live: _liveTopics == null ? ChatLive.none : ChatLive.connecting,
         ),
       ) {
    // Concurrent, the default: a read, a send and what the live topic says
    // don't wait for each other. The fields below order the reads among
    // themselves, and the sends.
    on<EventChatOpened>(_onOpened);
    on<EventChatOlderRequested>(_onOlderRequested);
    on<EventChatRefreshed>(_onRefreshed);
    on<EventChatDateChosen>(_onDateChosen);
    on<EventChatRoleHeard>(_onRoleHeard);
    on<EventChatSent>(_onSent);
    on<EventChatSendRetried>(_onSendRetried);
    on<EventChatSendDiscarded>(_onSendDiscarded);
    on<EventChatEdited>(_onEdited);
    on<EventChatDeleted>(_onDeleted);
    on<EventChatReactionToggled>(_onReactionToggled);
    on<EventChatWriteFailureDismissed>(_onWriteFailureDismissed);
    on<EventChatLiveHeard>(_onLiveHeard);
    on<EventChatGapDue>(_onGapDue);
    on<EventChatTyped>(_onTyped);
    on<EventChatTypingEnded>(_onTypingEnded);
    on<EventChatMuteStepDue>(_onMuteStepDue);
  }

  /// How many messages a read of the newest, or of older ones, asks for.
  static const int pageSize = 50;

  /// How many pages one pass forward reads before it gives up.
  static const int maxForwardPages = 5;

  /// How long a message may be missing before it is read. Frames can arrive
  /// out of order.
  static const Duration gapWait = Duration(seconds: 2);

  /// The longest one timer waits for a host mute's end. A browser's timer
  /// can't be set for longer than about 24 days: it fires at once.
  static const Duration muteStep = Duration(hours: 24);

  /// How long a frame shows its sender as typing.
  static const Duration typingShown = Duration(seconds: 6);

  /// The least time between two signals of the viewer's typing. The server
  /// drops one sent much sooner.
  static const Duration typingEvery = Duration(seconds: 3);

  /// The signal the chat's live topic takes.
  static const String _typingSignal = 'typing';

  /// The live topic's code for a chat this reader can't find.
  static const String _topicNotFound = 'LIVE_TOPIC_NOT_FOUND';

  final String _eventId;
  final EventChatRemoteDataSource _remote;
  final LiveTopics? _liveTopics;
  final Future<bool> Function()? _confirmSession;
  final String? Function() _viewerUserId;
  final bool Function() _moderatesByRole;
  final DateTime Function() _now;
  final String Function() _newKey;
  final BgeLogger _logger;

  /// The messages shown, whose reads end with it.
  late _View _view = _newView(state.occurrenceId);

  /// Which opening of the chat this is. A write's answer from before the chat
  /// closed is dropped.
  int _opening = 0;

  /// The follow of the live topic, and the listen on it.
  LiveTopicSubscription? _topic;
  StreamSubscription<LiveTopicEvent>? _following;

  /// Names the subscription followed, for [EventChatLiveHeard.follow].
  Object? _follow;

  /// How often the live topic has told of its state.
  int _topicStates = 0;

  /// The edits asked for and not known to be made: each message's revision as
  /// it was asked, and the text asked for.
  final Map<String, ({int since, String body})> _edits = {};

  /// The viewer's reactions whose wish changed after a request that may have
  /// been made: the message's revision as it was then held. That copy, or an
  /// older one, can be from before the request, and says nothing of it.
  final Map<ReactionKey, int> _unsureSince = {};

  /// The writes that are out, each until it settles: by a message's id for an
  /// edit or a delete, and by its [ReactionKey] for a reaction. Closing the
  /// chat keeps them, as the server may still make them.
  final Map<Object, Future<void>> _out = {};

  /// The others shown as typing, in the order they began: the number of the
  /// latest frame of each, and the timer that ends it.
  final Map<String, ({int frame, Timer ends})> _typists = {};

  /// How many typing frames have been heard.
  int _typingFrames = 0;

  /// When the viewer's typing was last signalled.
  DateTime? _typingSent;

  bool _sending = false;
  bool _closing = false;
  Timer? _gapTimer;
  Timer? _muteTimer;

  _View _newView(String? occurrenceId) => _View(
    occurrenceId,
    SessionCheckedReads(confirmSession: _confirmSession, logger: _logger),
  );

  // ── Opening and closing ──────────────────────────────────────────────

  Future<void> _onOpened(EventChatOpened event, Emitter<EventChatState> emit) =>
      _opening > 0 || _closing ? Future.value() : _open(emit);

  Future<void> _open(Emitter<EventChatState> emit) {
    _opening++;
    final follows = _startFollowing();
    emit(
      state.copyWith(
        access: ChatAccess.unknown,
        live: follows ? ChatLive.connecting : ChatLive.none,
        moderates: _moderatesByRole(),
        reading: true,
      ),
    );
    return _read(_Cue.catchUp, emit);
  }

  /// Has the viewer's role say whether they moderate, where the live topic
  /// doesn't.
  void _onRoleHeard(EventChatRoleHeard event, Emitter<EventChatState> emit) {
    if (_closing || state.topicState != null) return;
    emit(state.copyWith(moderates: _moderatesByRole()));
  }

  /// Closes the chat to the reader, and lets go of everyone's words.
  void _shut(ChatAccess access, Emitter<EventChatState> emit) {
    _opening++;
    _stopFollowing();
    _changeView(state.occurrenceId);
    _muteTimer?.cancel();
    _edits.clear();
    emit(
      EventChatState(
        access: access,
        occurrenceId: state.occurrenceId,
        moderates: _moderatesByRole(),
        arrived: state.arrived,
      ),
    );
  }

  /// Whether [failure] says there is no chat for this reader, in which case
  /// it closes.
  bool _shutBy(EventChatException failure, Emitter<EventChatState> emit) {
    final access = switch (failure) {
      EventChatRefusedException(:final code) => switch (code) {
        EventChatRefusedException.off => ChatAccess.off,
        EventChatRefusedException.readNotAllowed ||
        EventChatRefusedException.userRequired => ChatAccess.notAllowed,
        EventChatRefusedException.notFound => ChatAccess.notFound,
        _ => null,
      },
      _ => null,
    };
    if (access == null) return false;
    _shut(access, emit);
    return true;
  }

  Future<void> _onRefreshed(
    EventChatRefreshed event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing) return;
    if (state.access.isClosed) return _open(emit);

    var follows = false;
    if (_follow != null) {
      _liveTopics?.retry().ignore();
    } else {
      follows = _startFollowing();
    }
    // A write's refusal can be older than the topic's word, and with no topic
    // only a write can find out.
    const allowed = ChatPermission(allowed: true);
    emit(
      state.copyWith(
        live: follows ? ChatLive.connecting : null,
        post: state.topicState?.post ?? allowed,
        edit: state.topicState?.edit ?? allowed,
        restarted: false,
        // From the first change on: one that isn't reading would say that the
        // refresh is over.
        reading: true,
      ),
    );
    _watchMute(emit);
    await _read(_Cue.catchUp, emit);
  }

  Future<void> _onDateChosen(
    EventChatDateChosen event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing || event.occurrenceId == state.occurrenceId) return;

    _changeView(event.occurrenceId);
    final timeline = state.timeline.withoutRows();
    emit(
      state.copyWith(
        occurrenceId: () => event.occurrenceId,
        timeline: timeline,
        pending: _requoted(state.pending, timeline),
        reading: false,
        readingOlder: false,
        readFailure: () => null,
        olderFailure: () => null,
        restarted: false,
      ),
    );
    if (!state.access.isClosed) await _read(_Cue.catchUp, emit);
  }

  /// Ends the reads of the messages shown until now.
  void _changeView(String? occurrenceId) {
    _view.reads.startClosing();
    _view = _newView(occurrenceId);
    _gapTimer?.cancel();
    _gapTimer = null;
  }

  // ── The live topic ───────────────────────────────────────────────────

  /// Follows the chat's live topic, and answers whether there is one.
  bool _startFollowing() {
    _stopFollowing();
    final topics = _liveTopics;
    if (topics == null) return false;

    final LiveTopicSubscription subscription;
    try {
      subscription = topics.follow(eventChatTopic(_eventId));
      // What `follow` throws once the session has ended, and this page is on
      // its way out.
      // ignore: avoid_catching_errors
    } on StateError {
      return false;
    }
    final follow = Object();
    void hear(LiveTopicEvent? heard) {
      if (!_closing) add(EventChatLiveHeard(heard, follow: follow));
    }

    _follow = follow;
    _topic = subscription;
    // Cancelling the listen ends the follow.
    _following = subscription.events.listen(hear, onDone: () => hear(null));
    return true;
  }

  void _stopFollowing() {
    _forgetTypists();
    _follow = null;
    _topic = null;
    _following?.cancel().ignore();
    _following = null;
  }

  Future<void> _onLiveHeard(
    EventChatLiveHeard event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing || event.follow != _follow) return;

    switch (event.heard) {
      case LiveTopicJoined(state: final said):
        emit(
          state.copyWith(
            live: ChatLive.live,
            access: ChatAccess.open,
          ),
        );
        _applyTopicState(said, emit);
        await _read(_Cue.catchUp, emit);
      case LiveTopicStateChanged(state: final said):
        _applyTopicState(said, emit);
      case LiveTopicFrame() && final frame:
        if (chatTypingUser(frame) case final userId?) {
          _showTyping(userId, emit);
        } else if (chatFrameMessage(frame, eventId: _eventId)
            case final message?) {
          if (frame.event == 'chat:message_created') {
            _endTyping(message.author?.id, emit);
          }
          _takeOne(message, emit);
        }
      case LiveTopicInterrupted():
        _forgetTypists();
        emit(
          state.copyWith(live: ChatLive.interrupted, typing: const []),
        );
      case LiveTopicLost(code: EventChatRefusedException.off):
        _shut(ChatAccess.off, emit);
      case LiveTopicLost(code: _topicNotFound):
        _shut(ChatAccess.notFound, emit);
      case LiveTopicLost(:final code):
        _notFollowing(emit);
        if (code == EventChatRefusedException.readNotAllowed) {
          await _read(_Cue.catchUp, emit);
        }
      case null:
        _notFollowing(emit);
    }
  }

  void _notFollowing(Emitter<EventChatState> emit) {
    _stopFollowing();
    // What the topic last said may change now with nothing to tell of it.
    emit(
      state.copyWith(
        live: ChatLive.none,
        topicState: () => null,
        moderates: _moderatesByRole(),
        typing: const [],
      ),
    );
  }

  /// Applies the topic's state [said]. One that doesn't read changes nothing.
  void _applyTopicState(Object? said, Emitter<EventChatState> emit) {
    final topicState = ChatTopicState.tryParse(said);
    if (topicState == null) return;
    _topicStates++;
    emit(
      state.copyWith(
        topicState: () => topicState,
        post: topicState.post,
        edit: topicState.edit,
        moderates: topicState.moderates,
      ),
    );
    _watchMute(emit);
  }

  // ── Typing ───────────────────────────────────────────────────────────

  void _onTyped(EventChatTyped event, Emitter<EventChatState> emit) {
    // A write's refusal turns off `post` before the topic says so.
    if (_closing ||
        state.live != ChatLive.live ||
        !state.post.allowed ||
        state.topicState?.post.allowed != true) {
      return;
    }
    final now = _now();
    // Either way round, so that a clock set back stops nothing for long.
    if (_typingSent case final sent?
        when now.difference(sent).abs() < typingEvery) {
      return;
    }
    _typingSent = now;
    _topic?.signal(_typingSignal);
  }

  void _showTyping(String userId, Emitter<EventChatState> emit) {
    if (state.live != ChatLive.live || userId == _viewerUserId()) return;
    _typists[userId]?.ends.cancel();
    final frame = ++_typingFrames;
    // Put back under the same key, it keeps its place.
    _typists[userId] = (
      frame: frame,
      ends: Timer(typingShown, () {
        if (!_closing) add(EventChatTypingEnded(userId, frame));
      }),
    );
    emit(state.copyWith(typing: List.unmodifiable(_typists.keys)));
  }

  void _onTypingEnded(
    EventChatTypingEnded event,
    Emitter<EventChatState> emit,
  ) {
    if (_closing || _typists[event.userId]?.frame != event.heard) return;
    _endTyping(event.userId, emit);
  }

  void _endTyping(String? userId, Emitter<EventChatState> emit) {
    final typist = _typists.remove(userId);
    if (typist == null) return;
    typist.ends.cancel();
    emit(state.copyWith(typing: List.unmodifiable(_typists.keys)));
  }

  /// Lets go of everyone shown as typing, and of their timers.
  void _forgetTypists() {
    for (final typist in _typists.values) {
      typist.ends.cancel();
    }
    _typists.clear();
  }

  // ── The end of a host mute ───────────────────────────────────────────

  void _onMuteStepDue(
    EventChatMuteStepDue event,
    Emitter<EventChatState> emit,
  ) {
    if (!_closing) _watchMute(emit);
  }

  /// Allows posting and editing once a host mute's end has passed, which
  /// nothing announces, or waits a step of the time left until the sooner end.
  ///
  /// An end can be that of a write's refusal, taken while the topic was
  /// interrupted, and the topic can have told of a longer mute. Then the
  /// topic's word is what is left, and its end is waited for.
  void _watchMute(Emitter<EventChatState> emit) {
    _muteTimer?.cancel();
    _muteTimer = null;
    final ends = [?_muteEnd(state.post), ?_muteEnd(state.edit)];
    if (ends.isEmpty) return;

    final now = _now();
    bool ended(ChatPermission permission) {
      final end = _muteEnd(permission);
      return end != null && !end.isAfter(now);
    }

    if (!ended(state.post) && !ended(state.edit)) {
      final left = ends.reduce((a, b) => a.isBefore(b) ? a : b).difference(now);
      _muteTimer = Timer(left < muteStep ? left : muteStep, () {
        if (!_closing) add(const EventChatMuteStepDue());
      });
      return;
    }
    ChatPermission lifted(ChatPermission permission) =>
        ended(permission) ? const ChatPermission(allowed: true) : permission;

    final said = switch (state.topicState) {
      null => null,
      final said => ChatTopicState(
        post: lifted(said.post),
        edit: lifted(said.edit),
        mayDeleteOwn: said.mayDeleteOwn,
        moderates: said.moderates,
      ),
    };
    emit(
      state.copyWith(
        post: ended(state.post)
            ? said?.post ?? const ChatPermission(allowed: true)
            : null,
        edit: ended(state.edit)
            ? said?.edit ?? const ChatPermission(allowed: true)
            : null,
        topicState: () => said,
      ),
    );
    // Its end is still to come, if it has one, so this goes round once.
    _watchMute(emit);
  }

  static DateTime? _muteEnd(ChatPermission permission) =>
      permission.refusal == EventChatRefusedException.muted
      ? permission.mutedUntil
      : null;

  // ── Reads ────────────────────────────────────────────────────────────

  Future<void> _onOlderRequested(
    EventChatOlderRequested event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing || state.readingOlder || !state.timeline.hasOlder) return;
    emit(state.copyWith(restarted: false));
    await _read(_Cue.older, emit);
  }

  Future<void> _onGapDue(
    EventChatGapDue event,
    Emitter<EventChatState> emit,
  ) async {
    if (!_closing && _gap != null) await _read(_Cue.gap, emit);
  }

  /// The last message before one that is missing, or null. Under a date
  /// there is no telling.
  int? get _gap => _view.occurrenceId == null && state.timeline.hasRead
      ? state.timeline.firstGapAfter(_view.readThrough)
      : null;

  /// The sequence up to which a reader at the newest message has all the
  /// server serves them (#1439): the newest held, or the last before a message
  /// still to be read. Null until the history has been read.
  ///
  /// A message the server withholds is a hole that never fills, so it stops
  /// counting once it has been asked for.
  int? get readableThrough =>
      state.timeline.hasRead ? _gap ?? state.timeline.newest : null;

  /// Has the messages that are missing read, unless they come by themselves.
  void _watchGap() {
    // After a failed read the reader is offered a retry, which reads them.
    if (_gap == null || state.readFailure != null) {
      _gapTimer?.cancel();
      _gapTimer = null;
      return;
    }
    _gapTimer ??= Timer(gapWait, () {
      _gapTimer = null;
      if (!_closing) add(const EventChatGapDue());
    });
  }

  Future<void> _read(_Cue cue, Emitter<EventChatState> emit) {
    final view = _view..due.add(cue);
    emit(
      cue == _Cue.older
          ? state.copyWith(readingOlder: true)
          : state.copyWith(reading: true),
    );
    return view.reads.run(view, (view) => _readDue(view, emit));
  }

  Future<void> _readDue(_View view, Emitter<EventChatState> emit) async {
    while (!view.reads.closing && view.due.isNotEmpty) {
      // Older messages last, as they go before the oldest then held.
      if (view.due.length == 1 && view.due.remove(_Cue.older)) {
        await _readOlder(view, emit);
        continue;
      }
      if (view.due.contains(_Cue.catchUp)) view.behind = true;
      view.due.removeAll(const [_Cue.catchUp, _Cue.gap]);
      final failure = await _catchUp(view, emit);
      if (view.reads.closing) return;
      if (failure == null) {
        view.behind = false;
      } else if (_shutBy(failure, emit)) {
        return;
      }
      emit(
        state.copyWith(
          access: failure == null ? ChatAccess.open : null,
          reading:
              view.due.contains(_Cue.catchUp) || view.due.contains(_Cue.gap),
          readFailure: () => failure,
        ),
      );
      _watchGap();
    }
  }

  /// Reads what [view] may have missed, and answers why it couldn't.
  Future<EventChatException?> _catchUp(
    _View view,
    Emitter<EventChatState> emit,
  ) async {
    final held = state.timeline;
    final int after;
    if (!held.hasRead || held.messages.isEmpty) {
      return _readNewest(view, emit, restarts: false);
    } else if (view.behind) {
      // With nothing older unread, one below the oldest held can still be
      // missing: written while the first page was read, its frame lost.
      after = held.hasOlder ? held.oldest! - 1 : 0;
    } else if (_gap case final gap?) {
      after = gap;
    } else {
      return null;
    }

    final read = <ChatMessage>[];
    // The rows go in once, at the end, so that a pass that gives up shows the
    // reader one change, not one a page. What each page says is known as it
    // arrives: a frame can say something newer before the next one does.
    void take({required bool complete}) {
      _take(read, state.timeline.withRows(read), emit);
      view.readTo([
        // All that was held when the pass went out was in the chat by then.
        if (complete) held.newest!,
        for (final message in read) message.sequence,
      ]);
    }

    var from = after;
    for (var pages = 0; pages < maxForwardPages; pages++) {
      final ChatPage? page;
      try {
        page = await _fetch(
          view,
          emit,
          after: from,
          limit: EventChatRemoteDataSource.maxPageSize,
        );
      } on EventChatException catch (failure) {
        // What was read before it stands, and no hole is left in it.
        take(complete: false);
        return failure;
      }
      if (page == null) return null;
      _learn(page.messages, emit);
      read.addAll(page.messages);
      if (!page.hasMore || page.messages.isEmpty) {
        take(complete: true);
        return null;
      }
      from = page.messages.last.sequence;
    }
    final failure = await _readNewest(view, emit, restarts: true);
    if (failure != null) take(complete: false);
    return failure;
  }

  /// Reads the newest page: the first, or, when it [restarts], in place of
  /// what is held.
  Future<EventChatException?> _readNewest(
    _View view,
    Emitter<EventChatState> emit, {
    required bool restarts,
  }) async {
    final asked = state.timeline.newest ?? 0;
    final ChatPage? page;
    try {
      page = await _fetch(view, emit, limit: pageSize);
    } on EventChatException catch (failure) {
      return failure;
    }
    if (page == null) return null;

    final (:messages, :hasMore) = page;
    final timeline = state.timeline;
    _take(
      messages,
      restarts
          ? timeline.withRestart(messages, hasOlder: hasMore, asked: asked)
          : timeline.withPage(messages, hasOlder: hasMore),
      emit,
    );
    view.readTo([for (final message in messages) message.sequence]);
    if (restarts) emit(state.copyWith(restarted: true));
    return null;
  }

  Future<void> _readOlder(_View view, Emitter<EventChatState> emit) async {
    final oldest = state.timeline.oldest;
    EventChatException? failure;
    if (oldest != null && state.timeline.hasOlder) {
      try {
        final page = await _fetch(
          view,
          emit,
          before: oldest,
          limit: pageSize,
        );
        if (page == null) return;
        _take(
          page.messages,
          state.timeline.withPage(page.messages, hasOlder: page.hasMore),
          emit,
        );
      } on EventChatException catch (error) {
        if (view.reads.closing || _shutBy(error, emit)) return;
        failure = error;
      }
    }
    emit(state.copyWith(readingOlder: false, olderFailure: () => failure));
  }

  /// A page of [view]'s messages, or null once it isn't shown. Throws nothing
  /// but an [EventChatException].
  ///
  /// What a page says is kept where another date is shown by the time it
  /// arrives, as a message of it may be quoted there.
  Future<ChatPage?> _fetch(
    _View view,
    Emitter<EventChatState> emit, {
    required int limit,
    int? before,
    int? after,
  }) async {
    if (!await _confirmed('Chat messages not read')) {
      return view.reads.closing ? null : throw chatSessionNotConfirmed;
    }
    if (view.reads.closing) return null;

    final opening = _opening;
    try {
      final page = await _remote.fetchMessages(
        _eventId,
        before: before,
        after: after,
        occurrenceId: view.occurrenceId,
        limit: limit,
      );
      // Once the page or the chat has closed, nobody's words are kept.
      bool ended() => _closing || opening != _opening;
      if (ended()) return null;
      if (!await _confirmed('Chat messages dropped')) {
        throw chatSessionNotConfirmed;
      }
      if (!view.reads.closing) return page;
      if (!ended()) _learn(page.messages, emit);
      return null;
    } on Object catch (error, stackTrace) {
      if (view.reads.closing) return null;
      throw _asFailure(error, stackTrace, 'Chat messages not read');
    }
  }

  // ── What arrives ─────────────────────────────────────────────────────

  /// Keeps what [messages] say of themselves and of those they quote, and
  /// shows none that wasn't.
  void _learn(List<ChatMessage> messages, Emitter<EventChatState> emit) {
    final timeline = state.timeline.withKnown(messages);
    emit(
      state.copyWith(
        timeline: timeline,
        pending: _requoted(state.pending, timeline),
      ),
    );
  }

  /// Takes a message from a frame, or from the answer to the send [answers].
  /// One of another date than the one shown adds no row, but a quote of it
  /// may be shown.
  void _takeOne(
    ChatMessage message,
    Emitter<EventChatState> emit, {
    String? answers,
  }) {
    final date = _view.occurrenceId;
    _take(
      [message],
      state.timeline.withMessage(
        message,
        addRow: date == null || message.occurrence?.id == date,
      ),
      emit,
      answers: answers,
    );
    _watchGap();
  }

  /// Shows [timeline], which holds [incoming].
  void _take(
    List<ChatMessage> incoming,
    ChatTimeline timeline,
    Emitter<EventChatState> emit, {
    String? answers,
  }) {
    final viewer = _viewerUserId();
    bool isViewers(ChatMessage message) =>
        (viewer != null && message.author?.id == viewer) ||
        (answers != null && message.clientRequestId == answers);

    var arrived = 0;
    if (state.timeline.hasRead) {
      final held = {for (final message in state.timeline.messages) message.id};
      arrived = timeline.messages.reversed
          // Below it, what wasn't held is history.
          .takeWhile((message) => message.sequence > _view.readThrough)
          .where((message) => !held.contains(message.id) && !isViewers(message))
          .length;
    }
    final settled = {
      ?answers,
      for (final message in incoming)
        if (isViewers(message)) message.clientRequestId,
    };
    emit(
      state.copyWith(
        timeline: timeline,
        pending: _requoted([
          for (final message in state.pending)
            if (!settled.contains(message.key)) message,
        ], timeline),
        writeFailure: _isDone(state.writeFailure, timeline) ? () => null : null,
        moderates: state.topicState?.moderates ?? _moderatesByRole(),
        arrived: state.arrived + arrived,
      ),
    );
  }

  /// Whether [timeline] says that what [failure] is about was made after all,
  /// or no longer matters. Its answer was lost, or someone else deleted the
  /// message.
  bool _isDone(ChatWriteFailure? failure, ChatTimeline timeline) {
    if (failure == null) return false;
    final id = failure.messageId;
    final message = _heldIn(timeline, id);
    final deleted = message?.isDeleted ?? false;
    // Whether the viewer's reaction is there, or not, as [on] has it.
    bool shows({required bool on}) {
      final emoji = failure.emoji;
      if (message == null || emoji == null) return false;
      final since = _unsureSince[(messageId: id, emoji: emoji)];
      if (since != null && message.revision <= since) return false;
      return on ==
          (message.reactions ?? const []).any(
            (each) =>
                each.emoji == emoji && each.userIds.contains(_viewerUserId()),
          );
    }

    return switch (failure.write) {
      ChatWrite.delete => deleted,
      ChatWrite.edit => switch (_edits[id]) {
        (:final since, :final body) => timeline.showsEdit(
          id,
          since: since,
          body: body,
        ),
        null => false,
      },
      ChatWrite.react => deleted || shows(on: true),
      ChatWrite.unreact => deleted || shows(on: false),
    };
  }

  static ChatMessage? _heldIn(ChatTimeline timeline, String id) =>
      timeline.messages.where((message) => message.id == id).firstOrNull;

  /// [pending], each quoting the message it answers as [timeline] holds it.
  static List<PendingChatMessage> _requoted(
    List<PendingChatMessage> pending,
    ChatTimeline timeline,
  ) => List.unmodifiable([
    for (final message in pending)
      switch (message.replyTo) {
        null => message,
        final quote => message.copyWith(
          replyTo: () {
            final held = timeline.messages
                .where((each) => each.id == quote.id)
                .firstOrNull;
            return held == null
                ? quote.copyWith(body: null, author: null)
                : chatQuoteOf(held);
          },
        ),
      },
  ]);

  // ── Sends ────────────────────────────────────────────────────────────

  Future<void> _onSent(
    EventChatSent event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing || state.access.isClosed) return;
    final message = PendingChatMessage(
      key: _newKey(),
      draft: event.draft,
      replyTo: event.replyTo,
      occurrenceId: event.occurrenceId ?? state.occurrenceId,
      startedAt: _now(),
    );
    emit(
      state.copyWith(
        pending: _requoted([...state.pending, message], state.timeline),
      ),
    );
    await _sendAll(emit);
  }

  Future<void> _onSendRetried(
    EventChatSendRetried event,
    Emitter<EventChatState> emit,
  ) async {
    final failed = _pendingOf(event.key);
    if (_closing || failed?.failure == null) return;

    // These two would be refused again, and nothing was sent, so the same
    // key can go without what was refused.
    final code = switch (failed!.failure) {
      EventChatRefusedException(:final code) => code,
      _ => null,
    };
    final again = failed.copyWith(
      failure: () => null,
      replyTo: code == EventChatRefusedException.replyNotFound
          ? () => null
          : null,
      occurrenceId: code == EventChatRefusedException.occurrenceNotFound
          ? () => null
          : null,
    );
    emit(
      state.copyWith(
        // Last, as it goes after any still waiting.
        pending: List.unmodifiable([..._pendingWithout(event.key), again]),
      ),
    );
    await _sendAll(emit);
  }

  void _onSendDiscarded(
    EventChatSendDiscarded event,
    Emitter<EventChatState> emit,
  ) {
    if (_closing || _pendingOf(event.key)?.failure == null) return;
    emit(
      state.copyWith(pending: List.unmodifiable(_pendingWithout(event.key))),
    );
  }

  PendingChatMessage? _pendingOf(String key) =>
      state.pending.where((message) => message.key == key).firstOrNull;

  Iterable<PendingChatMessage> _pendingWithout(String key) =>
      state.pending.where((message) => message.key != key);

  Future<void> _sendAll(Emitter<EventChatState> emit) async {
    if (_sending) return;
    _sending = true;
    try {
      while (!_closing) {
        final next = state.pending
            .where((message) => message.failure == null)
            .firstOrNull;
        if (next == null) return;
        await _send(next, emit);
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _send(
    PendingChatMessage message,
    Emitter<EventChatState> emit,
  ) async {
    final opening = _opening;
    ChatMessage? sent;
    late final EventChatException failure;
    var topicStates = _topicStates;
    try {
      if (!await _confirmed('Chat message not sent')) {
        throw chatSessionNotConfirmed;
      }
      if (_closing || opening != _opening) return;
      topicStates = _topicStates;
      final answer = await _remote.send(
        _eventId,
        body: message.draft.toBody(),
        clientRequestId: message.key,
        replyToId: message.replyTo?.id,
        occurrenceId: message.occurrenceId,
      );
      if (!await _confirmed('Chat answer dropped')) {
        throw chatSessionNotConfirmed;
      }
      sent = answer;
    } on Object catch (error, stackTrace) {
      failure = _asFailure(error, stackTrace, 'Chat message not sent');
    }
    if (_closing || opening != _opening) return;

    if (sent != null) {
      return _takeOne(sent, emit, answers: message.key);
    }
    if (_shutBy(failure, emit)) return;
    emit(
      state.copyWith(
        // None, where a frame has settled it.
        pending: List.unmodifiable([
          for (final each in state.pending)
            if (each.key == message.key)
              each.copyWith(
                failure: () => failure,
                mayBeSent: _mayBeSent(failure, before: each.mayBeSent),
              )
            else
              each,
        ]),
      ),
    );
    _applyRefusal(failure, emit, topicStates: topicStates);
  }

  /// Notes what [failure], a write's, says the viewer may no longer do. The
  /// server refuses an edit for whatever refuses a post, and for a reason of
  /// its own.
  ///
  /// [topicStates] is [_topicStates] as the write was sent.
  void _applyRefusal(
    EventChatException failure,
    Emitter<EventChatState> emit, {
    required int topicStates,
  }) {
    if (failure case EventChatRefusedException(
      code: final code &&
          (EventChatRefusedException.muted ||
              EventChatRefusedException.readOnly ||
              EventChatRefusedException.postNotAllowed ||
              EventChatRefusedException.editNotAllowed),
      :final mutedUntil,
    )) {
      // A followed topic tells of every change. Once it has spoken since the
      // write was sent, the refusal can be from before its last word, and if
      // it isn't, the topic will say so. Where it says no, it says why.
      final followed = state.live == ChatLive.live ? state.topicState : null;
      if (followed != null && topicStates != _topicStates) return;
      final refused = ChatPermission(
        allowed: false,
        refusal: code,
        mutedUntil: mutedUntil,
      );
      final keepsPost =
          code == EventChatRefusedException.editNotAllowed ||
          followed?.post.allowed == false;
      emit(
        state.copyWith(
          post: keepsPost ? null : refused,
          edit: followed?.edit.allowed == false ? null : refused,
        ),
      );
      _watchMute(emit);
    }
  }

  /// Whether a message may be in the chat after a try that ended in [failure],
  /// where it may have been [before] that try.
  ///
  /// The server looks for one with the same key before it checks anything
  /// else, so a refusal of the chat's own says that there is none.
  static bool _mayBeSent(EventChatException failure, {required bool before}) =>
      failure is! EventChatRefusedException &&
      (before || chatMayBeDone(failure));

  // ── Edits, deletes and reactions ─────────────────────────────────────

  Future<void> _onEdited(EventChatEdited event, Emitter<EventChatState> emit) {
    final held = _heldIn(state.timeline, event.id);
    if (held != null && !state.writing.contains(event.id)) {
      _edits[event.id] = (since: held.revision, body: event.body);
    }
    return _write(
      event.id,
      ChatWrite.edit,
      () => _remote.edit(_eventId, event.id, body: event.body),
      emit,
      what: 'Chat message not edited',
    );
  }

  Future<void> _onDeleted(
    EventChatDeleted event,
    Emitter<EventChatState> emit,
  ) => _write(
    event.id,
    ChatWrite.delete,
    () => _remote.delete(_eventId, event.id),
    emit,
    what: 'Chat message not deleted',
  );

  void _onWriteFailureDismissed(
    EventChatWriteFailureDismissed event,
    Emitter<EventChatState> emit,
  ) {
    if (!_closing) emit(state.copyWith(writeFailure: () => null));
  }

  Future<void> _write(
    String id,
    ChatWrite write,
    Future<ChatMessage> Function() request,
    Emitter<EventChatState> emit, {
    required String what,
  }) async {
    if (_closing || state.access.isClosed || state.writing.contains(id)) return;
    emit(
      state.copyWith(
        writing: Set.unmodifiable({...state.writing, id}),
        writeFailure: () => null,
      ),
    );

    if (!await _untilFree(id)) return;
    final answer = await _ask(request, about: id, what: what);
    if (answer == null) return;
    final (:message, :failure, :topicStates) = answer;
    if (message != null) {
      _edits.remove(id);
      _takeOne(message, emit);
    } else if (_shutBy(failure!, emit)) {
      return;
    }
    emit(
      state.copyWith(
        writing: Set.unmodifiable({...state.writing}..remove(id)),
        writeFailure: _failureToShow(
          failure,
          (exception) => ChatWriteFailure(
            messageId: id,
            write: write,
            exception: exception,
          ),
        ),
      ),
    );
    if (failure != null) {
      await _learnFrom(failure, emit, topicStates: topicStates);
    }
  }

  Future<void> _onReactionToggled(
    EventChatReactionToggled event,
    Emitter<EventChatState> emit,
  ) async {
    if (_closing || state.access.isClosed || _viewerUserId() == null) return;
    final EventChatReactionToggled(:messageId, :emoji) = event;
    final message = _heldIn(state.timeline, messageId);
    if (message == null || message.isDeleted || message.reactions == null) {
      return;
    }
    final key = (messageId: messageId, emoji: emoji);
    final isOut = state.reacting.containsKey(key);
    emit(
      state.copyWith(
        reacting: Map.unmodifiable({...state.reacting, key: event.on}),
        writeFailure: (state.writeFailure?.write.isReaction ?? false)
            ? () => null
            : null,
      ),
    );
    // The request that is out sends the new wish once it is answered.
    if (isOut) return;

    // Whether an answer since the server's last was lost, so that nobody knows
    // what it has.
    var unsure = false;
    _unsureSince.remove(key);
    if (!await _untilFree(key)) return;
    while (true) {
      final on = state.reacting[key]!;
      final answer = await _ask(
        () => on
            ? _remote.react(_eventId, messageId, emoji)
            : _remote.unreact(_eventId, messageId, emoji),
        about: key,
        what: on ? 'Chat reaction not added' : 'Chat reaction not removed',
      );
      if (answer == null) return;
      final (message: written, :failure, :topicStates) = answer;
      if (written != null) {
        _takeOne(written, emit);
      } else if (_shutBy(failure!, emit)) {
        return;
      }

      unsure = failure != null && (unsure || chatMayBeDone(failure));
      final changed = state.reacting[key] != on;
      if (failure == null) {
        _unsureSince.remove(key);
      } else if (changed && unsure) {
        _unsureSince[key] =
            (_heldIn(state.timeline, messageId) ?? message).revision;
        _applyRefusal(failure, emit, topicStates: topicStates);
      }
      if (changed && (failure == null || unsure)) continue;
      emit(
        state.copyWith(
          reacting: Map.unmodifiable({...state.reacting}..remove(key)),
          // Where the wish has changed, what failed leaves the server as the
          // viewer now wants it.
          writeFailure: changed
              ? null
              : _failureToShow(
                  failure,
                  (exception) => ChatWriteFailure(
                    messageId: messageId,
                    write: on ? ChatWrite.react : ChatWrite.unreact,
                    exception: exception,
                    emoji: emoji,
                  ),
                ),
        ),
      );
      if (failure != null) {
        await _learnFrom(failure, emit, topicStates: topicStates);
      }
      return;
    }
  }

  /// Waits for the write [about] the same thing that an earlier opening of the
  /// chat left out. Answers false once this one has closed.
  Future<bool> _untilFree(Object about) async {
    final opening = _opening;
    await _out[about];
    return !_closing && opening == _opening;
  }

  /// Asks the server for a change to a message, noted in [_out] as [about]
  /// until it settles. Answers the message as it then stands, or why it wasn't
  /// made, with [_topicStates] as it was asked; or null once the chat has
  /// closed, though it may have opened again.
  Future<
    ({ChatMessage? message, EventChatException? failure, int topicStates})?
  >
  _ask(
    Future<ChatMessage> Function() request, {
    required Object about,
    required String what,
  }) async {
    final opening = _opening;
    bool ended() => _closing || opening != _opening;

    ChatMessage? message;
    EventChatException? failure;
    var topicStates = _topicStates;
    try {
      if (!await _confirmed(what)) throw chatSessionNotConfirmed;
      if (ended()) return null;
      topicStates = _topicStates;
      final settled = Completer<void>();
      _out[about] = settled.future;
      final ChatMessage answer;
      try {
        answer = await request();
      } finally {
        _out.remove(about)?.ignore();
        settled.complete();
      }
      if (!await _confirmed('Chat answer dropped')) {
        throw chatSessionNotConfirmed;
      }
      message = answer;
    } on Object catch (error, stackTrace) {
      failure = _asFailure(error, stackTrace, what);
    }
    return ended()
        ? null
        : (message: message, failure: failure, topicStates: topicStates);
  }

  /// For [EventChatState.copyWith]: what [describe] makes of [failure], or
  /// null to leave the one there, as when nothing failed or the chat shows
  /// that it was made after all.
  ChatWriteFailure Function()? _failureToShow(
    EventChatException? failure,
    ChatWriteFailure Function(EventChatException exception) describe,
  ) {
    if (failure == null) return null;
    final described = describe(failure);
    return _isDone(described, state.timeline) ? null : () => described;
  }

  /// Notes what [failure], a write's, says of the viewer and of the message.
  Future<void> _learnFrom(
    EventChatException failure,
    Emitter<EventChatState> emit, {
    required int topicStates,
  }) async {
    _applyRefusal(failure, emit, topicStates: topicStates);
    if (failure case EventChatRefusedException(
      code: EventChatRefusedException.messageDeleted,
    )) {
      // No frame has said so, or the row would.
      await _read(_Cue.catchUp, emit);
    }
  }

  // ── Shared ───────────────────────────────────────────────────────────

  Future<bool> _confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);

  /// Logs [error] and answers it as a failure to show.
  EventChatException _asFailure(
    Object error,
    StackTrace stackTrace,
    String what,
  ) => chatFailureOf(error, stackTrace, logger: _logger, what: what);

  @override
  Future<void> close() {
    _closing = true;
    _view.reads.startClosing();
    _gapTimer?.cancel();
    _muteTimer?.cancel();
    _stopFollowing();
    return super.close();
  }
}

/// What a read is asked for.
enum _Cue { catchUp, gap, older }

/// One date's messages, or the whole chat's, as they are read.
final class _View {
  _View(this.occurrenceId, this.reads);

  final String? occurrenceId;
  final SessionCheckedReads<_View> reads;

  /// The reads asked for and not started.
  final Set<_Cue> due = {};

  /// Whether a pass forward from the oldest held is owed. It is until one
  /// succeeds.
  bool behind = false;

  /// The sequence up to which the server has been asked for every message, so
  /// that one missing below it is one it withholds.
  int readThrough = 0;

  /// Raises [readThrough] to the highest of [sequences].
  void readTo(List<int> sequences) =>
      readThrough = sequences.fold(readThrough, math.max);
}
