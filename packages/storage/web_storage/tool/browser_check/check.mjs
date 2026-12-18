// Drives the web database in real browser tabs (#323).
//
// `flutter test` can't reach OPFS, and its Chrome has no second tab, so this
// serves `page.dart`, which runs the code the app runs to open its database
// (`WebDatabaseOpener`, #1111), and opens it through puppeteer-core. It serves
// the page with or without the cross-origin isolation headers, so a case can
// switch them between tabs of one profile, as a deployment that turns them on
// does.
//
// Usage: node check.mjs --browser chrome|firefox|android [--only <text in a case name>]
//
// Needs `melos run web:assets` first (`sqlite3.wasm` and `drift_worker.js`
// beside the package's browser tests) and the Dart SDK on the PATH. The
// browser comes from CHROME_EXECUTABLE / FIREFOX_EXECUTABLE, else the macOS
// app. Exits 1 when a case fails.
//
// `android` drives the Chrome that is already running on an Android device or
// emulator, through `adb` (ANDROID_SERIAL picks the device). It forwards the
// browser's DevTools socket to this machine and reverses each case's server
// port to the device, so the page loads from `localhost` there, and it runs
// the cases one at a time. A case's tabs and its origin's data are removed
// from the device when it ends; nothing else on the device is touched. That
// Chrome has no SharedWorker, so it has cases of its own (#1111).

import { execFile } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync } from 'node:fs';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

import puppeteer from 'puppeteer-core';

const run = promisify(execFile);
const here = dirname(fileURLToPath(import.meta.url));
const assetDir = join(here, '..', '..', 'test');

/** Every page call, and every navigation, gives up after this. */
const CALL_LIMIT_MS = 12_000;
/** A whole case, so a hung browser can't hold the run. */
const CASE_LIMIT_MS = 90_000;
const MAX_BROWSERS = 3;

const BROWSERS = {
  chrome: {
    env: 'CHROME_EXECUTABLE',
    macos: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  },
  firefox: {
    env: 'FIREFOX_EXECUTABLE',
    macos: '/Applications/Firefox.app/Contents/MacOS/firefox',
  },
  // Not launched: the Chrome already on the device, through adb.
  android: {},
};

// ── Arguments ───────────────────────────────────────────────────────────────

function parseArguments(argv) {
  const options = { browser: undefined, only: undefined };
  const usage = 'usage: node check.mjs --browser chrome|firefox|android [--only <text>]';
  for (let i = 0; i < argv.length; i++) {
    const value = argv[i + 1];
    if (argv[i] === '--browser') options.browser = value;
    else if (argv[i] === '--only') options.only = value;
    else fail(`unknown argument ${argv[i]}`);
    // A flag at the end has no value, and an `--only` without one would run
    // every case.
    if (value === undefined) fail(usage);
    i++;
  }
  // Own keys only: `in` would take `constructor` for a browser.
  if (!Object.hasOwn(BROWSERS, options.browser ?? '')) fail(usage);
  return options;
}

/** A problem with how the check was started, not with the code under test. */
function fail(message) {
  throw new Error(message);
}

// ── What a run owns, so it can be given back on any way out ────────────────

/** Closers of everything a case started, newest first, run on any exit. */
const owned = new Set();

/** The closers that have started, so a second caller waits for them too. */
const closing = new Set();

/** What the closers that failed said, reported when the run ends. */
const cleanupFailures = [];

/**
 * Registers [close] and answers a function that runs it once, now. Whoever
 * calls it, the run's end or a signal, waits for that one run. A failure is
 * recorded, not swallowed: a folder or a browser left behind is a failed run.
 */
function own(close, what) {
  let finished;
  const once = () => {
    finished ??= (async () => {
      owned.delete(once);
      try {
        await close();
      } catch (error) {
        cleanupFailures.push(`${what}: ${error?.message ?? error}`);
      }
    })();
    closing.add(finished);
    return finished;
  };
  owned.add(once);
  return once;
}

/**
 * Runs every closer, those registered while it runs included, and waits for
 * those that another caller has already started.
 */
async function closeEverything() {
  while (owned.size > 0) {
    for (const close of [...owned].reverse()) await close();
  }
  await Promise.all(closing);
}

/** Removes [path]; a browser that is still going down may hold it a moment. */
const removeFolder = (path) =>
  rm(path, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });

/** Stops the compile that a signal interrupts. */
const interrupted = new AbortController();

/** The exit code of the signal that ended the run, if one did. */
let exitForSignal;

/** Stops a case that is still setting up once a signal has ended the run. */
function stopIfInterrupted() {
  if (exitForSignal !== undefined) throw new Error('interrupted');
}

// Puppeteer's own handlers for these signals exit the process before the
// closers above have run, and leave the profile folders behind, so they are
// turned off at launch and these take their place.
for (const [signal, code] of [
  ['SIGINT', 130],
  ['SIGTERM', 143],
  ['SIGHUP', 129],
]) {
  process.on(signal, () => {
    exitForSignal = code;
    interrupted.abort();
    closeEverything().finally(() => {
      for (const failure of cleanupFailures) console.error(`cleanup failed: ${failure}`);
      exitOnceWritten(code);
    });
  });
}

/**
 * Exits with [code] once what was written to stdout and stderr has gone out.
 * A pipe takes its writes asynchronously on macOS, and `process.exit` drops
 * what is still queued; a write's callback runs once it and every write
 * before it are out.
 */
function exitOnceWritten(code) {
  let open = 2;
  const done = () => {
    if (--open === 0) process.exit(code);
  };
  process.stdout.write('', done);
  process.stderr.write('', done);
}

// ── The page ────────────────────────────────────────────────────────────────

/** Compiles page.dart into [directory]. */
async function compilePage(directory) {
  try {
    await run(
      'dart',
      ['compile', 'js', '-O1', join(here, 'page.dart'), '-o', join(directory, 'page.dart.js')],
      { cwd: here, maxBuffer: 16 * 1024 * 1024, signal: interrupted.signal },
    );
  } catch (error) {
    fail(`dart compile js failed:\n${error.stderr ?? error.stdout ?? error.message}`);
  }
}

async function loadFiles(directory) {
  const wasm = join(assetDir, 'sqlite3.wasm');
  const worker = join(assetDir, 'drift_worker.js');
  if (!existsSync(wasm) || !existsSync(worker)) {
    fail('sqlite3.wasm or drift_worker.js is missing: run `melos run web:assets` first.');
  }
  const html =
    '<!doctype html><meta charset="utf-8"><title>browser check</title>' +
    '<script src="page.dart.js"></script>';
  return new Map([
    ['/', ['text/html', Buffer.from(html)]],
    ['/page.dart.js', ['text/javascript', await readFile(join(directory, 'page.dart.js'))]],
    ['/sqlite3.wasm', ['application/wasm', await readFile(wasm)]],
    ['/drift_worker.js', ['text/javascript', await readFile(worker)]],
  ]);
}

/**
 * Serves the page on loopback. `isolated` is read for each response, so a
 * case turns the headers on or off between its tabs. When on, every response
 * carries them, workers included.
 */
async function startServer(files) {
  const server = { isolated: false, port: 0 };
  const http = createServer((request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname;
    const entry = files.get(path);
    if (!entry) {
      // A browser asks for the icon unprompted; a 404 would be console noise.
      response.writeHead(path === '/favicon.ico' ? 204 : 404).end();
      return;
    }
    const headers = { 'Content-Type': entry[0], 'Cache-Control': 'no-store' };
    if (server.isolated) {
      headers['Cross-Origin-Opener-Policy'] = 'same-origin';
      headers['Cross-Origin-Embedder-Policy'] = 'credentialless';
    }
    response.writeHead(200, headers).end(entry[1]);
  });
  server.close = own(
    () =>
      new Promise((resolve) => {
        http.close(() => resolve());
        http.closeAllConnections();
      }),
    'the server',
  );
  await new Promise((resolve, reject) => {
    http.once('error', reject);
    http.listen(0, '127.0.0.1', resolve);
  });
  server.port = http.address().port;
  server.origin = `http://localhost:${server.port}/`;
  server.otherOrigin = `http://127.0.0.1:${server.port}/`;
  return server;
}

// ── One case: its own server, profile and browser ──────────────────────────

function withLimit(promise, what, ms = CALL_LIMIT_MS) {
  let timer;
  const limit = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${what} took longer than ${ms / 1000} s`)), ms);
  });
  return Promise.race([promise, limit]).finally(() => clearTimeout(timer));
}

function expectEqual(actual, expected, what) {
  if (actual !== expected) {
    throw new Error(`${what}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

class Tab {
  constructor(page, caseContext) {
    this.page = page;
    this.context = caseContext;
  }

  async #ready() {
    await withLimit(
      this.page.waitForFunction(() => globalThis.bge !== undefined, { timeout: CALL_LIMIT_MS }),
      'waiting for the page',
    );
  }

  async goto(url = this.context.server.origin) {
    await withLimit(this.page.goto(url, { waitUntil: 'load' }), `loading ${url}`);
    if (url === this.context.server.origin) await this.#ready();
  }

  async reload() {
    await withLimit(this.page.reload({ waitUntil: 'load' }), 'reloading');
    await this.#ready();
  }

  async back() {
    await withLimit(this.page.goBack({ waitUntil: 'load' }), 'going back');
    expectEqual(this.page.url(), this.context.server.origin, 'the address after Back');
  }

  /** Calls `globalThis.bge[method](...args)`. */
  call(method, ...args) {
    return withLimit(
      this.page.evaluate((name, values) => globalThis.bge[name](...values), method, args),
      `${method}()`,
    );
  }

  /** The storage mode's name, `'IN USE'` or `'GAVE WAY'`: see `page.dart`. */
  open() {
    return this.call('open');
  }

  rows() {
    return this.call('rows');
  }

  add(text) {
    return this.call('add', text);
  }

  close() {
    return this.call('close');
  }

  // Both poll on a timer, not on animation frames, the default: a tab behind
  // another has none.

  /** Waits until this tab's move has started to copy the database. */
  async copyStarted() {
    await withLimit(
      this.page.waitForFunction(() => globalThis.copyStarted === true, { polling: 50 }),
      'the copy starting',
    );
  }

  /** Waits until a request for the database's lock in [mode] is queued. */
  async queuedFor(mode) {
    await withLimit(
      this.page.waitForFunction(
        async (name, wanted) =>
          (await navigator.locks.query()).pending.some(
            (lock) => lock.name === name && lock.mode === wanted,
          ),
        { polling: 50 },
        `bge.database.${DATABASE_NAME}`,
        mode,
      ),
      `a request for the ${mode} lock`,
    );
  }

  /** The names of the IndexedDB databases this origin has. */
  indexedDbNames() {
    return withLimit(
      this.page.evaluate(async () => (await indexedDB.databases()).map((info) => info.name)),
      'indexedDB.databases()',
    );
  }
}

/** The IndexedDB name of the page's database (`WebWasmExecutorFactory.databaseName`). */
const DATABASE_NAME = 'bge_server_browser_check';

/** A browser without shared workers, which puts IndexedDB on `unsafeIndexedDb`. */
const withoutSharedWorker = () => {
  delete globalThis.SharedWorker;
};

/**
 * Makes the first write of the file named [fileName] fail, as a full disk
 * would, in each tab. The move writes from the page, so this is the move
 * failing part-way. The tab remembers it failed, so its reloads write.
 */
const failFirstWriteOf = (fileName) => {
  const key = `bge-failed-${fileName}`;
  const original = FileSystemFileHandle.prototype.createWritable;
  FileSystemFileHandle.prototype.createWritable = function (...args) {
    if (this.name === fileName && !sessionStorage.getItem(key)) {
      sessionStorage.setItem(key, '1');
      return Promise.reject(new DOMException('no room', 'QuotaExceededError'));
    }
    return original.apply(this, args);
  };
};

/**
 * Makes the write of the file named `database` never finish, and says when it
 * was asked for, so a case can end the tab while the copy is under way.
 */
const holdTheCopy = () => {
  const original = FileSystemFileHandle.prototype.createWritable;
  FileSystemFileHandle.prototype.createWritable = function (...args) {
    if (this.name !== 'database') return original.apply(this, args);
    globalThis.copyStarted = true;
    return new Promise(() => {});
  };
};

/**
 * Makes the write of the file named `database` wait until the case calls
 * `finishTheCopy()`, or `failTheCopy()` to fail it as a full disk would, so a
 * case can have another tab ask for the lock while the move is under way.
 */
const holdTheCopyUntilTold = () => {
  const original = FileSystemFileHandle.prototype.createWritable;
  FileSystemFileHandle.prototype.createWritable = function (...args) {
    if (this.name !== 'database') return original.apply(this, args);
    globalThis.copyStarted = true;
    return new Promise((resolve, reject) => {
      globalThis.finishTheCopy = () => resolve(original.apply(this, args));
      globalThis.failTheCopy = () => reject(new DOMException('no room', 'QuotaExceededError'));
    });
  };
};

class CaseContext {
  constructor(server, browser) {
    this.server = server;
    this.browser = browser;
    /** Page errors and console warnings, for the failure report. */
    this.errors = [];
    this.console = [];
    /** The tabs this case opened, so a shared browser can give them back. */
    this.pages = [];
  }

  /** Whether pages loaded from now on are served with the isolation headers. */
  set isolated(value) {
    this.server.isolated = value;
  }

  /**
   * Opens a tab in the case's profile and loads the page. `beforeLoad` is a
   * function, or a list of them, that runs in the page before any of its own
   * script; an entry may be `[function, ...arguments]`.
   */
  async tab({ beforeLoad = [] } = {}) {
    const page = await withLimit(this.browser.newPage(), 'opening a tab');
    this.pages.push(page);
    page.on('pageerror', (error) => this.errors.push(String(error?.stack ?? error)));
    page.on('console', (message) => {
      if (['error', 'warn', 'warning'].includes(message.type())) {
        this.console.push(`${message.type()}: ${message.text()}`);
      }
    });
    for (const script of [beforeLoad].flat(1)) {
      const [fn, ...args] = Array.isArray(script) ? script : [script];
      await page.evaluateOnNewDocument(fn, ...args);
    }
    const tab = new Tab(page, this);
    await tab.goto();
    return tab;
  }
}

function executablePath(browser) {
  const { env, macos } = BROWSERS[browser];
  const path = process.env[env] ?? macos;
  if (!existsSync(path)) fail(`no ${browser} at ${path}: set ${env}.`);
  return path;
}

async function launch(browser, userDataDir) {
  if (browser === 'android') return connectToAndroid();
  const options = {
    executablePath: executablePath(browser),
    userDataDir,
    headless: true,
    handleSIGINT: false,
    handleSIGTERM: false,
    handleSIGHUP: false,
  };
  if (browser === 'firefox') {
    options.browser = 'firefox';
  } else {
    options.args = ['--no-first-run', '--no-default-browser-check'];
    // A hosted runner's user namespaces are restricted, and Chrome's sandbox
    // needs them.
    if (process.env.CI) options.args.push('--no-sandbox');
  }
  // Owned before it resolves: a signal that comes while the browser is still
  // starting must wait for it, and close it, or it outlives the run.
  const launching = puppeteer.launch(options);
  launching.catch(() => {});
  const close = own(async () => {
    let launched;
    try {
      launched = await withLimit(launching, 'launching the browser', 30_000);
    } catch {
      return;
    }
    try {
      await withLimit(launched.close(), 'closing the browser', 10_000);
    } catch {
      // Ours alone: the process this launch started, not any other Chrome.
      launched.process()?.kill('SIGKILL');
    }
  }, 'the browser');
  const launched = await withLimit(launching, 'launching the browser', 30_000);
  return { browser: launched, close };
}

// ── Chrome on an Android device, through adb ──────────────────────────────

const adb = (...args) => run('adb', args, { signal: interrupted.signal });

const adbMessage = (error) => String(error.stderr ?? error.stdout ?? error.message).trim();

/**
 * Connects to the Chrome running on the device, opening it first when its
 * DevTools socket isn't there. The forward and the connection are given back
 * with the case; the Chrome itself is left running.
 */
async function connectToAndroid() {
  let port;
  try {
    port = (await adb('forward', 'tcp:0', 'localabstract:chrome_devtools_remote')).stdout.trim();
  } catch (error) {
    fail(`adb forward failed (is a device or emulator connected?): ${adbMessage(error)}`);
  }
  const removeForward = own(() => adb('forward', '--remove', `tcp:${port}`), 'the adb forward');

  let connecting;
  for (let attempt = 0; attempt < 4; attempt++) {
    try {
      connecting = await puppeteer.connect({
        browserURL: `http://127.0.0.1:${port}`,
        defaultViewport: null,
        protocolTimeout: CALL_LIMIT_MS * 2,
      });
      break;
    } catch (error) {
      if (attempt === 3) {
        fail(`no Chrome to connect to on the device: ${error.message}`);
      }
      // Chrome isn't running, so it has no DevTools socket yet.
      await adb(
        'shell', 'am', 'start', '-a', 'android.intent.action.VIEW',
        '-d', 'about:blank', 'com.android.chrome',
      );
      await new Promise((resolve) => setTimeout(resolve, 3000));
    }
  }
  const browser = connecting;
  const close = own(async () => {
    try {
      await browser.disconnect();
    } finally {
      await removeForward();
    }
  }, 'the connection to Chrome on the device');
  return { browser, close };
}

/** Makes the case's server's port reachable as `localhost` on the device. */
async function reverseToDevice(port) {
  try {
    await adb('reverse', `tcp:${port}`, `tcp:${port}`);
  } catch (error) {
    fail(`adb reverse failed: ${adbMessage(error)}`);
  }
  return own(() => adb('reverse', '--remove', `tcp:${port}`), 'the adb reverse');
}

/**
 * Closes the tabs the case opened and clears its origin's data, as a profile
 * folder that is removed would on the other browsers. The origin is the case's
 * own, a port nothing else used, so nothing else on the device is cleared.
 */
function cleanUpDevice(context) {
  return own(async () => {
    for (const page of context.pages) await page.close().catch(() => {});
    // Chrome for Android answers `Storage.clearDataForOrigin` on a page's
    // session, not on the browser's, so a blank tab of our own sends it.
    const blank = await context.browser.newPage();
    try {
      const session = await blank.createCDPSession();
      await session.send('Storage.clearDataForOrigin', {
        origin: new URL(context.server.origin).origin,
        storageTypes: 'all',
      });
    } finally {
      await blank.close().catch(() => {});
    }
  }, "the case's tabs and data on the device");
}

/**
 * Runs [body] in a fresh server, profile and browser, and gives them all back
 * however it ends. Answers `{ ok, ms, message }`.
 */
async function runCase(files, browser, body) {
  const started = Date.now();
  const closers = [];
  let context;
  try {
    stopIfInterrupted();
    const server = await startServer(files);
    closers.push(server.close);
    if (browser === 'android') closers.push(await reverseToDevice(server.port));
    stopIfInterrupted();
    const userDataDir = await mkdtemp(join(tmpdir(), `bge-browser-check-${browser}-`));
    closers.push(own(() => removeFolder(userDataDir), `the profile folder ${userDataDir}`));
    stopIfInterrupted();
    const launched = await launch(browser, userDataDir);
    closers.push(launched.close);
    context = new CaseContext(server, launched.browser);
    if (browser === 'android') closers.push(cleanUpDevice(context));

    const finished = body(context);
    // The limit's rejection ends the case; the body is torn down below.
    finished.catch(() => {});
    await withLimit(finished, 'the case', CASE_LIMIT_MS);
    if (context.errors.length > 0) {
      throw new Error(`pageerror:\n${context.errors.join('\n')}`);
    }
    return { ok: true, ms: Date.now() - started };
  } catch (error) {
    const lines = [String(error?.message ?? error)];
    if (context?.errors.length) lines.push(`page errors:\n${context.errors.join('\n')}`);
    if (context?.console.length) lines.push(`console:\n${context.console.join('\n')}`);
    return { ok: false, ms: Date.now() - started, message: lines.join('\n') };
  } finally {
    for (const close of closers.reverse()) await close();
  }
}

// ── The cases ───────────────────────────────────────────────────────────────

/** Each case is `[name, body(context)]`; the name is its line in the output. */
const CASES = {
  chrome: [
    [
      'not isolated, add a, reload',
      async (c) => {
        const tab = await c.tab();
        expectEqual(await tab.open(), 'sharedIndexedDb', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'sharedIndexedDb', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'isolated, fresh profile, add a, reload',
      async (c) => {
        c.isolated = true;
        const tab = await c.tab();
        expectEqual(await tab.open(), 'opfsLocks', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'opfsLocks', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'not isolated, two tabs together',
      async (c) => {
        const first = await c.tab();
        expectEqual(await first.open(), 'sharedIndexedDb', 'first tab storage');
        await first.add('a');
        const second = await c.tab();
        expectEqual(await second.open(), 'sharedIndexedDb', 'second tab storage');
        expectEqual(await second.rows(), 'a', "the second tab's rows");
      },
    ],
    // ── The move to OPFS (#1111) ────────────────────────────────────────────
    // "Old" is a tab loaded without isolation, "new" one loaded with it, in
    // the same profile: a deployment that has just turned the headers on.
    [
      'a new tab shares the database with an old one, and the move waits',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');

        c.isolated = true;
        const fresh = await c.tab();
        expectEqual(await fresh.open(), 'sharedIndexedDb', 'new tab while the old one is open');
        await old.add('b');
        await fresh.add('c');
        await old.add('d');
        expectEqual(await fresh.rows(), 'a,b,c,d', "the new tab's rows");
        expectEqual(await old.rows(), 'a,b,c,d', "the old tab's rows");

        await old.close();
        await fresh.add('e');
        await fresh.reload();
        expectEqual(await fresh.open(), 'opfsLocks', 'new tab reloaded with the old one closed');
        expectEqual(await fresh.rows(), 'a,b,c,d,e', 'rows after the move');
        expectEqual(
          (await fresh.indexedDbNames()).includes(DATABASE_NAME),
          false,
          'IndexedDB still lists the database',
        );
      },
    ],
    [
      'the move keeps a new tab out while an old one is open, with no SharedWorker',
      async (c) => {
        const beforeLoad = withoutSharedWorker;
        c.isolated = false;
        const old = await c.tab({ beforeLoad });
        expectEqual(await old.open(), 'unsafeIndexedDb', 'old tab storage');
        await old.add('before');

        c.isolated = true;
        const fresh = await c.tab({ beforeLoad });
        expectEqual(await fresh.open(), 'IN USE', 'new tab while the old one is open');

        await old.add('after');
        await old.close();
        expectEqual(await fresh.open(), 'opfsLocks', 'new tab once the old one closed');
        expectEqual(await fresh.rows(), 'before,after', "the new tab's rows");

        const third = await c.tab({ beforeLoad });
        expectEqual(await third.open(), 'opfsLocks', 'third tab storage');
        expectEqual(await third.rows(), 'before,after', "the third tab's rows");
        expectEqual(
          (await third.indexedDbNames()).includes(DATABASE_NAME),
          false,
          'IndexedDB still lists the database',
        );
      },
    ],
    [
      'one tab reloaded onto isolation',
      async (c) => {
        const tab = await c.tab();
        expectEqual(await tab.open(), 'sharedIndexedDb', 'storage before');
        await tab.add('a');

        c.isolated = true;
        await tab.reload();
        expectEqual(await tab.open(), 'opfsLocks', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'the move waits out a lock that is going away',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');

        // The old tab lets go while the new one is waiting for it, as a
        // reloaded page's lock does, and well within the wait.
        c.isolated = true;
        const fresh = await c.tab();
        const opening = fresh.open();
        opening.catch(() => {});
        await fresh.queuedFor('exclusive');
        await old.close();

        expectEqual(await opening, 'opfsLocks', 'new tab storage');
        expectEqual(await fresh.rows(), 'a', "the new tab's rows");
      },
    ],
    // ── A move that fails or is cut short (#1111) ───────────────────────────
    // Drift creates the OPFS file before it writes it, so a copy that stops
    // part-way leaves one behind, and the next load must not take it for the
    // database. The first two stay on the same footing with a SharedWorker,
    // where drift lists the IndexedDB copy first.
    ...[
      ['with no SharedWorker', [withoutSharedWorker], 'unsafeIndexedDb'],
      ['', [], 'sharedIndexedDb'],
    ].flatMap(([suffix, base, landing]) => [
      [
        `a move that fails once keeps the rows${suffix && `, ${suffix}`}`,
        async (c) => {
          const old = await c.tab({ beforeLoad: base });
          expectEqual(await old.open(), landing, 'old tab storage');
          await old.add('a');
          await old.close();

          c.isolated = true;
          const tab = await c.tab({ beforeLoad: [...base, [failFirstWriteOf, 'database']] });
          expectEqual(await tab.open(), landing, 'storage when the move fails');
          expectEqual(await tab.rows(), 'a', 'rows when the move fails');
          await tab.add('b');

          await tab.reload();
          expectEqual(await tab.open(), 'opfsLocks', 'storage after the reload');
          expectEqual(await tab.rows(), 'a,b', 'rows after the reload');
          expectEqual(
            (await tab.indexedDbNames()).includes(DATABASE_NAME),
            false,
            'IndexedDB still lists the database',
          );
        },
      ],
      [
        `a tab closed in the middle of the copy loses nothing${suffix && `, ${suffix}`}`,
        async (c) => {
          const old = await c.tab({ beforeLoad: base });
          expectEqual(await old.open(), landing, 'old tab storage');
          await old.add('a');
          await old.close();

          c.isolated = true;
          const mover = await c.tab({ beforeLoad: [...base, holdTheCopy] });
          const opening = mover.open();
          opening.catch(() => {});
          await withLimit(
            mover.page.waitForFunction(() => globalThis.copyStarted === true),
            'the copy starting',
          );
          await mover.page.close();

          const next = await c.tab({ beforeLoad: base });
          expectEqual(await next.open(), 'opfsLocks', 'storage of the next tab');
          expectEqual(await next.rows(), 'a', "the next tab's rows");
        },
      ],
    ]),
    [
      'a move that fails at the meta file keeps the rows, with no SharedWorker',
      async (c) => {
        const old = await c.tab({ beforeLoad: [withoutSharedWorker] });
        expectEqual(await old.open(), 'unsafeIndexedDb', 'old tab storage');
        await old.add('a');
        await old.close();

        // `database` is copied whole by then, so the copy looks finished.
        c.isolated = true;
        const tab = await c.tab({
          beforeLoad: [withoutSharedWorker, [failFirstWriteOf, 'meta']],
        });
        expectEqual(await tab.open(), 'unsafeIndexedDb', 'storage when the move fails');
        await tab.add('b');

        await tab.reload();
        expectEqual(await tab.open(), 'opfsLocks', 'storage after the reload');
        expectEqual(await tab.rows(), 'a,b', 'rows after the reload');
      },
    ],
    // The failing tab gives the exclusive lock back before it asks for the
    // shared one, and the tab queued behind it moves the database in between.
    // IndexedDB still lists the database then: drift left the failing tab's
    // connection to it open, which holds the delete up.
    ...[
      ['', false],
      [', over an OPFS copy from before', true],
    ].map(([suffix, opfsHadData]) => [
      `a tab whose move fails gives way to one that moves${suffix}`,
      async (c) => {
        if (opfsHadData) {
          c.isolated = true;
          const earlier = await c.tab();
          expectEqual(await earlier.open(), 'opfsLocks', 'earlier tab storage');
          await earlier.add('earlier');
          await earlier.close();
          c.isolated = false;
        }
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');
        await old.close();

        c.isolated = true;
        const failing = await c.tab({ beforeLoad: holdTheCopyUntilTold });
        const moving = await c.tab();
        const failed = failing.open();
        failed.catch(() => {});
        await failing.copyStarted();
        const moved = moving.open();
        moved.catch(() => {});
        await moving.queuedFor('exclusive');
        await failing.page.evaluate(() => globalThis.failTheCopy());

        expectEqual(await moved, 'opfsLocks', 'storage of the tab that moved');
        expectEqual(await moving.rows(), 'a', "the moving tab's rows");
        expectEqual(await failed, 'GAVE WAY', 'the tab whose move failed');
      },
    ]),
    [
      'a move that keeps failing leaves room for a second tab',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');
        await old.close();

        c.isolated = true;
        const beforeLoad = [[failFirstWriteOf, 'database']];
        const first = await c.tab({ beforeLoad });
        expectEqual(await first.open(), 'sharedIndexedDb', 'the tab whose move failed');
        const second = await c.tab({ beforeLoad });
        expectEqual(await second.open(), 'sharedIndexedDb', 'the second tab');
        await first.add('b');
        await second.add('c');
        expectEqual(await first.rows(), 'a,b,c', "the first tab's rows");
        expectEqual(await second.rows(), 'a,b,c', "the second tab's rows");
      },
    ],
    [
      'a tab that put its move off gives way when the other one moves',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');
        await old.close();

        c.isolated = true;
        const moving = await c.tab({ beforeLoad: holdTheCopyUntilTold });
        const waiting = await c.tab();
        const moved = moving.open();
        moved.catch(() => {});
        await moving.copyStarted();
        // It waits for the exclusive lock, gives up on its own move, opens on
        // IndexedDB, and asks for the shared lock. The move lands then.
        const waited = waiting.open();
        waited.catch(() => {});
        await waiting.queuedFor('shared');
        await moving.page.evaluate(() => globalThis.finishTheCopy());

        expectEqual(await moved, 'opfsLocks', 'storage of the tab that moved');
        expectEqual(await waited, 'GAVE WAY', 'the tab that waited');
        expectEqual(await waiting.open(), 'opfsLocks', 'its retry');
        expectEqual(await waiting.rows(), 'a', "the retry's rows");
      },
    ],
    [
      'a tab that moves nothing gives way when another moves the database '
        + 'as it opens',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'old tab storage');
        await old.add('a');
        await old.close();

        c.isolated = true;
        const moving = await c.tab({ beforeLoad: holdTheCopyUntilTold });
        const moved = moving.open();
        moved.catch(() => {});
        await moving.copyStarted();
        // A tab without isolation can't use OPFS, so it has no move to make,
        // opens on IndexedDB, and asks for the shared lock. The move lands
        // then.
        c.isolated = false;
        const plain = await c.tab();
        const opened = plain.open();
        opened.catch(() => {});
        await plain.queuedFor('shared');
        await moving.page.evaluate(() => globalThis.finishTheCopy());

        expectEqual(await opened, 'GAVE WAY', 'the tab that moves nothing');
        // Not checked: the moving tab's open doesn't settle in this case,
        // with or without the check above, even once both tabs without
        // isolation are closed.
      },
    ],
    [
      'two tabs move at once',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'sharedIndexedDb', 'storage before');
        await old.add('a');
        await old.close();

        c.isolated = true;
        const [first, second] = [await c.tab(), await c.tab()];
        const opened = await Promise.all([first.open(), second.open()]);
        expectEqual(opened.join(), 'opfsLocks,opfsLocks', 'both tabs');
        expectEqual(await first.rows(), 'a', "the first tab's rows");
        expectEqual(await second.rows(), 'a', "the second tab's rows");
      },
    ],
  ],
  // Chrome for Android has no SharedWorker, so there is no `sharedIndexedDb`
  // and a tab that can't move the database has nowhere to wait (#1111 D4).
  android: [
    [
      'not isolated, add a, reload',
      async (c) => {
        const tab = await c.tab();
        expectEqual(await tab.open(), 'unsafeIndexedDb', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'unsafeIndexedDb', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'isolated, fresh profile, add a, reload',
      async (c) => {
        c.isolated = true;
        const tab = await c.tab();
        expectEqual(await tab.open(), 'opfsLocks', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'opfsLocks', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'not isolated, a second tab is kept out while the first has the database',
      async (c) => {
        const first = await c.tab();
        expectEqual(await first.open(), 'unsafeIndexedDb', 'first tab storage');
        await first.add('a');
        const second = await c.tab();
        expectEqual(await second.open(), 'IN USE', 'second tab while the first is open');
        await first.close();
        expectEqual(await second.open(), 'unsafeIndexedDb', 'second tab once the first closed');
        expectEqual(await second.rows(), 'a', "the second tab's rows");
      },
    ],
    // The isolation headers go on between two tabs of one profile, as when a
    // deployment turns them on: the check #1111 asks for by hand on Android.
    [
      'the move keeps a new tab out while an old one is open',
      async (c) => {
        const old = await c.tab();
        expectEqual(await old.open(), 'unsafeIndexedDb', 'old tab storage');
        await old.add('before');

        c.isolated = true;
        const fresh = await c.tab();
        expectEqual(await fresh.open(), 'IN USE', 'new tab while the old one is open');

        await old.add('after');
        await old.close();
        expectEqual(await fresh.open(), 'opfsLocks', 'new tab once the old one closed');
        expectEqual(await fresh.rows(), 'before,after', "the new tab's rows");

        const third = await c.tab();
        expectEqual(await third.open(), 'opfsLocks', 'third tab storage');
        expectEqual(await third.rows(), 'before,after', "the third tab's rows");
        expectEqual(
          (await third.indexedDbNames()).includes(DATABASE_NAME),
          false,
          'IndexedDB still lists the database',
        );
      },
    ],
  ],
  firefox: [
    [
      'not isolated, add a, reload',
      async (c) => {
        const tab = await c.tab();
        expectEqual(await tab.open(), 'opfsShared', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'opfsShared', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'isolated, add a, reload',
      async (c) => {
        c.isolated = true;
        const tab = await c.tab();
        expectEqual(await tab.open(), 'opfsShared', 'storage');
        await tab.add('a');
        await tab.reload();
        expectEqual(await tab.open(), 'opfsShared', 'storage after the reload');
        expectEqual(await tab.rows(), 'a', 'rows after the reload');
      },
    ],
    [
      'add a, leave to 127.0.0.1, Back, reload',
      async (c) => {
        const tab = await c.tab();
        expectEqual(await tab.open(), 'opfsShared', 'storage');
        await tab.add('a');
        await tab.goto(c.server.otherOrigin);
        await tab.back();
        await tab.reload();
        expectEqual(await tab.open(), 'opfsShared', 'storage after coming back');
        expectEqual(await tab.rows(), 'a', 'rows after coming back');
      },
    ],
  ],
};

// ── Run ─────────────────────────────────────────────────────────────────────

async function main() {
  const options = parseArguments(process.argv.slice(2));
  const cases = CASES[options.browser].filter(
    ([name]) => options.only === undefined || name.includes(options.only),
  );
  if (cases.length === 0) fail('no case matches --only');

  const directory = await mkdtemp(join(tmpdir(), 'bge-browser-check-page-'));
  own(() => removeFolder(directory), `the page folder ${directory}`);

  // Closed before the folder is removed, so a compile that a signal cut short
  // has stopped writing into it.
  const compiling = compilePage(directory);
  own(() => compiling.then(() => {}, () => {}), 'the compile');
  await compiling;
  const files = await loadFiles(directory);

  const results = [];
  const queue = [...cases];
  let failed = 0;
  async function worker() {
    for (let next = queue.shift(); next; next = queue.shift()) {
      if (exitForSignal !== undefined) return;
      const [name, body] = next;
      const result = await runCase(files, options.browser, body);
      results.push({ name, ...result });
      const seconds = (result.ms / 1000).toFixed(1);
      if (result.ok) {
        console.log(`ok    ${options.browser}: ${name} (${seconds} s)`);
      } else {
        failed++;
        console.log(`FAIL  ${options.browser}: ${name} (${seconds} s)\n${indent(result.message)}`);
      }
    }
  }
  // One Chrome and one profile on a device, so one case at a time.
  const browsers = options.browser === 'android' ? 1 : MAX_BROWSERS;
  await Promise.all(Array.from({ length: Math.min(browsers, cases.length) }, worker));

  console.log(`${cases.length - failed} of ${cases.length} cases passed`);
  return failed === 0 ? 0 : 1;
}

function indent(text) {
  return text
    .split('\n')
    .map((line) => `      ${line}`)
    .join('\n');
}

let code = 1;
try {
  code = await main();
} catch (error) {
  console.error(error.message);
} finally {
  await closeEverything();
}
for (const failure of cleanupFailures) console.error(`cleanup failed: ${failure}`);
exitOnceWritten(exitForSignal ?? (cleanupFailures.length > 0 ? 1 : code));
