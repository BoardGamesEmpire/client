## 0.0.1

* Initial release (#511): the helpers the household's invite list, the invite
  inbox and the sent invites shared inside `household`, moved to a package of
  their own so event invites can use them too. `InvitePages` pages a list of
  any invite type, `inviteExpiryLine` and `inviteSettledLabel` word a row's
  expiry or settled status, `InviteFilterMenu` picks a list's filter,
  `InviteOutcomeFocus` places focus as an action's outcome lands, and
  `InviteBusyIndicator` (`HouseholdInviteBusyIndicator` before) marks a row
  while its action runs. No behavior changes.
* The invite inbox moves here from `household` (#511), and lists invites to
  events beside invites to households (#1118). `InviteInboxScreen` reads and
  answers them through `PartyInviteRemoteDataSource`; an accept reports the
  household joined or the event attended through `onAccepted`, and offers
  Open household or Open event. An invite of a kind this app doesn't know
  shows, and offers only Decline. `inviteRoleLabel` names a role with its
  kind, and `inviteAnswerMessage` words a refused answer by its kind.
* `inviteExpiryLine` takes an invite's status and expiry rather than a
  `HouseholdInvite`, so a `PartyInvite` row words it too.
* The sent invites move here from `household` (#511), and list invites to
  events beside invites to households in one flat list. `SentInvitesScreen`
  reads them and withdraws one through `PartyInviteRemoteDataSource`; each
  row names its household or its event, and its role in that kind's words.
  `canWithdrawSentInvite` offers Withdraw on any outstanding invite, whatever
  its kind, and `inviteWithdrawMessage` words a refused withdraw. The
  "Awaiting approval" badge moves with it, as `InviteAwaitingBadge`
  (`HouseholdInviteAwaitingBadge` before).
* `InviteFilterMenu` is removed (#837). The lists' filters use
  `BgeChoiceMenu` from `ui`, which every choice menu in the app now shares,
  with `fillsWidth: true` for the button as wide as the pane. Opening it from
  the keyboard puts focus on the chosen filter, as it did here.
* `InviteOutcomeFocus` is removed (#1170). It is `BgeOutcomeFocus` in `ui`
  now, unchanged, so the friends screens use the same one.
