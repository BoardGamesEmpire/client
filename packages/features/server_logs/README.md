# server_logs

The server logs page of the admin dashboard (#1527): what the server's
processes log, as it happens, by level and process role. It is not the audit
log.

## Nothing is kept

The page follows one live topic for each level chosen, and holds what arrives
in memory while it is open. Only what the server logs in that time shows:
there is no history to load, and nothing is stored on the device. Every visit
starts at Info and up.

A server's logs can hold user ids and request paths. No message and no field
of a record goes to the app's own logs, a crash report or a `toString`.

## Who sees it

The server lets a caller follow its logs who may `manage` every `ServerLog`,
and refuses anyone else as though there were no such live topic. The dashboard
shows the section on the same rule. The page itself asks no one: it shows the
server's answer.

## How it is put together

- `wire/` reads a frame. It takes what it can of an odd one.
- `record/` lays a record out for reading, and writes it as text to copy.
- `feed/` holds the list: its order, its limits, and what waits while the
  list is held still. It has no clock and follows nothing.
- `bloc/` follows the chosen levels, shows what comes four times a second, and
  says how the connection and the caller's access stand.
- `widgets/` draws a record, closed and open, and the lines that say some are
  missing. Only a record's level has a colour.
- `screens/` is the page. It tells the bloc while someone is reading in the
  list, so that new records wait instead of pushing the rest down.
