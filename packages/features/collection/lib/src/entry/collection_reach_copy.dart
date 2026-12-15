import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

/// A collection entry's reach: its name, and the line under it that says who
/// that lets see the entry (#264), or null for [Reach.unknown], which isn't
/// offered.
///
/// A switch, so a new value doesn't compile until it has its copy. The sheets
/// offer the rungs in [Reach.ladder]'s order.
///
/// "Only me" names who else still sees the entry: the households the owner
/// shares their games with, and the server's staff. Moderators read every
/// entry, so "only me" alone would overpromise.
ReachWords? collectionReachCopy(
  GameCollectionLocalizations l10n,
  Reach reach,
) => switch (reach) {
  Reach.private => (
    label: l10n.collectionReachPrivate,
    detail: l10n.collectionReachPrivateDetail,
  ),
  Reach.friends => (
    label: l10n.collectionReachFriends,
    detail: l10n.collectionReachFriendsDetail,
  ),
  Reach.friendsOfFriends => (
    label: l10n.collectionReachFriendsOfFriends,
    detail: l10n.collectionReachFriendsOfFriendsDetail,
  ),
  Reach.extendedNetwork => (
    label: l10n.collectionReachExtendedNetwork,
    detail: l10n.collectionReachExtendedNetworkDetail,
  ),
  Reach.public => (
    label: l10n.collectionReachPublic,
    detail: l10n.collectionReachPublicDetail,
  ),
  Reach.unknown => null,
};

/// The words of the option that leaves a reach this app couldn't read as it
/// is (#264), for `BgeReachOptions.unchanged`.
ReachWords collectionReachUnchangedCopy(GameCollectionLocalizations l10n) => (
  label: l10n.collectionReachUnchanged,
  detail: l10n.collectionReachUnchangedDetail,
);
