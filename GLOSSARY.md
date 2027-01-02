# Board Games Empire — Client

The Flutter client for self-hosted BGE servers. This glossary defines the terms the
domain uses, so the same word means the same thing in code, issues and conversation.

Glossary only. Architecture lives in `docs/ROADMAP.md`. Decisions live on their issues,
or as ADRs in `docs/adr/` when they bind beyond one issue (see `docs/agents/domain.md`).

## Language

### Households

**Household**:
A named group of users who share games with each other. Owned by the user who created
it. Membership is explicit — there is no implicit or inherited household.
_Avoid_: Group, family, house, team

**Household Member**:
The record binding one user to one household, carrying their role and their
**collection sharing** setting. A user is a member or they are not; there is no partial or
pending membership outside an invitation.
_Avoid_: Participant, user (unqualified, in a household context)

**Household Role**:
A member's authority within one household — owner, admin, member or guest. Distinct
from a user's authority on the **server**, which is unrelated and does not confer
household authority.
_Avoid_: Permission, rank, access level

**Owner**:
The single member with ultimate authority over a household. Set at creation and
changed only by explicit transfer.
_Avoid_: Creator, admin

**Membership gate**:
The rule that a household's content is visible only to its members. A caller who
names a household they are not a member of receives the same answer as one naming a
household that does not exist.
_Avoid_: Auth check, permission check, filter

**Game pool**:
The set of games a household's members share with each other. A collection entry is in
it when its owner has **collection sharing** on for that household and has not made it
an **excluded game** there. A collection entry's reach plays no part: a game only its
owner can see is still in it.
_Avoid_: Pool (on its own), household pool, household collection, household library,
household inventory, shared games

**Collection sharing**:
A member's choice to put their games into a household's **game pool**. It is on by
default, and single games can be held back as **excluded games**. It works apart from
reach: a shared game is in the game pool even when its collection entry reaches only the
owner. The field is `collectionSharing`.
_Avoid_: Show all games

**Games pool**:
The games an event's attendees have offered to bring to it, each one copy from the
offering attendee's own **collection**. It belongs to one event, not to a household,
and is unrelated to a household's **game pool**: a game joins it only by being offered,
and leaves when its attendee takes the offer back. Nominations for the event are made
from it. The code calls it the pool and its rows offered games. On the event's screen it is
the Games tab's **Pool** sub-tab, where the Games tab above it says which pool (#945).
_Avoid_: Pool (unqualified, in an event context, except as that sub-tab's label), event
collection, event library

**Lineup**:
The games an event has settled on playing: its own, which hold for every date, and each
date's. Each is one copy from the **games pool**, played as a primary game or a filler.
A game joins it when its nomination passes or is approved, or when a host adds it
directly. On the event's screen it is the Games tab's **Lineup** sub-tab (#519).
_Avoid_: suggested games, scheduled games, confirmed games, event games

**Live date**:
A date of an event that a host has opened, or that its first check-in has opened, and
that has not yet ended. It ends when a host ends it, when it is cancelled, or on its
own: at the later of its scheduled end and a number of hours, which a server setting
decides, after it went live. A host can reopen an ended date that is still confirmed;
after a reopening, the automatic end counts that many hours from the reopening.
_Avoid_: active event, live event (an event has many dates); live, for a date that is
only proposed or confirmed

**Check-in**:
An attendee's recorded arrival at one date of an event, made by the attendee themselves
or by a host. It is a record of its own beside the RSVP, and never changes it. The first
check-in to a date nobody has opened makes it a live date.
_Avoid_: attendance (for the RSVP), RSVP

**Excluded game**:
A single collection entry its owner has withheld from one specific household while
otherwise sharing with it.
_Avoid_: Hidden game, private game

### Collections and games

**Collection**:
The games one user owns, personally. Always belongs to exactly one user — a household
has a **game pool**, never a collection.
_Avoid_: Library, inventory, shelf

**Collection entry**:
One game in a user's collection, on one platform and in one medium, with its copies. Keyed
by platform game and medium, not by game alone: the same title owned physically and
digitally, or on Tabletop and on Steam, is two entries.
_Avoid_: Item, game (unqualified, when the ownership record is meant)

**Copy**:
One physical or digital copy of a game in a collection entry, with its own acquisition,
condition, edition and removal. A game sold and bought again is two copies.
_Avoid_: Item, unit, instance

**Acquisition**:
When, where from and for how much a user got a copy. Its date is known as well as the
user knows it: a year, a month or a day.
_Avoid_: Purchase, for a gift or trade

**Removal**:
Recording that a user no longer owns a copy, with its date and optionally a reason such
as sold or traded. A removal is a copy's: an entry is removed with its last owned copy,
and gets its history back if the user adds the game again.
_Avoid_: Delete, tombstone, resurrection

**Taken back**:
A copy or rating change the user says never happened. It counts as neither owned nor
removed, and can be restored. Not a game taken back from an event's **games pool**: that
offer was made, and is over.
_Avoid_: Deleted, or retracted, in prose. Code names it `retractedAt`.

**Platform type**:
The broad class of platform a game is played on, such as tabletop, console, PC or
mobile. Virtual tabletop covers the sites and apps that stand in for a table, such as
Board Game Arena and Tabletop Simulator.
_Avoid_: tabletop for a virtual tabletop; VTT

**Game type**:
The kind of game something is: a board game, video game, tabletop RPG, trading card game
or traditional card game. A game has one, or none when its DataGateway can't classify it.
A game search leaves out tabletop RPGs and trading card games unless asked for. The game
type says what a game is, and the platform type says where it's played.
_Avoid_: game kind; not to be confused with content type, platform type or category

**Recently added**:
The newest games a caller can see on the server, in the order `GET /games?sort=newest`
returns them, including hand-made and private ones.
_Avoid_: Recently imported, Import activity

**Game image**:
The picture that represents a game: its cover, or box art. The server picks it, as the
backend's glossary says: an attached cover image wins over a platform's own picture,
which wins over the DataGateway's. On native the client keeps each one it draws on the
device, per server, for the users who fetched it (#449). Code names it `GameImage…`.
_Avoid_: default image (say cover)

### Sync

**Tombstone**:
A record marked deleted but retained, because deletion must survive a sync and because
re-adding the same thing restores its history rather than starting over.
_Avoid_: Soft delete (as a noun), archived, trashed

**Local-only**:
A record this device created that the server has not yet acknowledged. It is real to
its creator and invisible to everyone else until it syncs.
_Avoid_: Unsaved, draft, pending

**Dirty**:
A record with local changes the server has not yet accepted.
_Avoid_: Modified, stale, out of date

**Waiting**:
A change saved on this device that the app will still send on its own: a local-only
or dirty record with no stuck change. Offline is the usual case; online, a change
waits only while the server's errors make it back off.
_Avoid_: Pending, syncing, in flight

**Couldn't sync**:
A change the server refused, or whose attempts ran out, so it will not send on its
own. It stays until the user retries or discards it, and wins over waiting.
_Avoid_: Failed, error, conflict

### Reach

**Reach**:
How far past its owner something reaches: only me, friends, friends of friends,
extended network, everyone.
_Avoid_: Visibility, audience

**Extended network**:
A user's accepted friends and everyone up to three friendship steps from them,
unless a block stands between them.
_Avoid_: third degree, network on its own

**Closed profile**:
A profile that isn't open to the person viewing it, by its reach. They see its owner's
username, and nothing under that user. Closed describes the two people: one viewer can
find a profile closed that another reads in full.
_Avoid_: hidden profile, private profile (Only me is one reach)

### Settings

**Setting**:
A choice a user makes that the app or a server keeps and goes by. A _privacy setting_ is
one the server keeps about who can reach the user and what others see of them: whether
others see them typing, whether friends see their collection, who may invite them to a
household or to an event, and who may send them friend requests. Where the
server's operator allows less than the user chose, the operator's limit applies.
_Avoid_: preference

### Analytics

**Analytics Event**:
A "user did X" fact from the closed catalog, carrying only typed values: numbers,
booleans, enum tokens and opaque ids, never free text. Distinct from a log record or a
feedback report.
_Avoid_: Tracking event, telemetry (for this)

**Analytics Catalog**:
The fixed set of analytics events the client can record. An event outside it cannot be
expressed.
_Avoid_: Event list, schema

### Servers

**Server**:
One self-hosted BGE instance a user has connected to. Each carries its own identity,
users, households and games; nothing is shared between servers, including a user's
account.
_Avoid_: Instance, host, backend, tenant

**Active server**:
The one server the user is currently working in. Other connected servers remain
connected but inactive.
_Avoid_: Current server, selected server

**Server link**:
A `bge://server/…` link into one server's resources. It names that server, so opening
it can mean looking the server up and switching to it first. The web client's "Open in
app" makes one, for the event or game a shared link opened. Share makes one too for a
server that has no web client, and says so.
_Avoid_: Deep link, when the kind matters

**Shared link**:
The `https` address that Share produces, which opens the server's web client at one
event or game. It carries no tab, date or title, and anyone who has it still needs to
sign in and to be allowed to see the page.
_Avoid_: Deep link, invite link

**App link**:
A link to a page of the app itself, such as `bge://settings`. It names no server, so it
opens with no lookup or switch, and only at a location the app declares. A web cold
load is one too. Not Android's App Links, which are verified `https` links, nor the
`app_links` package that receives both kinds.
_Avoid_: Settings link, server-less link

**Process role**:
The part of a server a single process runs: api, worker, gateway worker or coordinator.
_Avoid_: role on its own, deployment role, service

**Server log**:
What the server's processes write about what they are doing, as opposed to the audit
log. One entry in it is a record.
_Avoid_: audit log for this; log on its own where both could be meant

### API keys

**API key**:
A credential a user creates so that a program can act as them. It can do only what
both its owner and its key scopes allow, and it stops working while its owner is
banned.
_Avoid_: token, delegation

**Key scope**:
The permissions one API key is limited to. A key with no scopes can do nothing that
needs a permission.
_Avoid_: key permission

**Risk level**:
How dangerous a permission is to hand over: low, medium, high or critical. It decides
how prominently the permission is shown when consent is asked, and whether consent
must be given again when the level rises.
_Avoid_: severity, sensitivity

### Upstreams

**Upstream**:
The external service a DataGateway draws its data from, such as BoardGameGeek or IGDB.
_Avoid_: source, provider

**Upstream account**:
An account on an upstream that a user links, such as their BoardGameGeek username, used
to sync their collection. The link is the user's claim that the account is theirs; it is
verified only once the upstream vouches for it, as Steam sign-in does, and a
BoardGameGeek link stays unverified. Its external ID is the account's id at the upstream
(a SteamID; for BoardGameGeek, the username), not an External ID in the catalog sense,
which names an item at a DataGateway. The page that lists them is titled "Linked
accounts".
_Avoid_: gateway connection, gateway account, external profile, linked account (a
sign-in method)

### Plugins

**Plugin**:
A package of code installed on a server to add one kind of functionality. It acts with
the authority consented to it, never by borrowing the authority of whoever triggered it.
_Avoid_: extension, integration; driver (a plugin may provide one)

**Plugin artifact**:
The packaged, checksummed file one version of a plugin is distributed as. A server admin
installs from one by link or by upload.
_Avoid_: package, bundle

**Consent unit**:
The one server, household or user that gives or refuses consent to a plugin's
permissions, and on whose behalf the plugin is acting at a given moment. A plugin's
authority is always that of the unit it is acting for. A household's owners and admins
answer for it.
_Avoid_: unit on its own (in anything users read), operating unit, principal, scope

**Consent act**:
One recorded answer a server admin, household or user gives about a plugin: installing it
or approving an update, switching it on, changing one optional permission, or reviewing
what an update or a risk change left outstanding. The server records which version of the
plugin was shown and what it showed, and refuses an act whose permissions have changed
since. The client then reads them again and asks again.
_Avoid_: consent event, decision batch

**Review** (of a plugin's permissions):
The consent act that answers what an update or a risk change left outstanding at one
consent unit: a required permission never asked about, or a permission allowed before its
risk rose. The plugin runs on what it was allowed until then, with no time limit. A
household or a user who declines a required permission switches the plugin off.
_Avoid_: approval; review on its own where it could mean a server admin's look at a
plugin artifact before installing it

**Plugin settings**:
What a plugin manifest declares to be filled in for the server, a household or a user.
Each of the three has its own schema, its own plugin secrets and its own settings
document, and a plugin may declare none for any of them. A server admin, the household or
the user fills in their own.
_Avoid_: config section, settings block, configuration

**Plugin secret**:
A credential a plugin's settings need, such as an API key or a webhook link, declared in
the plugin manifest for the server, a household or a user. It is stored encrypted, apart
from the settings document, and never shown again: the server says only whether it is set
and since when. It is deleted when the plugin is uninstalled.
_Avoid_: password, token on its own, credential setting

**Advisory check**:
A look at npm's list of known security problems for the dependencies in a plugin
artifact's lockfile, made when the artifact is posted or when a server admin runs it
again. It leaves out development dependencies. Installing the plugin or staging it as an
update needs each package with a High or Critical problem retyped, or, when the check
could not run, a confirmation to go on without it.
_Avoid_: npm audit, audit (that is the audit log), vulnerability scan

**Forbidden import**:
Code in a plugin that reaches for the server's internals or for raw network or database
access, found by a scan at install. A hit blocks the install unless whoever installs it
accepts that exact import on the record, since the scan is a check for honest authors,
not a sandbox.
_Avoid_: sandbox, security scan

**Server switch**:
The on/off control for a plugin across the whole server. Nothing runs for anyone while
it is off, and each unit's own switch sits beneath it.
_Avoid_: kill switch, server-level switch; enabled on its own

**Execution mode**:
How a plugin's code is run: inside the server's own process, or in a separate process, a
child of the server's. The server decides it: a server admin's choice first, then a
separate process where the plugin's category can run there, else inside the server. The
plugin manifest's execution mode is only the author's request.
_Avoid_: isolation tier, tier; isolation (a separate process is not a security
boundary); worker, for the separate process

**Not running**:
A switched-on plugin that the process loading its category does not run, for a reason a
restart alone does not fix, such as a Node.js too old for a separate process. The server
says why for each process role.
_Avoid_: not loaded, for this state (a plugin not loaded is one a restart will load)

**Restart required**:
A change the server has recorded but will act on only after its next restart, such as a
new active version, a plugin switched on while not loaded, a write of settings or plugin
secrets to a switched-on plugin that is not loaded, a change of the execution mode a
plugin runs in, or an uninstall. The server names the process role to restart.
_Avoid_: pending restart, hot reload

**Staged update**:
A plugin's new version, checked and waiting for a server admin to approve it before it
runs.
_Avoid_: pending update (pending means a consent awaiting an answer)

**Pre-consent**:
Consent a household or a user gives ahead of a staged update, which takes effect when the
update does. It can only accept, and only permissions the current version doesn't already
ask of them. It is deleted if the update is rejected.
_Avoid_: dormant grant, early approval

### Notifications

**Notification**:
A message inside the app to one user about something that concerns them, such as an
invite, an RSVP, a nomination's outcome or a finished import, which they mark as read.
It stays on the Notifications page once read, so the user can go back to it. A kind the
client doesn't know yet still shows there, in the server's words and opening what the
server says it's about where the client can, or as a plain row when the server sends
neither. Email and push delivery are planned.
_Avoid_: alert, notice; notification for a webhook delivery; inbox (that is the invite
inbox at `/invites`)

### Event chat

**Event chat**:
An event's one conversation, held among its attendees. On screen it is "the chat",
and the page listing the chats a user takes part in is "Messages".
_Avoid_: event messages, group chat

**Chat message**:
One message in an event chat. When it is deleted, a placeholder stays in its place and
its text is erased.

**Mention**:
A chat message's naming of a user by `<@id>`, kept only for a user who can read the
chat.
_Avoid_: tag (that is the occurrence tag)

**Reaction**:
One emoji a user puts on a chat message. Deleting the message erases its reactions.

**Occurrence tag**:
The date a chat message was sent from, set automatically. It never controls who can read
the message. On screen it is "For" and the date.

**Host mute**:
A host, co-host or event moderator stopping one attendee from posting in an event chat,
until a time or until a host lifts it. On screen it is "mute", and those under one are
"Muted people".
_Avoid_: mute on its own

**Read position**:
How far one attendee has read in an event chat, as the number of the last message that
counts as read for them. It starts at the latest message when they join or are added
back. It is private: only that attendee is ever shown it. It never moves back.
_Avoid_: read receipt (that would show others who has read a message, and event chat has
none), last seen

**Unread count**:
How many messages in an event chat are past an attendee's read position, deleted ones
and their own left out.

### Live topics

**Live topic**:
What the client subscribes to on the live namespace to receive changes as they happen,
such as an event chat's new messages. It is not a domain event: it carries changes out
to clients, where a domain event is announced within the server.
_Avoid_: topic on its own (on the server that is an inbound stream entry); domain event;
gateway (it also names WebSocket endpoints and DataGateways)

**Live namespace**:
The single WebSocket namespace, `live`, through which the client subscribes to every
live topic, over the session's one socket. Game search keeps a namespace of its own.
_Avoid_: gateway on its own (it also names WebSocket endpoints and DataGateways)

**Follow (a live topic)**:
A feature's hold on a live topic through `LiveTopics`, until it cancels. Several
follows of one live topic share one subscribe, and the unsubscribe goes out when the
last of them ends.
_Avoid_: subscribe, for a feature's hold (a subscribe is the frame the client sends on
the live namespace)

**Signal**:
A short-lived notice one user sends to the others following a live topic, such as that
they are typing. It is relayed and never written to the database.
_Avoid_: domain event, notification

### Home

**Home section**:
One part of the home page, such as upcoming events or the newest games shelf, named by
an id that says where it comes from: `core.<name>` for the app's own, and
`plugin.<pluginId>.<key>` for a plugin's. The user can hide one, or move it up or down.
A section the app can't draw, because this version doesn't know it, its plugin is off
or the user may not read it, stays in their layout and isn't drawn. A section that is a
shelf of games has settings, starting with how many games it shows. The id says what a
section shows for all but an **Added shelf**, whose settings say it.
_Avoid_: widget, card, tile; section on its own where it could be the backend's
**Section**, which is one vocabulary a DataGateway lists

**Added shelf**:
A home section the user made: a shelf of games from a source they chose, such as random
games from the server or the ones they rate highest. Its id is `core.shelf_<random>`,
made once as it is added, and says nothing of what the shelf shows. Its settings do: the
source, how many games, a title, and what it is narrowed to. The user can remove one,
which they can't a section of the app's own, and can add up to 10.
_Avoid_: custom shelf, user shelf; shelf for a collection (see **Collection**)

**Home layout**:
A user's chosen order of home sections, each shown or hidden, and with its settings
where it has any. Kept per user on the device for now. A user with no layout follows the
default, and "Use the default" deletes theirs rather than copying the default into it.
Syncing it through the server, and an admin's default, come with backend#1830, which
will add the server's entries for both terms.
_Avoid_: dashboard, home config; layout on its own where it could be a list's layout
(#710)
