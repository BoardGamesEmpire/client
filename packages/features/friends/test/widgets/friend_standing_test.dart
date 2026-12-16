import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friends/friends.dart';
import 'package:friends/src/widgets/friend_standing.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _ana = UserSummary(id: 'u_ana', username: 'ana', displayName: 'Ana');

/// Pins the status and the actions each relation gets (#540): the choice
/// Find people always made, now shared with a person's profile.
void main() {
  /// What [friendStanding] answers, drawn in a page so its buttons have a
  /// theme to read.
  Future<({String? status, List<Widget> actions})> standing(
    WidgetTester tester, {
    required FriendRelation? relation,
    bool ready = true,
    bool busy = false,
    void Function(FriendVerb verb)? onAct,
  }) async {
    late ({String? status, List<Widget> actions}) result;
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates: FriendsLocalizations.localizationsDelegates,
        supportedLocales: FriendsLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            result = friendStanding(
              context,
              relation: relation,
              person: _ana,
              ready: ready,
              busy: busy,
              actionKey: (verb) => Key('test.${verb.name}'),
              onAct: onAct ?? (_) {},
            );
            return Scaffold(body: Column(children: result.actions));
          },
        ),
      ),
    );
    return result;
  }

  testWidgets('no relation offers Add friend and says nothing', (tester) async {
    final result = await standing(tester, relation: FriendRelation.none);

    expect(result.status, isNull);
    expect(find.text('Add friend'), findsOneWidget);
    expect(find.byKey(const Key('test.send')), findsOneWidget);
  });

  testWidgets('an unknown relation offers Add friend, disabled', (
    tester,
  ) async {
    final calls = <FriendVerb>[];
    final result = await standing(
      tester,
      relation: null,
      ready: false,
      onAct: calls.add,
    );

    expect(result.status, isNull);
    await tester.tap(find.byKey(const Key('test.send')), warnIfMissed: false);
    expect(calls, isEmpty);
  });

  testWidgets('a request sent says so and offers Withdraw', (tester) async {
    final calls = <FriendVerb>[];
    final result = await standing(
      tester,
      relation: FriendRelation.requestSent,
      onAct: calls.add,
    );

    expect(result.status, 'Friend request sent');
    expect(find.text('Add friend'), findsNothing);
    await tester.tap(find.byKey(const Key('test.withdraw')));
    expect(calls, [FriendVerb.withdraw]);
  });

  testWidgets('a request received says so and offers Accept', (tester) async {
    final calls = <FriendVerb>[];
    final result = await standing(
      tester,
      relation: FriendRelation.requestReceived,
      onAct: calls.add,
    );

    expect(result.status, 'Sent you a friend request');
    await tester.tap(find.byKey(const Key('test.accept')));
    expect(calls, [FriendVerb.accept]);
  });

  testWidgets('friends and unavailable say so and offer nothing', (
    tester,
  ) async {
    var result = await standing(tester, relation: FriendRelation.friends);
    expect(result.status, 'Friends');
    expect(result.actions, isEmpty);

    result = await standing(tester, relation: FriendRelation.unavailable);
    expect(result.status, 'Not taking friend requests');
    expect(result.actions, isEmpty);
  });
}
