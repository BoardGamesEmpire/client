import 'dart:convert';
import 'dart:io';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Every string a [BgeAlertDialog] shows as its title, by the ARB file it is
/// in. Some are passed in by a caller, so the dialog's own file doesn't name
/// them. Add a new dialog's title here.
const Map<String, List<String>> _titles = {
  'packages/app_shell/lib/l10n/intl_en.arb': [
    'homeCustomizeDefaultConfirmTitle',
    'shellBootstrapErrorResetConfirmTitle',
    'shellDatabaseRecoveredTitle',
  ],
  'packages/features/api_keys/lib/l10n/intl_en.arb': [
    'apiKeyCriticalConfirmTitle',
    'apiKeyDeleteConfirmTitle',
    'apiKeyLeaveTitle',
  ],
  'packages/features/auth/lib/l10n/intl_en.arb': [
    'signInMethodsUnlinkConfirmTitle',
    'signInMethodsUnlinkRemovedConfirmTitle',
  ],
  'packages/features/catalog/lib/l10n/intl_en.arb': [
    'catalogEditLeaveTitle',
  ],
  'packages/features/collection/lib/l10n/intl_en.arb': [
    'collectionCopyTakeBackTitle',
    'removeCopyTitle',
    'removeFromCollectionTitle',
  ],
  'packages/features/data_gateway/lib/l10n/intl_en.arb': [
    'dataGatewayDeleteConfirmTitle',
    'dataGatewayLanguagePickerTitle',
  ],
  'packages/features/events/lib/l10n/intl_en.arb': [
    'eventsApproveConfirmTitle',
    'eventsAttendeeNotGoingTitle',
    'eventsAttendeeRemoveTitle',
    'eventsCancelConfirmTitle',
    'eventsChatDeleteOwnTitle',
    'eventsChatDeleteTitle',
    'eventsChatDeleteUnnamedTitle',
    'eventsChatMuteTitle',
    'eventsCheckInUndoTitle',
    'eventsCloseVoteConfirmTitle',
    'eventsDateAddTitle',
    'eventsDateCancelTitle',
    'eventsDateConfirmTitle',
    'eventsDateDeclineTitle',
    'eventsDateEditTitle',
    'eventsDateEndTitle',
    'eventsDateOpenTitle',
    'eventsDateRemoveTitle',
    'eventsDeleteConfirmTitle',
    'eventsInviteRevokeTitle',
    'eventsInviteWithdrawTitle',
    'eventsLineupAddStartedTitle',
    'eventsLineupAddTitle',
    'eventsLineupRemoveConfirm',
    'eventsRejectConfirmTitle',
    'eventsReopenConfirmTitle',
    'eventsRsvpNotGoingTitle',
    'eventsRsvpNoteTitle',
    'eventsTakeBackTheirsConfirmTitle',
    'eventsVoteNoteTitle',
    'eventsWithdrawConfirmTitle',
  ],
  'packages/features/friends/lib/l10n/intl_en.arb': [
    'friendsDeclineConfirmTitle',
    'friendsRemoveConfirmTitle',
  ],
  'packages/features/household/lib/l10n/intl_en.arb': [
    'adminHouseholdRestoreConfirmTitle',
    'editHouseholdLanguagePickerTitle',
    'householdDeleteConfirmTitle',
    'householdExclusionReasonTitle',
    'householdInviteRevokeConfirmTitle',
    'householdInviteTurnDownConfirmTitle',
    'householdLeaveConfirmTitle',
    'householdMemberMakeOwnerConfirmTitle',
    'householdMemberMakeOwnerConfirmTitleUnnamed',
    'householdMemberRemoveConfirmTitle',
    'householdMemberRemoveConfirmTitleUnnamed',
    'householdMemberRoleDialogTitle',
  ],
  'packages/features/invites/lib/l10n/intl_en.arb': [
    'inviteInboxDeclineConfirmTitle',
  ],
  'packages/features/linked_accounts/lib/l10n/intl_en.arb': [
    'linkedAccountsUnlinkTitle',
    'linkedAccountsUnlinkTitleUnknown',
  ],
  'packages/features/plugins/lib/l10n/intl_en.arb': [
    'pluginModeInServerConfirmTitle',
    'pluginSwitchOffConfirmTitle',
    'pluginCriticalConfirmTitle',
    'pluginDeclineConfirmTitle',
  ],
  'packages/features/sync/lib/l10n/intl_en.arb': [
    'signOutUnsentTitle',
    'syncStuckDiscardTitle',
  ],
};

/// A title the check must fail, so that a pass means something: the critical
/// confirm's old one, whose last word is wider than a small phone gives it.
const _tooWide = 'Give this key Critical permissions?';

/// Pins that no word of the app's own breaks across lines in a dialog's title
/// on a 320dp phone at 200% text (#646). A name the user typed still can, so
/// each stands in as a short one here.
///
/// In a file of its own, since a loaded font stays for the rest of the file.
void main() {
  setUpAll(loadDisplayFont);

  Future<void> pumpTitle(WidgetTester tester, String title) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue =
        BgeTextScale.maxScaleFactor;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        home: BgeAlertDialog(
          title: title,
          content: const Text('Body'),
          actions: [
            TextButton(onPressed: () {}, child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }

  final root = _workspaceRoot();
  for (final MapEntry(key: path, value: keys) in _titles.entries) {
    group(path, () {
      final arb = jsonDecode(
        File('$root/$path').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final key in keys) {
        testWidgets('$key keeps its words whole', (tester) async {
          final string = arb[key];
          expect(string, isA<String>(), reason: '$path has no $key');
          final title = (string as String).replaceAll(
            RegExp(r'\{\w+\}'),
            'Bo',
          );
          await pumpTitle(tester, title);

          expectWholeWords(tester, find.text(title));
        });
      }
    });
  }

  testWidgets('the check sees a word that breaks', (tester) async {
    await pumpTitle(tester, _tooWide);

    expect(
      () => expectWholeWords(tester, find.text(_tooWide)),
      throwsA(isA<TestFailure>()),
    );
  });
}

/// The directory whose pubspec lists the workspace's packages.
String _workspaceRoot() {
  var dir = Directory.current;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('\nworkspace:')) {
      return dir.path;
    }
    if (dir.parent.path == dir.path) {
      throw StateError('No workspace root above ${Directory.current.path}');
    }
    dir = dir.parent;
  }
}
