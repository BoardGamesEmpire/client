import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_profile_remote.dart';

const _seed = UserProfileSeed(userId: 'user-1', username: 'ada');

const _down = UserProfileTransientException('down');
const _none = UserProfileNotFoundException('none', statusCode: 404);

const Key _refreshKey = UserProfileScreen.refreshKey;

Widget _app(Widget home, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: ProfileLocalizations.localizationsDelegates,
  supportedLocales: ProfileLocalizations.supportedLocales,
  home: home,
);

/// Pins your own form of the profile page (#1477): Edit, how the profile is
/// set, and a profile that stays on screen while it is read again.
void main() {
  late FakeUserProfileRemote remote;
  late int edits;
  late StreamController<void> edited;

  setUp(() {
    remote = FakeUserProfileRemote();
    edits = 0;
    edited = StreamController<void>.broadcast();
    addTearDown(edited.close);
  });

  Widget screen({
    UserProfileSeed? seed = _seed,
    bool canEdit = true,
  }) => UserProfileScreen.own(
    remote: remote,
    userId: 'user-1',
    seed: seed,
    onOpenLink: (_) {},
    onEdit: canEdit ? () => edits++ : null,
    edited: edited.stream,
    sections: [
      ProfileSection(
        id: 'stats',
        build: (context, person) => Text('Stats of ${person.userId}'),
      ),
      ProfileSection(
        id: 'events',
        build: (context, person) => const Text('Your rows'),
      ),
    ],
  );

  Future<void> open(
    WidgetTester tester, {
    UserProfileSeed? seed = _seed,
  }) async {
    await tester.pumpWidget(_app(screen(seed: seed)));
    await tester.pump();
  }

  Future<void> answer(WidgetTester tester, UserProfile profile) async {
    remote.fetches.last.complete(profile);
    await tester.pumpAndSettle();
  }

  Future<void> fail(WidgetTester tester, Object error) async {
    remote.fetches.last.completeError(error);
    await tester.pumpAndSettle();
  }

  /// Covers the page with another and takes that one away again.
  Future<void> coverAndUncover(WidgetTester tester) async {
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    navigator.pop();
    // Not settled: a spinner on the page would never let it.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Finder inHeader(String text) => find.descendant(
    of: find.byKey(UserProfileScreen.headerKey),
    matching: find.text(text),
  );

  void expectSections() {
    expect(find.text('Stats of user-1'), findsOneWidget);
    expect(find.text('Your rows'), findsOneWidget);
  }

  testWidgets('with no form to open there is no Edit, and the page is still '
      'your own, the same one once there is', (tester) async {
    await tester.pumpWidget(_app(screen(canEdit: false)));
    await answer(tester, profileFixture());

    expect(find.byKey(UserProfileScreen.editKey), findsNothing);
    expect(find.byKey(UserProfileScreen.reachKey), findsOneWidget);
    expect(remote.fetchedIds, isEmpty);

    await tester.pumpWidget(_app(screen()));
    await tester.pump();

    expect(find.byKey(UserProfileScreen.editKey), findsOneWidget);
    expect(remote.fetches, hasLength(1));
  });

  testWidgets('reads your own profile, never one by id', (tester) async {
    await open(tester);
    await answer(tester, profileFixture(bio: 'Hello', location: 'York'));

    expect(remote.fetches, hasLength(1));
    expect(remote.fetchedIds, isEmpty);
    expect(inHeader('Ada'), findsOneWidget);
    expect(inHeader('@ada'), findsOneWidget);
    expect(find.byKey(UserProfileScreen.bioKey), findsOneWidget);
    expect(find.text('Location: York'), findsOneWidget);
    expectSections();
  });

  testWidgets("your own page in the place of the same person's page as others "
      'see it reads your own profile', (tester) async {
    await tester.pumpWidget(
      _app(
        UserProfileScreen(
          remote: remote,
          userId: 'user-1',
          onOpenLink: (_) {},
        ),
      ),
    );
    expect(remote.fetchedIds, ['user-1']);

    await open(tester);

    expect(remote.fetches, hasLength(1));
  });

  testWidgets('leaves your dietary restrictions and accessibility needs to '
      'the form', (tester) async {
    await open(tester);
    await answer(
      tester,
      profileFixture(
        dietaryRestrictions: 'No peanuts',
        accessibilityNeeds: 'Large print cards',
      ),
    );

    expect(find.textContaining('peanuts'), findsNothing);
    expect(find.textContaining('Large print'), findsNothing);
  });

  testWidgets('Edit is there in every state, and keeps its element', (
    tester,
  ) async {
    await open(tester);
    final edit = find.byKey(UserProfileScreen.editKey);
    final before = tester.element(edit);
    Future<void> expectEdit(String state) async {
      final already = edits;
      expect(tester.element(edit), before, reason: state);
      expect(
        find.descendant(of: edit, matching: find.text('Edit profile')),
        findsOneWidget,
        reason: state,
      );
      await tester.tap(edit);
      expect(edits, already + 1, reason: state);
    }

    Future<void> tryAgain() async {
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
    }

    expect(
      tester
          .widget<BgeLoadingState>(find.byKey(UserProfileScreen.loadingKey))
          .label,
      'Loading your profile…',
    );
    await expectEdit('loading');

    await fail(tester, _down);
    expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
    await expectEdit('failed');

    await tryAgain();
    await fail(tester, _none);
    expect(find.byKey(UserProfileScreen.notReadyKey), findsOneWidget);
    await expectEdit('not ready');

    await tryAgain();
    await answer(tester, profileFixture());
    expect(find.byKey(UserProfileScreen.reachKey), findsOneWidget);
    await expectEdit('shown');
  });

  group('says how the profile is set', () {
    for (final (reach, label) in [
      (Reach.private, 'Only me'),
      (Reach.friends, 'Friends'),
      (Reach.friendsOfFriends, 'Friends of friends'),
      (Reach.extendedNetwork, 'Extended network'),
      (Reach.public, 'Everyone'),
    ]) {
      testWidgets('$reach', (tester) async {
        await open(tester);
        await answer(tester, profileFixture(reach: reach));

        expect(
          tester.widget<Text>(find.byKey(UserProfileScreen.reachKey)).data,
          'Shown to: $label',
        );
      });
    }

    for (final reach in [Reach.unknown, null]) {
      testWidgets('$reach gives no line', (tester) async {
        await open(tester);
        await answer(tester, profileFixture(reach: reach));

        expect(find.byKey(UserProfileScreen.reachKey), findsNothing);
        expect(find.textContaining('Shown to'), findsNothing);
      });
    }
  });

  testWidgets("while the profile can't be read, the header uses the seed and "
      'the sections stay', (tester) async {
    await open(tester);
    expect(inHeader('ada'), findsOneWidget);
    expectSections();

    await fail(tester, _down);

    expect(inHeader('ada'), findsOneWidget);
    expect(tester.widget<BgeAvatar>(find.byType(BgeAvatar)).initials, 'A');
    expect(find.text("Couldn't load your profile."), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expectSections();

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(remote.fetches, hasLength(2));
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'user profile name',
    );
  });

  testWidgets('a refused read is still about your own profile', (tester) async {
    await open(tester);
    await fail(tester, const UserProfileRefusedException('no'));

    expect(find.text("Couldn't load your profile."), findsOneWidget);
    expect(find.textContaining("other people's"), findsNothing);
  });

  testWidgets('with no name to show, the page is still yours', (tester) async {
    await open(tester, seed: null);

    expect(find.text('This person'), findsNothing);
    expect(inHeader('Your profile'), findsOneWidget);
  });

  testWidgets('no profile yet says so, with Try again', (tester) async {
    await open(tester);
    await fail(tester, _none);

    expect(find.byKey(UserProfileScreen.notReadyKey), findsOneWidget);
    expect(find.text('Your profile is not ready yet.'), findsOneWidget);
    expect(
      find.text('It can take a moment to set up. Try again shortly.'),
      findsOneWidget,
    );
    expect(find.byKey(UserProfileScreen.unavailableKey), findsNothing);
    expect(find.byType(BgeErrorState), findsNothing);
    expectSections();

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
    await answer(tester, profileFixture());
    expect(inHeader('Ada'), findsOneWidget);
  });

  group('reads again when it is uncovered', () {
    testWidgets('with no spinner, and shows what changed', (tester) async {
      await open(tester);
      await answer(tester, profileFixture());

      await coverAndUncover(tester);

      expect(remote.fetches, hasLength(2));
      expect(find.byKey(UserProfileScreen.loadingKey), findsNothing);
      expect(find.byType(BgeRefreshBanner), findsNothing);
      expect(inHeader('Ada'), findsOneWidget);

      await answer(tester, profileFixture(displayName: 'Ada L.'));
      expect(inHeader('Ada L.'), findsOneWidget);
      expect(find.byType(BgeRefreshBanner), findsNothing);
    });

    testWidgets('and one that fails keeps the profile, and says it may be '
        'out of date', (tester) async {
      await open(tester);
      await answer(tester, profileFixture(bio: 'Hello'));

      await coverAndUncover(tester);
      await fail(tester, _down);

      expect(inHeader('Ada'), findsOneWidget);
      expect(find.byKey(UserProfileScreen.bioKey), findsOneWidget);
      expect(find.byKey(UserProfileScreen.errorKey), findsNothing);
      expect(find.text('This may be out of date.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expectSections();

      // One started by uncovering says nothing.
      await coverAndUncover(tester);
      expect(remote.fetches, hasLength(3));
      expect(find.text('This may be out of date.'), findsOneWidget);
      expect(find.text('Refreshing…'), findsNothing);

      await answer(tester, profileFixture());
      expect(find.byType(BgeRefreshBanner), findsNothing);
      expect(find.text('This may be out of date.'), findsNothing);
    });
  });

  group('reads again as a save ends on the form', () {
    testWidgets('that has gone, with no spinner', (tester) async {
      await open(tester);
      await answer(tester, profileFixture());
      await coverAndUncover(tester);
      // From before the server took the save.
      await answer(tester, profileFixture());

      edited.add(null);
      await tester.pump();
      expect(remote.fetches, hasLength(3));
      expect(find.byKey(UserProfileScreen.loadingKey), findsNothing);

      await answer(tester, profileFixture(displayName: 'Ada L.'));
      expect(inHeader('Ada L.'), findsOneWidget);
    });

    testWidgets('and an answer from before the save, landing late, changes '
        'nothing', (tester) async {
      await open(tester);
      await answer(tester, profileFixture());
      await coverAndUncover(tester);
      edited.add(null);
      await tester.pump();

      await answer(tester, profileFixture(displayName: 'Ada L.'));
      remote.fetches[1].complete(profileFixture());
      await tester.pumpAndSettle();

      expect(inHeader('Ada L.'), findsOneWidget);
    });

    testWidgets('but not under the form, whose closing reads', (tester) async {
      await open(tester);
      await answer(tester, profileFixture());
      final navigator = tester.state<NavigatorState>(find.byType(Navigator))
        ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();

      edited.add(null);
      await tester.pump();
      expect(remote.fetches, hasLength(1));

      navigator.pop();
      await tester.pumpAndSettle();
      expect(remote.fetches, hasLength(2));
    });

    testWidgets('and over a failure keeps keyboard focus on the page', (
      tester,
    ) async {
      await open(tester);
      await fail(tester, _down);
      Focus.of(tester.element(find.text('Try again'))).requestFocus();
      await tester.pump();

      edited.add(null);
      await tester.pump();
      await tester.pump();

      expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'user profile name',
      );
    });
  });

  // The read takes the failure off the page, and its Try again with it.
  group('uncovered over a failure, keyboard focus on Try again goes to the '
      "page's name", () {
    void expectOnName(String when) => expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'user profile name',
      reason: when,
    );

    Future<void> openFocused(WidgetTester tester, Object error) async {
      await open(tester);
      await fail(tester, error);
      final retry = Focus.of(tester.element(find.text('Try again')))
        ..requestFocus();
      await tester.pump();
      expect(retry.hasPrimaryFocus, isTrue);
    }

    testWidgets('and stays there when the read succeeds', (tester) async {
      await openFocused(tester, _down);

      await coverAndUncover(tester);
      expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
      expectOnName('reading');

      await answer(tester, profileFixture());
      expect(inHeader('Ada'), findsOneWidget);
      expectOnName('shown');
    });

    testWidgets('and stays there when there is still no profile', (
      tester,
    ) async {
      await openFocused(tester, _none);

      await coverAndUncover(tester);
      expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
      expectOnName('reading');

      await fail(tester, _none);
      expect(find.byKey(UserProfileScreen.notReadyKey), findsOneWidget);
      expectOnName('still not ready');
    });

    testWidgets('but focus on Edit stays there', (tester) async {
      await open(tester);
      await fail(tester, _down);
      final edit = Focus.of(tester.element(find.text('Edit profile')))
        ..requestFocus();
      await tester.pump();

      await coverAndUncover(tester);
      await answer(tester, profileFixture());

      expect(edit.hasPrimaryFocus, isTrue);
    });
  });

  testWidgets('a failure takes no focus, as Edit is above it', (tester) async {
    await open(tester);
    await fail(tester, _down);

    expect(
      Focus.of(tester.element(find.text('Try again'))).hasFocus,
      isFalse,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    // The app bar has no Back button here.
    expect(
      Focus.of(tester.element(find.text('Edit profile'))).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets("the banner's Try again shows it is running", (tester) async {
    await open(tester);
    await answer(tester, profileFixture());
    await coverAndUncover(tester);
    await fail(tester, _down);

    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(_refreshKey),
          matching: find.text('Try again'),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;

    await tester.tap(find.byKey(_refreshKey));
    await tester.pump();
    expect(find.text('Refreshing…'), findsWidgets);
    await tester.tap(find.byKey(_refreshKey));
    await tester.pump();

    expect(remote.fetches, hasLength(3));
    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(inHeader('Ada'), findsOneWidget);

    // It fails again: the button is where it was, with the focus.
    remote.fetches.last.completeError(_down);
    await tester.pump();
    await tester.pump();
    expect(find.text('This may be out of date.'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(focused));

    // It succeeds: the button goes, and the page's name takes the focus.
    await tester.tap(find.byKey(_refreshKey));
    await tester.pump();
    await answer(tester, profileFixture());
    expect(find.byType(BgeRefreshBanner), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'user profile name',
    );
  });

  testWidgets('focus elsewhere stays put as the banner goes', (tester) async {
    await open(tester);
    await answer(tester, profileFixture());
    await coverAndUncover(tester);
    await fail(tester, _down);

    final edit = Focus.of(tester.element(find.text('Edit profile')))
      ..requestFocus();
    await tester.pump();
    await coverAndUncover(tester);
    await answer(tester, profileFixture());

    expect(find.byType(BgeRefreshBanner), findsNothing);
    expect(edit.hasPrimaryFocus, isTrue);
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) pumpAs({
      UserProfile? profile,
      Object? failure,
    }) => (tester, theme) async {
      await tester.pumpWidget(_app(screen(), theme: theme));
      await tester.pump();
      if (profile != null) {
        remote.fetches.last.complete(profile);
      } else if (failure != null) {
        remote.fetches.last.completeError(failure);
      }
      await tester.pumpAndSettle();
    };

    final full = profileFixture(
      displayName: 'Maximilian Bartholomew Featherstonehaugh-Cholmondeley',
      pronouns: 'they/them',
      bio: 'I **love** worker placement. See [my page](https://e.test).',
      location: 'York',
      preferredPlayerCount: 4,
      willingToTeach: true,
      reach: Reach.friendsOfFriends,
    );

    // UserProfileScreen, in your own form.
    auditScreen(
      'UserProfileScreen.own, shown',
      pump: pumpAs(profile: full),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.editKey), findsOneWidget);
        expect(find.byKey(UserProfileScreen.reachKey), findsOneWidget);
      },
    );

    auditScreen(
      'UserProfileScreen.own, out of date',
      pump: (tester, theme) async {
        await pumpAs(profile: full)(tester, theme);
        await coverAndUncover(tester);
        await fail(tester, _down);
      },
      arrange: (tester) async {
        expect(find.byKey(_refreshKey), findsOneWidget);
      },
    );

    auditScreen(
      'UserProfileScreen.own, not ready',
      pump: pumpAs(failure: _none),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.notReadyKey), findsOneWidget);
      },
    );

    auditScreen(
      'UserProfileScreen.own, failed',
      pump: pumpAs(failure: _down),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
      },
    );
  });
}
