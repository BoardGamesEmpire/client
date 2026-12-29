import 'package:bge_test_support/widgets.dart';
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

/// Says each time its state is made.
class _Made extends StatefulWidget {
  const _Made({required this.onMade, required this.child});

  final VoidCallback onMade;
  final Widget child;

  @override
  State<_Made> createState() => _MadeState();
}

class _MadeState extends State<_Made> {
  @override
  void initState() {
    super.initState();
    widget.onMade();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Puts a page over [child], and takes it away as a pop does or as a router
/// does: they give focus back at different times.
class _Cover extends StatefulWidget {
  const _Cover({required this.child});

  final Widget child;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  final GlobalKey<NavigatorState> _pages = GlobalKey();
  bool _covered = false;

  void open() => setState(() => _covered = true);
  void remove() => setState(() => _covered = false);
  void pop() => _pages.currentState!.pop();

  @override
  Widget build(BuildContext context) => Navigator(
    key: _pages,
    pages: [
      MaterialPage(key: const ValueKey('under'), child: widget.child),
      if (_covered)
        const MaterialPage(
          key: ValueKey('cover'),
          child: Scaffold(
            body: Focus(
              autofocus: true,
              debugLabel: 'cover',
              child: Text('Cover'),
            ),
          ),
        ),
    ],
    onDidRemovePage: (page) {
      if (page.key == const ValueKey('cover')) _covered = false;
    },
  );
}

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
        sections: [
          if (slots) ...[
            ProfileSection(
              id: 'friends',
              closesWithProfile: false,
              build: (context, person) {
                friendSeeds.add(person);
                return const Text('Friend section', key: Key('slot.friends'));
              },
            ),
            ProfileSection(
              id: 'collection',
              build: (context, person) => const Text(
                'Collection section',
                key: Key('slot.collection'),
              ),
            ),
          ],
        ],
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
    remote.fetchesById.last.complete(OpenProfile(profile));
    await tester.pumpAndSettle();
  }

  Future<void> fail(WidgetTester tester, Object error) async {
    remote.fetchesById.last.completeError(error);
    await tester.pumpAndSettle();
  }

  Future<void> answerClosed(
    WidgetTester tester, {
    String username = 'grace',
  }) async {
    remote.fetchesById.last.complete(
      ClosedProfile(userId: 'user-2', username: username),
    );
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
    await tester.tap(
      find.descendant(of: bio, matching: find.textContaining('my page')),
    );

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
    expect(find.text("This profile isn't available."), findsOneWidget);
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
    expect(find.text("This profile isn't available."), findsOneWidget);
    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);
    // No letters of a name the page doesn't have.
    expect(tester.widget<BgeAvatar>(find.byType(BgeAvatar)).initials, isNull);
    // The slots are given the user id alone.
    expect(friendSeeds.last, const UserProfileSeed(userId: 'user-2'));
  });

  testWidgets('a closed profile shows the username, not what the opener knew '
      '(#1507)', (tester) async {
    await open(tester, seed: _seed);
    await answerClosed(tester);

    // The app bar's title, and the header's name.
    expect(find.text('grace'), findsNWidgets(2));
    expect(find.text('Grace H.'), findsNothing);
    final avatar = tester.widget<BgeAvatar>(find.byType(BgeAvatar));
    expect(avatar.imageUrl, isNull);
    expect(avatar.initials, 'G');
    expect(
      find.descendant(
        of: find.byKey(UserProfileScreen.closedKey),
        matching: find.text("They haven't shared their profile with you."),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    expect(find.byKey(UserProfileScreen.unavailableKey), findsNothing);
    expect(find.byType(BgeErrorState), findsNothing);
  });

  testWidgets('a closed profile with a blank username names no one, not even '
      'the opener (#1507)', (tester) async {
    await open(tester, seed: _seed);
    await answerClosed(tester, username: '  ');

    expect(find.text('This person'), findsNWidgets(2));
    expect(find.text('Grace H.'), findsNothing);
    expect(find.text('gh'), findsNothing);
    expect(tester.widget<BgeAvatar>(find.byType(BgeAvatar)).initials, isNull);
  });

  testWidgets('a closed profile keeps Add friend and drops every other '
      'section (#1507)', (tester) async {
    await open(tester, seed: _seed);
    final friends = tester.element(find.byKey(const Key('slot.friends')));
    await answerClosed(tester);

    expect(find.byKey(const Key('slot.friends')), findsOneWidget);
    expect(tester.element(find.byKey(const Key('slot.friends'))), friends);
    expect(find.byKey(const Key('slot.collection')), findsNothing);
    expect(
      friendSeeds.last,
      const UserProfileSeed(userId: 'user-2', username: 'grace'),
    );
  });

  testWidgets('sections draw while the profile loads, and go when it is '
      'closed (#1507)', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('slot.collection')), findsOneWidget);

    await answerClosed(tester);

    expect(find.byKey(const Key('slot.collection')), findsNothing);
    expect(find.byKey(UserProfileScreen.loadingKey), findsNothing);
  });

  group('focus as sections go (#1507)', () {
    late FocusNode friend;
    late FocusNode entry;

    Future<void> openWithButtons(WidgetTester tester) async {
      friend = FocusNode(debugLabel: 'friend button');
      entry = FocusNode(debugLabel: 'entry button');
      addTearDown(friend.dispose);
      addTearDown(entry.dispose);
      await tester.pumpWidget(
        _app(
          UserProfileScreen(
            remote: remote,
            userId: 'user-2',
            onOpenLink: opened.add,
            sections: [
              ProfileSection(
                id: 'friends',
                closesWithProfile: false,
                build: (context, person) => TextButton(
                  focusNode: friend,
                  onPressed: () {},
                  child: const Text('Add friend'),
                ),
              ),
              ProfileSection(
                id: 'collection',
                build: (context, person) => TextButton(
                  focusNode: entry,
                  onPressed: () {},
                  child: const Text('An entry'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
    }

    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    testWidgets('focus in a section that goes moves to the name', (
      tester,
    ) async {
      await openWithButtons(tester);
      entry.requestFocus();
      await tester.pump();

      await answerClosed(tester);

      expect(focused(), 'user profile name');
    });

    testWidgets('it moves to the name, not back to what had it before', (
      tester,
    ) async {
      await openWithButtons(tester);
      friend.requestFocus();
      await tester.pump();
      entry.requestFocus();
      await tester.pump();

      await answerClosed(tester);

      expect(focused(), 'user profile name');
    });

    for (final (how, leave) in <(String, void Function(_CoverState))>[
      ('a pop', (cover) => cover.pop()),
      ('a router', (cover) => cover.remove()),
    ]) {
      group('under a page that $how takes away', () {
        late BuildContext inFriends;

        Future<_CoverState> openCovered(
          WidgetTester tester, {
          required Future<void> Function() before,
        }) async {
          friend = FocusNode(debugLabel: 'friend button');
          entry = FocusNode(debugLabel: 'entry button');
          addTearDown(friend.dispose);
          addTearDown(entry.dispose);
          Widget button(FocusNode node, String label) => TextButton(
            focusNode: node,
            onPressed: () {},
            child: Text(label),
          );
          await tester.pumpWidget(
            _app(
              _Cover(
                child: UserProfileScreen(
                  remote: remote,
                  userId: 'user-2',
                  onOpenLink: opened.add,
                  sections: [
                    ProfileSection(
                      id: 'friends',
                      closesWithProfile: false,
                      build: (context, person) {
                        inFriends = context;
                        return button(friend, 'Add friend');
                      },
                    ),
                    ProfileSection(
                      id: 'collection',
                      build: (context, person) => button(entry, 'An entry'),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
          // Focused before, and where the framework would go back to.
          friend.requestFocus();
          await tester.pump();
          await before();
          final cover = tester.state<_CoverState>(find.byType(_Cover))..open();
          // The spinner under it never settles.
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(focused(), 'cover');
          return cover;
        }

        Future<void> goBack(WidgetTester tester, _CoverState cover) async {
          // Nothing took focus from the page on top.
          expect(focused(), 'cover');
          leave(cover);
          await tester.pumpAndSettle();
          expect(find.text('Cover'), findsNothing);
        }

        testWidgets('focus in a section that went is on the name', (
          tester,
        ) async {
          final cover = await openCovered(
            tester,
            before: () async {
              entry.requestFocus();
              await tester.pump();
            },
          );
          await answerClosed(tester);
          await goBack(tester, cover);

          expect(focused(), 'user profile name');
        });

        testWidgets('focus in a section that started afresh is on the name', (
          tester,
        ) async {
          final cover = await openCovered(
            tester,
            before: () async {
              await answer(tester, otherProfileFixture());
              entry.requestFocus();
              await tester.pump();
            },
          );
          UserProfileScreen.accessChanged(inFriends);
          await tester.pumpAndSettle();
          await goBack(tester, cover);

          expect(focused(), 'user profile name');
        });

        testWidgets('focus on a banner that went is on the name', (
          tester,
        ) async {
          final retry = find.byKey(UserProfileScreen.refreshKey);
          final cover = await openCovered(
            tester,
            before: () async {
              await answerClosed(tester);
              UserProfileScreen.accessChanged(inFriends);
              await tester.pump();
              await fail(tester, const UserProfileTransientException('down'));
              Focus.of(
                tester.element(
                  find.descendant(of: retry, matching: find.text('Try again')),
                ),
              ).requestFocus();
              await tester.pump();
              await tester.tap(retry);
              await tester.pump();
            },
          );
          await answer(tester, otherProfileFixture());
          await goBack(tester, cover);

          expect(retry, findsNothing);
          expect(focused(), 'user profile name');
        });

        testWidgets('focus in a section that stays comes back to it', (
          tester,
        ) async {
          final cover = await openCovered(
            tester,
            before: () async {
              entry.requestFocus();
              await tester.pump();
            },
          );
          await answer(tester, otherProfileFixture());
          await goBack(tester, cover);

          expect(focused(), 'entry button');
        });

        testWidgets('focus in Add friend comes back to it', (tester) async {
          final cover = await openCovered(tester, before: () async {});
          await answerClosed(tester);
          await goBack(tester, cover);

          expect(focused(), 'friend button');
        });
      });
    }

    testWidgets('focus in Add friend stays there', (tester) async {
      await openWithButtons(tester);
      friend.requestFocus();
      await tester.pump();

      await answerClosed(tester);

      expect(focused(), 'friend button');
    });
  });

  group('accessMayHaveChanged (#1507)', () {
    testWidgets('reads a closed profile again, and leaves the sections of an '
        'open one', (tester) async {
      var made = 0;
      late BuildContext inSection;
      await tester.pumpWidget(
        _app(
          UserProfileScreen(
            remote: remote,
            userId: 'user-2',
            onOpenLink: opened.add,
            sections: [
              ProfileSection(
                id: 'friends',
                closesWithProfile: false,
                build: (context, person) {
                  inSection = context;
                  return const Text('friends');
                },
              ),
              ProfileSection(
                id: 'collection',
                build: (context, person) => _Made(
                  onMade: () => made++,
                  child: const Text('collection'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      // Asked while the first read is out: a closed answer is read once more.
      UserProfileScreen.accessMayHaveChanged(inSection);
      await answerClosed(tester);
      expect(remote.fetchedIds, hasLength(2));
      await answer(tester, otherProfileFixture());
      expect(find.text('collection'), findsOneWidget);
      expect(made, 2);

      UserProfileScreen.accessMayHaveChanged(inSection);
      await tester.pumpAndSettle();
      expect(remote.fetchedIds, hasLength(2));
      expect(made, 2);
    });
  });

  group('accessChanged (#1507)', () {
    late BuildContext inSection;
    late FocusNode friend;
    late FocusNode entry;

    /// How many times each section's state was made.
    late Map<String, int> made;

    Widget section(String id, FocusNode node) => _Made(
      onMade: () => made.update(id, (count) => count + 1, ifAbsent: () => 1),
      child: TextButton(focusNode: node, onPressed: () {}, child: Text(id)),
    );

    Future<void> openPage(WidgetTester tester) async {
      made = {};
      friend = FocusNode(debugLabel: 'friend button');
      entry = FocusNode(debugLabel: 'entry button');
      addTearDown(friend.dispose);
      addTearDown(entry.dispose);
      await tester.pumpWidget(
        _app(
          UserProfileScreen(
            remote: remote,
            userId: 'user-2',
            onOpenLink: opened.add,
            sections: [
              ProfileSection(
                id: 'friends',
                closesWithProfile: false,
                build: (context, person) {
                  inSection = context;
                  return section('friends', friend);
                },
              ),
              ProfileSection(
                id: 'collection',
                build: (context, person) => section('collection', entry),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> change(WidgetTester tester) async {
      UserProfileScreen.accessChanged(inSection);
      await tester.pump();
    }

    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    testWidgets('on an open profile only the sections that close with it '
        'start afresh', (tester) async {
      await openPage(tester);
      await answer(tester, otherProfileFixture());

      await change(tester);

      expect(made, {'friends': 1, 'collection': 2});
      expect(remote.fetchedIds, hasLength(1));
    });

    testWidgets('while the profile loads they start afresh, and stay as it '
        'opens', (tester) async {
      await openPage(tester);

      await change(tester);
      await answer(tester, otherProfileFixture());

      expect(made, {'friends': 1, 'collection': 2});
    });

    testWidgets('focus in a section that starts afresh moves to the name, and '
        'focus elsewhere stays', (tester) async {
      await openPage(tester);
      await answer(tester, otherProfileFixture());

      friend.requestFocus();
      await tester.pump();
      await change(tester);
      expect(focused(), 'friend button');

      entry.requestFocus();
      await tester.pump();
      await change(tester);
      await tester.pump();
      expect(focused(), 'user profile name');
    });

    testWidgets('a closed profile that fails to read again stays, and its Try '
        'again opens it', (tester) async {
      await openPage(tester);
      await answerClosed(tester);
      await change(tester);
      await fail(tester, const UserProfileTransientException('down'));

      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      expect(find.text('This may be out of date.'), findsOneWidget);

      final retry = find.byKey(UserProfileScreen.refreshKey);
      Focus.of(
        tester.element(
          find.descendant(of: retry, matching: find.text('Try again')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.tap(retry);
      await tester.pump();
      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      await answer(tester, otherProfileFixture());

      expect(retry, findsNothing);
      expect(find.byKey(UserProfileScreen.closedKey), findsNothing);
      expect(find.text('collection'), findsOneWidget);
      expect(focused(), 'user profile name');
    });

    testWidgets('one that is closed still takes the banner away, and its focus '
        'to the name', (tester) async {
      await openPage(tester);
      await answerClosed(tester);
      await change(tester);
      await fail(tester, const UserProfileTransientException('down'));
      final retry = find.byKey(UserProfileScreen.refreshKey);
      Focus.of(
        tester.element(
          find.descendant(of: retry, matching: find.text('Try again')),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.tap(retry);
      await tester.pump();
      await answerClosed(tester);

      expect(retry, findsNothing);
      expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      expect(focused(), 'user profile name');
    });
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
    expect(find.byKey(UserProfileScreen.unavailableKey), findsNothing);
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

  testWidgets('sections draw in the order given, in every state, and keep '
      'their elements as the profile part changes', (tester) async {
    const ids = ['households', 'friends', 'stats'];
    await tester.pumpWidget(
      _app(
        UserProfileScreen(
          remote: remote,
          userId: 'user-2',
          onOpenLink: opened.add,
          sections: [
            for (final id in ids)
              ProfileSection(id: id, build: (_, _) => Text('Section $id')),
          ],
        ),
      ),
    );
    await tester.pump();

    Finder section(String id) => find.byKey(ValueKey('user_profile.$id'));
    final before = {for (final id in ids) id: tester.element(section(id))};
    void expectSections(String state) {
      final tops = [for (final id in ids) tester.getTopLeft(section(id)).dy];
      expect(tops, [...tops]..sort(), reason: state);
      expect(tops.toSet(), hasLength(ids.length), reason: state);
      for (final id in ids) {
        expect(tester.element(section(id)), before[id], reason: '$state: $id');
        expect(
          find.descendant(
            of: section(id),
            matching: find.text('Section $id'),
          ),
          findsOneWidget,
          reason: state,
        );
      }
    }

    Future<void> tryAgain() async {
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
    }

    expect(find.byKey(UserProfileScreen.loadingKey), findsOneWidget);
    expectSections('loading');

    await fail(tester, const UserProfileTransientException('down'));
    expect(find.byKey(UserProfileScreen.errorKey), findsOneWidget);
    expectSections('failed');

    await tryAgain();
    await answer(tester, otherProfileFixture(bio: 'Hello', location: 'York'));
    expect(find.byKey(UserProfileScreen.bioKey), findsOneWidget);
    expectSections('shown');
  });

  testWidgets('the same sections draw under a hidden profile', (tester) async {
    await open(tester);
    final before = tester.element(find.byKey(const Key('slot.friends')));
    await fail(tester, const UserProfileNotFoundException('none'));

    expect(find.byKey(UserProfileScreen.unavailableKey), findsOneWidget);
    expect(tester.element(find.byKey(const Key('slot.friends'))), before);
    expect(
      tester.getTopLeft(find.byKey(const Key('slot.collection'))).dy,
      greaterThan(tester.getTopLeft(find.byKey(const Key('slot.friends'))).dy),
    );
  });

  testWidgets('a section that draws nothing leaves no gap of its own (#1477)', (
    tester,
  ) async {
    Future<double> gapWith({required bool empty}) async {
      await tester.pumpWidget(
        _app(
          UserProfileScreen(
            key: ValueKey(empty),
            remote: remote,
            userId: 'user-2',
            onOpenLink: opened.add,
            sections: [
              ProfileSection(id: 'friends', build: (_, _) => const Text('A')),
              if (empty)
                ProfileSection(
                  id: 'stats',
                  build: (_, _) => const SizedBox.shrink(),
                ),
              ProfileSection(id: 'events', build: (_, _) => const Text('B')),
            ],
          ),
        ),
      );
      await tester.pump();
      await answer(tester, otherProfileFixture());
      return tester.getTopLeft(find.text('B')).dy -
          tester.getBottomLeft(find.text('A')).dy;
    }

    final without = await gapWith(empty: false);
    expect(without, greaterThan(0));
    expect(await gapWith(empty: true), without);
  });

  testWidgets("someone else's page has no Edit, and doesn't say how the "
      'profile is set (#1477)', (tester) async {
    await open(tester);
    // A server that sent the reach anyway must not see it shown.
    await answer(
      tester,
      otherProfileFixture().copyWith(reach: Reach.friends),
    );

    expect(find.byKey(UserProfileScreen.editKey), findsNothing);
    expect(find.byKey(UserProfileScreen.reachKey), findsNothing);
    expect(find.textContaining('Shown to'), findsNothing);
  });

  testWidgets("someone else's page isn't read again when it is uncovered", (
    tester,
  ) async {
    await open(tester);
    await answer(tester, otherProfileFixture());

    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();

    expect(remote.fetchedIds, ['user-2']);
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
        remote.fetchesById.last.complete(OpenProfile(profile));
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
      'closed',
      pump: (tester, theme) async {
        await pumpAs(null, seed: _seed)(tester, theme);
        await answerClosed(tester);
      },
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
      },
    );

    auditScreen(
      'closed, out of date',
      pump: (tester, theme) async {
        await pumpAs(null, seed: _seed)(tester, theme);
        await answerClosed(tester);
        UserProfileScreen.accessChanged(
          tester.element(find.byKey(UserProfileScreen.closedKey)),
        );
        await tester.pump();
        await fail(tester, const UserProfileTransientException('down'));
      },
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.closedKey), findsOneWidget);
        expect(find.byKey(UserProfileScreen.refreshKey), findsOneWidget);
      },
    );

    auditScreen(
      'unavailable',
      pump: pumpAs(
        null,
        seed: _seed,
        failure: const UserProfileNotFoundException('none', statusCode: 404),
      ),
      arrange: (tester) async {
        expect(find.byKey(UserProfileScreen.unavailableKey), findsOneWidget);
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
