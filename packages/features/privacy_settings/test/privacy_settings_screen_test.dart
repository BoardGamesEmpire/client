import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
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
const _loadFailed = "Couldn't load your privacy settings";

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
  PrivacySettingsCubit cubit() {
    final made = PrivacySettingsCubit(
      remote: remote,
      sessionIsLive: () => true,
    );
    addTearDown(() => unawaited(made.close()));
    return made;
  }

  Future<PrivacySettingsCubit> pumpScreen(
    WidgetTester tester, {
    UserSettings? settings,
    ThemeData? theme,
    bool offline = false,
  }) async {
    final made = cubit();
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

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> answer(
    WidgetTester tester,
    UserSettings settings, {
    int? write,
  }) async {
    remote.writes[write ?? remote.writes.length - 1].answer.complete(settings);
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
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

      testWidgets('a switch that is saving is read-only, keeps focus, and '
          'stays enabled', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await _focus(tester, _switch(setting));

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(remote.writes, hasLength(1));
        expect(_on(tester, setting), isFalse);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();

        expect(remote.writes, hasLength(1));
        expect(_on(tester, setting), isFalse);
        expect(_hasFocus(tester, _switch(setting)), isTrue);
        expect(
          tester.widget<SwitchListTile>(_switch(setting)).onChanged,
          isNotNull,
        );
        expect(
          _node(tester, _switch(setting)).flagsCollection.isEnabled,
          Tristate.isTrue,
        );
        await answer(tester, settingsFixture(shareTyping: false));
        expect(_hasFocus(tester, _switch(setting)), isTrue);
        handle.dispose();
      });

      testWidgets('rungs that are saving are read-only, and keep focus', (
        tester,
      ) async {
        await pumpScreen(tester);
        const setting = PrivacySetting.eventInvites;
        final friends = _rung(setting, Reach.friends);
        await tester.ensureVisible(friends);
        await _focus(tester, friends);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();

        await press(tester, _rung(setting, Reach.private));

        expect(remote.writes, hasLength(1));
        expect(_chosen(tester, setting), Reach.friends);
        expect(
          tester.widget<RadioListTile<Reach?>>(friends).enabled,
          isNot(isFalse),
        );
        expect(_hasFocus(tester, friends), isTrue);
        await answer(
          tester,
          settingsFixture(allowEventInvitesFrom: Reach.friends),
        );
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

      testWidgets('the same failure again is a new banner, even with no frame '
          'between', (tester) async {
        final made = await pumpScreen(tester);
        const setting = PrivacySetting.shareTyping;
        await press(tester, _switch(setting));
        await fail(tester);
        final first = tester.element(_bannerIn(setting));

        // The press and its failure, before any frame shows the save going
        // out.
        await tester.ensureVisible(_switch(setting));
        await tester.pumpAndSettle();
        await tester.tap(_switch(setting));
        remote.writes.last.answer.completeError(
          const UserSettingsPermanentException('no', statusCode: 400),
        );
        await tester.pumpAndSettle();

        expect(made.state.failures, isNotEmpty);
        expect(tester.element(_bannerIn(setting)), isNot(same(first)));
      });

      testWidgets('is gone when the page is left, one that arrives after that '
          'is shown when it opens again', (tester) async {
        final made = await pumpScreen(tester);
        await press(tester, _switch(PrivacySetting.shareTyping));
        await fail(tester);
        await press(tester, _switch(PrivacySetting.allowFriendRequests));

        await tester.pumpWidget(_app(const SizedBox()));
        expect(made.state.failures, isEmpty);
        remote.writes.last.answer.completeError(
          const UserSettingsTransientException('down'),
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
