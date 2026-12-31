# game_catalog

The game catalog feature (#42): browse the server's games, search them and
its DataGateways, open one game, and import a game from a DataGateway, with
the expansions the user chooses for it (#43, #713).

The directory is `features/catalog`, but the package is `game_catalog`, to
sit beside `game_collection`.

## Browse

`GameBrowseBloc` pages `GET /api/games`, in the server's order: by title, then
by id. Every page is written to the games cache as it arrives.

A 403 says this user may not read the server's games at all, and the screen
says so rather than showing the cache. The bloc also forgets this user's
catalog on this device, so offline browse and search show only games their
collection reaches (#557). On a later page it takes down the pages already
shown, too. When the first page cannot be fetched for any other reason, the
bloc reads the cache a page at a time in that same order
(`GameRepository.getGamesPage`) and says the list came from this device. A
retry keeps those rows up while it asks the server again, and keeps them if
it fails.

## Search

`GameSearchBloc` reads one page of `GET /api/games/search`. The server waits
for every DataGateway, for up to 15 seconds, so a search can take that long.
There is no "load more": the search has no stable order and no has-more
signal yet (backend#792).

Where the session has a `GameSearchStreamSource`, the screen opens one channel
on the session's socket and the bloc follows it, so this server's results
show as they arrive instead of waiting on the DataGateways (#473). A server
with no socket, or a socket that can't serve the search, searches over REST
as above.

Results come in two sections: what this server holds, then what its
DataGateways found that the first section does not already list. A
DataGateway is named only when the user may read DataGateways; otherwise its
results carry no source name. DataGateways that did not answer are noted under
the results, by name where the user may read them and counted otherwise, so a
missing source does not read as one that found nothing.

The search can be narrowed by content type. The bloc and the data layer take
platform types too; offering them on screen is #474.

The filter sheet, its Filters button and the chips naming the filters in use
come from `game_filters`, the feature package the catalog shares them through
(#715), and so do the labels the catalog's facts are made of. The search
holds its `GameSearchFilter` in its bloc and hands the sheet a
`CollectionFilter` wrapping it.

When the server's search fails, the bloc searches the games cached on this
device instead (`GameRepository.searchGames`). The cache holds no platform
types, so a search narrowed by one finds nothing there.

A 403 is a refusal, not a failure. On a search that asked the DataGateways,
it may be only the DataGateways that are refused (#795), so the bloc asks
once more without them. If that answers, the screen shows this server's
games, with the server's explanation where the DataGateways' results would
be, and the session's later searches leave them out from the start
(`DataGatewaySearchGrant`). A signed-out session leaves them out from its
first. A second 403, or one on a search that left them out, means the user
may not read the server's games at all: the screen says so, as browse does.
That refusal forgets this user's catalog on this device, and offline search
then shows only games their collection reaches (#557).

## Import

A search result opens a quick look over the search, not an import (#713).
A DataGateway result the server doesn't hold opens `SearchHitQuickLook`,
drawn from the hit alone: no route reads one game from a DataGateway. One
the server holds opens `GameQuickLook`, read by its game id, as a result
from this server does.

A DataGateway result's quick look offers Import, or Re-import for a game the
server holds, in a `GameImportPanel`, but only where the session may
`create` on `Game`, read as the quick look opens. Without that, the quick
look is information only. The panel lists the game's expansions at its
DataGateway to tick (`GET /api/games/search/expansions`), but only while the
session may ask the DataGateways: it shares the search's
`DataGatewaySearchGrant`, so a refusal either meets is kept for both.
Otherwise Import takes the game alone. An import is a direct write, so its
button waits for the connection; opening the quick look and reading the
expansions and families are reads, and don't.

Under the same condition the panel reads the games of each family the game is
in (#1047, `GET /api/games/search/families`), as the quick look opens.
`FamilyChecklistSections` lists **Expansions**, open at first, then one
section for each series or universe, folded at first, each heading counting
its games and those ticked. None is ticked to begin with.

- A family's games wait for the expansions read to end. A game that read
  lists is left out of the families, and a tick on it moves to the
  expansions, so it is imported once. The searched game is never listed.
- A game the server holds is marked and can't be ticked, also when the
  searched game is being imported again.
- A family comes 20 games at a time: **Show more** reads the next page.
  Until it has been read to its end, its heading counts "More than" what it
  lists, and its Select all ticks the rows listed.
- Families the server couldn't read are said to be unread, with a Try again,
  rather than shown as none. A refusal is remembered on the grant.

The button counts what is ticked, in folded sections too. With no family game
ticked, Import works as below. With any, the games are imported together, as
[several games](#several-games) are: the searched game with its expansions,
then each family game alone.

Pressed with no family game ticked, the button and the checklists give way to
`GameImportProgress`, in place, over the panel's `GameImportBloc`. The bloc sends
`POST /api/games/import` with the game and its ticked expansions, then follows
the batch, as [below](#following-an-import), until every job in it has ended
(#824). If the game needs a base game the server doesn't
hold, the server adds one to the batch (backend#971), and the progress says
which game needed it. The server sets no deadline, so after 90 seconds, 30
more for each job after the first, counting the time each read takes, or
after 10 minutes in which no job of the batch ended, the progress says the
import is still running. That
isn't a failure: "Check again" follows the same batch and starts nothing.

The import ends when no job is pending or running (#824). A job in a
status this client doesn't know keeps the reads going too, even once the
requested game's own job has failed: the server cancels only the pending
jobs that needed it, and a running one goes on. A read that got no answer
is tried again, while a 403 or an unknown batch ends the import. Once every
job has ended, a requested game that failed or was cancelled fails the
import, with copy for its error code, and so does one that has when the
deadline passes. A DataGateway that stayed busy longer than the server waits
(`GATEWAY_THROTTLED`, #1343) has its own copy, which says to try again later,
and Try again is offered. A requested game that was imported completes it, or
completes it in part where another game in the batch wasn't, and the
progress says how many. A failure or a part completion shows as a banner in
the status's place, which keeps the status's focus; Check again and Try
again stay in place, inert, through the poll or the start they began.

The request is a list of games (#1442). A quick look sends one, with the
expansions ticked, or one for each family game ticked besides, and no locale:
a language is #594.

Each attempt has its own `correlationId`, a UUID v4, the only form the server
accepts. A start whose answer never came, or was a server error, keeps its id,
so trying again sends the same one: if the server had already queued that
start, it answers with that batch, and otherwise it starts it. A start the
server answered drops its id, so trying again after a failure takes a new one.

### Following an import

An import is followed live where the session has a socket (#1131), over its
batch's live topic, `import:<batchId>`, and by polling
`GET /api/games/import/:batchId` every 4 seconds everywhere else: until the
topic has joined, while it is interrupted, once it is lost, and on a server
with no live topics. A server that refuses the topic of a batch it still
serves is no error, and that batch is polled.

`ImportBatchPoller` does both, for one game's import and for several. A frame
of the topic carries ids and a status only, and moves its job forward where
the import shows it. **Only a read ends an import**, since the server adds
jobs to a batch and cancels them without a frame, and doesn't say in one why a
job failed. So the batch is read again:

- whenever the topic joins, as anything may have happened before it did;
- when a frame says a job failed, or names one the batch didn't list, or says
  a game's import has ended;
- when a frame says the batch has ended, with the next redraw. The other reads
  are at least 4 seconds apart, to stay under the server's 20 requests a
  minute. So is this one where another batch's end was read so in the last 15
  seconds, since batches share a route;
- once 30 seconds have passed with no read, in case a frame was lost, and
  before the import is said to be still running;
- as the app comes back to the foreground, since no frame is heard while it is
  suspended.

What frames change is drawn at once and then at most every 2 seconds, however
many come.

### Several games

The search's picks are imported together (#1047), and so are a quick look's
game and the family games ticked with it. The search screen's Select
mode picks any number of results, and its pop-up lists each with its
expansions to tick. Each game's expansions are a read of their own, which the
server allows 20 of a minute, so past ten picks the sections start folded and
a game's are read only when its section is first unfolded. A game never
unfolded imports alone.

Several games are one request and one batch. `GameImportGroup` sends the
start, follows the batch, on one live topic for all its games, and gives each
game a `GameImportBloc` of its own, which reads that game's part of the batch:
its job, the expansions chosen with it, including one another game chose too,
and the base games added for any of those. So each game's import stands, fails
and is tried again as it would alone. Past ten games each game's progress
starts folded, its heading saying where it stands.

One summary under the list says how they all stand, and is the only live
region. It counts a game once a read has confirmed how it ended. Once every
import has ended it offers, for all of them:

- **Try again**, where two or more games may be tried again: one request for
  those, with a new `correlationId`. One game alone is tried again from its
  own section.
- **Check again**, where any was still running as its time ran out.

Try again and Check again also try the live topics again at once, where they
were last heard interrupted.

A start of several games that got no answer may have been queued, so only
those games with that same id are sent again: each game's own Try again goes,
and the summary's sends them all.

The server takes at most 1,000 games in one request, the expansions counted
too. Refused for more, the pop-up or the quick look, for one game with its
expansions as for several, goes back to choosing, with every tick, and says
so.

When the import completes, the panel hands the game's id to the search's
`onOpen`, once, from the quick look's own context. The shell pushes the
game's page over the quick look, which removes itself once the page has
arrived, so back from the page lands on the search. An import completed in
part opens the game only when the user asks. One that completes while a
dialog covers the quick look opens the game once the dialog has closed.
Closing the quick look, or the router dropping it, stops following it and
opens nothing. The games the server holds by then show it in the results at
once. The server finishes an import anyway, and the next search shows the
rest as ones it holds. Following an import after its quick look is
gone is #596.

Nothing is cached here. The detail caches the game it reads, for this user,
as it does any game it opens. The batch's platform games are read but unused:
adding to a collection (#45) starts from the detail, which reads them from
`GET /games/:id` (backend#791).

## Detail

`GameDetailBloc` reads `GET /api/games/:id` and caches the game, then its
platform games: full records the server sends with it (backend#791), which the
detail lists. Adding one to the collection is #45's, through a callback the
shell passes in, which is handed the game and the platform game. The cached
row is what the add's foreign key needs. Offline, the detail shows the cached
game with no platform games.

A 404 or a 403 means this user can't read the game, so the bloc also forgets
it on this device for them (`GameRepository.forgetGame`), and offline browse
and search stop listing it. Then it tells `onGone`, and the shell tells every
catalog list open: the one the game was opened from, and a browse beneath a
search. Each takes the game down, whether that list came from the server or
from this device, and keeps it down while that screen is open. A detail
closed before the server answers tells no one: the answer may come after a
sign-out, and the lists open then may be the next user's.

## Screens

`GameBrowseScreen`, `GameSearchScreen` and `GameDetailScreen` each own their
bloc; the shell passes in the remote, the cache, the callbacks and, to
search, the session's access, and the screens resolve nothing themselves.

The detail screen renders the description as Markdown through `BgeMarkdown`
in `ui` (#472, shared since #540): GitHub's extensions, raw HTML never
rendered, and only `http`, `https` and `mailto` links, opened outside the app
through `url_launcher`. `flutter_markdown_plus` was picked with a probe
against the pinned Flutter, which showed that it has no HTML rendering path
and that every link tap reaches one callback.

Run `melos run generate` once after checkout: the localizations under
`lib/l10n/` are generated and gitignored.
