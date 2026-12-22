import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:linked_accounts/l10n/linked_accounts_localizations.dart';
import 'package:linked_accounts/src/link_username_control.dart';
import 'package:linked_accounts/src/linked_accounts_bloc.dart';
import 'package:linked_accounts/src/linked_accounts_event.dart';
import 'package:linked_accounts/src/linked_accounts_state.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _usernameControl = 'username';

/// The signed-in user's accounts at upstreams such as BoardGameGeek (#1051):
/// each with Unlink, and a form that links a BoardGameGeek account by its
/// username while the server can link one and the user has none.
///
/// The screen makes its own [LinkedAccountsBloc] and reads the list when it
/// opens. Nothing is cached.
///
/// ## Rows
///
/// A row names its upstream and the account, says when it was linked, and on
/// an unverified one says in text that nothing confirms it is the user's. An
/// upstream this app has no name for is called another site, never by its key.
/// View profile is offered for an http or https address only, and Unlink on
/// every row. The buttons sit under the row's text rather than beside it, so
/// they wrap at 320dp and 200% text.
///
/// ## The link form
///
/// Three notes say what a link is before the username is asked for, and the
/// server's privacy policy sits above the button, with the day it last
/// changed. The field has no autofill hints: a password manager would offer
/// the account for this server.
///
/// Linking asks BoardGameGeek about the name, which can take up to a minute. A
/// note above the button says so before the press, since a busy button's label
/// is one line. Meanwhile the field is read-only and every Unlink is disabled:
/// one write is out at a time. Link and Unlink both write to the
/// server, so offline each is disabled through [BgeOnlineOnly], and one note
/// under the page says why once.
///
/// ## Outcomes
///
/// A link's failure is shown by the form's button, where the username can be
/// put right, and editing the username retires it. Every other outcome, and a
/// link's failure once the form has gone, is a [BgeInlineBanner] at the top of
/// the content with a Dismiss. The top banner is keyed by the attempt it
/// answers, so the same answer twice is a new banner, announced again.
///
/// ## Keeping keyboard focus
///
/// Try again and Dismiss each go with what held them, so each hands focus to
/// the page's title, which is no Tab stop but is always there. A row or the
/// form that goes while it holds focus, after an unlink or a link, hands it to
/// the title too. Where a page is over this one by then, as the privacy policy
/// can be, the title gets it when this one is on top again, so nothing is
/// taken from that page.
///
/// ## Closing the bloc
///
/// The bloc closes as the route pops, not when the screen is disposed: the
/// route stays mounted through its exit transition, and a link can still be
/// out when the user leaves. It closes on dispose too, for a route that goes
/// without a pop.
class LinkedAccountsScreen extends StatefulWidget {
  const LinkedAccountsScreen({
    required this.remote,
    required this.acceptLanguage,
    required this.openPrivacyPolicy,
    required this.openLink,
    super.key,
  });

  static const Key outcomeKey = Key('linked_accounts.outcome');
  static const Key dismissKey = Key('linked_accounts.dismiss');
  static const Key retryKey = Key('linked_accounts.retry');
  static const Key usernameKey = Key('linked_accounts.username');
  static const Key policyKey = Key('linked_accounts.policy');
  static const Key submitKey = Key('linked_accounts.submit');
  static const Key confirmUnlinkKey = Key('linked_accounts.confirm_unlink');
  static const Key cancelUnlinkKey = Key('linked_accounts.cancel_unlink');

  /// The row of the account at [upstream].
  static Key rowKey(String upstream) =>
      ValueKey('linked_accounts.row.$upstream');

  /// The Unlink button of the account at [upstream].
  static Key unlinkKey(String upstream) =>
      ValueKey('linked_accounts.unlink.$upstream');

  /// The View profile button of the account at [upstream].
  static Key profileKey(String upstream) =>
      ValueKey('linked_accounts.profile.$upstream');

  final UpstreamAccountRemoteDataSource remote;

  /// The language the privacy policy is asked about in, read at each read of
  /// the list, from the screen as it is then.
  final String? Function() acceptLanguage;

  /// Opens the privacy policy the server serves at `endpoint`, a path on it.
  final void Function(String endpoint) openPrivacyPolicy;

  /// Opens an account's page at its upstream.
  final void Function(Uri uri) openLink;

  @override
  State<LinkedAccountsScreen> createState() => _LinkedAccountsScreenState();
}

class _LinkedAccountsScreenState extends State<LinkedAccountsScreen> {
  late final LinkedAccountsBloc _bloc;

  /// Whether [_bloc] was closed. Kept here rather than read from the bloc:
  /// `isClosed` turns true only once its close has run, and an event added
  /// meanwhile would throw.
  bool _closed = false;

  late final FormGroup _form = FormGroup({
    _usernameControl: linkUsernameControl(),
  });

  late final StreamSubscription<Object?> _edits;

  /// The top banner's key, new with each link or unlink started here: see
  /// "Outcomes".
  GlobalKey _outcomeKey = _newOutcomeKey();

  static GlobalKey _newOutcomeKey() =>
      GlobalKey(debugLabel: 'linked accounts outcome');

  /// On the page's title, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'linked accounts heading',
    skipTraversal: true,
  );

  /// Whether a control that held the focus went while this page was covered,
  /// so the title is owed it.
  bool _titleOwed = false;

  @override
  void initState() {
    super.initState();
    _bloc = LinkedAccountsBloc(
      remote: widget.remote,
      // Not the callback itself: the app gives a new one as its language
      // changes, and this page stays.
      acceptLanguage: () => widget.acceptLanguage(),
    )..add(const LinkedAccountsRequested());
    _edits = _form
        .control(_usernameControl)
        .valueChanges
        .listen((_) => _retireLinkFailure());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Both read on every call, so that this is called as the page is covered
    // and uncovered: by a page over it, or over the shell that holds it.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final outerCurrent = BgeOuterRoute.maybeOf(context)?.current ?? true;
    if (!current || !outerCurrent || !_titleOwed) return;
    _titleOwed = false;
    handFocusOnAfterFrame(
      context,
      untouched: FocusScope.of(context, createDependency: false).focusedChild,
      to: () => _heading,
    );
  }

  @override
  void dispose() {
    _close();
    unawaited(_edits.cancel());
    _form.dispose();
    _heading.dispose();
    super.dispose();
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    unawaited(_bloc.close());
  }

  void _add(LinkedAccountsEvent event) {
    if (!_closed) _bloc.add(event);
  }

  /// A link's failure answers the username as it was. An unlink's outcome
  /// says nothing about it, and stays.
  void _retireLinkFailure() {
    if (_bloc.state.outcome is AccountLinkFailed) {
      _add(const LinkedAccountsOutcomeCleared());
    }
  }

  void _retry() {
    _heading.requestFocus();
    _add(const LinkedAccountsRequested());
  }

  void _dismiss() {
    _heading.requestFocus();
    _add(const LinkedAccountsOutcomeCleared());
  }

  void _link() {
    final state = _bloc.state;
    // The button is disabled for each of these; the keyboard's done isn't.
    if (BgeConnectivityScope.offlineOf(context) ||
        state.linking ||
        state.unlinking != null) {
      return;
    }
    if (!_form.valid) {
      _form.rejectSubmit();
      return;
    }
    setState(() => _outcomeKey = _newOutcomeKey());
    _add(
      BoardGameGeekLinkRequested(
        _form.control(_usernameControl).value as String,
      ),
    );
  }

  Future<void> _unlink(UpstreamAccount account) async {
    // A banner left under the dialog's barrier is read again when the dialog
    // closes, as news it no longer is (#582).
    _add(const LinkedAccountsOutcomeCleared());
    if (!await _confirmUnlink(account) || !mounted || _closed) return;
    setState(() => _outcomeKey = _newOutcomeKey());
    _add(LinkedAccountUnlinkRequested(account));
  }

  Future<bool> _confirmUnlink(UpstreamAccount account) async {
    final l10n = LinkedAccountsLocalizations.of(context);
    final upstream = _upstreamName(account.upstream);
    final title = upstream == null
        ? l10n.linkedAccountsUnlinkTitleUnknown
        : l10n.linkedAccountsUnlinkTitle(upstream);
    final confirmed = await showBgeDialog<bool>(
      context,
      semanticLabel: title,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        semanticLabel: title,
        title: Text(title),
        content: Text(
          l10n.linkedAccountsUnlinkBody(
            upstream ?? l10n.linkedAccountsUnknownUpstream,
          ),
        ),
        actions: [
          TextButton(
            key: LinkedAccountsScreen.cancelUnlinkKey,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.linkedAccountsCancel),
          ),
          TextButton(
            key: LinkedAccountsScreen.confirmUnlinkKey,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.linkedAccountsUnlink),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  /// Hands focus to the title when a focused control's row or form has gone:
  /// see "Keeping keyboard focus".
  ///
  /// Runs before the frame that takes it away, while the control still holds
  /// focus, so the framework never falls back to another one.
  void _onControlsChanged(BuildContext context, LinkedAccountsState state) {
    // Under another page, the control to ask about is the one Back would give
    // the focus back to.
    final covered = anyRouteOver(context);
    final held = covered
        ? FocusScope.of(context, createDependency: false).focusedChild
        : FocusManager.instance.primaryFocus;
    final focused = held?.context;
    if (focused == null) return;
    final row = focused.findAncestorWidgetOfExactType<_AccountRow>();
    final rowGone =
        row != null &&
        !_accountsOf(state).any(
          (account) => account.upstream == row.account.upstream,
        );
    final formGone =
        !state.canLinkBoardGameGeek &&
        focused.findAncestorWidgetOfExactType<_LinkForm>() != null;
    if (!rowGone && !formGone) return;
    // Asked for now, a covered page's title would take the focus from the page
    // over it.
    if (covered) {
      _titleOwed = true;
    } else {
      _heading.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _close();
    },
    child: BlocListener<LinkedAccountsBloc, LinkedAccountsState>(
      bloc: _bloc,
      listenWhen: (previous, current) => previous.accounts != current.accounts,
      listener: _onControlsChanged,
      child: BlocBuilder<LinkedAccountsBloc, LinkedAccountsState>(
        bloc: _bloc,
        builder: _buildState,
      ),
    ),
  );

  Widget _buildState(BuildContext context, LinkedAccountsState state) {
    final l10n = LinkedAccountsLocalizations.of(context);
    final loaded = state.status == LinkedAccountsStatus.loaded;

    return BgePage(
      title: Focus(
        focusNode: _heading,
        child: Text(l10n.linkedAccountsTitle),
      ),
      // The spinner and the failure sit mid-page, the list at the top.
      centerVertically: !loaded,
      child: switch (state.status) {
        LinkedAccountsStatus.loading => Center(
          child: BgeLoadingState(label: l10n.linkedAccountsLoading),
        ),
        LinkedAccountsStatus.loadFailed => BgeErrorState(
          retryKey: LinkedAccountsScreen.retryKey,
          icon: Icons.cloud_off_outlined,
          title: l10n.linkedAccountsLoadFailed,
          body: l10n.linkedAccountsLoadFailedBody,
          retryLabel: l10n.linkedAccountsRetry,
          onRetry: _retry,
        ),
        LinkedAccountsStatus.loaded => _loaded(context, l10n, state),
      },
    );
  }

  Widget _loaded(
    BuildContext context,
    LinkedAccountsLocalizations l10n,
    LinkedAccountsState state,
  ) {
    final offline = BgeConnectivityScope.offlineOf(context);
    final accounts = _accountsOf(state);
    final canLink = state.canLinkBoardGameGeek;
    final linking = state.linking;
    final unlinking = state.unlinking;
    final outcome = state.outcome;
    // By the form's button while there is one, else with the rest at the top.
    final inForm = canLink && outcome is AccountLinkFailed;

    Widget accountRow(UpstreamAccount account) {
      final busy = unlinking == account.upstream;
      // Offline every Unlink is disabled, the busy one too: no press of its
      // own made it so. So is each other one while a write is out.
      final pressable = !offline && !linking && (unlinking == null || busy);
      final profile = account.profileUri;
      return _AccountRow(
        key: LinkedAccountsScreen.rowKey(account.upstream),
        account: account,
        unlinking: busy,
        onUnlink: pressable ? () => unawaited(_unlink(account)) : null,
        onViewProfile: profile == null ? null : () => widget.openLink(profile),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (outcome != null && !inForm) ...[
          KeyedSubtree(
            key: _outcomeKey,
            child: _OutcomeBanner(outcome: outcome, onDismiss: _dismiss),
          ),
          const BgeGap.lg(),
        ],
        BgeHeading(l10n.linkedAccountsYours, headingLevel: 2),
        if (accounts.isEmpty) ...[
          const BgeGap.sm(),
          Text(l10n.linkedAccountsNone),
        ],
        for (final account in accounts) accountRow(account),
        if (canLink) ...[
          const BgeGap.lg(),
          _LinkForm(
            form: _form,
            policy: state.accounts!.privacyPolicy,
            linking: linking,
            enabled: !offline && !linking && unlinking == null,
            failure: inForm ? _failureOf(l10n, outcome) : null,
            onSubmit: _link,
            onOpenPolicy: widget.openPrivacyPolicy,
          ),
        ] else if (accounts.isEmpty) ...[
          const BgeGap.lg(),
          Text(l10n.linkedAccountsNotOffered),
        ],
        // Only offline, and only over a control it speaks for.
        if (offline && (canLink || accounts.isNotEmpty)) ...[
          const BgeGap.md(),
          const BgeOnlineOnlyNote(),
        ],
      ],
    );
  }

  BgeFormFailure _failureOf(
    LinkedAccountsLocalizations l10n,
    LinkedAccountsOutcome outcome,
  ) {
    final (_, title, message) = _words(l10n, outcome);
    return BgeFormFailure(
      key: LinkedAccountsScreen.outcomeKey,
      title: title,
      message: message,
    );
  }
}

List<UpstreamAccount> _accountsOf(LinkedAccountsState state) =>
    state.accounts?.upstreamAccounts ?? const [];

/// The upstream's own name, or null for one this app has no name for: its key
/// is never shown.
String? _upstreamName(String upstream) => switch (upstream) {
  UpstreamKeys.boardGameGeek => 'BoardGameGeek',
  UpstreamKeys.steam => 'Steam',
  UpstreamKeys.igdb => 'IGDB',
  _ => null,
};

/// The tone, title and words of [outcome], by its reason, never by any text
/// the server sent.
(BgeBannerTone, String?, String) _words(
  LinkedAccountsLocalizations l10n,
  LinkedAccountsOutcome outcome,
) => switch (outcome) {
  AccountLinked(:final account) => (
    BgeBannerTone.success,
    null,
    l10n.linkedAccountsLinked(
      account.name,
      _upstreamName(account.upstream) ?? l10n.linkedAccountsUnknownUpstream,
    ),
  ),
  AccountUnlinked(:final account) => (
    BgeBannerTone.success,
    null,
    switch (_upstreamName(account.upstream)) {
      final name? => l10n.linkedAccountsUnlinked(name),
      null => l10n.linkedAccountsUnlinkedUnknown,
    },
  ),
  AccountLinkFailed(reason: LinkFailureReason.unconfirmed) ||
  AccountUnlinkFailed(unconfirmed: true) => (
    BgeBannerTone.error,
    l10n.linkedAccountsUnconfirmedTitle,
    l10n.linkedAccountsUnconfirmed,
  ),
  AccountLinkFailed(:final reason, :final retryAfter) => (
    BgeBannerTone.error,
    l10n.linkedAccountsLinkFailedTitle,
    switch (reason) {
      LinkFailureReason.unknownUsername =>
        l10n.linkedAccountsErrorUnknownUsername,
      LinkFailureReason.throttled =>
        retryAfter == null
            ? l10n.linkedAccountsErrorThrottledNoWait
            : l10n.linkedAccountsErrorThrottled(_secondsUp(retryAfter)),
      LinkFailureReason.unreachable => l10n.linkedAccountsErrorUnreachable,
      LinkFailureReason.notLinkable => l10n.linkedAccountsErrorNotLinkable,
      LinkFailureReason.alreadyLinked => l10n.linkedAccountsErrorAlreadyLinked,
      LinkFailureReason.forbidden => l10n.linkedAccountsErrorForbidden,
      // Unconfirmed is matched above.
      LinkFailureReason.generic ||
      LinkFailureReason.unconfirmed => l10n.linkedAccountsErrorGeneric,
    },
  ),
  AccountUnlinkFailed() => (
    BgeBannerTone.error,
    l10n.linkedAccountsUnlinkFailedTitle,
    l10n.linkedAccountsErrorGeneric,
  ),
};

/// [wait] in whole seconds, rounded up, so a retry is never asked for early.
int _secondsUp(Duration wait) =>
    (wait.inMicroseconds / Duration.microsecondsPerSecond).ceil();

/// One linked account: its upstream, name, date and verification, read as one,
/// with View profile and Unlink under them.
class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.unlinking,
    required this.onUnlink,
    required this.onViewProfile,
    super.key,
  });

  final UpstreamAccount account;

  /// Whether this account's unlink is out.
  final bool unlinking;

  /// Asks to unlink this account. Null disables Unlink.
  final VoidCallback? onUnlink;

  /// Opens the account's page. Null where it has none to open.
  final VoidCallback? onViewProfile;

  @override
  Widget build(BuildContext context) {
    final l10n = LinkedAccountsLocalizations.of(context);
    final upstream = _upstreamName(account.upstream);
    final inSentence = upstream ?? l10n.linkedAccountsUnknownUpstream;
    final label = unlinking
        ? l10n.linkedAccountsUnlinking
        : l10n.linkedAccountsUnlink;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MergeSemantics(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(upstream ?? l10n.linkedAccountsUnknownUpstreamTitle),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(account.name),
                Text(l10n.linkedAccountsLinkedOn(account.linkedAt.toLocal())),
                if (!account.verified)
                  Text(l10n.linkedAccountsUnverified(inSentence)),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: BgeTokens.of(context).spaceSm,
          children: [
            if (onViewProfile != null)
              TextButton(
                key: LinkedAccountsScreen.profileKey(account.upstream),
                style: _wrappingShape(context),
                onPressed: onViewProfile,
                child: Text(
                  l10n.linkedAccountsViewProfile,
                  semanticsLabel: l10n.linkedAccountsViewProfileSemantics(
                    account.name,
                    inSentence,
                  ),
                ),
              ),
            BgeOnlineOnly(
              enabled: onUnlink != null,
              showNote: false,
              child: BgeInertButton(
                inert: unlinking,
                // Every row's button reads "Unlink", so its name adds the
                // row's after that word, which it must hold (WCAG 2.5.3).
                label: unlinking
                    ? label
                    : l10n.linkedAccountsUnlinkSemantics(inSentence),
                onPressed: onUnlink,
                builder: (context, focusNode, onPressed) => TextButton.icon(
                  key: LinkedAccountsScreen.unlinkKey(account.upstream),
                  focusNode: focusNode,
                  onPressed: onPressed,
                  style: unlinking
                      ? BgeInertButton.heldStyle(
                          context,
                          muted: false,
                        ).merge(_wrappingShape(context))
                      : _wrappingShape(context),
                  icon: unlinking
                      ? const BgeSpinner()
                      : const Icon(Icons.link_off),
                  // TextButton.icon puts the label in a Flexible, so it wraps.
                  label: Text(label),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The form that links a BoardGameGeek account: what a link is, the username,
/// the privacy policy and the button.
class _LinkForm extends StatelessWidget {
  const _LinkForm({
    required this.form,
    required this.policy,
    required this.linking,
    required this.enabled,
    required this.failure,
    required this.onSubmit,
    required this.onOpenPolicy,
  });

  final FormGroup form;
  final UpstreamPrivacyPolicy policy;

  /// Whether a link is out.
  final bool linking;

  /// Whether the button may be pressed: online, with no write out.
  final bool enabled;

  final BgeFormFailure? failure;
  final VoidCallback onSubmit;
  final void Function(String endpoint) onOpenPolicy;

  @override
  Widget build(BuildContext context) {
    final l10n = LinkedAccountsLocalizations.of(context);
    final endpoint = policy.endpointOrNull;

    return ReactiveForm(
      formGroup: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BgeHeading(l10n.linkedAccountsLinkHeading, headingLevel: 2),
          const BgeGap.sm(),
          Text(l10n.linkedAccountsLinkUnverifiedNote),
          const BgeGap.sm(),
          Text(l10n.linkedAccountsLinkPasswordNote),
          const BgeGap.sm(),
          Text(l10n.linkedAccountsLinkPrivateNote),
          const BgeGap.md(),
          BgeTextField(
            key: LinkedAccountsScreen.usernameKey,
            formControlName: _usernameControl,
            label: l10n.linkedAccountsUsername,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            readOnly: linking,
            onSubmitted: onSubmit,
            validationMessages: {
              ValidationMessage.required: (_) =>
                  l10n.linkedAccountsUsernameRequired,
              LinkUsernameErrors.tooLong: (_) =>
                  l10n.linkedAccountsUsernameTooLong,
              LinkUsernameErrors.nul: (_) => l10n.linkedAccountsUsernameInvalid,
            },
          ),
          if (endpoint != null) ...[
            const BgeGap.md(),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: LinkedAccountsScreen.policyKey,
                style: _wrappingShape(context),
                onPressed: () => onOpenPolicy(endpoint),
                child: Text(l10n.linkedAccountsPolicy),
              ),
            ),
            // The server's date is the day it means, wherever this is read.
            Text(l10n.linkedAccountsPolicyUpdated(policy.updatedAt.toUtc())),
          ],
          const BgeGap.md(),
          BgeFormActions(
            failure: failure,
            action: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Here before the press and through the link, so nothing
                // moves, and in full: a busy button's label is one line.
                Text(l10n.linkedAccountsLinkWaitNote),
                const BgeGap.sm(),
                BgeOnlineOnly(
                  enabled: enabled,
                  showNote: false,
                  child: BgeSubmitButton(
                    key: LinkedAccountsScreen.submitKey,
                    label: l10n.linkedAccountsLink,
                    progressLabel: l10n.linkedAccountsLinking,
                    submitting: linking,
                    onPressed: enabled ? onSubmit : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How the last link or unlink went, with a Dismiss that retires it.
class _OutcomeBanner extends StatelessWidget {
  const _OutcomeBanner({required this.outcome, required this.onDismiss});

  final LinkedAccountsOutcome outcome;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = LinkedAccountsLocalizations.of(context);
    final (tone, title, message) = _words(l10n, outcome);

    return BgeInlineBanner(
      key: LinkedAccountsScreen.outcomeKey,
      tone: tone,
      title: title,
      message: message,
      action: TextButton(
        key: LinkedAccountsScreen.dismissKey,
        onPressed: onDismiss,
        child: Text(l10n.linkedAccountsDismiss),
      ),
    );
  }
}

/// The shape of a button whose label can wrap: a rounded box, in place of the
/// theme's stadium, whose curved ends would cut into a wrapped label (#764).
/// The focus ring follows the shape it is given (#644).
ButtonStyle _wrappingShape(BuildContext context) {
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(BgeTokens.of(context).radiusMd),
  );
  return ButtonStyle(
    shape: WidgetStatePropertyAll(shape),
    backgroundBuilder: BgeButtonFocusRing.builder(
      shape,
      placement: BgeButtonFocusRingPlacement.inside,
    ),
  );
}
