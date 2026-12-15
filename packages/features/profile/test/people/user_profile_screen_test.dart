import 'package:bge_test_support/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:profile/profile.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_profile_remote.dart';

const _seed = UserProfileSeed(
  userId: 'user-2',
  username: 'gh',
  displayName: 'Grace H.',
  avatarUrl: 'https://example.test/gh.png',
);

Widget _app(Widget home, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? BgeTheme.light(),
  localizationsDelegates: ProfileLocalizations.localizationsDelegates,
  supportedLocales: ProfileLocalizations.supportedLocales,
  home: home,
);

/// Pins another person's profile page (#540): the header, the bio and the
/// details as far as the person shared them, and the page's other states.
void main() {
  late FakeUserProfileRemote remote;
  late List<Uri> opened;
  late List<UserProfileSeed> friendSeeds;

  setUp(() {
    remote = FakeUserProfileRemote();
    opened = [];
    friendSeeds = [];
  });

  Widget screen({UserProfileSeed? seed, bool slots = true}) =>
      UserProfileScreen(
        remote: remote,
        userId: 'user-2',
        seed: seed,
        onOpenLink: opened.add,
        friendSection: slots
            ? (context, person) {
                friendSeeds.add(person);
                return const Text('Friend section', key: Key('slot.friends'));
              }
            : null,
        collectionSection: slots
            ? (context, person) =>
                  const Text('Collection section', key: Key('slot.collection'))
            : null,
      );

  Future<void> open(
    WidgetTester tester, {
    UserProfileSeed? seed,
    ThemeData? theme,
    bool slots = true,
  }) async {
    await tester.pumpWidget(
      _app(
        screen(seed: seed, slots: slots),
        theme: theme,
      ),
    );
    await tester.pump();
  }

  Future<void> answer(WidgetTester tester, UserProfile profile) async {
    remote.fetchesById.last.complete(profile);
    await tester.pumpAndSettle();
  }

  Future<void> fail(WidgetTester tester, Object error) async {
    remote.fetchesById.last.completeError(error);
    await tester.pumpAndSettle();
  }

  testWidgets('shown profile names the person and renders the bio', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);

    await answer(
      tester,
      otherProfileFixture(
        pronouns: 'she/her',
        bio: 'I **love** worker placement.',
      ),
    );

    expect(remote.fetchedIds, ['user-2']);
    expect(find.byKey(UserProfileScreen.loadingKey), findsNothing);
    // The app bar's title, and the header's name.
    expect(find.text('Grace Hopper'), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.headerKey),
        matching: find.text('@grace · she/her'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.bioKey),
        matching: find.textContaining('worker placement', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(tester.widget<BgeAvatar>(find.byType(BgeAvatar)).initials, 'GH');
  });

  testWidgets('a profile with no display name shows the username once', (
    tester,
  ) async {
    await open(tester);
    await answer(tester, otherProfileFixture(displayName: null));

    expect(find.text('grace'), findsNWidgets(2));
    expect(find.text('@grace'), findsNothing);
  });

  testWidgets("the shown profile's avatar wins over the seed's", (
    tester,
  ) async {
    await open(tester, seed: _seed);
    expect(
      tester.widget<BgeAvatar>(find.byType(BgeAvatar)).imageUrl,
      'https://example.test/gh.png',
    );

    await answer(
      tester,
      otherProfileFixture(avatarUrl: 'https://example.test/grace.png'),
    );

    expect(
      tester.widget<BgeAvatar>(find.byType(BgeAvatar)).imageUrl,
      'https://example.test/grace.png',
    );
  });

  testWidgets('a removed avatar and display name do not come back from the '
      'seed', (tester) async {
    await open(tester, seed: _seed);
    await answer(tester, otherProfileFixture(displayName: null));

    final avatar = tester.widget<BgeAvatar>(find.byType(BgeAvatar));
    expect(avatar.imageUrl, isNull);
    expect(find.text('Grace H.'), findsNothing);
    expect(find.text('grace'), findsNWidgets(2));
    expect(friendSeeds.last.displayName, isNull);
  });

  testWidgets('the details list what is shared, as statements', (tester) async {
    await open(tester);
    await answer(
      tester,
      otherProfileFixture(
        location: 'York',
        preferredPlayerCount: 4,
        houseRulesPreference: 'Happy with them',
        willingToTeach: true,
        hostingCapability: true,
      ),
    );

    expect(find.text('Location: York'), findsOneWidget);
    expect(find.text('Preferred number of players: 4'), findsOneWidget);
    expect(find.text('House rules: Happy with them'), findsOneWidget);
    expect(find.text('Willing to teach games'), findsOneWidget);
    expect(find.text('Able to host games'), findsOneWidget);
    expect(find.text('Open to new players'), findsNothing);
  });

  testWidgets('false preferences are left out', (tester) async {
    await open(tester);
    await answer(tester, otherProfileFixture());

    expect(find.byKey(UserProfileScreen.detailsKey), findsNothing);
    expect(find.byKey(UserProfileScreen.bioKey), findsNothing);
    expect(find.text('Willing to teach games'), findsNothing);
    expect(find.text('Open to new players'), findsNothing);
    expect(find.text('Able to host games'), findsNothing);
    // Left out, not shown as a "no".
    expect(find.textContaining('No'), findsNothing);
  });

  testWidgets('owner-only fields never show', (tester) async {
    await open(tester);
    await answer(
      tester,
      const UserProfile(
        userId: 'user-2',
        username: 'grace',
        displayName: 'Grace Hopper',
        willingToTeach: false,
        openToNewPlayers: false,
        hostingCapability: false,
        // A server that sent them anyway must not see them shown.
        dietaryRestrictions: 'No peanuts',
        accessibilityNeeds: 'Large print cards',
        reach: Reach.friends,
        isSearchable: true,
      ),
    );

    expect(find.textContaining('peanuts'), findsNothing);
    expect(find.textContaining('Large print'), findsNothing);
    expect(find.text('Dietary restrictions'), findsNothing);
    expect(find.text('Accessibility needs'), findsNothing);
  });

  testWidgets('a bio link reaches onOpenLink', (tester) async {
    await open(tester);
    await answer(
      tester,
      otherProfileFixture(
        bio: 'Find me at [my page](https://example.test/me).',
      ),
    );

    final bio = find.byKey(UserProfileScreen.bioKey);
    final link = find.descendant(
      of: bio,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().contains('my page'),
      ),
    );
    final richText = tester.widget<RichText>(link.first);
    final span = _linkSpan(richText.text);
    expect(span, isNotNull);
    (span!.recognizer! as TapGestureRecognizer).onTap!();

    expect(opened, [Uri.parse('https://example.test/me')]);
  });

  testWidgets("a bio's image is never fetched, and shows as its "
      'description', (tester) async {
    await open(tester);
    await answer(
      tester,
      otherProfileFixture(
        bio: 'My shelf: ![My game shelf](https://example.test/shelf.png)',
      ),
    );

    final bio = find.byKey(UserProfileScreen.bioKey);
    expect(
      find.descendant(of: bio, matching: find.byType(Image)),
      findsNothing,
    );
    expect(
      find.descendant(of: bio, matching: find.text('Image: My game shelf')),
      findsOneWidget,
    );
  });

  testWidgets("hidden profile with a seed uses the seed's name and avatar", (
    tester,
  ) async {
    await open(tester, seed: _seed);
    // While it loads, the seed is already there.
    expect(find.text('Grace H.'), findsNWidgets(2));

    await fail(
      tester,
      const UserProfileNotFoundException('none', statusCode: 404),
    );

    expect(find.text('Grace H.'), findsNWidgets(2));
    expect(
      find.text("They haven't shared their profile with you."),
      findsOneWidget,
    );
    expect(find.byType(BgeErrorState), findsNothing);
    final avatar = tester.widget<BgeAvatar>(find.byType(BgeAvatar));
    expect(avatar.imageUrl, 'https://example.test/gh.png');
    expect(avatar.initials, 'GH');
    // The slots read for themselves.
    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);
  });

  testWidgets('hidden profile with no seed shows the generic name and still '
      'shows the slots', (tester) async {
    await open(tester);
    await fail(
      tester,
      const UserProfileNotFoundException('none', statusCode: 404),
    );

    expect(find.text('This person'), findsNWidgets(2));
    expect(
      find.text("They haven't shared their profile with you."),
      findsOneWidget,
    );
    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);
    // No letters of a name the page doesn't have.
    expect(tester.widget<BgeAvatar>(find.byType(BgeAvatar)).initials, isNull);
    // The slots are given the user id alone.
    expect(friendSeeds.last, const UserProfileSeed(userId: 'user-2'));
  });

  testWidgets('the slots are drawn while the profile loads, and are given '
      "the profile's names once it shows", (tester) async {
    await open(tester);

    expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);

    await answer(tester, otherProfileFixture());

    expect(friendSeeds.last.userId, 'user-2');
    expect(friendSeeds.last.username, 'grace');
    expect(friendSeeds.last.displayName, 'Grace Hopper');
  });

  testWidgets('transient failure shows the error state with retry and still '
      'shows the slots', (tester) async {
    await open(tester);
    await fail(tester, const UserProfileTransientException('down'));

    expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
    expect(find.text("Couldn't load this profile."), findsOneWidget);
    expect(find.text('Check your connection and try again.'), findsOneWidget);
    expect(find.byKey(UserProfileScreen.hiddenKey), findsNothing);
    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(remote.fetchedIds, hasLength(2));
    expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
    // Focus went to the page's name, and stays there.
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'user profile name',
    );

    await answer(tester, otherProfileFixture());
    expect(find.byKey(UserProfileScreen.errorKey), findsNothing);
    expect(find.text('Grace Hopper'), findsNWidgets(2));
  });

  testWidgets('a refused read says so', (tester) async {
    await open(tester);
    await fail(
      tester,
      const UserProfileRefusedException('no', statusCode: 403),
    );

    expect(
      find.text("This server doesn't let you open other people's profiles."),
      findsOneWidget,
    );
  });

  testWidgets('the slots keep their elements as the profile arrives', (
    tester,
  ) async {
    await open(tester);
    final before = tester.element(find.byKey(const Key('slot.friends')));

    await answer(tester, otherProfileFixture(bio: 'Hello'));

    expect(tester.element(find.byKey(const Key('slot.friends'))), before);
  });

  testWidgets('the page without slots draws only the profile', (tester) async {
    await open(tester, slots: false);
    await answer(tester, otherProfileFixture());

    expect(find.byKey(const Key('slot.friends')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('headings', () {
    testWidgets('the app bar is level 1 and the name below it level 2', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await answer(tester, otherProfileFixture());

      final levels =
          headingNodes(
                tester,
              )
              .where((data) => data.label == 'Grace Hopper')
              .map((d) => d.headingLevel);
      expect(levels.toSet(), {1, 2});
      handle.dispose();
    });
  });

  group('layout', () {
    testWidgets('the header fits 320dp at 200% text with a long name', (
      tester,
    ) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await open(tester);
      await answer(
        tester,
        otherProfileFixture(
          displayName: 'Maximilian Bartholomew Featherstonehaugh-Cholmondeley',
          username: 'a_very_long_username_for_testing_the_header',
          pronouns: 'they/them/theirs, or whichever the day calls for',
          location:
              'Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch',
          willingToTeach: true,
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) pumpAs(
      UserProfile? profile, {
      Object? failure,
      UserProfileSeed? seed,
    }) => (tester, theme) async {
      await tester.pumpWidget(_app(screen(seed: seed), theme: theme));
      await tester.pump();
      if (profile != null) {
        remote.fetchesById.last.complete(profile);
      } else if (failure != null) {
        remote.fetchesById.last.completeError(failure);
      } else {
        return;
      }
      await tester.pumpAndSettle();
    };

    auditScreen(
      'shown',
      pump: pumpAs(
        otherProfileFixture(
          pronouns: 'she/her',
          bio: 'I **love** worker placement. See [my page](https://e.test).',
          location: 'York',
          preferredPlayerCount: 4,
          houseRulesPreference: 'Happy with them',
          willingToTeach: true,
          openToNewPlayers: true,
          hostingCapability: true,
        ),
      ),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.bioKey), findsOneWidget);
      },
    );

    auditScreen(
      'loading',
      pump: pumpAs(null, seed: _seed),
      settle: false,
      arrange: (tester) async {
        await tester.pump();
        expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
      },
    );

    auditScreen(
      'hidden',
      pump: pumpAs(
        null,
        seed: _seed,
        failure: const UserProfileNotFoundException('none', statusCode: 404),
      ),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.hiddenKey), findsOneWidget);
      },
    );

    auditScreen(
      'failed',
      pump: pumpAs(
        null,
        failure: const UserProfileTransientException('down'),
      ),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
      },
    );
  });
}

/// The first span in [root] that carries a tap recognizer, as a link does.
TextSpan? _linkSpan(InlineSpan root) {
  TextSpan? found;
  root.visitChildren((span) {
    if (span is TextSpan && span.recognizer != null) {
      found = span;
      return false;
    }
    return true;
  });
  return found;
}
