import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/detail/event_nominations.dart';
import 'package:events/src/screens/event_detail_screen.dart';
import 'package:events/src/widgets/nomination_row_controls.dart';
import 'package:events/src/widgets/nomination_vote_control.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Which of a nomination's vote groups a vote is in (#1283), in the order
/// the quick look shows them: the votes that count, by how they voted, then
/// those that don't count, whatever their vote.
enum VoteGroupKind { forGame, interested, against, unknown, notCounting }

/// One group of a nomination's votes: the votes whose voters it names, and
/// how many more it holds than it names.
typedef VoteGroup = ({
  VoteGroupKind kind,
  List<EventNominationVote> shown,
  int hidden,
});

/// The most names a group shows: a fourth takes the place of "and 1 more".
const _namesShown = 4;

/// [nomination]'s votes grouped (#1283). A vote that counts goes in the
/// group of its vote, For, Interested, Against or Unknown; one that doesn't
/// count goes in the last group, whatever its vote, so the For, Interested and
/// Against counts match the tally. A group with no vote is left out.
///
/// Unknown is a vote of a type this client can't read. The server says
/// whether a vote counts by its voter, not by its type, so one it counts is
/// not among those that don't, though the tally has no number for it
/// ([tallyOf]).
///
/// Each group names up to four voters. A group of five or more names three
/// and says how many more, so "and 1 more" is never said. The viewer, by
/// [viewerId], comes first in their group; the rest keep the order the
/// server lists the votes in.
List<VoteGroup> voteGroupsOf(EventNomination nomination, {String? viewerId}) {
  final byKind = <VoteGroupKind, List<EventNominationVote>>{};
  for (final vote in nomination.votes) {
    final kind = !vote.eligible
        ? VoteGroupKind.notCounting
        : switch (vote.voteType) {
            VoteType.forGame => VoteGroupKind.forGame,
            VoteType.interested => VoteGroupKind.interested,
            VoteType.against => VoteGroupKind.against,
            VoteType.unknown => VoteGroupKind.unknown,
          };
    (byKind[kind] ??= []).add(vote);
  }
  return [
    for (final kind in VoteGroupKind.values)
      if (byKind[kind] case final votes?) _capped(kind, votes, viewerId),
  ];
}

VoteGroup _capped(
  VoteGroupKind kind,
  List<EventNominationVote> votes,
  String? viewerId,
) {
  final ordered = [
    ...votes.where((vote) => vote.attendeeId == viewerId),
    ...votes.where((vote) => vote.attendeeId != viewerId),
  ];
  if (ordered.length <= _namesShown) {
    return (kind: kind, shown: ordered, hidden: 0);
  }
  return (
    kind: kind,
    shown: ordered.take(_namesShown - 1).toList(),
    hidden: ordered.length - (_namesShown - 1),
  );
}

/// Whether the quick look offers View all, the full list of who voted: a
/// group names fewer voters than it holds, or a vote carries a note, which
/// only the full list shows (#1283).
bool offersViewAll(EventNomination nomination, List<VoteGroup> groups) =>
    groups.any((group) => group.hidden > 0) ||
    nomination.votes.any((vote) => vote.comment?.isNotEmpty ?? false);

/// Who voted on [nomination], in its quick look (#1283): a group per vote,
/// as [voteGroupsOf] makes them, each with its count and the voters it
/// names, and each read as one item: its vote, how many, and the names.
/// Under them, View all ([WhoVotedButton]) where [offersViewAll] says the
/// full list has more to show, held by [viewAllArea] where given, and
/// telling [onViewAllClosed] where the list closes with View all gone.
///
/// The viewer, by [viewerId], is "You"; anyone else is named from [names],
/// the roster's names by row id, else as "this person". Where [rosterShown]
/// is false, as when the server withholds the roster from this viewer, it
/// says who voted isn't shown, with a line saying some votes don't count
/// where any doesn't, and offers no View all. With no votes, one line says
/// so.
class NominationVoteGroups extends StatelessWidget {
  const NominationVoteGroups({
    required this.nomination,
    required this.names,
    required this.rosterShown,
    required this.viewerId,
    this.viewAllArea,
    this.onViewAllClosed,
    super.key,
  });

  final EventNomination nomination;
  final Map<String, String?> names;
  final bool rosterShown;
  final String? viewerId;

  /// Holds View all, so what holds this can tell whether it has focus as
  /// it goes.
  final FocusNode? viewAllArea;

  /// Told once the list View all opened has closed with View all gone
  /// meanwhile ([WhoVotedButton.onClosed]).
  final VoidCallback? onViewAllClosed;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final votes = nomination.votes;

    if (votes.isEmpty) {
      return Text(l10n.eventsVotesNone, style: quiet);
    }
    if (!rosterShown) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: tokens.spaceSm,
        children: [
          // The tally counts fewer votes than were cast.
          if (votes.any((vote) => !vote.eligible))
            Text(l10n.eventsVotersNotCountingCountsOnly, style: quiet),
          Text(l10n.eventsVotersHidden, style: theme.textTheme.bodyMedium),
        ],
      );
    }

    final groups = voteGroupsOf(nomination, viewerId: viewerId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceMd,
      children: [
        for (final group in groups)
          _Group(
            key: EventDetailScreen.quickLookVoteGroupKey(group.kind),
            group: group,
            nameOf: (attendeeId, {required first}) =>
                _nameOf(l10n, attendeeId, first: first),
          ),
        if (offersViewAll(nomination, groups))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Focus(
              focusNode: viewAllArea,
              includeSemantics: false,
              child: WhoVotedButton(
                buttonKey: EventDetailScreen.quickLookVotersKey,
                nomination: nomination,
                names: names,
                viewerId: viewerId,
                onClosed: onViewAllClosed,
              ),
            ),
          ),
      ],
    );
  }

  /// The voter on the roster row [attendeeId]: "You" for the viewer, else
  /// their name on the roster, else "This person" where it starts the line
  /// ([first]) and "this person" after another name.
  String _nameOf(
    EventsLocalizations l10n,
    String attendeeId, {
    required bool first,
  }) => viewerId != null && attendeeId == viewerId
      ? l10n.eventsVoterYou
      : names[attendeeId] ??
            (first
                ? l10n.eventsAttendeeSomeoneStart
                : l10n.eventsAttendeeSomeone);
}

/// One group: its vote and count, then the names it shows, read as one
/// node. The group of votes that don't count names each vote, and says
/// why they don't count.
class _Group extends StatelessWidget {
  const _Group({required this.group, required this.nameOf, super.key});

  final VoteGroup group;

  /// A voter's name, where `first` says it starts the line.
  final String Function(String attendeeId, {required bool first}) nameOf;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final count = group.shown.length + group.hidden;
    final counting = group.kind != VoteGroupKind.notCounting;
    final names = [
      for (final (index, vote) in group.shown.indexed)
        if (counting)
          nameOf(vote.attendeeId, first: index == 0)
        else
          l10n.eventsVoteNameWithVote(
            nameOf(vote.attendeeId, first: index == 0),
            voteTypeLabel(l10n, vote.voteType),
          ),
    ];
    final namesLine = _namesLine(l10n, names, group.hidden);
    final vote = switch (group.kind) {
      VoteGroupKind.forGame => l10n.eventsVoteFor,
      VoteGroupKind.interested => l10n.eventsVoteInterested,
      VoteGroupKind.against => l10n.eventsVoteAgainst,
      VoteGroupKind.unknown => l10n.eventsVoteUnknown,
      VoteGroupKind.notCounting => null,
    };

    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            vote == null
                ? l10n.eventsVoteGroupNotCounting(count)
                : l10n.eventsVoteGroupHeading(vote, count),
            // The heading, the count and the names, said once, in words.
            semanticsLabel: vote == null
                ? l10n.eventsVoteGroupNotCountingSpoken(count, namesLine)
                : l10n.eventsVoteGroupSpoken(count, vote, namesLine),
            style: theme.textTheme.titleSmall,
          ),
          ExcludeSemantics(
            child: Text(namesLine, style: theme.textTheme.bodyMedium),
          ),
          if (!counting)
            Text(l10n.eventsVoteGroupNotCountingReason, style: quiet),
        ],
      ),
    );
  }

  /// [names] as one line, with how many more there are, [hidden].
  static String _namesLine(
    EventsLocalizations l10n,
    List<String> names,
    int hidden,
  ) => switch ((names, hidden)) {
    ([final a, final b, final c], > 0) => l10n.eventsVoteNamesMore(
      a,
      b,
      c,
      hidden,
    ),
    ([final a], _) => a,
    ([final a, final b], _) => l10n.eventsVoteNames2(a, b),
    ([final a, final b, final c], _) => l10n.eventsVoteNames3(a, b, c),
    ([final a, final b, final c, final d], _) => l10n.eventsVoteNames4(
      a,
      b,
      c,
      d,
    ),
    _ => names.join(', '),
  };
}
