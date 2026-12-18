# web_storage

The web half of the Board Games Empire data layer: a drift/wasm
`QueryExecutor` and the install path that registers a `ServerDatabase` over
it (#288, designed in #63).

This package supplies an **executor and nothing more**. The databases and all
seven repositories are shared, platform-neutral code in `drift_storage`
(`drift_storage.dart`, split out by #287); native pairs them with the
encrypted SQLCipher executor in `drift_storage_native.dart`, and web pairs
them with `WebWasmExecutorFactory` here. There is no second implementation of
any query.

## Responsibilities

- **`WebWasmExecutorFactory`** — opens a drift/wasm database via
  `WasmDatabase.open`, letting drift pick the best storage implementation the
  browser offers (OPFS, then IndexedDB, then in-memory) and reporting which
  one it got. It moves an existing IndexedDB database to OPFS only when asked
  to, and `opfsMove` says when that would happen, and whether it can wait for
  a later load (#1111).
- **`WebStoragePersistence`** — classifies that choice as `durable`,
  `unsafe` or `ephemeral`, so a degraded browser is a fact the app can act on
  rather than a silent loss of persistence.
- **`WebDatabaseExclusivity`** — the hold a tab takes on its database
  through a Web Lock: exclusive on `unsafeIndexedDb`, so two tabs don't write
  separate copies of it (#686), and shared on `sharedIndexedDb`, so that a tab
  that would move the database to OPFS can tell another tab has it open
  (#1111). The hold is only as good as the lock: a browser context without Web
  Locks, or one whose lock request fails, opens without a hold, and two of its
  tabs can still write separate copies of `unsafeIndexedDb`; it also never
  moves a database to OPFS.
- **`WebDatabaseOpener`** — opens the database and takes the hold its storage
  needs. A tab that would move the database from IndexedDB to OPFS takes the
  exclusive hold first, and gives it back after the open: the move deletes the
  IndexedDB copy, which another tab still on it would lose its writes to
  (#1111). When another tab has the database, the move waits for a later load
  and the two share it on `sharedIndexedDb`; with no shared worker to host
  that, the second tab is told the database is in use. Under that hold it also
  clears what a failed or interrupted move leaves in OPFS, a zero-byte
  `database` that drift would open as the database, with the rows still in
  IndexedDB. It imports drift and
  `package:web` only, so `tool/browser_check` can run the code the app runs in
  a real browser.
- **`WebStorageInstaller`** — mirrors `StorageScopeInstaller`'s role on
  native: opens the database through the opener and registers it into the web
  server scope.

## No at-rest encryption on web (#63)

Deliberate, and documented at the point the executor is built
(`wasm_executor_factory.dart`) as well as here. The browser origin sandbox is
the security boundary: any key the page can read, page-injected JavaScript can
read too, and OPFS is already origin-sandboxed. This diverges from #16, which
encrypts every native database with SQLCipher. Revisit only if the threat model
changes — a shared-device deployment where the browser profile is not trusted.

Note that drift publishes `sqlite3mc.wasm` (the encrypted build) alongside the
plain `sqlite3.wasm`; `tool/fetch_web_assets.dart` fetches the plain one on
purpose.

## WAL is off on web

`ServerDatabase` takes `enableWriteAheadLog`, and this package passes `false`:
sqlite3-wasm does not support WAL journalling. See the platform note on
`BgeMigrationDefaults.applyStandardPragmas` in `drift_storage`.

## Required assets

The wasm executor needs two files served beside the app:

- `sqlite3.wasm`
- `drift_worker.js`

Both are fetched — not committed — by `melos run web:assets`, which takes them
from the drift release matching the resolved `drift` version in `pubspec.lock`,
so the worker can never drift out of step with the package. Run it once before
`melos run web` or any browser test in this package. See
`tool/fetch_web_assets.dart`.

## Tests

This package's suites are split by platform, and each file says which one it
runs on:

- `@TestOn('browser')` — everything that touches the executor: the real
  drift/wasm round-trip through a repository, the OPFS-unavailable fallback,
  the persistence classification, and the installer. Run with
  `melos run test:web` (`flutter test --platform chrome`); needs the assets
  above.
- `@TestOn('vm')` — the platform-boundary guard only. It reads this package's
  `lib/` as *text* and never imports it, which is what lets it run on the VM.

That split is forced, not stylistic: `package:drift/wasm.dart` reaches
`dart:js_interop`, so a VM suite cannot import anything in `lib/` — not even
to test a pure function. Both are covered by the normal CI matrix plus the
`test-web` job.

`tool/browser_check/` is the third kind: real Chrome and Firefox tabs, driven
by `puppeteer-core` over a page compiled with `dart compile js` (#323). The
`flutter test` browser can't reach OPFS and has no second tab, so this is what
shows which storage each browser lands on, that rows survive a reload, and that
a tab doesn't move the database to OPFS while another has it open (#1111). Run
it with `melos run test:web:tabs` (Chrome),
`melos run test:web:tabs:firefox` and `melos run test:web:tabs:android` (the
Chrome on a connected Android device or emulator, through `adb`; it has no
SharedWorker, so it has cases of its own); all need the assets above. CI runs
the Chrome check in the `test-web` job, and the other two are for before a
release.

Part of the Board Games Empire client monorepo; not published to pub.dev.
