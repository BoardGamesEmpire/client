import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/chat_mutes_cubit.dart';
import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_event.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_date_choice.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/chat/chat_draft_controller.dart';
import 'package:events/src/chat/chat_emoji_button.dart';
import 'package:events/src/chat/chat_emoji_popup.dart';
import 'package:events/src/chat/chat_mention_suggestions.dart';
import 'package:events/src/chat/chat_message_menu.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_modal_guard.dart';
import 'package:events/src/chat/chat_more_actions.dart';
import 'package:events/src/chat/chat_mute_dialog.dart';
import 'package:events/src/chat/chat_muted_banner.dart';
import 'package:events/src/chat/chat_mutes_popup.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_new_divider.dart';
import 'package:events/src/chat/chat_offer.dart';
import 'package:events/src/chat/chat_reactions.dart';
import 'package:events/src/chat/chat_reactors_popup.dart';
import 'package:events/src/chat/chat_read_marker.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:events/src/chat/chat_status_line.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_typing_line.dart';
import 'package:events/src/chat/chat_write_failed_banner.dart';
import 'package:events/src/detail/read_event_into_cache.dart';
import 'package:events/src/widgets/confirm_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart' hide ConnectionState;
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One event's chat (#1128).
///
/// The newest message is at the foot, over the field to write one in, and
/// older ones go up from there. An [EventChatBloc] of the page's own reads the
/// chat, follows it live and writes to it. The event's name, its dates and its
/// roster come from the cache: the chat needs none of them to work.
///
/// Where the cache holds no event as the page opens, or one with no roster,
/// the page reads it into the cache once, with [eventRemote] (#1441). The read
/// shows nothing of its own.
///
/// ## The reader's place
///
/// Someone who has scrolled up is reading, so an arrival moves nothing: it is
/// held back, and a button in the footer counts what is. Pressing it, going
/// back to the foot, or sending shows them. The page keeps only the sequence
/// it shows up to, and never a list of its own, so an edit or a delete reaches
/// a message held back as it does any other. What changes the height of a row
/// below them, such as an edit, moves nothing either: see [BgePage.reverse].
///
/// ## What has been read
///
/// The server is told how far the reader has read (#1439): up to the newest
/// message, while the page is the one on top, the app is in the foreground and
/// the list is at its foot, and no date is chosen. A [ChatReadMarker] sends
/// it, saves what the server answers in the cache, and asks once more as the
/// page closes where messages were left unseen.
///
/// A line says "New messages" above the first one that was unread as the page
/// opened, by the first cached event that says where the reader was, or by the
/// page's own read of the event. The viewer's own and deleted messages don't
/// count, nor does one that arrives after the whole chat was first read.
/// Opened on one date, the page reads the rest only as the date is cleared,
/// and what is unread then counts: until then nothing says what the other
/// dates hold. Once placed it stays above that message until the page closes,
/// a delete of the message included; a date chosen hides it meanwhile.
///
/// ## Editing
///
/// The field that writes a message also changes one, with the message's text
/// in it. What the viewer had begun to write is put aside meanwhile, and comes
/// back however the edit ends.
///
/// ## When the chat closes
///
/// A refusal, or a host turning the chat off, takes everyone's words off the
/// page: the messages, the quote in the field, a dialog about a message, and
/// the people who are muted.
/// An edit goes too, since its text is a message's. What the viewer had typed
/// of a new message is kept, for if the chat opens again.
class EventChatScreen extends StatelessWidget {
  const EventChatScreen({
    required this.eventId,
    required this.repository,
    required this.remote,
    required this.viewerUserId,
    required this.onOpenLink,
    this.eventRemote,
    this.liveTopics,
    this.confirmSession,
    this.date,
    this.onDateChanged,
    this.onOpenPerson,
    this.inputMethodComposing,
    this.now,
    super.key,
  });

  static const Key loadingKey = Key('event_chat.loading');
  static const Key retryKey = Key('event_chat.retry');
  static const Key emptyKey = Key('event_chat.empty');

  /// Key on the page's words when there is no chat for the reader.
  static const Key closedKey = Key('event_chat.closed');

  static const Key refreshKey = Key('event_chat.refresh');
  static const Key olderKey = Key('event_chat.older');
  static const Key olderFailedKey = Key('event_chat.older_failed');
  static const Key startKey = Key('event_chat.start');
  static const Key staleKey = Key('event_chat.stale');
  static const Key staleRetryKey = Key('event_chat.stale_retry');
  static const Key restartedKey = Key('event_chat.restarted');

  /// Keys on the banner about an edit, a delete or a reaction that failed.
  static const Key writeFailedKey = Key('event_chat.write_failed');
  static const Key writeFailedDismissKey = Key(
    'event_chat.write_failed_dismiss',
  );

  /// Keys on the buttons of the dialog that asks before a delete.
  static const Key deleteKeepKey = Key('event_chat.delete_keep');
  static const Key deleteConfirmKey = Key('event_chat.delete_confirm');

  /// Key on the button of the menu that someone who moderates has, with
  /// [refreshKey] and [mutedPeopleKey] in it.
  static const Key moreActionsKey = Key('event_chat.more_actions');

  /// Key on what opens the people who are muted.
  static const Key mutedPeopleKey = Key('event_chat.muted_people');

  /// Keys on the banner that says someone is now muted.
  static const Key mutedKey = Key('event_chat.muted');
  static const Key mutedDismissKey = Key('event_chat.muted_dismiss');

  /// Key on the button that counts the messages held back.
  static const Key newMessagesKey = Key('event_chat.new_messages');

  /// Key on the row of the message with [id]. One the viewer sent keeps the
  /// key it had while it was sent.
  static Key messageKey(String id) => Key('event_chat.message_$id');

  /// Key on the line above the first message that was unread (#1439).
  static const Key newDividerKey = Key('event_chat.new_divider');

  /// The event, by the id its route carried.
  final String eventId;

  /// The user-session event repository.
  final EventRepository repository;

  /// The per-server chat client. Without one the page says there is no chat.
  final EventChatRemoteDataSource? remote;

  /// The per-server event client, which reads an event the cache lacks
  /// (#1441). Without one the page shows what the cache holds.
  final EventRemoteDataSource? eventRemote;

  /// The session's live topics, or null where there are none.
  final LiveTopics? liveTopics;

  /// Whether the session is still the user [repository] belongs to (#432).
  /// Null, as on native, is always yes.
  final Future<bool> Function()? confirmSession;

  final String? Function() viewerUserId;

  /// The date the route asks for, or null for the whole chat.
  final String? date;

  /// Called when the page shows another date, or with null the whole chat, for
  /// the route to follow.
  final void Function(BuildContext context, String? date)? onDateChanged;

  /// Opens a link in a message, outside the app.
  final void Function(Uri uri) onOpenLink;

  /// Opens a person's profile. Without it a name opens nothing.
  final void Function(BuildContext context, UserProfileSeed person)?
  onOpenPerson;

  /// Whether the platform says an input method is composing text. See
  /// [ChatComposer.inputMethodComposing].
  final bool Function()? inputMethodComposing;

  /// The clock. Defaults to the device's.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final remote = this.remote;
    if (remote == null) {
      final l10n = EventsLocalizations.of(context);
      return BgePage(
        title: Text(l10n.eventsChatTitle),
        centerVertically: true,
        child: const _Closed(ChatAccess.notFound),
      );
    }
    return _ChatPage(
      // go_router keeps this page when only the id changes, and one event's
      // chat must not show under another's.
      key: ValueKey<String>(eventId),
      screen: this,
      remote: remote,
    );
  }
}

class _ChatPage extends StatefulWidget {
  const _ChatPage({required this.screen, required this.remote, super.key});

  final EventChatScreen screen;
  final EventChatRemoteDataSource remote;

  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> {
  final ScrollController _scroll = ScrollController();
  final ChatDraftController _text = ChatDraftController();
  final FocusNode _field = FocusNode(debugLabel: 'EventChatScreen.field');
  final FocusNode _newMessages = FocusNode(
    debugLabel: 'EventChatScreen.newMessages',
  );
  final FocusNode _dismiss = FocusNode(debugLabel: 'EventChatScreen.dismiss');
  final FocusNode _dismissMuted = FocusNode(
    debugLabel: 'EventChatScreen.dismissMuted',
  );

  final FocusNode _more = FocusNode(debugLabel: 'EventChatScreen.more');

  /// Around the refresh button, or the menu that takes its place.
  final FocusNode _corner = FocusNode(
    debugLabel: 'EventChatScreen.corner',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// The buttons of the messages' menus, by the message's id.
  final BgeFocusNodeRegistry<String> _menus = BgeFocusNodeRegistry(
    debugLabel: 'EventChatScreen.menu',
  );

  /// Around the reactions to each message, by its id.
  final BgeFocusNodeRegistry<String> _reactions = BgeFocusNodeRegistry(
    debugLabel: 'EventChatScreen.reactions',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// The event's id, as the server knows it.
  late final String _eventId;
  late final EventChatBloc _bloc;
  late final StreamSubscription<EventDetail?> _watching;
  late final ChatReadMarker _marker;
  late final AppLifecycleListener _lifecycle;

  /// Whether the page is the one on top: of its own navigator, and of any
  /// outside it (#1012).
  bool _onTop = true;

  /// Whether a look at what the reader can see follows the next frame.
  bool _lookDue = false;

  /// How far the chat was read as the page opened, or null where neither a
  /// cached event nor the page's own read of it has said.
  int? _readAtOpening;

  /// The newest sequence at the first read of the whole chat, or null before
  /// it. What arrives later gets no line. A date's read doesn't set it: the
  /// chat's newest may be another date's.
  int? _newestAtOpening;

  /// The sequence of the message the new messages begin at, or null while it
  /// isn't known. It is looked for until found, and then kept.
  int? _firstNew;

  /// Whether the cache has answered, which is when a read of the event is
  /// decided on.
  bool _cacheAnswered = false;

  /// The cached event, or null while the cache holds none.
  EventDetail? get _event => _cached.value;
  final ValueNotifier<EventDetail?> _cached = ValueNotifier(null);

  /// While the reader has scrolled up, the last sequence the list shows. Null
  /// shows everything.
  int? _shownThrough;

  /// The keys of the messages sent from this page.
  final Set<String> _pendingKeys = {};

  /// The message being answered, by id. Its words are looked up as they are
  /// drawn, so none are kept here.
  String? _replyToId;

  /// The message that one taken back answered, for while it isn't held here.
  /// It has no words.
  ChatQuote? _takenReply;

  /// The date that a message taken back was for, until another is chosen or
  /// the field is emptied.
  String? _takenDate;

  /// The state's `occurrenceId` as the page last saw it.
  String? _dateShown;

  /// The edit the field is for, or null while it is for a new message.
  _Edit? _editing;

  /// The mute the viewer has just set, until they have seen it or gone on.
  ChatMute? _muted;

  /// The viewer's last reaction from this page, for a screen reader.
  ({int count, String words})? _reacted;

  /// The last failure that a pop-up over the page told of. Once it has gone,
  /// the page's own banner of it would be read again.
  ChatWriteFailure? _failureTold;

  /// The state's `writing` as the page last saw it.
  Set<String> _writing = const {};

  /// Whether the page last offered the menu of someone who moderates.
  bool _moderated = false;

  /// Whether the reader asked for the read that is running.
  bool _refreshing = false;

  EventChatScreen get _screen => widget.screen;
  DateTime _now() => (_screen.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final repository = _screen.repository;
    // Opened from a detail that followed a reconcile, the route still
    // carries the old id (#499).
    _eventId = repository.reconciledEventId(_screen.eventId) ?? _screen.eventId;
    _dateShown = _screen.date;
    _text.addListener(_onText);
    // Held apart from the widget: a mark can outlast the page.
    final eventId = _eventId;
    final remote = widget.remote;
    _marker = ChatReadMarker(
      send: (sequence) => remote.markRead(eventId, sequence),
      save: (standing) => repository.cacheChatStanding(eventId, standing),
      confirmSession: _screen.confirmSession,
    );
    _lifecycle = AppLifecycleListener(onResume: _lookAfterFrame);
    _bloc = EventChatBloc(
      eventId: _eventId,
      remote: widget.remote,
      liveTopics: _screen.liveTopics,
      confirmSession: _screen.confirmSession,
      viewerUserId: () => _screen.viewerUserId(),
      moderatesByRole: _moderatesByRole,
      occurrenceId: _screen.date,
      now: _now,
    )..add(const EventChatOpened());
    _watching = repository
        .watchEvent(_eventId)
        .listen(
          _onEvent,
          // The page only goes without names.
          onError: (Object _) {},
        );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // All register, so this runs again as the page is covered and uncovered,
    // and as the device goes and comes back: a mark that failed offline is
    // sent again then, with no live topic to say that anything changed.
    BgeConnectivityScope.offlineOf(context);
    _onTop =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        (BgeOuterRoute.maybeOf(context)?.current ?? true);
    _lookAfterFrame();
  }

  @override
  void didUpdateWidget(_ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final date = _screen.date;
    if (date == oldWidget.screen.date) return;
    if (!_isNoChoice(date)) {
      _bloc.add(EventChatDateChosen(date));
      return;
    }
    // The route can't be told while it is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _screen.date == date) _choose(null);
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    // Not awaited: the last mark goes on after the page has.
    final state = _bloc.state;
    unawaited(
      _marker.close(
        newest: state.occurrenceId == null ? state.timeline.newest : null,
      ),
    );
    unawaited(_watching.cancel());
    unawaited(_bloc.close());
    _scroll.dispose();
    _text.dispose();
    _editing?.text.dispose();
    _field.dispose();
    _newMessages.dispose();
    _dismiss.dispose();
    _dismissMuted.dispose();
    _more.dispose();
    _corner.dispose();
    _menus.dispose();
    _reactions.dispose();
    _cached.dispose();
    super.dispose();
  }

  // ── The event ────────────────────────────────────────────────────────

  List<EventAttendee> get _roster => _event?.snapshot.attendees ?? const [];

  bool _moderatesByRole() =>
      moderatesChat(_event, viewerUserId: _screen.viewerUserId());

  /// The dates to choose between: none for an event with fewer than two.
  List<EventOccurrence> get _dates {
    final dates = _event?.snapshot.occurrences ?? const <EventOccurrence>[];
    return dates.length < 2 ? const [] : dates;
  }

  /// Whether [date] is known not to be one of [_dates]. One that isn't the
  /// event's, or its only one, would narrow the chat with nothing on the page
  /// to widen it again.
  bool _isNoChoice(String? date) =>
      date != null &&
      // Only the roster says that the rest of the event has been read.
      _event?.snapshot.attendees != null &&
      !_dates.any((each) => each.id == date);

  void _onEvent(EventDetail? event) {
    if (!_cacheAnswered) {
      _cacheAnswered = true;
      unawaited(_readIfMissing(event));
    }
    // Once a mark is answered, the cache may say what this page wrote.
    if (!_marker.hasAnswered) _readAtOpening ??= event?.chat?.lastReadSequence;
    setState(() => _cached.value = event);
    // The bloc asks for the role as it reads, which can be before this.
    _bloc.add(const EventChatRoleHeard());
    if (_isNoChoice(_bloc.state.occurrenceId)) _choose(null);
  }

  /// Reads the event where the cache held none as the page opened, or one with
  /// no roster, as one cached from a list has (#1441): without it the page has
  /// no name for the event, nobody to mention and no mute to offer. The chat's
  /// own read says whether there is a chat, so a failure here shows nowhere.
  Future<void> _readIfMissing(EventDetail? held) async {
    final remote = _screen.eventRemote;
    if (remote == null) return;
    if (held != null &&
        (held.snapshot.event.isLocalOnly || held.snapshot.attendees != null)) {
      return;
    }
    // The marker, not the page, which may have gone by the time it is asked.
    final marker = _marker;
    await readEventIntoCache(
      repository: _screen.repository,
      remote: remote,
      eventId: _eventId,
      confirmSession: _screen.confirmSession,
      markedStanding: () => marker.answeredStanding,
      onRead: _onRead,
    );
  }

  /// Takes where the reader was from the page's own [read] of the event: the
  /// cache is given a mark answered meanwhile in its place.
  void _onRead(EventSnapshot read) {
    if (!mounted) return;
    setState(() => _readAtOpening ??= read.attendance?.chat?.lastReadSequence);
  }

  void _choose(String? date) {
    _bloc.add(EventChatDateChosen(date));
    _screen.onDateChanged?.call(context, date);
  }

  // ── The reader's place ───────────────────────────────────────────────

  bool _onScrolled(Notification notification) {
    final (metrics, depth) = switch (notification) {
      ScrollNotification(:final metrics, :final depth) => (metrics, depth),
      ScrollMetricsNotification(:final metrics, :final depth) => (
        metrics,
        depth,
      ),
      _ => (null, 0),
    };
    // The list's own: the footer scrolls too, and so does the field.
    if (metrics == null || depth != 0 || !_isList(metrics)) return false;

    final away = metrics.pixels > metrics.minScrollExtent + _atFoot;
    if (away) {
      // No change yet: what is shown is what was.
      _shownThrough ??= _bloc.state.timeline.newest ?? 0;
    } else if (_shownThrough != null) {
      _afterLayout(() {
        setState(() => _shownThrough = null);
        _lookAfterFrame();
      });
    }
    return false;
  }

  /// How far from the foot still counts as there, for a scroll that rounds.
  static const double _atFoot = 1;

  static bool _isList(ScrollMetrics metrics) =>
      metrics.axisDirection == AxisDirection.up;

  /// Runs [change] now, or after the frame when it is being laid out.
  void _afterLayout(VoidCallback change) {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      change();
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) change();
    });
  }

  /// Shows everything, from the newest.
  void _toNewest() {
    setState(() => _shownThrough = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _lookAfterFrame();
  }

  // ── What has been read ───────────────────────────────────────────────

  /// Tells the marker, after the next frame, what the reader has in front of
  /// them.
  void _lookAfterFrame() {
    if (_lookDue) return;
    _lookDue = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _lookDue = false;
        if (mounted) _look();
      })
      ..ensureVisualUpdate();
  }

  void _look() {
    final state = _bloc.state;
    final app = WidgetsBinding.instance.lifecycleState;
    if (!_onTop ||
        _shownThrough != null ||
        state.occurrenceId != null ||
        state.access.isClosed ||
        (app != null && app != AppLifecycleState.resumed)) {
      return;
    }
    if (_bloc.readableThrough case final sequence?) _marker.seen(sequence);
  }

  /// The sequence of the message the line sits above, or null for no line.
  int? _lineAt(EventChatState state) {
    // A date's messages aren't the chat's: the line comes back with the rest.
    if (state.occurrenceId != null) return null;
    return _firstNew ??= _findFirstNew(state.timeline);
  }

  /// The first message that was unread as the page opened, where [timeline]
  /// can tell.
  int? _findFirstNew(ChatTimeline timeline) {
    final read = _readAtOpening;
    final newest = _newestAtOpening;
    // Before the history is read, a message held came by itself, and need not
    // be the first of anything.
    if (read == null || newest == null || !timeline.hasRead) return null;
    // Until the one after what was read would be held, there is no telling
    // which is first.
    if (timeline.hasOlder && (timeline.oldest ?? newest) > read + 1) {
      return null;
    }
    return timeline.messages
        .where(
          (message) =>
              message.sequence > read &&
              message.sequence <= newest &&
              !message.isDeleted &&
              !_isViewers(message),
        )
        .firstOrNull
        ?.sequence;
  }

  // ── What the viewer does ─────────────────────────────────────────────

  void _refresh() {
    setState(() => _refreshing = true);
    _bloc.add(const EventChatRefreshed());
  }

  void _send(ChatDraft draft) {
    if (_editing case final edit?) {
      // Once one was asked for, only a save says what the message now holds.
      if (edit.asked == null && draft == edit.began.trimmed()) {
        return _endEdit();
      }
      final body = draft.toBody();
      edit.asked = (
        since: _held(_bloc.state.timeline, edit.id)?.revision ?? 0,
        body: body,
      );
      _bloc.add(EventChatEdited(edit.id, body));
      return;
    }
    _bloc.add(
      EventChatSent(
        draft,
        replyTo: _answered(_bloc.state.timeline),
        occurrenceId: _takenDate,
      ),
    );
    setState(() {
      _replyToId = null;
      _takenDate = null;
      _muted = null;
    });
    _toNewest();
  }

  void _reply(ChatMessage message) {
    _endEdit();
    setState(() => _replyToId = message.id);
    _focusFieldAfterMenu();
  }

  /// Focuses the field once the menu has given focus back to its button.
  void _focusFieldAfterMenu() => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (mounted) _field.requestFocus();
    })
    ..ensureVisualUpdate();

  void _startEdit(ChatMessage message) {
    if (message.isDeleted) return;
    final draft = ChatDraft.fromMessage(
      message,
      _names(_bloc.state).mention,
    );
    // From one edit to another, what was begun before the first.
    _endEdit();
    setState(() {
      _editing = _Edit(message.id, began: draft, replyToId: _replyToId);
      _replyToId = null;
    });
    _focusFieldAfterMenu();
  }

  /// Has the field write a new message again, from where that was left.
  void _endEdit() {
    final edit = _editing;
    if (edit == null) return;
    setState(() {
      _editing = null;
      _replyToId = edit.replyToId;
    });
    // The field has it until this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) => edit.text.dispose());
    if (_failedToChange(_bloc.state, edit.id)) {
      _bloc.add(const EventChatWriteFailureDismissed());
    }
  }

  /// Whether the last write to fail was an edit or a delete of the message
  /// with [id]. A reaction to it is neither, and says nothing of the edit.
  static bool _failedToChange(EventChatState state, String id) =>
      switch (state.writeFailure) {
        ChatWriteFailure(:final messageId, :final write) =>
          messageId == id && !write.isReaction,
        null => false,
      };

  /// Whether an edit is on its way. The field is its until the answer: should
  /// it fail, the text is still there to send again.
  bool _isSaving(EventChatState state) => state.writing.contains(_editing?.id);

  void _cancelEdit() {
    final id = _editing?.id;
    _endEdit();
    final menu = id == null ? null : _menus[id];
    focusAndShow(nodeTakesFocus(menu) ? menu! : _field);
  }

  Future<void> _delete(ChatMessage message) async {
    final l10n = EventsLocalizations.of(context);
    final author = message.author;
    final confirmed = await showConfirmDialog(
      context,
      title: _isViewers(message)
          ? l10n.eventsChatDeleteOwnTitle
          : author == null
          ? l10n.eventsChatDeleteUnnamedTitle
          : l10n.eventsChatDeleteTitle(author.name),
      body: l10n.eventsChatDeleteBody,
      keepLabel: l10n.eventsChatDeleteKeep,
      confirmLabel: l10n.eventsChatDelete,
      destructive: true,
      keepKey: EventChatScreen.deleteKeepKey,
      confirmKey: EventChatScreen.deleteConfirmKey,
      wrap: (dialog) => ChatModalGuard(
        bloc: _bloc,
        isOver: (state) =>
            state.access.isClosed ||
            (_held(state.timeline, message.id)?.isDeleted ?? false),
        child: dialog,
      ),
    );
    if (!mounted) return;
    if (confirmed) {
      if (_editing?.id == message.id) _endEdit();
      _bloc.add(EventChatDeleted(message.id));
    }
    // The button that opened it can have gone.
    _handOnFrom(message.sequence);
  }

  /// [message]'s reactions as they are shown, or null where its server has
  /// none.
  List<ChatReaction>? _reactionsTo(ChatMessage message, EventChatState state) =>
      shownReactions(
        message,
        viewerId: _screen.viewerUserId(),
        reacting: state.reacting,
      );

  /// What the viewer can do with emoji to [message], or null for nothing: it is
  /// gone, its server has no reactions, or nobody knows whose they would be.
  ///
  /// The page tells a screen reader of each reaction that [tells] is true of,
  /// which without one is all of them.
  ChatEmojiRow? _emojiOn(
    BuildContext context,
    ChatMessage? message,
    EventChatState state, {
    bool Function({required bool on})? tells,
  }) {
    final viewer = _screen.viewerUserId();
    if (viewer == null ||
        message == null ||
        message.isDeleted ||
        state.access.isClosed) {
      return null;
    }
    final shown = _reactionsTo(message, state);
    if (shown == null) return null;
    return ChatEmojiRow(
      own: {
        for (final reaction in shown)
          if (reaction.userIds.contains(viewer)) reaction.emoji,
      },
      enabled: state.post.allowed,
      why: _whyNoPosts(context, state),
      onToggle: (emoji, {required on}) => _react(
        message.id,
        emoji,
        on: on,
        tell: tells == null || tells(on: on),
      ),
      onMore: () => unawaited(_moreEmoji(message)),
    );
  }

  /// Why the viewer may not post, and so not react either. Null while they
  /// may.
  String? _whyNoPosts(BuildContext context, EventChatState state) {
    final post = state.post;
    if (post.allowed) return null;
    final l10n = EventsLocalizations.of(context);
    final until = post.mutedUntil;
    return chatPostingRefusal(
          l10n,
          post.refusal,
          until: until == null ? null : _names(state).when(context, until),
        ) ??
        l10n.eventsChatPostNotAllowed;
  }

  void _react(
    String id,
    String emoji, {
    required bool on,
    required bool tell,
  }) {
    if (!mounted) return;
    _bloc.add(EventChatReactionToggled(id, emoji, on: on));
    if (!tell) return;
    final l10n = EventsLocalizations.of(context);
    setState(
      () => _reacted = (
        count: (_reacted?.count ?? 0) + 1,
        words: chatReactedWords(l10n, emoji, on: on),
      ),
    );
  }

  Future<void> _moreEmoji(ChatMessage message) async {
    if (!mounted) return;
    await showChatEmoji(
      context,
      bloc: _bloc,
      emoji: (context, state) =>
          _emojiOn(context, _held(state.timeline, message.id), state),
    );
    if (mounted) _handOnFrom(message.sequence);
  }

  Future<void> _openReaction(ChatMessage message, String emoji) async {
    ChatMessage? held(EventChatState state) =>
        state.access.isClosed ? null : _held(state.timeline, message.id);
    List<ChatReaction> reactions(EventChatState state) => switch (held(state)) {
      null => const [],
      final message => _reactionsTo(message, state) ?? const [],
    };
    ChatWriteFailure? failure(EventChatState state) =>
        switch (state.writeFailure) {
          final failure?
              when failure.write.isReaction &&
                  failure.messageId == message.id =>
            failure,
          _ => null,
        };
    if (failure(_bloc.state) case final failure?) _onFailureTold(failure);
    await showChatReactors(
      context,
      bloc: _bloc,
      pressed: emoji,
      viewerId: _screen.viewerUserId(),
      names: _names,
      reactions: reactions,
      row: (context, state) => _emojiOn(
        context,
        held(state),
        state,
        tells: ({required on}) => closesReactors(reactions(state), on: on),
      ),
      roster: _cached,
      failure: failure,
      onFailureTold: _onFailureTold,
    );
    // The reaction that opened it can have gone.
    if (mounted) _handOnFrom(message.sequence);
  }

  void _onFailureTold(ChatWriteFailure failure) {
    if (mounted) setState(() => _failureTold = failure);
  }

  /// The host mutes of this chat, for one dialog or pop-up, which closes them.
  ChatMutesCubit _mutes() => ChatMutesCubit(
    eventId: _eventId,
    remote: widget.remote,
    confirmSession: _screen.confirmSession,
    onRefused: (refusal) {
      switch (refusal.code) {
        case EventChatRefusedException.off ||
            EventChatRefusedException.readNotAllowed ||
            EventChatRefusedException.userRequired ||
            EventChatRefusedException.notFound:
          // About the chat itself, so the page hears it from the chat.
          if (mounted) _bloc.add(const EventChatRefreshed());
      }
    },
  );

  /// Whether the chat is open and the viewer moderates it.
  static bool _moderates(EventChatState state) =>
      state.moderates && !state.access.isClosed;

  Widget _whileModerating(Widget modal) => ChatModalGuard(
    bloc: _bloc,
    isOver: (state) => !_moderates(state),
    child: modal,
  );

  Future<void> _mute(ChatMessage message, EventAttendee attendee) async {
    final name = ChatNames.author(
      EventsLocalizations.of(context),
      message.author,
    );
    setState(() => _muted = null);
    final mutes = _mutes();
    final muted = await showChatMuteDialog(
      context,
      attendeeId: attendee.id,
      name: name,
      mutes: mutes,
      now: _now,
      wrap: _whileModerating,
    );
    unawaited(mutes.close());
    if (!mounted) return;
    if (_moderates(_bloc.state)) setState(() => _muted = muted);
    _handOnFrom(message.sequence);
  }

  Future<void> _showMuted() async {
    // Its list says who is muted, and can change it.
    setState(() => _muted = null);
    final mutes = _mutes();
    await showChatMutes(
      context,
      mutes: mutes,
      when: (context, instant) => _names(_bloc.state).when(context, instant),
      wrap: _whileModerating,
    );
    unawaited(mutes.close());
    if (!mounted) return;
    // The button that opened it has focus again, or went with the role.
    handFocusOnAfterFrame(
      context,
      to: () {
        final state = _bloc.state;
        if (state.access.isClosed) return null;
        return state.moderates ? _more : _field;
      },
    );
  }

  /// After the frame, unless something has focus by then, focuses the menu of
  /// the message at [sequence], or of the first after it that has one, or else
  /// the field.
  void _handOnFrom(int sequence) => handFocusOnAfterFrame(
    context,
    to: () {
      final state = _bloc.state;
      if (state.access.isClosed) return null;
      for (final message in state.timeline.messages) {
        final menu = _menus[message.id];
        if (message.sequence >= sequence && nodeTakesFocus(menu)) return menu;
      }
      return _field;
    },
  );

  /// Puts a message that wasn't sent back in the field, still for the date it
  /// was for, and still an answer to what it answered.
  ///
  /// Text typed since is joined to it, and goes as one message with it. Where
  /// the one put back was for no date, or answered nothing, that text's own
  /// date or reply stays, and the composer shows both before it is sent.
  void _takeBack(PendingChatMessage message) {
    _endEdit();
    final typed = _text.draft;
    _text.write(
      typed.trimmed().isEmpty ? message.draft : message.draft.followedBy(typed),
    );
    setState(() {
      _takenDate = message.occurrenceId ?? _takenDate;
      if (message.replyTo case final quote?) {
        _replyToId = quote.id;
        _takenReply = quote.copyWith(body: null, author: null);
      }
    });
    _bloc.add(EventChatSendDiscarded(message.key));
    _field.requestFocus();
  }

  /// What is typed in an emptied field is a new message, for the date shown.
  void _onText() {
    if (_takenDate != null && _text.text.trim().isEmpty) {
      setState(() => _takenDate = null);
    }
  }

  static ChatMessage? _held(ChatTimeline timeline, String? id) => id == null
      ? null
      : timeline.messages.where((message) => message.id == id).firstOrNull;

  /// The message being answered, as [timeline] holds it, or without its words.
  ChatQuote? _answered(ChatTimeline timeline) => _quoted(timeline, _replyToId);

  ChatQuote? _quoted(ChatTimeline timeline, String? id) {
    final held = _held(timeline, id);
    if (held != null) return chatQuoteOf(held);
    return _takenReply?.id == id ? _takenReply : null;
  }

  // ── The page ─────────────────────────────────────────────────────────

  void _onState(BuildContext context, EventChatState state) {
    if (state.occurrenceId == null && state.timeline.hasRead) {
      _newestAtOpening ??= state.timeline.newest ?? 0;
    }
    _lookAfterFrame();
    _pendingKeys.addAll(state.pending.map((message) => message.key));
    final through = _shownThrough;
    if (state.access.isClosed ||
        // Everything before it is gone, so nothing would be shown.
        (through != null && (state.timeline.oldest ?? 0) > through) ||
        (through != null && state.timeline.messages.isEmpty)) {
      _toNewest();
    }
    if (_editing?.id case final id?) {
      final made =
          _writing.contains(id) &&
          !state.writing.contains(id) &&
          !_failedToChange(state, id) &&
          !(_held(state.timeline, id)?.isDeleted ?? false);
      if (state.access.isClosed || made || _isShown(state)) _endEdit();
    }
    _writing = state.writing;
    final moderates = _moderates(state);
    if (!moderates) _muted = null;
    if (moderates != _moderated) {
      _moderated = moderates;
      if (_corner.hasFocus) {
        handFocusOnAfterFrame(
          context,
          to: () => _corner.traversalDescendants.firstOrNull,
        );
      }
    }
    _keepMenus(state);
    final otherDate = state.occurrenceId != _dateShown;
    _dateShown = state.occurrenceId;
    if (otherDate || state.access.isClosed) _takenReply = null;
    if (otherDate) _takenDate = null;
    // Another date's message, or one of a chat that closed, and gone for good:
    // it mustn't come back with the date, or as an edit ends.
    if (_answered(state.timeline) == null) _replyToId = null;
    if (_editing case final edit?
        when _quoted(state.timeline, edit.replyToId) == null) {
      edit.replyToId = null;
    }
    if (!state.reading && _refreshing) setState(() => _refreshing = false);
  }

  /// Whether the chat shows the edit as it was last asked for, though its
  /// answer was lost, and nothing has been typed since.
  bool _isShown(EventChatState state) {
    final edit = _editing!;
    final asked = edit.asked;
    return asked != null &&
        !_isSaving(state) &&
        edit.text.draft.trimmed().toBody() == asked.body &&
        state.timeline.showsEdit(edit.id, since: asked.since, body: asked.body);
  }

  /// Lets go of the menus and the reactions of messages that have left the
  /// page, and hands on the focus one had. A message that was deleted stays,
  /// and its row hands focus on.
  void _keepMenus(EventChatState state) {
    final focused = _menus.focused ?? _reactions.focused;
    if (focused != null && _held(state.timeline, focused) == null) {
      handFocusOnAfterFrame(
        context,
        to: () => _bloc.state.access.isClosed ? null : _field,
      );
    }
    Set<String> held() => {
      for (final message in _bloc.state.timeline.messages) message.id,
    };
    _menus.keepOnly(held);
    _reactions.keepOnly(held);
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<EventChatBloc, EventChatState>(
      bloc: _bloc,
      listener: _onState,
      builder: _page,
    );
  }

  ChatNames _names(EventChatState state) => ChatNames(
    timeline: state.timeline,
    roster: _roster,
    dates: _dates,
    now: _now(),
  );

  Widget _page(BuildContext context, EventChatState state) {
    final l10n = EventsLocalizations.of(context);
    final closed = state.access.isClosed;
    final title = _event?.snapshot.event.title;
    final names = _names(state);
    final rows = closed ? const <_Row>[] : _rowsOf(state);

    return NotificationListener<Notification>(
      onNotification: _onScrolled,
      child: BgePage.slivers(
        reverse: true,
        title: Text(
          title == null ? l10n.eventsChatTitle : l10n.eventsChatTitleFor(title),
        ),
        width: BgePageWidth.pane,
        // None at the top: what stands in for the messages fills the view, and
        // room past it would let an empty page scroll.
        padding: EdgeInsets.all(
          BgeTokens.of(context).spaceLg,
        ).copyWith(top: 0),
        scrollController: _scroll,
        semanticChildCount: rows.length,
        actions: [
          // With no event cached too, a chat on one date can be widened.
          if (!closed && (names.dates.isNotEmpty || state.occurrenceId != null))
            ChatDateChoice(
              names: names,
              occurrenceId: state.occurrenceId,
              onChosen: _choose,
            ),
          Focus(
            focusNode: _corner,
            child: _moderates(state)
                ? ChatMoreActions(
                    focusNode: _more,
                    refreshing: _refreshing && state.reading,
                    onRefresh: _refresh,
                    onMutedPeople: () => unawaited(_showMuted()),
                  )
                : BgeRefreshButton(
                    buttonKey: EventChatScreen.refreshKey,
                    label: l10n.eventsChatRefresh,
                    inProgressLabel: l10n.eventsRefreshInProgress,
                    refreshing: _refreshing && state.reading,
                    onPressed: _refresh,
                  ),
          ),
        ],
        slivers: rows.isEmpty
            ? [BgeStateSliver(child: _standIn(l10n, state))]
            : [
                BgeKeyedSliverList<_Row>(
                  items: rows,
                  keyOf: (row) => row.key,
                  itemBuilder: (context, row) =>
                      _rowOf(context, row, state, names),
                ),
                SliverToBoxAdapter(child: _aboveOldest(l10n, state)),
              ],
        footer: closed
            ? const SizedBox.shrink()
            : _footer(context, l10n, state, names, hasRows: rows.isNotEmpty),
      ),
    );
  }

  /// What the page shows in place of messages.
  Widget _standIn(EventsLocalizations l10n, EventChatState state) {
    if (state.access.isClosed) return _Closed(state.access);
    if (state.timeline.hasRead) {
      return BgeEmptyState(
        key: EventChatScreen.emptyKey,
        icon: Icons.forum_outlined,
        title: l10n.eventsChatEmptyTitle,
        body: state.post.allowed ? l10n.eventsChatEmptyBody : null,
      );
    }
    if (state.readFailure case final failure?) {
      return BgeErrorState(
        icon: Icons.cloud_off,
        title: l10n.eventsChatLoadFailedTitle,
        body: chatRefusalCopy(l10n, failure, request: ChatRequest.read),
        retryKey: EventChatScreen.retryKey,
        retryLabel: l10n.eventsRefreshRetry,
        retryProgressLabel: l10n.eventsRefreshInProgress,
        retrying: state.reading,
        onRetry: () => _bloc.add(const EventChatRefreshed()),
      );
    }
    return BgeLoadingState(
      key: EventChatScreen.loadingKey,
      label: l10n.eventsChatLoading,
    );
  }

  /// What is above the oldest message: the way to earlier ones, or that there
  /// are none.
  Widget _aboveOldest(EventsLocalizations l10n, EventChatState state) {
    final tokens = BgeTokens.of(context);
    if (!state.timeline.hasRead) {
      // What is shown came live, or is the viewer's own. The banner in the
      // footer says that the read failed.
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
        child: state.readFailure == null
            ? BgeLoadingState(
                key: EventChatScreen.loadingKey,
                label: l10n.eventsChatLoading,
              )
            : BgeLoadMoreFooter(
                buttonKey: EventChatScreen.retryKey,
                // The banner has the "Try again".
                label: l10n.eventsChatOlder,
                loadingLabel: l10n.eventsChatLoading,
                loading: state.reading,
                onPressed: () => _bloc.add(const EventChatRefreshed()),
              ),
      );
    }
    if (state.timeline.hasOlder) {
      final failed = state.olderFailure != null && !state.readingOlder;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
        child: BgeLoadMoreFooter(
          buttonKey: EventChatScreen.olderKey,
          failureKey: EventChatScreen.olderFailedKey,
          label: state.olderFailure == null
              ? l10n.eventsChatOlder
              : l10n.eventsRefreshRetry,
          loadingLabel: l10n.eventsChatOlderLoading,
          loading: state.readingOlder,
          failure: failed ? l10n.eventsChatOlderFailed : null,
          onPressed: () => _bloc.add(const EventChatOlderRequested()),
        ),
      );
    }
    if (state.occurrenceId != null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
      child: Center(
        child: BgeNoteText(
          l10n.eventsChatStart,
          live: false,
          textKey: EventChatScreen.startKey,
        ),
      ),
    );
  }

  Widget _footer(
    BuildContext context,
    EventsLocalizations l10n,
    EventChatState state,
    ChatNames names, {
    required bool hasRows,
  }) {
    final held = _heldBack(state);
    final fresh = held.where((message) => !_isViewers(message)).length;
    final failed = _notSent(l10n, state.pending);
    // Pressing the button leads to them.
    final failedBelow = _shownThrough == null
        ? null
        : _notSent(l10n, _pendingShown(state));
    // The strip over the app says that the device is offline.
    final offline = BgeConnectivityScope.offlineOf(context);
    final editing = _editing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: BgeTokens.of(context).spaceSm,
      children: [
        Stack(
          children: [
            const Divider(height: 1),
            ChatAnnouncer(
              arrived: state.arrived,
              failed: failed,
              reacted: _reacted,
            ),
          ],
        ),
        // With nothing read and nothing shown, the page itself says so.
        if (state.readFailure != null && (hasRows || state.timeline.hasRead))
          BgeRefreshBanner(
            key: EventChatScreen.staleKey,
            failedMessage: l10n.eventsChatStale,
            inProgressLabel: l10n.eventsRefreshInProgress,
            retryLabel: l10n.eventsRefreshRetry,
            retryKey: EventChatScreen.staleRetryKey,
            refreshing: state.reading,
            // The field is under it.
            stackOnPhones: false,
            onRetry: () => _bloc.add(const EventChatRefreshed()),
          ),
        if (state.restarted)
          BgeInlineBanner(
            key: EventChatScreen.restartedKey,
            message: l10n.eventsChatRestarted,
          ),
        if (!offline) ChatStatusLine(live: state.live),
        if (held.isNotEmpty || failedBelow != null)
          Center(
            child: FilledButton.tonalIcon(
              key: EventChatScreen.newMessagesKey,
              focusNode: _newMessages,
              icon: const Icon(Icons.arrow_downward),
              label: Padding(
                // Two lines or more would reach the button's edge.
                padding: EdgeInsets.symmetric(
                  vertical: BgeTokens.of(context).spaceXs,
                ),
                child: Text(
                  fresh == 0 && failedBelow == null
                      ? l10n.eventsChatToNewest
                      : [
                          if (fresh > 0) l10n.eventsChatNewMessages(fresh),
                          ?failedBelow,
                        ].join('\n'),
                ),
              ),
              onPressed: () {
                if (_newMessages.hasFocus) _field.requestFocus();
                _toNewest();
              },
            ),
          ),
        ?_mutedNow(context, l10n, names),
        ?_writeFailed(context, l10n, state),
        if (!state.post.allowed && state.occurrenceId != null)
          BgeNoteText(
            l10n.eventsChatShowing(names.date(context, state.occurrenceId!)),
          ),
        ChatTypingLine(typing: state.typing, names: names),
        ChatComposer(
          controller: editing?.text ?? _text,
          focusNode: _field,
          permission: editing == null ? state.post : state.edit,
          names: names,
          people: mentionablePeople(
            _roster,
            viewerUserId: _screen.viewerUserId(),
          ),
          edit: editing == null
              ? null
              : (
                  saving: state.writing.contains(editing.id),
                  deleted: _isGone(state, editing.id),
                ),
          occurrenceId: state.occurrenceId ?? _takenDate,
          replyTo: _answered(state.timeline),
          onSend: _send,
          onCancelReply: () => setState(() => _replyToId = null),
          onCancelEdit: _cancelEdit,
          onTyping: () => _bloc.add(const EventChatTyped()),
          inputMethodComposing: widget.screen.inputMethodComposing,
        ),
      ],
    );
  }

  /// How many of [pending] failed to send, or null for none. Where the server
  /// may have one of them all the same, it doesn't say that they weren't sent.
  static String? _notSent(
    EventsLocalizations l10n,
    Iterable<PendingChatMessage> pending,
  ) {
    final failed = pending.where((each) => each.failure != null);
    if (failed.isEmpty) return null;
    return failed.any((each) => each.mayBeSent)
        ? l10n.eventsChatMaybeNotSentCount(failed.length)
        : l10n.eventsChatNotSentCount(failed.length);
  }

  /// Whether the message with [id] was deleted, which an edit can be told of
  /// before the chat is.
  static bool _isGone(EventChatState state, String id) =>
      (_held(state.timeline, id)?.isDeleted ?? false) ||
      switch (state.writeFailure) {
        ChatWriteFailure(
          :final messageId,
          exception: EventChatRefusedException(
            code: EventChatRefusedException.messageDeleted,
          ),
        ) =>
          messageId == id,
        _ => false,
      };

  /// That the viewer has just muted someone, and until when.
  Widget? _mutedNow(
    BuildContext context,
    EventsLocalizations l10n,
    ChatNames names,
  ) {
    final muted = _muted;
    if (muted == null) return null;
    final name = muted.user.name;
    return ChatMutedBanner(
      key: EventChatScreen.mutedKey,
      message: switch (muted.mutedUntil) {
        null => l10n.eventsChatMutedNow(name),
        final end => l10n.eventsChatMutedNowUntil(
          name,
          names.when(context, end),
        ),
      },
      action: TextButton(
        key: EventChatScreen.mutedDismissKey,
        focusNode: _dismissMuted,
        onPressed: () {
          if (_dismissMuted.hasFocus) _field.requestFocus();
          setState(() => _muted = null);
        },
        child: Text(l10n.eventsActionDismiss),
      ),
    );
  }

  /// Why the last edit, delete or reaction to fail did.
  Widget? _writeFailed(
    BuildContext context,
    EventsLocalizations l10n,
    EventChatState state,
  ) {
    final failure = state.writeFailure;
    if (failure == null ||
        // The field says so.
        (failure.messageId == _editing?.id && _isGone(state, _editing!.id))) {
      return null;
    }
    return ChatWriteFailedBanner(
      key: EventChatScreen.writeFailedKey,
      failure: failure,
      announce: !identical(failure, _failureTold),
      action: TextButton(
        key: EventChatScreen.writeFailedDismissKey,
        focusNode: _dismiss,
        onPressed: () {
          if (_dismiss.hasFocus) _field.requestFocus();
          _bloc.add(const EventChatWriteFailureDismissed());
        },
        child: Text(l10n.eventsActionDismiss),
      ),
    );
  }

  // ── The rows ─────────────────────────────────────────────────────────

  /// The messages that arrived since the reader scrolled up.
  List<ChatMessage> _heldBack(EventChatState state) {
    final through = _shownThrough;
    if (through == null) return const [];
    return [
      for (final message in state.timeline.messages)
        if (message.sequence > through && !_wasPending(message)) message,
    ];
  }

  /// Whether the viewer wrote [message]. Not so for a deleted user's, where who
  /// the viewer is isn't known either.
  bool _isViewers(ChatMessage message) {
    final viewer = _screen.viewerUserId();
    return viewer != null && message.author?.id == viewer;
  }

  /// Whether the page showed [message] while it was still being sent. It stays
  /// shown once it is in the chat, or a reader who has scrolled up would lose
  /// it, and be told of their own message as a new one.
  bool _wasPending(ChatMessage message) =>
      _isViewers(message) && _pendingKeys.contains(message.clientRequestId);

  /// What the viewer sent that isn't in the chat yet and belongs to the date
  /// shown.
  Iterable<PendingChatMessage> _pendingShown(EventChatState state) =>
      state.pending.where(
        (message) =>
            state.occurrenceId == null ||
            message.occurrenceId == state.occurrenceId,
      );

  /// The rows, from the foot up: what is still being sent, then the messages
  /// from the newest shown.
  List<_Row> _rowsOf(EventChatState state) {
    final through = _shownThrough;
    final lineAt = _lineAt(state);
    final rows = <_Row>[];
    ChatMessage? above;
    for (final message in state.timeline.messages) {
      if (through != null &&
          message.sequence > through &&
          !_wasPending(message)) {
        continue;
      }
      if (message.sequence == lineAt) {
        rows.add(const _NewRow());
        // The message under the line starts a new run.
        above = null;
      }
      rows.add(
        _MessageRow(
          message,
          startsRun: !_continues(above, message),
          key: EventChatScreen.messageKey(
            (_isViewers(message) ? message.clientRequestId : null) ??
                message.id,
          ),
        ),
      );
      above = message;
    }
    for (final message in _pendingShown(state)) {
      rows.add(
        _PendingRow(message, key: EventChatScreen.messageKey(message.key)),
      );
    }
    return rows.reversed.toList();
  }

  /// What the viewer can do to [message]. Reply is offered even while they
  /// can't post: the field it leads to says why. Until the chat's topic says,
  /// their own messages are theirs to edit and to delete.
  List<ChatRowAction> _actionsOn(ChatMessage message, EventChatState state) {
    if (message.isDeleted) return const [];
    final l10n = EventsLocalizations.of(context);
    final own = _isViewers(message);
    final mutable = state.moderates
        ? mutableAttendee(
            message,
            _roster,
            viewerUserId: _screen.viewerUserId(),
          )
        : null;
    return [
      ChatRowAction(
        key: ChatMessageRow.replyKey(message.id),
        icon: Icons.reply,
        label: l10n.eventsChatReply,
        enabled: !_isSaving(state),
        onPressed: () => _reply(message),
      ),
      if (own && state.edit.allowed)
        ChatRowAction(
          key: ChatMessageRow.editKey(message.id),
          icon: Icons.edit_outlined,
          label: l10n.eventsChatEdit,
          enabled: !_isSaving(state),
          onPressed: () => _startEdit(message),
        ),
      if (mutable != null)
        ChatRowAction(
          key: ChatMessageRow.muteKey(message.id),
          icon: Icons.voice_over_off_outlined,
          label: l10n.eventsChatMute,
          onlineOnly: true,
          onPressed: () => unawaited(_mute(message, mutable)),
        ),
      if (state.moderates || (own && (state.topicState?.mayDeleteOwn ?? true)))
        ChatRowAction(
          key: ChatMessageRow.deleteKey(message.id),
          icon: Icons.delete_outline,
          label: l10n.eventsChatDelete,
          onlineOnly: true,
          onPressed: () => unawaited(_delete(message)),
        ),
    ];
  }

  /// How long after a message the next by its author still reads as one with
  /// it.
  static const Duration _run = Duration(minutes: 5);

  static bool _continues(ChatMessage? above, ChatMessage message) =>
      above != null &&
      message.author != null &&
      above.author?.id == message.author?.id &&
      _isSameDate(above.occurrence, message.occurrence) &&
      message.createdAt.difference(above.createdAt) < _run;

  /// Whether two messages are about one date. A date that was removed has no
  /// id, and is told by what else the tag says.
  static bool _isSameDate(ChatOccurrenceTag? a, ChatOccurrenceTag? b) =>
      a?.id == b?.id && (a?.id != null || a == b);

  Widget _rowOf(
    BuildContext context,
    _Row row,
    EventChatState state,
    ChatNames names,
  ) {
    final tokens = BgeTokens.of(context);
    return switch (row) {
      _NewRow() => Padding(
        padding: EdgeInsets.only(top: tokens.spaceMd),
        child: const ChatNewDivider(),
      ),
      _MessageRow(:final message, :final startsRun) => Padding(
        padding: EdgeInsets.only(top: startsRun ? tokens.spaceMd : 0),
        child: ChatMessageRow(
          message: message,
          names: names,
          startsRun: startsRun,
          showsDate: state.occurrenceId == null,
          onOpenLink: _screen.onOpenLink,
          reactions: _reactionsTo(message, state) ?? const [],
          viewerId: _screen.viewerUserId(),
          onOpenReaction: (emoji) => unawaited(_openReaction(message, emoji)),
          emoji: _emojiOn(context, message, state),
          actions: _actionsOn(message, state),
          menuNode: _menus.of(message.id),
          reactionsNode: _reactions.of(message.id),
          onMenuLost: () => _handOnFrom(message.sequence),
          onReply: message.isDeleted || _isSaving(state)
              ? null
              : () => _reply(message),
          updating: state.writing.contains(message.id),
          onOpenPerson: _screen.onOpenPerson,
        ),
      ),
      _PendingRow(:final message) => Padding(
        padding: EdgeInsets.only(top: tokens.spaceMd),
        child: PendingMessageRow(
          message: message,
          names: names,
          onRetry: () => _bloc.add(EventChatSendRetried(message.key)),
          onDiscard: () => _bloc.add(EventChatSendDiscarded(message.key)),
          onEdit: _isSaving(state) ? null : () => _takeBack(message),
          onFocusLost: _field.requestFocus,
        ),
      ),
    };
  }
}

/// An edit of the message with [id], and what it interrupted.
///
/// It prints nothing it holds.
final class _Edit {
  _Edit(this.id, {required this.began, required this.replyToId})
    : text = ChatDraftController()..write(began);

  final String id;

  /// The message as the edit began.
  final ChatDraft began;

  /// What the field holds during the edit. Its own, so that undo can't bring
  /// what was typed for a new message into it, or take it to one.
  final ChatDraftController text;

  /// The message that was being answered, until it is gone from the page.
  String? replyToId;

  /// The last save asked for: the text, and the message's revision as it was
  /// asked. Null until there is one.
  ({int since, String body})? asked;
}

sealed class _Row {
  const _Row({required this.key});

  final Key key;
}

final class _MessageRow extends _Row {
  const _MessageRow(
    this.message, {
    required this.startsRun,
    required super.key,
  });

  final ChatMessage message;
  final bool startsRun;
}

final class _NewRow extends _Row {
  const _NewRow() : super(key: EventChatScreen.newDividerKey);
}

final class _PendingRow extends _Row {
  const _PendingRow(this.message, {required super.key});

  final PendingChatMessage message;
}

/// Why there is no chat for the reader.
class _Closed extends StatelessWidget {
  const _Closed(this.access);

  final ChatAccess access;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final (title, body) = switch (access) {
      ChatAccess.off => (l10n.eventsChatOff, l10n.eventsChatOffBody),
      ChatAccess.notAllowed => (
        l10n.eventsChatNotAllowed,
        l10n.eventsChatNotAllowedBody,
      ),
      _ => (l10n.eventsChatNotFound, l10n.eventsChatNotFoundBody),
    };
    return BgeEmptyState(
      key: EventChatScreen.closedKey,
      icon: Icons.speaker_notes_off_outlined,
      title: title,
      body: body,
    );
  }
}
