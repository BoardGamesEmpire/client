import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invites/l10n/invites_localizations.dart';
import 'package:invites/src/bloc/invite_inbox_bloc.dart';
import 'package:invites/src/bloc/invite_inbox_event.dart';
import 'package:invites/src/bloc/invite_inbox_state.dart';
import 'package:invites/src/invite_answer.dart';
import 'package:invites/src/invite_answer_outcome.dart';
import 'package:invites/src/invite_context_name.dart';
import 'package:invites/src/invite_role_label.dart';
import 'package:invites/src/invites/invite_expiry_line.dart';
import 'package:invites/src/widgets/confirm_invite_decline.dart';
import 'package:invites/src/widgets/invite_busy_indicator.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The invites sent to the current user (#455, #454, #511): accept one to
/// join its household or attend its event, or decline it. An invite of a
/// kind this app doesn't know shows too, and can only be declined.
///
/// Online-only, read from the server when the screen opens. Decoupled from
/// DI and from the household and event features: the caller resolves the
/// per-server [PartyInviteRemoteDataSource], brings what an accept joined
/// onto the device through [onAccepted], and owns the routes to a household
/// through [onOpenHousehold], to an event through [onOpenEvent], and to the
/// invites the user sent through [onOpenSent].
///
/// The page names its heading for a screen that leaves over it by itself
/// (`BgeHeadingAnchor`, #743): a household opened from here and then left or
/// deleted puts focus on the heading, not back on "Open household".
///
/// An invite to an event can be answered on the event's own screen too
/// (#1229), so the inbox is read again whenever a page over it closes. The
/// user can come back before the server has taken that answer, and the read
/// then still lists the invite, so [answered] has the inbox read again as the
/// answer ends. Neither read takes the rows away if it can't reach the server.
class InviteInboxScreen extends StatelessWidget {
  const InviteInboxScreen({
    required this.remote,
    required this.analytics,
    this.onAccepted,
    this.onOpenHousehold,
    this.onOpenEvent,
    this.onOpenSent,
    this.answered,
    super.key,
  });

  static const Key loadingKey = Key('invite_inbox.loading');
  static const Key emptyKey = Key('invite_inbox.empty');
  static const Key failedKey = Key('invite_inbox.failed');
  static const Key moreKey = Key('invite_inbox.more');
  static const Key outcomeKey = Key('invite_inbox.outcome');
  static const Key openHouseholdKey = Key('invite_inbox.open_household');
  static const Key openEventKey = Key('invite_inbox.open_event');
  static const Key declineConfirmKey = Key('invite_inbox.decline_confirm');

  /// The app-bar action that opens the invites the user sent.
  static const Key sentKey = Key('invite_inbox.sent');

  /// The empty inbox's link to the invites the user sent.
  static const Key sentLinkKey = Key('invite_inbox.sent_link');

  /// Per-row keys.
  ///
  /// [rowKey] is held by the wrapper [BgeKeyedSliverList] puts around each
  /// row, not by the row, so a finder by it reaches the whole row (#549).
  static Key rowKey(String inviteId) => Key('invite_inbox.row_$inviteId');
  static Key acceptKey(String inviteId) => Key('invite_inbox.accept_$inviteId');
  static Key declineKey(String inviteId) =>
      Key('invite_inbox.decline_$inviteId');
  static Key viewEventKey(String inviteId) =>
      Key('invite_inbox.view_event_$inviteId');

  final PartyInviteRemoteDataSource remote;

  /// Records what the user did, for the session [remote] is from (#976).
  final AnalyticsRecorder analytics;

  /// Brings what an accept joined onto the device: the household, or the
  /// event. Null where this composition runs no such pass; it then arrives
  /// with the next pass that does.
  final Future<void> Function(InviteAcceptance accepted)? onAccepted;

  /// Opens a household just joined. Null offers no such button.
  final void Function(BuildContext context, String householdId)?
  onOpenHousehold;

  /// Opens an event: one whose invite was just accepted, or one the user is
  /// invited to, to read it before answering (#1229). Null offers neither
  /// button.
  final void Function(BuildContext context, String eventId)? onOpenEvent;

  /// Opens the invites the user sent (#487). Null offers no way there.
  final void Function(BuildContext context)? onOpenSent;

  /// Tells of each answer to an invite that ends on another screen, such as an
  /// event's (#1229). Null where nothing else answers one.
  final Stream<void>? answered;

  @override
  Widget build(BuildContext context) => BlocProvider<InviteInboxBloc>(
    create: (_) => InviteInboxBloc(
      remote: remote,
      analytics: analytics,
      onAccepted: onAccepted,
    )..add(const InviteInboxLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<InviteInboxBloc>().add(
          const InviteInboxLoadRequested(keepsRows: true),
        ),
        child: _InviteInboxView(
          onOpenHousehold: onOpenHousehold,
          onOpenEvent: onOpenEvent,
          onOpenSent: onOpenSent,
          answered: answered,
        ),
      ),
    ),
  );
}

class _InviteInboxView extends StatefulWidget {
  const _InviteInboxView({
    this.onOpenHousehold,
    this.onOpenEvent,
    this.onOpenSent,
    this.answered,
  });

  final void Function(BuildContext context, String householdId)?
  onOpenHousehold;
  final void Function(BuildContext context, String eventId)? onOpenEvent;
  final void Function(BuildContext context)? onOpenSent;
  final Stream<void>? answered;

  @override
  State<_InviteInboxView> createState() => _InviteInboxViewState();
}

class _InviteInboxViewState extends State<_InviteInboxView>
    with BgeOutcomeFocus {
  @override
  String get focusLabel => 'InviteInboxScreen';

  /// On the invite whose View event is open over the inbox. An answer given
  /// there takes the row away on return, and focus then goes to the heading,
  /// not to a neighbour, whose Accept a second Enter would press (#1229).
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (inviteId) => switch (context.read<InviteInboxBloc>().state) {
      InviteInboxReady(:final invites) =>
        invites.any((invite) => invite.id == inviteId)
            ? BgeRowStanding.listed
            : BgeRowStanding.gone,
      _ => BgeRowStanding.unknown,
    },
    target: (_) => headingFocus,
  );

  /// Hears [InviteInboxScreen.answered], from [initState] until [dispose].
  StreamSubscription<void>? _answered;

  @override
  void initState() {
    super.initState();
    _answered = widget.answered?.listen(_onAnsweredElsewhere);
  }

  @override
  void didUpdateWidget(_InviteInboxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.answered != oldWidget.answered) {
      unawaited(_answered?.cancel());
      _answered = widget.answered?.listen(_onAnsweredElsewhere);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void dispose() {
    unawaited(_answered?.cancel());
    _watch.dispose();
    super.dispose();
  }

  /// Reads the inbox again for an answer that ended on another screen, whose
  /// invite a read from before then still lists. Not under a page: the read as
  /// that page closes comes after the answer.
  void _onAnsweredElsewhere(void _) {
    if (!mounted || !TickerMode.getValuesNotifier(context).value.enabled) {
      return;
    }
    context.read<InviteInboxBloc>().add(
      const InviteInboxLoadRequested(keepsRows: true),
    );
  }

  void _onState(BuildContext context, InviteInboxState state) {
    // While a row's View event is watched, focus is the watch's to hand on:
    // an earlier answer's banner can still be up, and its Dismiss would take
    // the focus the heading is due. Any state with an outcome, not only a new
    // one, otherwise: after a refusal the re-read that drops the row comes
    // later, with the same outcome. And with none to dismiss, to the heading:
    // a read for an answer given on the event's screen can drop a row the
    // user has since gone on to.
    final watched = _watch.opened != null;
    _watch.listChanged();
    if (!watched && state is InviteInboxReady) {
      handRowFocusOn<_InboxRow>(orHeading: state.outcome == null);
    }
  }

  void _viewEvent(String inviteId, String eventId) {
    _watch.open(inviteId);
    widget.onOpenEvent!(context, eventId);
  }

  void _dismissOutcome(InviteInboxBloc bloc) {
    handDismissFocusOn(
      shows: () => switch (bloc.state) {
        InviteInboxReady(:final outcome) => outcome != null,
        _ => false,
      },
    );
    bloc.add(const InviteInboxOutcomeDismissed());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = InvitesLocalizations.of(context);

    return BlocConsumer<InviteInboxBloc, InviteInboxState>(
      listener: _onState,
      builder: (context, state) {
        final bloc = context.read<InviteInboxBloc>();
        final ready = state is InviteInboxReady ? state : null;
        final tokens = BgeTokens.of(context);
        final openSent = widget.onOpenSent;

        return BgePage.slivers(
          // #743: a household's screen opened from here asks for the
          // heading as it leaves by itself, once the user has left or
          // deleted the household.
          title: BgeHeadingAnchor(
            node: headingFocus,
            child: Text(l10n.inviteInboxTitle),
          ),
          width: BgePageWidth.pane,
          semanticChildCount: ready == null || ready.invites.isEmpty
              ? null
              : ready.invites.length,
          actions: [
            if (openSent != null)
              IconButton(
                key: InviteInboxScreen.sentKey,
                icon: const Icon(Icons.outbox_outlined),
                tooltip: l10n.sentInvitesTitle,
                onPressed: () => openSent(context),
              ),
          ],
          slivers: [
            if (ready?.outcome case final outcome?)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceMd),
                  child: _OutcomeBanner(
                    outcome: outcome,
                    onOpenHousehold: widget.onOpenHousehold,
                    onOpenEvent: widget.onOpenEvent,
                    dismissFocus: dismissFocus,
                    onDismiss: () => _dismissOutcome(bloc),
                  ),
                ),
              ),
            switch (state) {
              InviteInboxLoading() => BgeStateSliver(
                child: BgeLoadingState(
                  key: InviteInboxScreen.loadingKey,
                  label: l10n.inviteInboxLoading,
                ),
              ),
              InviteInboxFailed() => BgeStateSliver(
                child: BgeErrorState(
                  key: InviteInboxScreen.failedKey,
                  icon: Icons.cloud_off_outlined,
                  title: l10n.inviteInboxFailed,
                  body: l10n.invitesFailedBody,
                  retryLabel: l10n.invitesRetry,
                  onRetry: () => bloc.add(const InviteInboxLoadRequested()),
                ),
              ),
              InviteInboxReady(:final invites) when invites.isEmpty =>
                BgeStateSliver(
                  child: BgeEmptyState(
                    key: InviteInboxScreen.emptyKey,
                    icon: Icons.mail_outline,
                    title: l10n.inviteInboxEmpty,
                    action: openSent == null
                        ? null
                        : TextButton(
                            key: InviteInboxScreen.sentLinkKey,
                            onPressed: () => openSent(context),
                            child: Text(l10n.inviteInboxSentLink),
                          ),
                  ),
                ),
              final InviteInboxReady ready => BgeKeyedSliverList<PartyInvite>(
                items: ready.invites,
                keyOf: (invite) => InviteInboxScreen.rowKey(invite.id),
                itemBuilder: (context, invite) => _InboxRow(
                  invite: invite,
                  busy: ready.busy.contains(invite.id),
                  onViewEvent: switch (invite.context) {
                    EventInviteContext(:final eventId)
                        when widget.onOpenEvent != null =>
                      () => _viewEvent(invite.id, eventId),
                    _ => null,
                  },
                ),
              ),
            },
            if (ready != null && ready.hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: tokens.spaceMd),
                  child: BgeLoadMoreFooter(
                    label: l10n.invitesMore,
                    loadingLabel: l10n.invitesMoreLoading,
                    loading: ready.loadingMore,
                    buttonKey: InviteInboxScreen.moreKey,
                    onPressed: () => bloc.add(const InviteInboxMoreRequested()),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.invite,
    required this.busy,
    this.onViewEvent,
  });

  final PartyInvite invite;
  final bool busy;

  /// Opens the event the invite is to. Null offers no button: the invite is
  /// to something else, or nothing opens events.
  final VoidCallback? onViewEvent;

  /// Declining asks first: it cannot be taken back, and joining later takes
  /// a new invite. Accepting does not ask: it is what the invite is for.
  Future<void> _decline(BuildContext context) async {
    // Read before the dialog opens: a reload meanwhile can take this row,
    // and its context, off the screen.
    final bloc = context.read<InviteInboxBloc>();
    final confirmed = await confirmInviteDecline(
      context,
      confirmKey: InviteInboxScreen.declineConfirmKey,
    );
    if (confirmed && !bloc.isClosed) {
      bloc.add(InviteInboxAnswerRequested(InviteAnswer.decline, invite.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = InvitesLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final role = inviteRoleLabel(l10n, invite.context);
    final message = invite.message;
    final expiry = inviteExpiryLine(
      l10n,
      status: invite.status,
      expiresAt: invite.expiresAt,
    );
    final answers = inviteAnswersFor(invite.context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final viewEvent = onViewEvent;

    return BgeOutlinedRow(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text(inviteContextName(l10n, invite.context)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (role != null) Text(role),
                Text(l10n.inviteFrom(invite.inviter.label)),
                if (expiry != null) Text(expiry),
                if (message != null) ...[
                  const BgeGap.xs(),
                  Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ],
            ),
            trailing: busy ? const InviteBusyIndicator() : null,
          ),
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spaceMd,
              end: tokens.spaceMd,
              bottom: tokens.spaceSm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: tokens.spaceXs,
              children: [
                Wrap(
                  spacing: tokens.spaceSm,
                  runSpacing: tokens.spaceSm,
                  children: [
                    // Both are direct writes, so they wait for a connection
                    // (#49). Each carries the reason; the pair shows it once.
                    // An invite of a kind this app doesn't know offers no
                    // Accept (#511): it is hidden, not shown disabled.
                    if (answers.contains(InviteAnswer.accept))
                      BgeOnlineOnly(
                        enabled: !busy,
                        showNote: false,
                        child: FilledButton(
                          key: InviteInboxScreen.acceptKey(invite.id),
                          onPressed: busy || offline
                              ? null
                              : () => context.read<InviteInboxBloc>().add(
                                  InviteInboxAnswerRequested(
                                    InviteAnswer.accept,
                                    invite.id,
                                  ),
                                ),
                          child: Text(l10n.inviteInboxAccept),
                        ),
                      ),
                    BgeOnlineOnly(
                      enabled: !busy,
                      showNote: false,
                      child: TextButton(
                        key: InviteInboxScreen.declineKey(invite.id),
                        onPressed: busy || offline
                            ? null
                            : () => unawaited(_decline(context)),
                        child: Text(l10n.inviteInboxDecline),
                      ),
                    ),
                    // It opens a page and writes nothing, so it stays offline
                    // and while the row is busy.
                    if (viewEvent != null)
                      TextButton(
                        key: InviteInboxScreen.viewEventKey(invite.id),
                        onPressed: viewEvent,
                        child: Text(
                          l10n.inviteInboxViewEvent,
                          semanticsLabel: l10n.inviteInboxViewEventOf(
                            inviteContextName(l10n, invite.context),
                          ),
                        ),
                      ),
                  ],
                ),
                // Only offline: online it would still take the Column's gap.
                if (offline) const BgeOnlineOnlyNote(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OutcomeBanner extends StatelessWidget {
  const _OutcomeBanner({
    required this.outcome,
    required this.dismissFocus,
    required this.onDismiss,
    this.onOpenHousehold,
    this.onOpenEvent,
  });

  final InviteAnswerOutcome outcome;
  final FocusNode dismissFocus;
  final VoidCallback onDismiss;
  final void Function(BuildContext context, String householdId)?
  onOpenHousehold;
  final void Function(BuildContext context, String eventId)? onOpenEvent;

  @override
  Widget build(BuildContext context) {
    final l10n = InvitesLocalizations.of(context);
    final accepted = outcome.accepted;
    final openHousehold = onOpenHousehold;
    final openEvent = onOpenEvent;

    return BgeInlineBanner(
      key: InviteInboxScreen.outcomeKey,
      tone: inviteAnswerOutcomeTone(outcome.result),
      message: inviteAnswerOutcomeMessage(l10n, outcome),
      action: Wrap(
        // The banner puts its action at the end edge. Once the two buttons
        // no longer fit on one line, this keeps the second one there too.
        alignment: WrapAlignment.end,
        children: [
          if ((accepted, openHousehold) case (
            JoinedHousehold(:final householdId),
            final open?,
          ))
            TextButton(
              key: InviteInboxScreen.openHouseholdKey,
              onPressed: () => open(context, householdId),
              child: Text(l10n.inviteInboxOpenHousehold),
            ),
          if ((accepted, openEvent) case (
            JoinedEvent(:final eventId),
            final open?,
          ))
            TextButton(
              key: InviteInboxScreen.openEventKey,
              onPressed: () => open(context, eventId),
              child: Text(l10n.inviteInboxOpenEvent),
            ),
          TextButton(
            focusNode: dismissFocus,
            onPressed: onDismiss,
            child: Text(l10n.invitesDismiss),
          ),
        ],
      ),
    );
  }
}
