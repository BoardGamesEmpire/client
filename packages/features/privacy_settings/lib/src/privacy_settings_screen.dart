import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:privacy_settings/l10n/privacy_settings_localizations.dart';
import 'package:privacy_settings/src/privacy_settings_copy.dart';
import 'package:privacy_settings/src/privacy_settings_cubit.dart';
import 'package:privacy_settings/src/privacy_settings_state.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The Privacy page: who can reach the user on a server, and what others see
/// (#1332, #491, #1438).
///
/// The [cubit] is the session's, not the screen's, which neither makes nor
/// closes it. The page reads each time it opens, and keeps showing what was
/// read while it does.
///
/// Each control saves as it changes and shows the new value at once, with a
/// bar over it until the server has answered. It can be changed again
/// meanwhile, and the last choice wins. A failed save puts back what the
/// server last answered, with a banner under that control. The banner comes
/// into view only where its control already is, so one that arrives late
/// doesn't take the page from what the user is doing. One that arrived after
/// the page was left is brought into view as it opens again.
///
/// Where a read over settings already shown fails, a banner above them says
/// so, and reads again. A page scrolled as it arrives stays where the user is.
///
/// Who may invite the user is limited by the server's own policy. A rung past
/// it is disabled, and says why; one stored before the policy narrowed stays
/// the choice, and says that the policy applies. A stored choice this app
/// doesn't offer is shown as an option that leaves it as it is.
///
/// Every control writes to the server, so offline each is disabled, and one
/// note under the page says why.
class PrivacySettingsScreen extends StatefulWidget {
  const PrivacySettingsScreen({required this.cubit, super.key});

  static const Key retryKey = Key('privacy_settings.retry');

  /// The retry of the banner over settings that couldn't be read again.
  static const Key refreshRetryKey = Key('privacy_settings.refresh_retry');

  /// A setting's control and, under it, how its last save went.
  static Key blockKey(PrivacySetting setting) =>
      ValueKey('privacy_settings.block.${setting.name}');

  /// The switch of a setting that is on or off.
  static Key switchKey(PrivacySetting setting) =>
      ValueKey('privacy_settings.switch.${setting.name}');

  /// The option of an invite setting.
  static Key rungKey(PrivacySetting setting, Reach reach) =>
      BgeReachOptions.optionKey(_rungPrefix(setting), reach);

  static String _rungPrefix(PrivacySetting setting) =>
      'privacy_settings.${setting.name}';

  final PrivacySettingsCubit cubit;

  @override
  State<PrivacySettingsScreen> createState() => _PrivacySettingsScreenState();
}

class _PrivacySettingsScreenState extends State<PrivacySettingsScreen> {
  /// On the page's title, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'privacy settings heading',
    skipTraversal: true,
  );

  /// Holds the banner over settings that couldn't be read again, to ask whether
  /// focus is in it.
  final FocusNode _stale = FocusNode(
    debugLabel: 'privacy settings stale banner',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Whether a read the user asked for from that banner is running.
  bool _retrying = false;

  /// How many saves of each setting were started here. A failure's banner is
  /// keyed by it, so the same failure twice is a new banner, announced again,
  /// even where the second comes before a frame has shown the save going out.
  final Map<PrivacySetting, int> _attempts = {};

  /// The first setting, down the page, with a failed save as the page opened:
  /// one that arrived after the page was left.
  late final PrivacySetting? _failedWhileAway;

  @override
  void initState() {
    super.initState();
    widget.cubit.pageOpened();
    final failures = widget.cubit.state.failures;
    _failedWhileAway = PrivacySetting.values
        .where(failures.containsKey)
        .firstOrNull;
    unawaited(widget.cubit.read());
  }

  @override
  void didUpdateWidget(PrivacySettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.cubit, widget.cubit)) return;
    _retrying = false;
    oldWidget.cubit.pageClosed();
    widget.cubit.pageOpened();
    unawaited(widget.cubit.read());
  }

  @override
  void dispose() {
    widget.cubit.pageClosed();
    _heading.dispose();
    _stale.dispose();
    super.dispose();
  }

  void _retry() {
    // The button goes with the failure.
    _heading.requestFocus();
    unawaited(widget.cubit.read());
  }

  Future<void> _readAgain() async {
    final cubit = widget.cubit;
    setState(() => _retrying = true);
    await cubit.read();
    if (!mounted || !identical(cubit, widget.cubit)) return;
    // The banner goes, and its retry with it.
    if (cubit.state.readFailure == null && _stale.hasFocus) {
      _heading.requestFocus();
    }
    setState(() => _retrying = false);
  }

  void _change(PrivacySetting setting, UserSettingsPatch patch) {
    _attempts.update(setting, (count) => count + 1, ifAbsent: () => 1);
    unawaited(widget.cubit.change(patch));
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<PrivacySettingsCubit, PrivacySettingsState>(
        bloc: widget.cubit,
        builder: _buildState,
      );

  Widget _buildState(BuildContext context, PrivacySettingsState state) {
    final l10n = PrivacySettingsLocalizations.of(context);
    final shown = state.shown;
    final failure = state.reading ? null : state.readFailure;

    return BgePage(
      title: Focus(
        focusNode: _heading,
        child: Text(l10n.privacySettingsTitle),
      ),
      // The spinner and the failure sit mid-page, the settings at the top.
      centerVertically: shown == null,
      child: switch ((shown, failure)) {
        (final shown?, _) => _settings(context, l10n, state, shown),
        (null, final failure?) => BgeErrorState(
          retryKey: PrivacySettingsScreen.retryKey,
          icon: Icons.cloud_off_outlined,
          title: l10n.privacySettingsLoadFailed,
          body: readFailureWords(l10n, failure),
          retryLabel: l10n.privacySettingsRetry,
          onRetry: _retry,
        ),
        (null, null) => Center(
          child: BgeLoadingState(label: l10n.privacySettingsLoading),
        ),
      },
    );
  }

  Widget _settings(
    BuildContext context,
    PrivacySettingsLocalizations l10n,
    PrivacySettingsState state,
    UserSettings shown,
  ) {
    final offline = BgeConnectivityScope.offlineOf(context);
    // What the server holds, apart from any change being saved.
    final stored = state.settings!;

    Widget toggle(
      PrivacySetting setting, {
      required bool value,
      required String name,
      required String detail,
      required UserSettingsPatch Function({required bool on}) patch,
    }) => _block(
      l10n,
      state,
      setting,
      BgeOnlineOnly(
        showNote: false,
        child: BgeRowFocusRing(
          outsideSides: true,
          builder: (context, row) => SwitchListTile(
            key: PrivacySettingsScreen.switchKey(setting),
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            contentPadding: EdgeInsets.zero,
            title: Text(name),
            subtitle: Text(detail),
            value: value,
            onChanged: offline ? null : (on) => _change(setting, patch(on: on)),
          ),
        ),
      ),
    );

    Widget invites(
      PrivacySetting setting, {
      required Reach value,
      required Reach stored,
      required Reach limit,
      required UserSettingsPatch Function(Reach reach) patch,
    }) {
      final isOffered = inviteReaches.contains(value);
      bool pastLimit(Reach reach) =>
          reach != stored && reach.reachesFurtherThan(limit);
      return _block(
        l10n,
        state,
        setting,
        BgeReachOptions(
          keyPrefix: PrivacySettingsScreen._rungPrefix(setting),
          value: isOffered ? value : null,
          offered: inviteReaches,
          unchanged: isOffered
              ? null
              : (
                  label: l10n.privacySettingsUnchanged,
                  detail: l10n.privacySettingsUnchangedDetail,
                ),
          copy: (reach) =>
              inviteReachWords(l10n, reach, stored: stored, limit: limit),
          isDisabled: (reach) => offline || pastLimit(reach),
          disabledReason: BgeConnectivityScope.onlineOnlyReasonOf(context),
          detailSaysWhy: pastLimit,
          onChanged: (reach) {
            if (reach != null) _change(setting, patch(reach));
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_retrying || (state.readFailure != null && !state.reading))
          _ArrivesAbove(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Focus(
                  focusNode: _stale,
                  includeSemantics: false,
                  child: BgeRefreshBanner(
                    retryKey: PrivacySettingsScreen.refreshRetryKey,
                    failedMessage: l10n.privacySettingsRefreshFailed,
                    inProgressLabel: l10n.privacySettingsRefreshing,
                    retryLabel: l10n.privacySettingsRetry,
                    refreshing: _retrying,
                    onRetry: () => unawaited(_readAgain()),
                  ),
                ),
                const BgeGap.md(),
              ],
            ),
          ),
        BgeHeading(l10n.privacySettingsSeenHeading, headingLevel: 2),
        toggle(
          PrivacySetting.shareTyping,
          value: shown.shareTyping,
          name: l10n.privacySettingsShareTyping,
          detail: l10n.privacySettingsShareTypingDetail,
          patch: ({required on}) => UserSettingsPatch(shareTyping: on),
        ),
        toggle(
          PrivacySetting.showCollectionToFriends,
          value: shown.showCollectionToFriends,
          name: l10n.privacySettingsShowCollection,
          detail: l10n.privacySettingsShowCollectionDetail,
          patch: ({required on}) =>
              UserSettingsPatch(showCollectionToFriends: on),
        ),
        const BgeGap.lg(),
        BgeHeading(
          l10n.privacySettingsFriendRequestsHeading,
          headingLevel: 2,
        ),
        toggle(
          PrivacySetting.allowFriendRequests,
          value: shown.allowFriendRequests,
          name: l10n.privacySettingsAllowFriendRequests,
          detail: l10n.privacySettingsAllowFriendRequestsDetail,
          patch: ({required on}) => UserSettingsPatch(allowFriendRequests: on),
        ),
        const BgeGap.lg(),
        BgeHeading(l10n.privacySettingsHouseholdHeading, headingLevel: 2),
        invites(
          PrivacySetting.householdInvites,
          value: shown.allowHouseholdInvitesFrom,
          stored: stored.allowHouseholdInvitesFrom,
          limit: shown.householdInviteLimit,
          patch: (reach) => UserSettingsPatch(allowHouseholdInvitesFrom: reach),
        ),
        const BgeGap.lg(),
        BgeHeading(l10n.privacySettingsEventHeading, headingLevel: 2),
        invites(
          PrivacySetting.eventInvites,
          value: shown.allowEventInvitesFrom,
          stored: stored.allowEventInvitesFrom,
          limit: shown.eventInviteLimit,
          patch: (reach) => UserSettingsPatch(allowEventInvitesFrom: reach),
        ),
        // Only offline, under the controls it speaks for.
        if (offline) ...[
          const BgeGap.md(),
          const BgeOnlineOnlyNote(),
        ],
      ],
    );
  }

  Widget _block(
    PrivacySettingsLocalizations l10n,
    PrivacySettingsState state,
    PrivacySetting setting,
    Widget control,
  ) {
    final failure = state.failures[setting];
    return _SettingBlock(
      key: PrivacySettingsScreen.blockKey(setting),
      saving: state.saving.containsKey(setting),
      savingLabel: l10n.privacySettingsSaving,
      failure: failure == null ? null : saveFailureWords(l10n, failure),
      attempt: _attempts[setting],
      revealOnOpen: setting == _failedWhileAway,
      control: control,
    );
  }
}

/// A notice that arrives above what the user is reading. A page scrolled as it
/// does is scrolled on by the notice's height, so that what is on screen stays
/// put: a press there stores at once.
class _ArrivesAbove extends StatefulWidget {
  const _ArrivesAbove({required this.child});

  final Widget child;

  @override
  State<_ArrivesAbove> createState() => _ArrivesAboveState();
}

class _ArrivesAboveState extends State<_ArrivesAbove> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hold());
  }

  void _hold() {
    if (!mounted) return;
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    final box = context.findRenderObject();
    // A page at its top shows the notice. Never fights a scroll the user is
    // driving.
    if (position == null ||
        position.pixels <= 0 ||
        position.userScrollDirection != ScrollDirection.idle ||
        box is! RenderBox) {
      return;
    }
    position.jumpTo(position.pixels + box.size.height);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A setting's control, with the bar of its save over it and its failed save's
/// banner under it. The control keeps its place, and its focus, as they come
/// and go.
///
/// A failure that arrives while the control is on screen brings its banner
/// into view, by the least that shows it. One that arrives while it isn't
/// leaves the page where it is, as `BgeLoadMoreFooter` does; the banner is a
/// live region either way. With [revealOnOpen], a failure there from the start
/// is brought into view too.
class _SettingBlock extends StatefulWidget {
  const _SettingBlock({
    required this.saving,
    required this.savingLabel,
    required this.failure,
    required this.attempt,
    required this.revealOnOpen,
    required this.control,
    super.key,
  });

  final bool saving;
  final String savingLabel;

  /// What the failed save's banner says, or null for none.
  final String? failure;

  /// Which save of the setting this is, which keys the banner.
  final int? attempt;

  final bool revealOnOpen;

  final Widget control;

  @override
  State<_SettingBlock> createState() => _SettingBlockState();
}

class _SettingBlockState extends State<_SettingBlock> {
  final GlobalKey _control = GlobalKey(debugLabel: 'privacy setting');
  final GlobalKey _banner = GlobalKey(debugLabel: 'privacy setting failure');

  @override
  void initState() {
    super.initState();
    // At once, so the page opens there, and a notice that arrives above it
    // next finds it already scrolled.
    if (widget.revealOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reveal(animated: false),
      );
    }
  }

  @override
  void didUpdateWidget(_SettingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final arrives =
        widget.failure != null &&
        (oldWidget.failure != widget.failure ||
            oldWidget.attempt != widget.attempt);
    // Asked now, before this frame's layout: the control is where the user
    // saw it.
    if (arrives && _controlIsOnScreen()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  ScrollableState? get _scrollable =>
      Scrollable.maybeOf(context, axis: Axis.vertical);

  bool _controlIsOnScreen() {
    final box = _control.currentContext?.findRenderObject();
    final viewport = _scrollable?.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.hasSize ||
        !viewport.hasSize) {
      return false;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    return top < viewport.size.height && top + box.size.height > 0;
  }

  void _reveal({bool animated = true}) {
    if (!mounted) return;
    // Never fights a scroll the user is driving.
    if (_scrollable?.position.userScrollDirection != ScrollDirection.idle) {
      return;
    }
    final banner = _banner.currentContext?.findRenderObject();
    if (banner is! RenderBox || !banner.hasSize) return;
    final tokens = BgeTokens.of(context);
    banner.showOnScreen(
      rect: (Offset.zero & banner.size).inflate(tokens.spaceMd),
      duration: animated
          ? BgeMotion.durationOf(context, tokens.motionShort)
          : Duration.zero,
      curve: BgeMotion.enter,
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      BgeSavingBar(saving: widget.saving, label: widget.savingLabel),
      KeyedSubtree(key: _control, child: widget.control),
      if (widget.failure case final failure?) ...[
        const BgeGap.sm(),
        KeyedSubtree(
          key: _banner,
          child: BgeInlineBanner(
            key: ValueKey(widget.attempt),
            tone: BgeBannerTone.error,
            message: failure,
            // This page can show several outcomes at once, so each comes into
            // view only where the user is (STYLE_GUIDE, "Error and outcome
            // surfaces").
            reveal: false,
          ),
        ),
      ],
    ],
  );
}
