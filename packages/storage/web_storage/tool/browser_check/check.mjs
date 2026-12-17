// Drives the web database in real browser tabs (#323).
//
// `flutter test` can't reach OPFS, and its Chrome has no second tab, so this
// serves `page.dart`, which runs the code the app runs to open its database
// (`WebDatabaseOpener`, #1111), and opens it through puppeteer-core. It serves
// the page with or without the cross-origin isolation headers, so a case can
// switch them between tabs of one profile, as a deployment that turns them on
// does.
//
// Usage: node check.mjs --browser chrome|firefox [--only <text in a case name>]
//
// Needs `melos run web:assets` first (`sqlite3.wasm` and `drift_worker.js`
// beside the package's browser tests) and the Dart SDK on the PATH. The
// browser comes from CHROME_EXECUTABLE / FIREFOX_EXECUTABLE, else the macOS
// app. Exits 1 when a case fails.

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
};

// ── Arguments ───────────────────────────────────────────────────────────────

function parseArguments(argv) {
  const options = { browser: undefined, only: undefined };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--browser') options.browser = argv[++i];
    else if (argv[i] === '--only') options.only = argv[++i];
    else fail(`unknown argument ${argv[i]}`);
  }
  if (!(options.browser in BROWSERS)) {
    fail('usage: node check.mjs --browser chrome|firefox [--only <text>]');
  }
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
      process.exit(code);
    });
  });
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

  /** The storage mode's name, or `'IN USE'`. */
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
}

class CaseContext {
  constructor(server, browser) {
    this.server = server;
    this.browser = browser;
    /** Page errors and console warnings, for the failure report. */
    this.errors = [];
    this.console = [];
  }

  /** Whether pages loaded from now on are served with the isolation headers. */
  set isolated(value) {
    this.server.isolated = value;
  }

  /**
   * Opens a tab in the case's profile and loads the page.
   * `beforeLoad` runs in the page before any of its own script.
   */
  async tab({ beforeLoad } = {}) {
    const page = await withLimit(this.browser.newPage(), 'opening a tab');
    page.on('pageerror', (error) => this.errors.push(String(error?.stack ?? error)));
    page.on('console', (message) => {
      if (['error', 'warn', 'warning'].includes(message.type())) {
        this.console.push(`${message.type()}: ${message.text()}`);
      }
    });
    if (beforeLoad) await page.evaluateOnNewDocument(beforeLoad);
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
    stopIfInterrupted();
    const userDataDir = await mkdtemp(join(tmpdir(), `bge-browser-check-${browser}-`));
    closers.push(own(() => removeFolder(userDataDir), `the profile folder ${userDataDir}`));
    stopIfInterrupted();
    const launched = await launch(browser, userDataDir);
    closers.push(launched.close);
    context = new CaseContext(server, launched.browser);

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
  await Promise.all(Array.from({ length: Math.min(MAX_BROWSERS, cases.length) }, worker));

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
process.exit(exitForSignal ?? (cleanupFailures.length > 0 ? 1 : code));
