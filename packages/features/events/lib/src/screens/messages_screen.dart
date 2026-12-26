import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/messages/message_row.dart';
import 'package:events/src/messages/messages_bloc.dart';
import 'package:events/src/messages/messages_event.dart';
import 'package:events/src/messages/messages_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The Messages page (#1441): the event chats the user takes part in, the one
/// with the latest message first, a page at a time. It holds no conversation
/// of its own: a row opens its event's chat.
///
/// Online only: the list is read from the server when the page opens, when the
/// app comes back to the foreground, on a pull, on the header's Refresh, and
/// when a page over this one, such as a chat, has gone. A read that fails with
/// nothing loaded takes the page, as a [BgeErrorState] with Try again. A
/// refresh that fails over the rows keeps them, under a [BgeRefreshBanner] in
/// the header, until a read works.
///
/// A count that changes while the page is open, as a chat marked read does,
/// shows on its row without a read ([MessagesBloc]).
///
/// A read that takes the row with focus out of the list in view, by moving it
/// or dropping it, hands focus to the row nearest where it was, or to the
/// title.
///
/// The screen makes its own [MessagesBloc], and a new [remote] or
/// [repository] makes a new one, so one session's chats never show under
/// another's.
class MessagesScreen extends StatelessWidget {
  const MessagesScreen({
    required this.remote,
    required this.repository,
    required this.onOpen,
    this.confirmSession,
    this.now,
    super.key,
  });

  static const Key loadingKey = Key('messages.loading');
  static const Key emptyKey = Key('messages.empty');
  static const Key failedKey = Key('messages.failed');

  /// On the header's Refresh.
  static const Key refreshKey = Key('messages.refresh');

  /// On "Load more", under the list.
  static const Key loadMoreKey = Key('messages.load_more');

  /// On the "Include archived events" chip.
  static const Key archivedKey = Key('messages.archived');

  /// On the banner in the header after a refresh over the rows failed, and
  /// on its Try again.
  static const Key refreshFailedKey = Key('messages.refresh_failed');
  static const Key refreshRetryKey = Key('messages.refresh_retry');

  /// On the banner above Load more after it failed.
  static const Key moreFailedKey = Key('messages.more_failed');

  /// The row of the event [eventId]'s chat. Held by the wrapper
  /// [BgeKeyedSliverList] puts around each row, so a finder by it reaches the
  /// whole row.
  static Key rowKey(String eventId) => ValueKey('messages.row.$eventId');

  final EventChatRemoteDataSource remote;

  /// Keeps each standing the list brings, and tells of those saved elsewhere.
  final EventRepository repository;

  /// Opens the chat of an event, by the event's id.
  ///
  /// The future completes once what it opened has gone. While it is pending, a
  /// tap on a row opens nothing, so a double tap opens one page. It must not
  /// throw: the page awaits it and catches nothing.
  final Future<void> Function(BuildContext context, String eventId) onOpen;

  /// Asked before each read and before its answer is used; null, as on native,
  /// is always yes (#432).
  final Future<bool> Function()? confirmSession;

  /// The clock, which decides whether a date names its year.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => BlocProvider<MessagesBloc>(
    key: ValueKey((remote, repository)),
    create: (context) => MessagesBloc(
      remote: remote,
      repository: repository,
      confirmSession: confirmSession,
    )..add(const MessagesLoadRequested()),
    child: _MessagesView(onOpen: onOpen, now: now ?? DateTime.now),
  );
}

class _MessagesView extends StatefulWidget {
  const _MessagesView({required this.onOpen, required this.now});

  final Future<void> Function(BuildContext context, String eventId) onOpen;
  final DateTime Function() now;

  @override
  State<_MessagesView> createState() => _MessagesViewState();
}

class _MessagesViewState extends State<_MessagesView> {
  /// On the page's title, which takes focus only when sent there: it is no
  /// Tab stop. Where focus waits when the control that had it goes.
  final FocusNode _heading = FocusNode(
    debugLabel: 'Messages heading',
    skipTraversal: true,
  );

  /// Around Load more, to tell whether it has focus as it goes.
  final FocusNode _loadMore = FocusNode(
    debugLabel: 'Messages load more',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Around the refresh banner, to tell whether its Try again has focus as
  /// the banner goes.
  final FocusNode _refreshBanner = FocusNode(
    debugLabel: 'Messages refresh banner',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Around what the page shows when the first read failed, to tell whether
  /// its Try again has focus as a load takes it away.
  final FocusNode _failed = FocusNode(
    debugLabel: 'Messages load failed',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Each row's node, by event id.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'Messages row',
  );

  /// The events listed, in the order last heard.
  List<String> _listed = const [];

  /// The row that had focus as the rows changed, with the rows around where
  /// it was, and whether it was in the list in view then, until focus has
  /// been seen to.
  ({String id, FocusNode node, List<String> around, bool shown})? _held;

  /// On the row whose chat is open, for one that is dropped while the page is
  /// covered (#1170). A row that only moved is [_handOnFromRow]'s.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: _standingOf,
    target: _nearest,
  );

  /// How many rows were held when the running Load more started: the index of
  /// the first row it adds.
  int _shownBeforeMore = 0;

  /// Whether the first load has answered, one way or the other. The filter
  /// stays from then on, through a load it asks for itself, so that it keeps
  /// its focus.
  bool _answered = false;

  /// What a row opened, until it completes or this page's route is the top one
  /// again: a second open meanwhile does nothing.
  Future<void>? _opening;

  /// Whether another route was over this page's when it was last asked.
  bool _covered = false;

  /// Reads the list again when the app comes back to the foreground.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    // The top route again: what a row opened has gone, however it went. A pop
    // completes its future, but a page the router took away, as the browser's
    // Back or a `go` does, may never complete it.
    if (_covered && current) _opening = null;
    _covered = !current;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _heading.dispose();
    _loadMore.dispose();
    _refreshBanner.dispose();
    _failed.dispose();
    _watch.dispose();
    _rows.dispose();
    super.dispose();
  }

  void _refresh() =>
      context.read<MessagesBloc>().add(const MessagesRefreshRequested());

  /// A pull's refresh: completes once the read it starts has ended, so the
  /// spinner holds until then, and never with an error.
  Future<void> _pull() {
    final bloc = context.read<MessagesBloc>();
    var started = _reading(bloc.state);
    final ended = bloc.stream.firstWhere((state) {
      if (_reading(state)) {
        started = true;
        return false;
      }
      return started;
    });
    _refresh();
    // The page may close first, which ends the stream with nothing found.
    return ended.then((_) {}, onError: (Object _) {});
  }

  /// Whether the rows are being read, from nothing or over those held.
  static bool _reading(MessagesState state) =>
      state.refreshing || state.status == MessagesStatus.loading;

  void _retry() {
    // Try again goes as the load starts, and would take focus with it.
    _heading.requestFocus();
    context.read<MessagesBloc>().add(const MessagesLoadRequested());
  }

  Future<void> _open(String eventId) async {
    if (_opening != null) return;
    _watch.open(eventId, focused: _rows[eventId]?.hasFocus ?? false);
    final opening = _opening = widget.onOpen(context, eventId);
    try {
      await opening;
    } finally {
      if (identical(_opening, opening)) _opening = null;
    }
  }

  /// Hands focus from Load more, which the next frame takes away, to the first
  /// row it added once that frame has built it, or to the title when it added
  /// none. Not if the user has moved focus meanwhile.
  void _handOffFromLoadMore(MessagesState state) {
    final first = _shownBeforeMore < state.chats.length
        ? state.chats[_shownBeforeMore].eventId
        : null;
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      reveal: FocusReveal.always,
      to: () {
        final row = first == null ? null : _rows[first];
        if (nodeIsBuilt(row)) return row;
        focusAndShow(_heading, reveal: FocusReveal.never);
        return null;
      },
    );
  }

  /// The rows have changed: in what they say, or in which they are and where.
  void _onRows(BuildContext context, MessagesState state) {
    final before = _listed;
    _listed = [for (final chat in state.chats) chat.eventId];
    // Primary focus, or what the page will give it back to, under a route.
    final remembered = FocusScope.of(
      context,
      createDependency: false,
    ).focusedChild;
    for (final id in before) {
      final node = _rows[id];
      if (node == null || !(node.hasFocus || node == remembered)) continue;
      // The first order seen is where the user left the row. One held before
      // they moved to this row is of no more use.
      if (_held?.id != id) {
        _held = (
          id: id,
          node: node,
          around: rowsAround(before, id),
          shown: _isShown(node),
        );
      }
      break;
    }
    _watch.listChanged(before: before);
    _rows.keepOnly(
      () => {
        for (final chat in context.read<MessagesBloc>().state.chats)
          chat.eventId,
      },
    );
    // Under another route, it waits for the read the uncovering starts. The
    // route itself is asked, as it is now: `isCurrentOf` answers as of the
    // page's last build.
    if (ModalRoute.of(context)?.isCurrent ?? true) _handOnFromRow();
  }

  /// Hands focus on from a row that the next frame takes out of the list in
  /// view, one moved far off or dropped. A row still in it keeps focus, as does
  /// one the user had scrolled away from themselves, and focus that is on
  /// anything else is left there.
  void _handOnFromRow() {
    final held = _held;
    if (held == null) return;
    _held = null;
    handFocusOnAfterFrame(
      context,
      untouched: held.node,
      to: () {
        final stays =
            _listed.contains(held.id) &&
            nodeIsBuilt(held.node) &&
            (_isShown(held.node) || !held.shown);
        if (stays) return null;
        _watch.end();
        return _nearest(held.around);
      },
    );
  }

  /// The first of [ids] whose row is listed and in the list in view, else the
  /// title.
  FocusNode _nearest(List<String> ids) {
    for (final id in ids) {
      final node = _rows[id];
      if (_listed.contains(id) && _isShown(node)) return node!;
    }
    return _heading;
  }

  /// Whether the row holding [node] is laid out in the list: in the view, or
  /// near enough to it to be reached.
  ///
  /// Being built doesn't say so. A focused row that shows its focus is kept
  /// alive wherever the list moves it, where it is neither drawn nor read out,
  /// and focus left on it is lost to a keyboard or screen reader user.
  static bool _isShown(FocusNode? node) {
    if (!nodeIsBuilt(node)) return false;
    var box = node!.context!.findRenderObject();
    while (box != null) {
      if (box.parentData case final SliverMultiBoxAdaptorParentData data) {
        return !data.keptAlive;
      }
      box = box.parent;
    }
    return true;
  }

  BgeRowStanding _standingOf(String eventId) {
    final state = context.read<MessagesBloc>().state;
    if (state.status != MessagesStatus.loaded) return BgeRowStanding.unknown;
    return state.chats.any((chat) => chat.eventId == eventId)
        ? BgeRowStanding.listed
        : BgeRowStanding.gone;
  }

  /// Whether the rows and the pages after them have just been replaced: a load
  /// starting, or a refresh that worked.
  static bool _replaced(MessagesState previous, MessagesState current) =>
      (current.status == MessagesStatus.loading &&
          previous.status != MessagesStatus.loading) ||
      (previous.refreshing && !current.refreshing && !current.refreshFailed);

  /// Moves focus to the title from a control the next frame takes away: the
  /// refresh banner's Try again, or Load more with no page left.
  void _onReplaced(BuildContext context, MessagesState state) {
    final more = state.status == MessagesStatus.loaded && state.hasMore;
    if (_refreshBanner.hasFocus || (!more && _loadMore.hasFocus)) {
      _heading.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => ReadAgainWhenUncovered(
    onUncovered: _refresh,
    child: MultiBlocListener(
      listeners: [
        BlocListener<MessagesBloc, MessagesState>(
          listenWhen: (previous, current) =>
              !previous.loadingMore && current.loadingMore,
          listener: (context, state) => _shownBeforeMore = state.chats.length,
        ),
        BlocListener<MessagesBloc, MessagesState>(
          // The last page has come: Load more goes in the next frame.
          listenWhen: (previous, current) =>
              previous.loadingMore &&
              !current.loadingMore &&
              !current.refreshing &&
              current.status == MessagesStatus.loaded &&
              !current.hasMore,
          listener: (context, state) {
            if (_loadMore.hasFocus) _handOffFromLoadMore(state);
          },
        ),
        BlocListener<MessagesBloc, MessagesState>(
          listenWhen: _replaced,
          listener: _onReplaced,
        ),
        BlocListener<MessagesBloc, MessagesState>(
          // Also as a read ends, which may leave them as they were.
          listenWhen: (previous, current) =>
              previous.chats != current.chats ||
              (previous.refreshing && !current.refreshing),
          listener: _onRows,
        ),
        BlocListener<MessagesBloc, MessagesState>(
          // A resume or an uncover loads again after a failed load, and its
          // Try again goes with the failure.
          listenWhen: (previous, current) =>
              previous.status == MessagesStatus.loadFailed &&
              current.status == MessagesStatus.loading,
          listener: (context, state) {
            if (_failed.hasFocus) _heading.requestFocus();
          },
        ),
      ],
      child: BlocBuilder<MessagesBloc, MessagesState>(builder: _page),
    ),
  );

  Widget _page(BuildContext context, MessagesState state) {
    final l10n = EventsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final loaded = state.status == MessagesStatus.loaded;
    final chats = state.chats;
    _answered = _answered || state.status != MessagesStatus.loading;

    return BgePage.slivers(
      title: BgeHeadingAnchor(
        node: _heading,
        child: Text(l10n.messagesTitle),
      ),
      width: BgePageWidth.pane,
      // What the list holds now, grown as pages arrive.
      semanticChildCount: loaded ? chats.length : null,
      onRefresh: _pull,
      // Passed on every build, so the page keeps one shape as the banner
      // comes and goes.
      header: loaded && state.refreshFailed
          ? Focus(
              focusNode: _refreshBanner,
              includeSemantics: false,
              child: BgeRefreshBanner(
                key: MessagesScreen.refreshFailedKey,
                retryKey: MessagesScreen.refreshRetryKey,
                failedMessage: l10n.messagesRefreshFailed,
                inProgressLabel: l10n.messagesRefreshing,
                retryLabel: l10n.messagesRetry,
                refreshing: state.refreshing,
                onRetry: _refresh,
              ),
            )
          : const SizedBox.shrink(),
      actions: [
        BgeRefreshButton(
          buttonKey: MessagesScreen.refreshKey,
          label: l10n.messagesRefresh,
          inProgressLabel: l10n.messagesRefreshing,
          refreshing: _reading(state),
          onPressed: _refresh,
        ),
      ],
      slivers: [
        if (_answered)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceSm),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: _ArchivedFilter(include: state.includeArchived),
              ),
            ),
          ),
        switch (state.status) {
          MessagesStatus.loading => BgeStateSliver(
            child: BgeLoadingState(
              key: MessagesScreen.loadingKey,
              label: l10n.messagesLoading,
            ),
          ),
          MessagesStatus.loadFailed => BgeStateSliver(
            child: Focus(
              focusNode: _failed,
              includeSemantics: false,
              child: _LoadFailed(
                key: MessagesScreen.failedKey,
                failure: state.failure,
                onRetry: _retry,
              ),
            ),
          ),
          MessagesStatus.loaded when chats.isEmpty => BgeStateSliver(
            child: BgeEmptyState(
              key: MessagesScreen.emptyKey,
              icon: Icons.forum_outlined,
              title: l10n.messagesEmptyTitle,
              body: l10n.messagesEmptyBody,
            ),
          ),
          MessagesStatus.loaded => BgeKeyedSliverList<ChatListEntry>(
            items: chats,
            keyOf: (chat) => MessagesScreen.rowKey(chat.eventId),
            itemBuilder: (context, chat) => BgeOutlinedRow(
              child: MessageRow(
                chat: chat,
                now: widget.now(),
                focusNode: _rows.of(chat.eventId),
                onOpen: () => unawaited(_open(chat.eventId)),
              ),
            ),
          ),
        },
        if (loaded && state.hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: tokens.spaceMd),
              child: Focus(
                focusNode: _loadMore,
                includeSemantics: false,
                child: BgeLoadMoreFooter(
                  label: l10n.messagesMore,
                  loadingLabel: l10n.messagesLoadingMore,
                  loading: state.loadingMore,
                  held: state.refreshing,
                  failure: state.moreFailed ? l10n.messagesMoreFailed : null,
                  failureKey: MessagesScreen.moreFailedKey,
                  buttonKey: MessagesScreen.loadMoreKey,
                  onPressed: () => context.read<MessagesBloc>().add(
                    const MessagesMoreRequested(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "Include archived events": the one filter the server has for this list.
class _ArchivedFilter extends StatelessWidget {
  const _ArchivedFilter({required this.include});

  final bool include;

  @override
  Widget build(BuildContext context) => FilterChip(
    key: MessagesScreen.archivedKey,
    chipAnimationStyle: BgeMotion.chipAnimationStyleOf(context),
    // A chip's label can't wrap, so a long one scales down.
    label: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(EventsLocalizations.of(context).messagesIncludeArchived),
    ),
    selected: include,
    onSelected: (on) => context.read<MessagesBloc>().add(
      MessagesArchivedChanged(include: on),
    ),
  );
}

/// The list of chats couldn't be read, and there is nothing else to show, with
/// Try again: the offline wording for a failure a retry may cure, the server's
/// refusal for one it won't, and for a 404, a server with no such list.
class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.failure, required this.onRetry, super.key});

  final EventChatException? failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final unsupported = failure?.statusCode == 404;
    final offline = !unsupported && failure is EventChatTransientException;
    return BgeErrorState(
      icon: offline ? Icons.cloud_off_outlined : Icons.error_outline,
      title: unsupported ? l10n.messagesUnsupported : l10n.messagesLoadFailed,
      body: unsupported
          ? l10n.messagesUnsupportedBody
          : offline
          ? l10n.messagesLoadFailedBody
          : l10n.messagesLoadFailedRefusedBody,
      retryLabel: l10n.messagesRetry,
      onRetry: onRetry,
    );
  }
}
