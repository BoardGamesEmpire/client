import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friends/friends.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_friendship_remote.dart';

const _onlineOnlyCopy = "Available when you're online";

const _me = UserSummary(id: me, username: 'me');
const _ana = UserSummary(id: 'u-2', username: 'ana', displayName: 'Ana Silva');

Friendship _row(
  String id, {
  required UserSummary requester,
  required UserSummary addressee,
  FriendshipStatus status = FriendshipStatus.pending,
}) => Friendship(
  id: id,
  requester: requester,
  addressee: addressee,
  status: status,
  createdAt: DateTime.utc(2026, 11),
  updatedAt: DateTime.utc(2026, 11),
);

/// Pins the friendship section of another person's profile (#540): the same
/// status and actions Find people gives, with the outcome where it was
/// pressed.
void main() {
  late FakeFriendshipRemote friendships;
  late FriendshipStore store;
  late int befriended;
  late int foundFriends;

  setUp(() {
    befriended = 0;
    foundFriends = 0;
    friendships = FakeFriendshipRemote()..listing(const []);
    store = FriendshipStore(remote: friendships, userId: me);
  });

  tearDown(() => store.dispose());

  Widget harness({ThemeData? theme, bool offline = false}) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: FriendsLocalizations.localizationsDelegates,
    supportedLocales: FriendsLocalizations.supportedLocales,
    builder: (context, child) => BgeConnectivityScope(
      offline: offline,
      noticeShowing: offline,
      onlineOnlyReason: _onlineOnlyCopy,
      child: child!,
    ),
    home: BgePage(
      title: const Text('Ana Silva'),
      child: ProfileFriendSection(
        store: store,
        person: _ana,
        onBefriended: () => befriended++,
        onFoundFriends: () => foundFriends++,
      ),
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    bool offline = false,
  }) async {
    await tester.pumpWidget(harness(theme: theme, offline: offline));
    await tester.pumpAndSettle();
  }

  List<String> writes() => [
    for (final call in friendships.calls)
      if (!call.startsWith('fetch')) call,
  ];

  Finder action(FriendVerb verb) =>
      find.byKey(ProfileFriendSection.actionKey(verb));

  testWidgets('no relation offers Add friend, which sends the request', (
    tester,
  ) async {
    friendships.onSendRequest = (_) async =>
        _row('s_ana', requester: _me, addressee: _ana);
    await open(tester);

    expect(find.text('Friends'), findsOneWidget);
    expect(action(FriendVerb.send), findsOneWidget);

    await tester.tap(action(FriendVerb.send));
    await tester.pumpAndSettle();

    expect(writes(), ['sendRequest(u-2)']);
    expect(
      find.descendant(
        of: find.byKey(ProfileFriendSection.outcomeKey),
        matching: find.text('Friend request sent to Ana Silva.'),
      ),
      findsOneWidget,
    );
    // The section now offers to take the request back.
    expect(action(FriendVerb.withdraw), findsOneWidget);
    expect(find.text('Friend request sent'), findsOneWidget);
  });

  testWidgets('request sent offers Withdraw', (tester) async {
    friendships
      ..listing([_row('s_ana', requester: _me, addressee: _ana)])
      ..onWithdraw = (_) async => _row(
        's_ana',
        requester: _me,
        addressee: _ana,
        status: FriendshipStatus.withdrawn,
      );
    await open(tester);

    expect(find.text('Friend request sent'), findsOneWidget);
    expect(action(FriendVerb.send), findsNothing);

    await tester.tap(action(FriendVerb.withdraw));
    await tester.pumpAndSettle();

    expect(writes(), ['withdraw(s_ana)']);
  });

  testWidgets('request received offers Accept', (tester) async {
    friendships
      ..listing([_row('i_ana', requester: _ana, addressee: _me)])
      ..onAccept = (_) async => _row(
        'i_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      );
    await open(tester);

    expect(find.text('Sent you a friend request'), findsOneWidget);

    await tester.tap(action(FriendVerb.accept));
    await tester.pumpAndSettle();

    expect(writes(), ['accept(i_ana)']);
    expect(find.text('Friends'), findsNWidgets(2));
  });

  testWidgets('accepting a request says they are friends now, once (#1507)', (
    tester,
  ) async {
    friendships
      ..listing([_row('i_ana', requester: _ana, addressee: _me)])
      ..onAccept = (_) async => _row(
        'i_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      );
    await open(tester);
    expect(befriended, 0);

    await tester.tap(action(FriendVerb.accept));
    await tester.pumpAndSettle();

    expect(befriended, 1);
  });

  testWidgets('their acceptance, found by a read, says so too (#1507)', (
    tester,
  ) async {
    friendships.listing([_row('s_ana', requester: _me, addressee: _ana)]);
    await open(tester);
    expect(befriended, 0);

    friendships.listing([
      _row(
        's_ana',
        requester: _me,
        addressee: _ana,
        status: FriendshipStatus.accepted,
      ),
    ]);
    await store.refresh();
    await tester.pumpAndSettle();

    expect(befriended, 1);
    expect(foundFriends, 0);
  });

  testWidgets('friends as the list first loads is found, not become (#1507)', (
    tester,
  ) async {
    friendships.listing([
      _row(
        'f_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      ),
    ]);
    await open(tester);

    expect(befriended, 0);
    expect(foundFriends, 1);

    await store.refresh();
    await tester.pumpAndSettle();
    expect(befriended, 0);
    expect(foundFriends, 1);
  });

  testWidgets('friends in a list loaded before the section says nothing '
      '(#1507)', (tester) async {
    friendships.listing([
      _row(
        'f_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      ),
    ]);
    await store.refresh();
    await open(tester);

    expect(befriended, 0);
    expect(foundFriends, 0);
  });

  testWidgets('friends found by the retry of a first read that failed are '
      'found too (#1507)', (tester) async {
    friendships.onFetchFriendships = (_, _) async => throw transient();
    await open(tester);
    expect(foundFriends, 0);

    friendships.listing([
      _row(
        'f_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      ),
    ]);
    await tester.tap(find.byKey(ProfileFriendSection.retryKey));
    await tester.pumpAndSettle();

    expect(befriended, 0);
    expect(foundFriends, 1);
  });

  testWidgets('friends shows the status and no action', (tester) async {
    friendships.listing([
      _row(
        'f_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.accepted,
      ),
    ]);
    await open(tester);

    // The heading, and the status under it.
    expect(find.text('Friends'), findsNWidgets(2));
    expect(find.byType(ButtonStyleButton), findsNothing);
  });

  testWidgets('unavailable shows the status and no action', (tester) async {
    friendships.listing([
      _row(
        'b_ana',
        requester: _ana,
        addressee: _me,
        status: FriendshipStatus.blocked,
      ),
    ]);
    await open(tester);

    expect(find.text('Not taking friend requests'), findsOneWidget);
    expect(find.byType(ButtonStyleButton), findsNothing);
  });

  testWidgets("the user's own profile draws nothing", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates: FriendsLocalizations.localizationsDelegates,
        supportedLocales: FriendsLocalizations.supportedLocales,
        home: Scaffold(
          body: ProfileFriendSection(store: store, person: _me),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Friends'), findsNothing);
    expect(friendships.calls, isEmpty);
  });

  testWidgets('a person with no name is called "this person" in the action '
      'and the outcome', (tester) async {
    friendships.onSendRequest = (_) async => _row(
      's_u2',
      requester: _me,
      addressee: const UserSummary(id: 'u-2', username: 'u-2'),
    );
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates: FriendsLocalizations.localizationsDelegates,
        supportedLocales: FriendsLocalizations.supportedLocales,
        home: Scaffold(
          body: ProfileFriendSection(
            store: store,
            person: const UserSummary(id: 'u-2', username: ''),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Add friend: this person'), findsOneWidget);

    await tester.tap(action(FriendVerb.send));
    await tester.pumpAndSettle();

    expect(
      find.text('Friend request sent to this person.'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('friendships that could not be read say so, with a retry', (
    tester,
  ) async {
    friendships.onFetchFriendships = (_, _) async => throw transient();
    await open(tester);

    expect(
      find.text("Couldn't check who you're already friends with."),
      findsOneWidget,
    );
    final add = tester.widget<ButtonStyleButton>(
      find.descendant(
        of: action(FriendVerb.send),
        matching: find.byType(FilledButton),
        matchRoot: true,
      ),
    );
    expect(add.onPressed, isNull);

    friendships.listing(const []);
    await tester.tap(find.byKey(ProfileFriendSection.retryKey));
    await tester.pumpAndSettle();

    expect(find.byKey(ProfileFriendSection.friendsErrorKey), findsNothing);
  });

  testWidgets('outcome banner appears after an answer and Dismiss returns '
      'focus', (tester) async {
    final answer = Completer<Friendship>();
    friendships.onSendRequest = (_) => answer.future;
    await open(tester);

    // By keyboard, so focus is on the action as the answer lands.
    final add = action(FriendVerb.send);
    for (var i = 0; i < 30; i++) {
      if (Focus.of(tester.element(find.text('Add friend'))).hasPrimaryFocus) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(
      Focus.of(tester.element(find.text('Add friend'))).hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(add, findsOneWidget);

    answer.complete(_row('s_ana', requester: _me, addressee: _ana));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(find.byKey(ProfileFriendSection.outcomeKey), findsOneWidget);
    final dismiss = find.widgetWithText(TextButton, 'Dismiss');
    expect(
      Focus.of(
        tester.element(
          find.descendant(of: dismiss, matching: find.byType(Text)),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(find.byKey(ProfileFriendSection.outcomeKey), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'ProfileFriendSection.heading',
    );
  });

  testWidgets('offline says once that the action needs a connection', (
    tester,
  ) async {
    await open(tester, offline: true);

    expect(find.text(_onlineOnlyCopy), findsOneWidget);
    expect(action(FriendVerb.send), findsOneWidget);
  });

  testWidgets('fits 320dp at 200% text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    friendships.onSendRequest = (_) async => throw refused(403);
    await open(tester);

    await tester.tap(action(FriendVerb.send));
    await tester.pumpAndSettle();

    expect(find.byKey(ProfileFriendSection.outcomeKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    auditScreen(
      'a host page with the section',
      pump: (tester, theme) => open(tester, theme: theme),
      arrange: (tester) async {
        expect(action(FriendVerb.send), findsOneWidget);
      },
    );

    auditScreen(
      'offline',
      pump: (tester, theme) => open(tester, theme: theme, offline: true),
      arrange: (tester) async {
        expect(find.text(_onlineOnlyCopy), findsOneWidget);
      },
    );

    auditScreen(
      'an outcome',
      pump: (tester, theme) async {
        friendships.onSendRequest = (_) async => throw refused(403);
        await open(tester, theme: theme);
      },
      arrange: (tester) async {
        await tester.tap(action(FriendVerb.send));
        await tester.pumpAndSettle();
        expect(find.byKey(ProfileFriendSection.outcomeKey), findsOneWidget);
      },
    );

    auditScreen(
      'request received',
      pump: (tester, theme) async {
        friendships.listing([_row('i_ana', requester: _ana, addressee: _me)]);
        await open(tester, theme: theme);
      },
      arrange: (tester) async {
        expect(action(FriendVerb.accept), findsOneWidget);
      },
    );
  });
}
