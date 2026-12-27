import 'dart:async';
import 'dart:math';

import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:events/src/messages/messages_event.dart';
import 'package:events/src/messages/messages_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Pages through the event chats the user takes part in (#1441), the one with
/// the latest message first. The rows are read from the server and kept here
/// alone.
///
/// ## Reading
///
/// A load reads page 1. A refresh reads in one go as many rows as have been
/// asked for, up to [EventChatRemoteDataSource.maxPageSize], and shows them in
/// place of every row held, so the reader keeps their place. More reads the
/// page after the rows asked for.
///
/// Chats move up as messages arrive, so a page can repeat a row already held:
/// it is dropped, and the held one keeps its place. That is also why the rows
/// *asked for* are counted, and not those held.
///
/// A load, a refresh or a change of filter drops the answer of every read
/// before it, More included. A More is ignored while any read is out, and with
/// no page after the rows asked for.
///
/// A failed load is [MessagesStatus.loadFailed]. A failed refresh or More
/// keeps the rows, and says so in the state.
///
/// ## Standings
///
/// Each row shows the best standing known for its event, from the pages and
/// from those saved elsewhere, as [ChatStanding.replaces] ranks them: a page
/// answered before the chat was read can't bring its count back. One heard
/// while the page was out is weighed by [ChatStanding.mergedWith] instead, as
/// either count can be the later. For each row a page brings, the best is
/// saved, which is how the rest of the app hears of it.
///
/// ## The session
///
/// `confirmSession` is asked before each request and before its answer is
/// used (#432). A no fails the read.
class MessagesBloc extends Bloc<MessagesEvent, MessagesState> {
  MessagesBloc({
    required this._remote,
    required this._repository,
    this._confirmSession,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.messages'),
       super(const MessagesState()) {
    on<MessagesLoadRequested>(
      (event, emit) => _load(emit, includeArchived: state.includeArchived),
    );
    on<MessagesRefreshRequested>(_onRefresh);
    on<MessagesMoreRequested>(_onMore);
    on<MessagesArchivedChanged>(_onArchivedChanged);
    on<MessagesStandingHeard>(_onStandingHeard);
    _heard = _repository.watchChatStandings().listen((heard) {
      if (!isClosed) {
        add(MessagesStandingHeard(heard.eventId, heard.standing));
      }
    });
  }

  /// The rows one page holds.
  static const int pageSize = 25;

  final EventChatRemoteDataSource _remote;
  final EventRepository _repository;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  late final StreamSubscription<({String eventId, ChatStanding standing})>
  _heard;

  /// Counts the reads that replace the rows, so an answer can tell that a
  /// later one has taken its place.
  int _listing = 0;

  /// How many rows have been asked for, a multiple of [pageSize].
  int _asked = 0;

  /// The best standing known for each event's chat.
  final Map<String, ChatStanding> _standings = {};

  /// The events whose standing changed by one heard since the last read
  /// started. This bloc's own saves, heard back, change nothing.
  final Set<String> _heardSinceRead = {};

  Future<void> _load(
    Emitter<MessagesState> emit, {
    required bool includeArchived,
  }) async {
    final listing = ++_listing;
    final loading = MessagesState(includeArchived: includeArchived);
    // A bloc's first emit is not compared with its initial state, so the
    // spinner it starts on is not emitted again.
    if (state != loading) emit(loading);
    try {
      final page = await _read(
        page: 1,
        limit: pageSize,
        includeArchived: includeArchived,
      );
      if (_dropped(listing)) return;
      _asked = pageSize;
      emit(
        state.copyWith(
          status: MessagesStatus.loaded,
          chats: _listed(page.items),
          hasMore: page.meta.hasMore,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (_dropped(listing)) return;
      final failure = _failureOf(error, stackTrace);
      emit(
        state.copyWith(
          status: MessagesStatus.loadFailed,
          failure: () => failure,
        ),
      );
    }
  }

  Future<void> _onRefresh(
    MessagesRefreshRequested event,
    Emitter<MessagesState> emit,
  ) async {
    if (state.status != MessagesStatus.loaded) {
      return _load(emit, includeArchived: state.includeArchived);
    }
    final listing = ++_listing;
    final limit = min(_asked, EventChatRemoteDataSource.maxPageSize);
    // A More still out is dropped, so it no longer says it loads.
    emit(state.copyWith(refreshing: true, loadingMore: false));
    try {
      final page = await _read(
        page: 1,
        limit: limit,
        includeArchived: state.includeArchived,
      );
      if (_dropped(listing)) return;
      _asked = limit;
      emit(
        state.copyWith(
          chats: _listed(page.items),
          hasMore: page.meta.hasMore,
          refreshing: false,
          refreshFailed: false,
          moreFailed: false,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (_dropped(listing)) return;
      _failureOf(error, stackTrace);
      emit(state.copyWith(refreshing: false, refreshFailed: true));
    }
  }

  Future<void> _onMore(
    MessagesMoreRequested event,
    Emitter<MessagesState> emit,
  ) async {
    if (state.status != MessagesStatus.loaded ||
        !state.hasMore ||
        state.refreshing ||
        state.loadingMore) {
      return;
    }
    final listing = _listing;
    emit(state.copyWith(loadingMore: true, moreFailed: false));
    try {
      final page = await _read(
        page: _asked ~/ pageSize + 1,
        limit: pageSize,
        includeArchived: state.includeArchived,
      );
      if (_dropped(listing)) return;
      _asked += pageSize;
      emit(
        state.copyWith(
          chats: _listed(page.items, held: state.chats),
          hasMore: page.meta.hasMore,
          loadingMore: false,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (_dropped(listing)) return;
      _failureOf(error, stackTrace);
      emit(state.copyWith(loadingMore: false, moreFailed: true));
    }
  }

  Future<void> _onArchivedChanged(
    MessagesArchivedChanged event,
    Emitter<MessagesState> emit,
  ) async {
    if (event.include == state.includeArchived) return;
    await _load(emit, includeArchived: event.include);
  }

  void _onStandingHeard(
    MessagesStandingHeard event,
    Emitter<MessagesState> emit,
  ) {
    final known = _standings[event.eventId];
    final best = _note(event.eventId, event.standing);
    if (best != known) _heardSinceRead.add(event.eventId);
    emit(
      state.copyWith(
        chats: [
          for (final chat in state.chats)
            if (chat.eventId == event.eventId)
              chat.copyWith(standing: best)
            else
              chat,
        ],
      ),
    );
  }

  /// Whether the answer to the read of [listing] is to be dropped: a later
  /// read has taken its place, or the page has gone.
  bool _dropped(int listing) => isClosed || listing != _listing;

  Future<PaginatedResult<ChatListEntry>> _read({
    required int page,
    required int limit,
    required bool includeArchived,
  }) async {
    _heardSinceRead.clear();
    if (!await _confirmed('Event chats not read')) {
      throw chatSessionNotConfirmed;
    }
    final answer = await _remote.fetchChats(
      page: page,
      limit: limit,
      includeArchived: includeArchived,
    );
    if (!await _confirmed('Event chats dropped')) throw chatSessionNotConfirmed;
    return answer;
  }

  Future<bool> _confirmed(String stopped) =>
      sessionConfirmed(_confirmSession, logger: _logger, stopped: stopped);

  EventChatException _failureOf(Object error, StackTrace stackTrace) =>
      chatFailureOf(
        error,
        stackTrace,
        logger: _logger,
        what: 'Event chats not read',
      );

  /// The rows [held] and, below them, those of [page] for events not held,
  /// each with the best standing known. Notes what [page] says, and saves the
  /// best for each of its rows.
  List<ChatListEntry> _listed(
    List<ChatListEntry> page, {
    List<ChatListEntry> held = const [],
  }) {
    for (final chat in page) {
      final best = _note(
        chat.eventId,
        _heardSinceRead.contains(chat.eventId)
            ? chat.standing.mergedWith(_standings[chat.eventId])
            : chat.standing,
      );
      unawaited(_save(chat.eventId, best));
    }
    final seen = <String>{};
    return [
      for (final chat in [...held, ...page])
        if (seen.add(chat.eventId))
          chat.copyWith(standing: _standings[chat.eventId]!),
    ];
  }

  /// Keeps [standing] where it takes the place of the one known for
  /// [eventId], and answers the one that now stands.
  ChatStanding _note(String eventId, ChatStanding standing) {
    final known = _standings[eventId];
    return standing.replaces(known) ? _standings[eventId] = standing : known!;
  }

  /// Saves where the user stands in one chat, for the rest of the app.
  Future<void> _save(String eventId, ChatStanding standing) async {
    try {
      await _repository.cacheChatStanding(eventId, standing);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Chat standing not saved',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> close() {
    unawaited(_heard.cancel());
    return super.close();
  }
}
