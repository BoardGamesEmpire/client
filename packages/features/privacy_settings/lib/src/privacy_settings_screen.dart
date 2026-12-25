import 'dart:async';

import 'package:flutter/material.dart';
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
/// Each control saves as it changes and shows the new value at once. While it
/// saves it is read-only, so it keeps the user's place. A failed save puts the
/// old value back, with a banner under that control. The others stay usable.
///
/// Who may invite the user is limited by the server's own policy. A rung past
/// it is disabled, and says why; one stored before the policy narrowed stays
/// the choice, and says that the policy applies.
///
/// Every control writes to the server, so offline each is disabled, and one
/// note under the page says why.
class PrivacySettingsScreen extends StatefulWidget {
  const PrivacySettingsScreen({required this.cubit, super.key});

  static const Key retryKey = Key('privacy_settings.retry');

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

  /// How many saves of each setting were started here. A failure's banner is
  /// keyed by it, so the same failure twice is a new banner, announced again,
  /// even where the second comes before a frame has shown the save going out.
  final Map<PrivacySetting, int> _attempts = {};

  @override
  void initState() {
    super.initState();
    unawaited(widget.cubit.read());
  }

  @override
  void didUpdateWidget(PrivacySettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.cubit, widget.cubit)) return;
    oldWidget.cubit.forgetFailures();
    unawaited(widget.cubit.read());
  }

  @override
  void dispose() {
    widget.cubit.forgetFailures();
    _heading.dispose();
    super.dispose();
  }

  void _retry() {
    // The button goes with the failure.
    _heading.requestFocus();
    unawaited(widget.cubit.read());
  }

  void _change(PrivacySetting setting, UserSettingsPatch patch) {
    // Read-only while it saves.
    if (widget.cubit.state.saving.containsKey(setting)) return;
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
            // Through its own save it stays enabled and ignores presses, so
            // it keeps focus (STYLE_GUIDE §5).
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
    }) => _block(
      l10n,
      state,
      setting,
      BgeReachOptions(
        keyPrefix: PrivacySettingsScreen._rungPrefix(setting),
        value: value,
        offered: inviteReaches,
        copy: (reach) =>
            inviteReachWords(l10n, reach, stored: stored, limit: limit),
        isDisabled: (reach) =>
            offline || (reach != stored && reach.reachesFurtherThan(limit)),
        disabledReason: BgeConnectivityScope.onlineOnlyReasonOf(context),
        readOnly: state.saving.containsKey(setting),
        onChanged: (reach) {
          if (reach != null) _change(setting, patch(reach));
        },
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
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

  /// [control], with its failed save's banner under it. The control keeps its
  /// place, and its focus, as the banner comes and goes.
  Widget _block(
    PrivacySettingsLocalizations l10n,
    PrivacySettingsState state,
    PrivacySetting setting,
    Widget control,
  ) => Column(
    key: PrivacySettingsScreen.blockKey(setting),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      control,
      if (state.failures[setting] case final failure?) ...[
        const BgeGap.sm(),
        BgeInlineBanner(
          key: ValueKey(_attempts[setting]),
          tone: BgeBannerTone.error,
          message: saveFailureWords(l10n, failure),
        ),
      ],
    ],
  );
}
