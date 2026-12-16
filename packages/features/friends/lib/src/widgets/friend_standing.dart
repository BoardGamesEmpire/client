import 'package:flutter/material.dart';
import 'package:friends/l10n/friends_localizations.dart';
import 'package:friends/src/data/friend_action_result.dart';
import 'package:friends/src/data/friend_relation.dart';
import 'package:friends/src/widgets/friend_action_button.dart';
import 'package:models/domain.dart';

/// The status line and the actions for where the user stands with [person],
/// as Find people shows them, and as a person's profile does (#540).
///
/// [relation] is null while the friendships haven't loaded: nobody's relation
/// is known, so the status says nothing and Add friend is offered, disabled,
/// saying why. [ready] is whether they have loaded, which the actions need
/// too. While an action is out ([busy]) it stays enabled and ignores
/// presses, keeping its focus (STYLE_GUIDE §5, #607).
///
/// Each action is keyed by what it does ([actionKey]), so one that takes
/// another's place, as Withdraw takes Add friend's once a request lands,
/// doesn't inherit its focus (#741). [onAct] does the verb.
({String? status, List<Widget> actions}) friendStanding(
  BuildContext context, {
  required FriendRelation? relation,
  required UserSummary person,
  required bool ready,
  required bool busy,
  required Key Function(FriendVerb verb) actionKey,
  required void Function(FriendVerb verb) onAct,
}) {
  final l10n = FriendsLocalizations.of(context);
  final name = person.label;

  Widget action(
    FriendVerb verb, {
    required String label,
    required String semanticsLabel,
    bool filled = false,
  }) => FriendActionButton(
    verb: verb,
    buttonKey: actionKey(verb),
    label: label,
    semanticsLabel: semanticsLabel,
    filled: filled,
    waiting: busy,
    enabled: ready,
    reason: ready ? null : l10n.friendsFindPeopleNotReady,
    onPressed: () => onAct(verb),
  );

  final (status, actions) = switch (relation) {
    null || FriendRelation.none => (
      null,
      [
        action(
          FriendVerb.send,
          label: l10n.friendsFindPeopleAdd,
          semanticsLabel: l10n.friendsFindPeopleAddFor(name),
          filled: true,
        ),
      ],
    ),
    FriendRelation.requestSent => (
      l10n.friendsFindPeopleRequestSent,
      [
        // At once, as on the Friends screen: the request can be sent
        // again.
        action(
          FriendVerb.withdraw,
          label: l10n.friendsWithdraw,
          semanticsLabel: l10n.friendsWithdrawFor(name),
        ),
      ],
    ),
    FriendRelation.requestReceived => (
      l10n.friendsFindPeopleRequestReceived,
      [
        action(
          FriendVerb.accept,
          label: l10n.friendsAccept,
          semanticsLabel: l10n.friendsAcceptFor(name),
          filled: true,
        ),
      ],
    ),
    FriendRelation.friends => (l10n.friendsFindPeopleFriends, <Widget>[]),
    FriendRelation.unavailable => (
      l10n.friendsFindPeopleUnavailable,
      <Widget>[],
    ),
  };
  return (status: status, actions: actions);
}
