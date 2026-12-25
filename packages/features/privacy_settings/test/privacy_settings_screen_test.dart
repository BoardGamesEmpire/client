import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_settings/privacy_settings.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'support/fake_user_settings_remote.dart';

const _offlineReason = 'Needs a connection to the server';

const _title = 'Privacy';
const _seenHeading = 'What others see';
const _requestsHeading = 'Who can send me friend requests';
const _householdHeading = 'Who can invite me to a household';
const _eventHeading = 'Who can add me to an event';
const _notAllowed = "This server doesn't allow it.";
const _friendsAtMost =
    'This server allows Friends at most, so that is what applies.';
const _failed = "This wasn't saved. Something went wrong.";
const _unreachable =
    "This may not have been saved. The server couldn't be reached.";
const _notSaved = "This wasn't saved. The server couldn't be reached.";
const _loadFailed = "Couldn't load your privacy settings";
const _refreshFailed =
    "These settings may be out of date \u2014 we couldn't refresh them.";
const _saving = 'Saving\u2026';
const _unchanged = 'Leave it as it is';

/// The three switches, by name, and the patch each sends from its stored
/// `true`.
const _switches = <PrivacySetting, (String, UserSettingsPatch)>{
  PrivacySetting.shareTyping: (
    "Show when I'm typing",
    UserSettingsPatch(shareTyping: false),
  ),
  PrivacySetting.showCollectionToFriends: (
    'Show my collection to friends',
    UserSettingsPatch(showCollectionToFriends: false),
  ),
  PrivacySetting.allowFriendRequests: (
    'Allow friend requests',
    UserSettingsPatch(allowFriendRequests: false),
  ),
};

Finder _switch(PrivacySetting setting) =>
    find.byKey(PrivacySettingsScreen.switchKey(setting));

Finder _rung(PrivacySetting setting, Reach reach) =>
    find.byKey(PrivacySettingsScreen.rungKey(setting, reach));

Finder _block(PrivacySetting setting) =>
    find.byKey(PrivacySettingsScreen.blockKey(setting));

Finder _bannerIn(PrivacySetting setting) => find.descendant(
  of: _block(setting),
  matching: find.byType(BgeInlineBanner),
);

/// What a screen reader meets for the control [finder] finds: the one node its
/// parts are merged into.
SemanticsData _node(WidgetTester tester, Finder finder) {
  var node = tester.getSemantics(
    find.descendant(of: finder, matching: find.byType(Text)).first,
  );
  while (node.isMergedIntoParent) {
    node = node.parent!;
  }
  return node.getSemanticsData();
}

/// The whole page, in a view that holds it. It runs long in the test font at
/// 320dp and 2.0 text.
Future<void> _wholePage(WidgetTester tester) async {
  await useWholePage(tester, height: 12000);
  expect(
    Scrollable.of(
      tester.element(
        find.byKey(
          PrivacySettingsScreen.blockKey(PrivacySetting.shareTyping),
        ),
      ),
    ).position.maxScrollExtent,
    0,
  );
}

bool _on(WidgetTester tester, PrivacySetting setting) =>
    tester.widget<SwitchListTile>(_switch(setting)).value;

Reach? _chosen(WidgetTester tester, PrivacySetting setting) => tester
    .widget<RadioGroup<Reach?>>(
      find.descendant(
        of: _block(setting),
        matching: find.byType(RadioGroup<Reach?>),
      ),
    )
    .groupValue;

Widget _app(Widget home, {ThemeData? theme, bool offline = false}) =>
    MaterialApp(
      theme: theme ?? BgeTheme.light(),
      localizationsDelegates:
          PrivacySettingsLocalizations.localizationsDelegates,
      supportedLocales: PrivacySettingsLocalizations.supportedLocales,
      builder: (context, child) => BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: _offlineReason,
        child: child!,
      ),
      home: home,
    );

/// Puts keyboard focus on the control [finder] finds.
Future<void> _focus(WidgetTester tester, Finder finder) async {
  Focus.of(
    tester.element(
      find.descendant(of: finder, matching: find.byType(Text)).first,
    ),
  ).requestFocus();
  await tester.pump();
}

bool _hasFocus(WidgetTester tester, Finder finder) => Focus.of(
  tester.element(
    find.descendant(of: finder, matching: find.byType(Text)).first,
  ),
).hasPrimaryFocus;

void main() {
  late FakeUserSettingsRemote remote;

  setUp(() => remote = FakeUserSettingsRemote());

  /// A cubit made inside the test, so its stream delivers as the test pumps.
  PrivacySettingsCubit cubit({Future<bool> Function()? confirmSession}) {
    final made = PrivacySettingsCubit(
      remote: remote,
      sessionIsLive: () => true,
      confirmSession: confirmSession,
    );
    addTearDown(() => unawaited(made.close()));
    return made;
  }

  Future<PrivacySettingsCubit> pumpScreen(
    WidgetTester tester, {
    UserSettings? settings,
    ThemeData? theme,
    bool offline = false,
    Future<bool> Function()? confirmSession,
  }) async {
    final made = cubit(confirmSession: confirmSession);
    await tester.pumpWidget(
      _app(
        PrivacySettingsScreen(cubit: made),
        theme: theme,
        offline: offline,
      ),
    );
    await tester.pump();
    remote.reads.last.answer.complete(settings ?? settingsFixture());
    await tester.pumpAndSettle();
    return made;
  }

  /// Frames enough for anything to finish but the bar of a save still out,
  /// which never does.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> answer(
    WidgetTester tester,
    UserSettings settings, {
    int? write,
  }) async {
    remote.writes[write ?? remote.writes.length - 1].answer.complete(settings);
    await settle(tester);
  }

  Future<void> fail(
    WidgetTester tester, [
    Object failure = const UserSettingsPermanentException(
      'no',
      statusCode: 400,
    ),
    int? write,
  ]) async {
    remote.writes[write ?? remote.writes.length - 1].answer.completeError(
      failure,
    );
    await settle(tester);
  }

  group('PrivacySettingsScreen (#1332, #491, #1438)', () {
    group('reading', () {
      testWidgets('waits for the first read, then shows what is stored', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: cubit())));
        await tester.pump();

        expect(find.byType(BgeLoadingState), findsOneWidget);
        expect(remote.reads, hasLength(1));

        remote.reads.single.answer.complete(
          settingsFixture(
            shareTyping: false,
            allowHouseholdInvitesFrom: Reach.friends,
            allowEventInvitesFrom: Reach.private,
          ),
        );
        await _wholePage(tester);

        expect(find.byType(BgeLoadingState), findsNothing);
        headingNode(tester, _title, level: 1);
        for (final heading in [
          _seenHeading,
          _requestsHeading,
          _householdHeading,
          _eventHeading,
        ]) {
          headingNode(tester, heading, level: 2);
        }
        expect(_on(tester, PrivacySetting.shareTyping), isFalse);
        expect(_on(tester, PrivacySetting.showCollectionToFriends), isTrue);
        expect(_on(tester, PrivacySetting.allowFriendRequests), isTrue);
        expect(
          _chosen(tester, PrivacySetting.householdInvites),
          Reach.friends,
        );
        expect(_chosen(tester, PrivacySetting.eventInvites), Reach.private);
        for (final setting in [
          PrivacySetting.householdInvites,
          PrivacySetting.eventInvites,
        ]) {
          for (final reach in [
            Reach.private,
            Reach.friends,
            Reach.friendsOfFriends,
            Reach.public,
          ]) {
            expect(_rung(setting, reach), findsOneWidget);
          }
          expect(_rung(setting, Reach.extendedNetwork), findsNothing);
        }
        handle.dispose();
      });

      testWidgets('reads again each time it opens, showing what it has '
          'meanwhile', (tester) async {
        final made = await pumpScreen(
          tester,
          settings: settingsFixture(shareTyping: false),
        );

        await tester.pumpWidget(_app(const SizedBox()));
        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
        await tester.pump();

        expect(remote.reads, hasLength(2));
        expect(find.byType(BgeLoadingState), findsNothing);
        expect(_on(tester, PrivacySetting.shareTyping), isFalse);

        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();
        expect(_on(tester, PrivacySetting.shareTyping), isTrue);
      });

      testWidgets('offers to try again where the first read fails', (
        tester,
      ) async {
        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: cubit())));
        await tester.pump();
        remote.reads.single.answer.completeError(
          const UserSettingsTransientException('down'),
        );
        await tester.pumpAndSettle();

        expect(find.text(_loadFailed), findsOneWidget);
        expect(find.text("The server couldn't be reached."), findsOneWidget);

        await tester.tap(find.byKey(PrivacySettingsScreen.retryKey));
        await tester.pump();

        expect(remote.reads, hasLength(2));
        expect(find.byType(BgeLoadingState), findsOneWidget);
        // The button went with the failure.
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          'privacy settings heading',
        );
        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();
        expect(find.text(_seenHeading), findsOneWidget);
      });
    });

    group('changing', () {
      for (final MapEntry(key: setting, value: (name, patch))
          in _switches.entries) {
        testWidgets('"$name" sends its own field alone', (tester) async {
          await pumpScreen(tester);
          expect(
            find.descendant(of: _switch(setting), matching: find.text(name)),
            findsOneWidget,
          );

          await press(tester, _switch(setting));

          expect(remote.writes.single.argument, patch);
          expect(_on(tester, setting), isFalse);
        });
      }

      for (final (setting, patch) in [
        (
          PrivacySetting.householdInvites,
          const UserSettingsPatch(allowHouseholdInvitesFrom: Reach.friends),
        ),
        (
          PrivacySetting.eventInvites,
          const UserSettingsPatch(allowEventInvitesFrom: Reach.friends),
        ),
      ]) {
        testWidgets('${setting.name} sends its own field alone', (
          tester,
        ) async {
          await pumpScreen(tester);

          await press(tester, _rung(setting, Reach.friends));

          expect(remote.writes.single.argument, patch);
          expect(_chosen(tester, setting), Reach.friends);
        });
      }

      testWidgets('the rung already chosen sends nothing', (tester) async {
        await pumpScreen(tester);

        await press(
          tester,
          _rung(PrivacySetting.householdInvites, Reach.public),
        );

        expect(remote.writes, isEmpty);
      });

      testWidgets('a switch pressed while it saves shows the new value at '
          'once, sends it after the first, and keeps focus', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await _focus(tester, _switch(setting));

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();

        expect(remote.writes, hasLength(1));
        expect(_on(tester, setting), isTrue);
        expect(_hasFocus(tester, _switch(setting)), isTrue);
        expect(
          _node(tester, _switch(setting)).flagsCollection.isEnabled,
          Tristate.isTrue,
        );

        await answer(tester, settingsFixture(shareTyping: false));
        expect(remote.writes, hasLength(2));
        expect(
          remote.writes.last.argument,
          const UserSettingsPatch(shareTyping: true),
        );
        expect(_on(tester, setting), isTrue);
        await answer(tester, settingsFixture());

        expect(remote.writes, hasLength(2));
        expect(_on(tester, setting), isTrue);
        expect(_hasFocus(tester, _switch(setting)), isTrue);
        handle.dispose();
      });

      testWidgets('on, off and on again while the first is out sends it '
          'once', (tester) async {
        await pumpScreen(
          tester,
          settings: settingsFixture(shareTyping: false),
        );
        const setting = PrivacySetting.shareTyping;

        await press(tester, _switch(setting));
        await press(tester, _switch(setting));
        await press(tester, _switch(setting));
        await answer(tester, settingsFixture());

        expect(remote.writes, hasLength(1));
        expect(_on(tester, setting), isTrue);
      });

      /// Focuses the rung chosen of the event invites, Everyone.
      Future<void> focusEveryone(WidgetTester tester) async {
        final everyone = _rung(PrivacySetting.eventInvites, Reach.public);
        await tester.ensureVisible(everyone);
        await tester.pump();
        await _focus(tester, everyone);
      }

      testWidgets('two quick arrows store the rung focus ends on', (
        tester,
      ) async {
        await pumpScreen(tester);
        const setting = PrivacySetting.eventInvites;
        await focusEveryone(tester);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();

        expect(remote.writes, hasLength(1));
        expect(_chosen(tester, setting), Reach.friends);
        expect(_hasFocus(tester, _rung(setting, Reach.friends)), isTrue);

        await answer(
          tester,
          settingsFixture(allowEventInvitesFrom: Reach.friendsOfFriends),
        );
        expect(remote.writes, hasLength(2));
        expect(
          remote.writes.last.argument,
          const UserSettingsPatch(allowEventInvitesFrom: Reach.friends),
        );
        expect(_chosen(tester, setting), Reach.friends);
        await answer(
          tester,
          settingsFixture(allowEventInvitesFrom: Reach.friends),
        );

        expect(remote.writes, hasLength(2));
        expect(_chosen(tester, setting), Reach.friends);
        expect(_hasFocus(tester, _rung(setting, Reach.friends)), isTrue);
        expect(find.byType(BgeInlineBanner), findsNothing);
      });

      testWidgets('a held arrow has one request out at a time, and ends on '
          'the last rung it reached', (tester) async {
        await pumpScreen(tester);
        const setting = PrivacySetting.eventInvites;
        await focusEveryone(tester);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();

        expect(remote.writes, hasLength(1));
        final last = _chosen(tester, setting)!;
        expect(_hasFocus(tester, _rung(setting, last)), isTrue);

        while (!remote.writes.last.answer.isCompleted) {
          await answer(
            tester,
            settingsFixture(
              allowEventInvitesFrom:
                  remote.writes.last.argument.allowEventInvitesFrom!,
            ),
          );
        }

        expect(remote.writes, hasLength(2));
        expect(remote.writes.last.argument.allowEventInvitesFrom, last);
        expect(_chosen(tester, setting), last);
      });

      testWidgets('says Saving once under the control pressed, through every '
          'request it takes, in a slot kept for it', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester);
        await _wholePage(tester);
        const setting = PrivacySetting.showCollectionToFriends;
        final resting = tester.getRect(_switch(setting));
        final next = tester.getRect(
          _switch(PrivacySetting.allowFriendRequests),
        );
        for (final each in PrivacySetting.values) {
          expect(
            find.descendant(
              of: _block(each),
              matching: find.byType(BgeSavingBar),
            ),
            findsOneWidget,
            reason: each.name,
          );
        }
        expect(find.bySemanticsLabel(_saving), findsNothing);

        await press(tester, _switch(setting));

        final cue = find.bySemanticsLabel(_saving);
        expect(cue, findsOneWidget);
        expect(
          find.descendant(
            of: _block(setting),
            matching: find.byType(LinearProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(tester.getSemantics(cue), isSemantics(isLiveRegion: true));
        expect(tester.getRect(_switch(setting)), resting);
        expect(
          tester.getRect(_switch(PrivacySetting.allowFriendRequests)),
          next,
        );
        final said = tester.getSemantics(cue).id;

        await tester.tap(_switch(setting));
        await tester.pump();
        remote.writes.last.answer.complete(
          settingsFixture(showCollectionToFriends: false),
        );
        await tester.pump();

        expect(remote.writes, hasLength(2));
        expect(tester.getSemantics(cue).id, said);
        await answer(tester, settingsFixture());
        expect(cue, findsNothing);
        handle.dispose();
      });

      testWidgets('one still saving leaves the others usable', (tester) async {
        await pumpScreen(tester);

        await press(tester, _switch(PrivacySetting.shareTyping));
        await press(tester, _switch(PrivacySetting.allowFriendRequests));

        expect(remote.writes, hasLength(2));
      });
    });

    group('a failed save', () {
      testWidgets('puts the value back, and says so once under that '
          'control', (tester) async {
        await pumpScreen(tester);
        const setting = PrivacySetting.showCollectionToFriends;
        await press(tester, _switch(setting));

        await fail(tester);

        expect(_on(tester, setting), isTrue);
        expect(find.byType(BgeInlineBanner), findsOneWidget);
        expect(
          find.descendant(of: _bannerIn(setting), matching: find.text(_failed)),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(_bannerIn(setting)).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(_switch(setting)).dy),
        );

        // Another control's save rebuilds the page: the banner is the same
        // one, so nothing says it again.
        final said = tester.element(_bannerIn(setting));
        await press(tester, _switch(PrivacySetting.shareTyping));
        await answer(tester, settingsFixture(shareTyping: false));
        expect(tester.element(_bannerIn(setting)), same(said));
      });

      for (final (name, failure, words) in [
        (
          'no answer',
          const UserSettingsTransientException('down'),
          _unreachable,
        ),
        (
          'a server error',
          const UserSettingsTransientException('boom', statusCode: 500),
          'This may not have been saved. Something went wrong.',
        ),
        (
          'an answer that could not be read',
          const UserSettingsPermanentException('html', statusCode: 200),
          'This may not have been saved. Something went wrong.',
        ),
        (
          'a refusal',
          const UserSettingsPermanentException('no', statusCode: 403),
          "This wasn't saved. You aren't allowed to change this.",
        ),
        (
          'the rate limit',
          const UserSettingsTransientException('slow', statusCode: 429),
          "This wasn't saved. Too many requests. Wait a minute, then try "
              'again.',
        ),
      ]) {
        testWidgets('words $name', (tester) async {
          await pumpScreen(tester);
          await press(tester, _switch(PrivacySetting.shareTyping));

          await fail(tester, failure);

          expect(find.text(words), findsOneWidget);
        });
      }

      testWidgets("says a save wasn't made where the session couldn't be "
          'confirmed, as nothing was sent', (tester) async {
        var confirmed = true;
        await pumpScreen(tester, confirmSession: () async => confirmed);
        confirmed = false;

        await press(tester, _switch(PrivacySetting.shareTyping));
        await tester.pumpAndSettle();

        expect(remote.writes, isEmpty);
        expect(find.text(_notSaved), findsOneWidget);
      });

      testWidgets('says a save may not have been made where one before it in '
          'the chain got no answer', (tester) async {
        await pumpScreen(tester);
        const setting = PrivacySetting.eventInvites;
        await press(tester, _rung(setting, Reach.friendsOfFriends));
        await press(tester, _rung(setting, Reach.friends));
        await fail(tester, const UserSettingsTransientException('down'), 0);

        await fail(
          tester,
          const UserSettingsTransientException('slow', statusCode: 429),
        );

        expect(
          find.text(
            'This may not have been saved. Too many requests. Wait a minute, '
            'then try again.',
          ),
          findsOneWidget,
        );
      });

      for (final (name, typing, banners) in [
        ('is gone once a later read shows what was asked', false, 0),
        ("says it wasn't saved once a later read shows otherwise", true, 1),
      ]) {
        testWidgets('that may have been made $name', (tester) async {
          final made = await pumpScreen(tester);
          await press(tester, _switch(PrivacySetting.shareTyping));
          await fail(tester, const UserSettingsTransientException('down'));
          expect(find.text(_unreachable), findsOneWidget);

          unawaited(made.read());
          await tester.pump();
          remote.reads.last.answer.complete(
            settingsFixture(shareTyping: typing),
          );
          await tester.pumpAndSettle();

          expect(find.byType(BgeInlineBanner), findsNWidgets(banners));
          expect(find.text(_notSaved), findsNWidgets(banners));
          expect(_on(tester, PrivacySetting.shareTyping), typing);
        });
      }

      testWidgets('lost after the page was left is still said once the page '
          'has read again', (tester) async {
        final made = await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await press(tester, _switch(setting));
        await tester.pumpWidget(_app(const SizedBox()));
        remote.writes.last.answer.completeError(
          const UserSettingsTransientException('down'),
        );
        await tester.pump();

        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
        await tester.pump();
        expect(find.text(_unreachable), findsOneWidget);
        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();

        expect(_on(tester, setting), isTrue);
        expect(
          find.descendant(
            of: _bannerIn(setting),
            matching: find.text(_notSaved),
          ),
          findsOneWidget,
        );
      });

      for (final (name, offline) in [
        ('the page opens', false),
        ('it opens and cannot read, as offline', true),
      ]) {
        testWidgets('kept from after the last visit, the first is brought into '
            'view as $name', (tester) async {
          useViewSize(tester, const Size(360, 400));
          final made = await pumpScreen(tester);
          await press(tester, _switch(PrivacySetting.allowFriendRequests));
          await press(
            tester,
            _rung(PrivacySetting.eventInvites, Reach.friends),
          );
          await tester.pumpWidget(_app(const SizedBox()));
          for (final write in remote.writes) {
            write.answer.completeError(
              const UserSettingsPermanentException('no', statusCode: 400),
            );
          }
          await tester.pump();

          await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
          // Before the next frame, where it fails at once.
          if (offline) {
            remote.reads.last.answer.completeError(
              const UserSettingsTransientException('down'),
            );
          }
          await settle(tester);

          expect(
            find.byType(BgeRefreshBanner, skipOffstage: false),
            offline ? findsOne : findsNothing,
          );
          final first = tester.getRect(
            _bannerIn(PrivacySetting.allowFriendRequests),
          );
          expect(first.top, greaterThanOrEqualTo(0));
          expect(first.bottom, lessThanOrEqualTo(400));
          expect(_bannerIn(PrivacySetting.eventInvites), findsOne);
        });
      }

      testWidgets('leaves the page where the user has scrolled it, and is '
          'still heard', (tester) async {
        final handle = tester.ensureSemantics();
        useViewSize(tester, const Size(320, 640));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpScreen(tester);
        await press(tester, _switch(PrivacySetting.shareTyping));
        final position = Scrollable.of(
          tester.element(_block(PrivacySetting.shareTyping)),
        ).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        final left = position.pixels;

        await fail(tester);

        expect(position.pixels, left);
        expect(
          find.semantics.byPredicate(
            (node) =>
                node.label.contains(_failed) &&
                node.flagsCollection.isLiveRegion,
          ),
          findsOne,
        );
        handle.dispose();
      });

      testWidgets('is brought into view where its control is on screen, by '
          'no more than it takes', (tester) async {
        useViewSize(tester, const Size(360, 640));
        await pumpScreen(tester);
        const setting = PrivacySetting.allowFriendRequests;
        await press(tester, _switch(setting));
        final position = Scrollable.of(
          tester.element(_block(setting)),
        ).position;
        // The control at the foot of the view, so that a banner under it is
        // past the end.
        position.jumpTo(
          position.pixels + tester.getRect(_switch(setting)).bottom - 640,
        );
        await tester.pump();

        await fail(tester);

        final banner = tester.getRect(_bannerIn(setting));
        expect(banner.bottom, lessThanOrEqualTo(640));
        expect(banner.bottom, greaterThan(640 - 32));
        expect(tester.getRect(_switch(setting)).bottom, lessThan(banner.top));
        expect(tester.getRect(_switch(setting)).bottom, greaterThan(0));
      });

      testWidgets('never takes a scroll from the user who is driving it', (
        tester,
      ) async {
        useViewSize(tester, const Size(360, 640));
        await pumpScreen(tester);
        const setting = PrivacySetting.allowFriendRequests;
        await press(tester, _switch(setting));
        final position = Scrollable.of(
          tester.element(_block(setting)),
        ).position;
        position.jumpTo(
          position.pixels + tester.getRect(_switch(setting)).bottom - 640,
        );
        await tester.pump();

        final drag = await tester.startGesture(const Offset(8, 300));
        await drag.moveBy(const Offset(0, 40));
        await drag.moveBy(const Offset(0, 10));
        await tester.pump();
        final held = position.pixels;
        await fail(tester);

        expect(position.pixels, held);
        await drag.up();
      });

      testWidgets('the same failure again is a new banner, brought into view '
          'again, even with no frame between', (tester) async {
        useViewSize(tester, const Size(360, 640));
        final made = await pumpScreen(tester);
        const setting = PrivacySetting.allowFriendRequests;
        await press(tester, _switch(setting));
        await fail(tester);
        final first = tester.element(_bannerIn(setting));
        final position = Scrollable.of(
          tester.element(_block(setting)),
        ).position;
        // The control at the foot of the view again, its banner past the end.
        position.jumpTo(
          position.pixels + tester.getRect(_switch(setting)).bottom - 640,
        );
        await tester.pump();

        // The press and its failure, before any frame shows the save going
        // out.
        await tester.tap(_switch(setting));
        remote.writes.last.answer.completeError(
          const UserSettingsPermanentException('no', statusCode: 400),
        );
        await tester.pumpAndSettle();

        expect(made.state.failures, isNotEmpty);
        expect(tester.element(_bannerIn(setting)), isNot(same(first)));
        expect(
          tester.getRect(_bannerIn(setting)).bottom,
          lessThanOrEqualTo(640),
        );
      });

      testWidgets('is gone when the page is left; a refusal that arrives '
          'after that is shown when it opens again', (tester) async {
        final made = await pumpScreen(tester);
        await press(tester, _switch(PrivacySetting.shareTyping));
        await fail(tester);
        await press(tester, _switch(PrivacySetting.allowFriendRequests));

        await tester.pumpWidget(_app(const SizedBox()));
        expect(made.state.failures, isEmpty);
        remote.writes.last.answer.completeError(
          const UserSettingsPermanentException('no', statusCode: 400),
        );
        await tester.pump();

        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
        await tester.pump();
        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();

        expect(find.byType(BgeInlineBanner), findsOneWidget);
        expect(
          _bannerIn(PrivacySetting.allowFriendRequests),
          findsOneWidget,
        );
      });

      testWidgets('stays as another page of the same session takes over, and '
          'goes with the last', (tester) async {
        final made = await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await press(tester, _switch(setting));
        await fail(tester);

        // The new page starts before the old one is disposed of.
        await tester.pumpWidget(
          _app(PrivacySettingsScreen(key: const Key('new'), cubit: made)),
        );
        await tester.pump();
        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();
        expect(_bannerIn(setting), findsOneWidget);

        await tester.pumpWidget(_app(const SizedBox()));
        expect(made.state.failures, isEmpty);
      });
    });

    group('a failed re-read', () {
      /// The page, open, after a read over what it shows failed.
      Future<PrivacySettingsCubit> stale(
        WidgetTester tester, {
        ThemeData? theme,
      }) async {
        final made = await pumpScreen(
          tester,
          theme: theme,
          settings: settingsFixture(shareTyping: false),
        );
        unawaited(made.read());
        await tester.pump();
        remote.reads.last.answer.completeError(
          const UserSettingsTransientException('down'),
        );
        await tester.pumpAndSettle();
        return made;
      }

      final retry = find.byKey(PrivacySettingsScreen.refreshRetryKey);

      testWidgets('says so above the settings, which stay', (tester) async {
        await stale(tester);

        expect(find.text(_refreshFailed), findsOneWidget);
        expect(retry, findsOneWidget);
        expect(_on(tester, PrivacySetting.shareTyping), isFalse);
        expect(
          tester.getBottomLeft(find.byType(BgeRefreshBanner)).dy,
          lessThan(tester.getTopLeft(find.text(_seenHeading)).dy),
        );
      });

      testWidgets('reads again from its retry, which stays while it does', (
        tester,
      ) async {
        await stale(tester);

        await tester.tap(retry);
        await tester.pump();

        expect(remote.reads, hasLength(3));
        expect(find.text('Refreshing\u2026'), findsWidgets);
        expect(retry, findsOneWidget);
        await tester.tap(retry);
        await tester.pump();
        expect(remote.reads, hasLength(3));

        remote.reads.last.answer.completeError(
          const UserSettingsTransientException('down'),
        );
        await tester.pumpAndSettle();
        expect(find.text(_refreshFailed), findsOneWidget);
      });

      testWidgets('hands focus on its retry to the title once a read '
          'succeeds', (tester) async {
        await stale(tester);
        Focus.of(
          tester.element(
            find.descendant(of: retry, matching: find.byType(Text)),
          ),
        ).requestFocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();

        expect(find.byType(BgeRefreshBanner), findsNothing);
        expect(_on(tester, PrivacySetting.shareTyping), isTrue);
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          'privacy settings heading',
        );
      });

      testWidgets('leaves focus that has moved on where it is', (
        tester,
      ) async {
        await stale(tester);
        await tester.tap(retry);
        await tester.pump();
        await _focus(tester, _switch(PrivacySetting.shareTyping));

        remote.reads.last.answer.complete(settingsFixture());
        await tester.pumpAndSettle();

        expect(
          _hasFocus(tester, _switch(PrivacySetting.shareTyping)),
          isTrue,
        );
      });

      testWidgets('a read the page opens with is not narrated', (tester) async {
        final made = await stale(tester);
        await tester.pumpWidget(_app(const SizedBox()));

        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
        await tester.pump();

        expect(find.byType(BgeRefreshBanner), findsNothing);
      });

      auditScreen(
        'PrivacySettingsScreen with a failed re-read',
        pump: (tester, theme) async {
          await stale(tester, theme: theme);
        },
        arrange: (tester) async {
          await _wholePage(tester);
          expect(find.text(_refreshFailed), findsOneWidget);
        },
      );
    });

    group('a failed re-read arriving over a scrolled page', () {
      /// The page with a read out, scrolled to the household's Friends, and
      /// where it is scrolled.
      Future<ScrollPosition> reading(WidgetTester tester) async {
        useViewSize(tester, const Size(360, 640));
        final made = await pumpScreen(tester);
        unawaited(made.read());
        await tester.pump();
        final rung = _rung(PrivacySetting.householdInvites, Reach.friends);
        await tester.ensureVisible(rung);
        await tester.pumpAndSettle();
        final position = Scrollable.of(tester.element(rung)).position;
        expect(position.pixels, greaterThan(0));
        return position;
      }

      Future<void> failRead(WidgetTester tester) async {
        remote.reads.last.answer.completeError(
          const UserSettingsTransientException('down'),
        );
        await settle(tester);
      }

      testWidgets('leaves what is on screen where it is', (tester) async {
        await reading(tester);
        final rung = _rung(PrivacySetting.householdInvites, Reach.friends);
        final was = tester.getRect(rung);

        await failRead(tester);

        expect(tester.getRect(rung), was);
        expect(
          find.byKey(
            PrivacySettingsScreen.refreshRetryKey,
            skipOffstage: false,
          ),
          findsOneWidget,
        );
      });

      testWidgets('never takes a scroll from the user who is driving it', (
        tester,
      ) async {
        final position = await reading(tester);
        final drag = await tester.startGesture(const Offset(8, 300));
        await drag.moveBy(const Offset(0, 40));
        await drag.moveBy(const Offset(0, 10));
        await tester.pump();
        final held = position.pixels;

        await failRead(tester);

        expect(position.pixels, held);
        await drag.up();
      });

      testWidgets('is shown where it arrives on a page at its top', (
        tester,
      ) async {
        useViewSize(tester, const Size(360, 640));
        final made = await pumpScreen(tester);
        unawaited(made.read());
        await tester.pump();

        await failRead(tester);

        final retry = find.byKey(PrivacySettingsScreen.refreshRetryKey);
        expect(Scrollable.of(tester.element(retry)).position.pixels, 0);
        expect(tester.getRect(retry).top, greaterThan(0));
        expect(tester.getRect(retry).bottom, lessThan(640));
      });
    });

    group('a stored choice this app does not know', () {
      for (final stored in [Reach.unknown, Reach.extendedNetwork]) {
        testWidgets('${stored.name} is shown as an option that leaves it, '
            'until another is chosen', (tester) async {
          await pumpScreen(
            tester,
            settings: settingsFixture(allowEventInvitesFrom: stored),
          );
          await _wholePage(tester);
          const setting = PrivacySetting.eventInvites;
          final kept = find.descendant(
            of: _block(setting),
            matching: find.text(_unchanged),
          );

          expect(kept, findsOneWidget);
          expect(find.text(_unchanged), findsOneWidget);
          expect(_chosen(tester, setting), isNull);

          await press(tester, _rung(setting, Reach.friends));
          expect(
            remote.writes.single.argument,
            const UserSettingsPatch(allowEventInvitesFrom: Reach.friends),
          );
          expect(kept, findsNothing);
          expect(_chosen(tester, setting), Reach.friends);
        });
      }
    });

    group("the server's limit", () {
      UserSettings limited({Reach stored = Reach.friends}) => settingsFixture(
        allowHouseholdInvitesFrom: stored,
        householdInviteLimit: Reach.friends,
      );
      const setting = PrivacySetting.householdInvites;

      RadioListTile<Reach?> tile(WidgetTester tester, Reach reach) =>
          tester.widget<RadioListTile<Reach?>>(_rung(setting, reach));

      testWidgets('disables the rungs past it, and says why on each', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester, settings: limited());
        await _wholePage(tester);

        for (final reach in [Reach.friendsOfFriends, Reach.public]) {
          expect(tile(tester, reach).enabled, isFalse, reason: reach.name);
          expect(
            find.descendant(
              of: _rung(setting, reach),
              matching: find.text(_notAllowed),
            ),
            findsOneWidget,
          );
          final node = _node(tester, _rung(setting, reach));
          expect(node.flagsCollection.isEnabled, Tristate.isFalse);
          expect(node.label, contains(_notAllowed));
          await tester.tap(_rung(setting, reach));
          await tester.pump();
        }
        for (final reach in [Reach.private, Reach.friends]) {
          expect(tile(tester, reach).enabled, isNot(isFalse));
        }
        expect(find.text(_notAllowed), findsNWidgets(2));
        expect(find.text(_friendsAtMost), findsNothing);
        expect(remote.writes, isEmpty);
        // The event invites have a limit of their own.
        expect(
          tester
              .widget<RadioListTile<Reach?>>(
                _rung(PrivacySetting.eventInvites, Reach.public),
              )
              .enabled,
          isNot(isFalse),
        );
        handle.dispose();
      });

      testWidgets('keeps a looser choice stored as it was while a stricter '
          'one saves', (tester) async {
        await pumpScreen(tester, settings: limited(stored: Reach.public));
        await _wholePage(tester);

        await press(tester, _rung(setting, Reach.private));

        expect(_chosen(tester, setting), Reach.private);
        expect(tile(tester, Reach.public).enabled, isNot(isFalse));
        expect(
          find.descendant(
            of: _rung(setting, Reach.public),
            matching: find.text(_friendsAtMost),
          ),
          findsOneWidget,
        );
      });

      testWidgets('draws why a rung is not allowed legibly', (tester) async {
        await pumpScreen(tester, settings: limited());
        await _wholePage(tester);

        final line = find.descendant(
          of: _rung(setting, Reach.public),
          matching: find.text(_notAllowed),
        );

        expect(
          tester.renderObject<RenderParagraph>(line).text.style!.color,
          BgeTheme.light().colorScheme.onSurfaceVariant,
        );
      });

      testWidgets('keeps a looser choice stored as the choice, with a note '
          'that the limit applies', (tester) async {
        await pumpScreen(tester, settings: limited(stored: Reach.public));
        await _wholePage(tester);

        expect(_chosen(tester, setting), Reach.public);
        expect(tile(tester, Reach.public).enabled, isNot(isFalse));
        expect(
          find.descendant(
            of: _rung(setting, Reach.public),
            matching: find.text(_friendsAtMost),
          ),
          findsOneWidget,
        );
        expect(tile(tester, Reach.friendsOfFriends).enabled, isFalse);
      });
    });

    group('offline', () {
      testWidgets('disables every control, with one note', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester, offline: true);
        await _wholePage(tester);

        for (final setting in _switches.keys) {
          expect(
            tester.widget<SwitchListTile>(_switch(setting)).onChanged,
            isNull,
          );
          final node = _node(tester, _switch(setting));
          expect(node.flagsCollection.isEnabled, Tristate.isFalse);
          expect(node.hint, _offlineReason);
          await tester.tap(_switch(setting));
        }
        for (final setting in [
          PrivacySetting.householdInvites,
          PrivacySetting.eventInvites,
        ]) {
          final rung = _rung(setting, Reach.friends);
          expect(tester.widget<RadioListTile<Reach?>>(rung).enabled, isFalse);
          expect(_node(tester, rung).hint, _offlineReason);
          await tester.tap(rung);
        }
        await tester.pump();

        expect(remote.writes, isEmpty);
        expect(find.text(_offlineReason), findsOneWidget);
        handle.dispose();
      });

      testWidgets('keeps keyboard focus where it was', (tester) async {
        final made = await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await _focus(tester, _switch(setting));

        await tester.pumpWidget(
          _app(PrivacySettingsScreen(cubit: made), offline: true),
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(_app(PrivacySettingsScreen(cubit: made)));
        await tester.pumpAndSettle();

        expect(_hasFocus(tester, _switch(setting)), isTrue);
      });
    });

    testWidgets('a cubit closed under the page ignores presses', (
      tester,
    ) async {
      final made = await pumpScreen(tester);
      await tester.runAsync(made.close);

      await press(tester, _switch(PrivacySetting.shareTyping));
      await press(
        tester,
        _rung(PrivacySetting.householdInvites, Reach.friends),
      );

      expect(tester.takeException(), isNull);
      expect(remote.writes, isEmpty);
    });

    group('accessibility audit', () {
      Future<void> wholePage(WidgetTester tester) async {
        await _wholePage(tester);
        expect(find.text(_eventHeading), findsOneWidget);
      }

      auditScreen(
        'PrivacySettingsScreen loaded, whole page',
        pump: (tester, theme) => pumpScreen(tester, theme: theme),
        arrange: wholePage,
      );

      auditScreen(
        'PrivacySettingsScreen limited, with a failed save, whole page',
        pump: (tester, theme) async {
          await pumpScreen(
            tester,
            theme: theme,
            settings: settingsFixture(householdInviteLimit: Reach.friends),
          );
          await press(tester, _switch(PrivacySetting.shareTyping));
          await fail(tester);
        },
        arrange: (tester) async {
          await wholePage(tester);
          expect(find.text(_failed), findsOneWidget);
          expect(find.text(_friendsAtMost), findsOneWidget);
        },
      );

      auditScreen(
        'PrivacySettingsScreen saving, whole page',
        pump: (tester, theme) async {
          await pumpScreen(tester, theme: theme);
          await press(tester, _switch(PrivacySetting.shareTyping));
        },
        // The bar never settles.
        settle: false,
        arrange: (tester) async {
          tester.view.physicalSize = Size(
            tester.view.physicalSize.width,
            12000 * tester.view.devicePixelRatio,
          );
          await tester.pump();
          expectWholePage(tester);
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
        },
      );

      auditScreen(
        'PrivacySettingsScreen offline, whole page',
        pump: (tester, theme) =>
            pumpScreen(tester, theme: theme, offline: true),
        arrange: wholePage,
      );

      auditScreen(
        'PrivacySettingsScreen loading',
        pump: (tester, theme) => tester.pumpWidget(
          _app(PrivacySettingsScreen(cubit: cubit()), theme: theme),
        ),
        // The spinner never settles.
        settle: false,
      );

      auditScreen(
        'PrivacySettingsScreen load failed',
        pump: (tester, theme) async {
          await tester.pumpWidget(
            _app(PrivacySettingsScreen(cubit: cubit()), theme: theme),
          );
          await tester.pump();
          remote.reads.single.answer.completeError(
            const UserSettingsTransientException('down'),
          );
        },
        arrange: (tester) async {
          await tester.pumpAndSettle();
          expect(find.text(_loadFailed), findsOneWidget);
        },
      );
    });
  });
}
