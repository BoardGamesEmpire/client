import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:friends/l10n/friends_localizations.dart';
import 'package:friends/src/data/friend_action_result.dart';
import 'package:friends/src/data/friend_relation.dart';
import 'package:friends/src/data/friendship_store.dart';
import 'package:friends/src/find_people/find_people_cubit.dart';
import 'package:friends/src/find_people/find_people_state.dart';
import 'package:friends/src/widgets/friend_outcome_banner.dart';
import 'package:friends/src/widgets/friend_standing.dart';
import 'package:friends/src/widgets/friends_read_banner.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The section of another person's profile that says where the user stands
/// with them and offers the action that leads on (#540): Add friend, Withdraw
/// the request sent, or Accept theirs. Where they are already friends, or the
/// person is not taking requests, it says so and offers nothing.
///
/// The status and the actions are Find people's (`friendStanding`), read from
/// the session's [FriendshipStore] and done through the same cubit. Until the
/// friendships have loaded nothing is known of the relation: Add friend shows
/// disabled, saying why, and a read that failed says so, with a retry.
///
/// Online-only: every action is a direct write, so each waits for a
/// connection (#49), and the section says so once while offline. How the
/// latest went is told in a banner under the actions, where the user pressed,
/// and its Dismiss takes focus from the action as Find people's does.
///
/// There is no action on the user's own profile, so the section draws
/// nothing for the user's own id.
///
/// [onBefriended] is called as the two become friends while the section is on
/// screen, by the user's Accept or by theirs that a read finds (#1507). Being
/// friends already as the friendships first load is not becoming so:
/// [onFoundFriends] is called for that. It can't tell friends of old from a
/// request accepted since the page opened, while that load was out.
class ProfileFriendSection extends StatelessWidget {
  const ProfileFriendSection({
    required this.store,
    required this.person,
    this.onBefriended,
    this.onFoundFriends,
    super.key,
  });

  /// Key on the retry of a failed read of the friendships.
  static const Key retryKey = Key('profile_friend.retry');

  /// Key on the banner that says the friendships couldn't be read.
  static const Key friendsErrorKey = Key('profile_friend.friends_error');

  /// Key on the banner that says how the latest action went.
  static const Key outcomeKey = Key('profile_friend.outcome');

  /// Key on the action for [verb].
  static Key actionKey(FriendVerb verb) => Key('profile_friend.${verb.name}');

  final FriendshipStore store;

  /// The person whose profile this is.
  final UserSummary person;

  /// Called when the two become friends.
  final VoidCallback? onBefriended;

  /// Called when the friendships first load, with the section on screen, and
  /// say the two are friends.
  final VoidCallback? onFoundFriends;

  @override
  Widget build(BuildContext context) {
    if (person.id == store.userId) return const SizedBox.shrink();
    return BlocProvider<FindPeopleCubit>(
      // Another session's store, or another person, is another section.
      key: ValueKey<(FriendshipStore, String)>((store, person.id)),
      create: (_) => FindPeopleCubit(store: store),
      child: _Section(
        person: person,
        onBefriended: onBefriended,
        onFoundFriends: onFoundFriends,
      ),
    );
  }
}

class _Section extends StatefulWidget {
  const _Section({
    required this.person,
    required this.onBefriended,
    required this.onFoundFriends,
  });

  final UserSummary person;
  final VoidCallback? onBefriended;
  final VoidCallback? onFoundFriends;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> with BgeOutcomeFocus {
  @override
  String get focusLabel => 'ProfileFriendSection';

  /// A read the user asked for, from the banner, is out.
  bool _retrying = false;

  void _retry(FindPeopleCubit cubit) {
    if (_retrying) return;
    setState(() => _retrying = true);
    unawaited(
      cubit.retry().whenComplete(() {
        if (mounted) setState(() => _retrying = false);
      }),
    );
  }

  void _dismissOutcome(FindPeopleCubit cubit) {
    handDismissFocusOn(shows: () => cubit.state.outcome != null);
    cubit.outcomeDismissed();
  }

  bool _friends(FindPeopleState state) =>
      state.relationTo(widget.person.id) == FriendRelation.friends;

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      // From a list that has loaded and said otherwise.
      BlocListener<FindPeopleCubit, FindPeopleState>(
        listenWhen: (previous, current) =>
            previous.ready && !_friends(previous) && _friends(current),
        listener: (_, _) => widget.onBefriended?.call(),
      ),
      // One that arrives saying so doesn't tell since when.
      BlocListener<FindPeopleCubit, FindPeopleState>(
        listenWhen: (previous, current) => !previous.ready && _friends(current),
        listener: (_, _) => widget.onFoundFriends?.call(),
      ),
    ],
    child: BlocConsumer<FindPeopleCubit, FindPeopleState>(
      // Each action that answers brings a new outcome, whatever it says.
      listenWhen: (previous, current) =>
          current.outcome != null &&
          !identical(current.outcome, previous.outcome),
      listener: (_, _) => handRowFocusOn<_Standing>(),
      builder: _section,
    ),
  );

  Widget _section(BuildContext context, FindPeopleState friendships) {
    final l10n = FriendsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final cubit = context.read<FindPeopleCubit>();
    final person = _nameable(widget.person, l10n.friendsUnnamedPerson);
    final ready = friendships.ready;
    final busy = friendships.busy.contains(person.id);

    final (:status, :actions) = friendStanding(
      context,
      relation: ready ? friendships.relationTo(person.id) : null,
      person: person,
      ready: ready,
      busy: busy,
      actionKey: ProfileFriendSection.actionKey,
      onAct: (verb) => unawaited(cubit.act(verb, person)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Focus(
          focusNode: headingFocus,
          child: BgeHeading(
            l10n.friendsProfileHeading,
            headingLevel: 2,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const BgeGap.sm(),
        FriendsReadBanner(
          bannerKey: ProfileFriendSection.friendsErrorKey,
          retryKey: ProfileFriendSection.retryKey,
          // Once the friendships have loaded, a read that fails leaves the
          // relation as it was, which may no longer be how things stand.
          message: ready
              ? l10n.friendsFindPeopleStale
              : l10n.friendsFindPeopleFriendsFailed,
          shows:
              friendships.friendsLoadFailed ||
              friendships.staleAfterFailure ||
              (_retrying && friendships.snapshot.failed),
          retrying: _retrying,
          onRetry: () => _retry(cubit),
          heading: headingFocus,
        ),
        _Standing(status: status, actions: actions),
        if (friendships.outcome case final outcome?)
          // A new banner for each answer, so one that says what the last
          // said is still heard: a live region speaks as it appears.
          KeyedSubtree(
            key: ObjectKey(outcome),
            child: Padding(
              padding: EdgeInsets.only(top: tokens.spaceSm),
              child: FriendOutcomeBanner(
                bannerKey: ProfileFriendSection.outcomeKey,
                verb: outcome.verb,
                person: outcome.person,
                result: outcome.result,
                me: friendships.me,
                dismissFocus: dismissFocus,
                onDismiss: () => _dismissOutcome(cubit),
              ),
            ),
          ),
      ],
    );
  }
}

/// [person] as something the actions and the outcome can name: a person the
/// page knows no name for, as a link opened it, is called [fallback] rather
/// than leaving "Add  as a friend" and "Friend request sent to ." behind.
UserSummary _nameable(UserSummary person, String fallback) {
  if (person.label.trim().isNotEmpty) return person;
  final username = person.username.trim();
  return UserSummary(
    id: person.id,
    username: username.isEmpty ? fallback : username,
  );
}

/// The status line and the actions, which focus is handed on from when an
/// answer lands.
class _Standing extends StatelessWidget {
  const _Standing({required this.status, required this.actions});

  final String? status;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final status = this.status;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: tokens.spaceSm,
      children: [
        if (status != null)
          Text(status, style: Theme.of(context).textTheme.bodyMedium),
        if (actions.isNotEmpty)
          Wrap(
            spacing: tokens.spaceSm,
            runSpacing: tokens.spaceSm,
            children: actions,
          ),
        // Only offline: online it would still take the Column's gap.
        if (actions.isNotEmpty && BgeConnectivityScope.offlineOf(context))
          const BgeOnlineOnlyNote(),
      ],
    );
  }
}
