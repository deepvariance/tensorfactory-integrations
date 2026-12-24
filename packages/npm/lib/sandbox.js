/**
 * tf sandbox <command>: TensorFactory sandboxes over the API (POST/GET /v1/sandboxes and friends, SPEC.md
 * "Sandbox commands"). Node built-ins only, so it runs from the npm package with no install step and on Windows.
 *
 * The key comes from TENSORFACTORY_API_KEY or the installer's key file and leaves this process only as the
 * Authorization header of a request to the base URL: never printed, never in argv, never in an error message
 * (fetch puts an invalid header value in its error text, so the key is checked before it reaches fetch).
 * Redirects are refused so the header cannot follow one to another host. No retries: a create is not idempotent.
 * ssh, run and create's command form talk to one program in the sandbox over a WebSocket (lib/attach.js).
 */
'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { commandName } = require('./name.js');
const attach = require('./attach.js');

const DEFAULT_BASE_URL = 'https://api.tensorfactory.ai/v1';
const VERSION = require('../package.json').version;
const USER_AGENT = `tensorfactory-cli/${VERSION}`;
// An id goes into the URL path: plain characters only, so `..` or `/` cannot reach another route.
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const KEY_RE = /^[\x21-\x7e]+$/;
const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]']);
// What create opens in a terminal (--open). omp and pi are tools the create call installs first.
const HARNESSES = { opencode: ['opencode'], omp: ['omp'], pi: ['pi'], shell: ['bash', '-l'], none: null };
const NAMES = { opencode: 'OpenCode', omp: 'omp', pi: 'pi', shell: 'a shell' };
// A first word that names one of these takes the local file as its second word.
const INTERPRETERS = new Set(['python', 'python3', 'node', 'bash', 'sh']);
const RUNNERS = { '.py': 'python3', '.js': 'node', '.mjs': 'node', '.cjs': 'node', '.sh': 'bash' };
const MAX_UPLOAD = 50 * 1024 * 1024;
const TERM_RE = /^[A-Za-z0-9._+-]{1,64}$/;

/** A stop with an exit code and a message. `body` is the API's JSON answer, when there was one (shown with --json). */
class Exit extends Error {
  constructor(code, message, body) {
    super(message);
    this.code = code;
    this.body = body;
  }
}

function usageError(message) {
  return new Exit(2, `${message}\nSee: ${me()} sandbox --help`);
}

/** How hints name this command: the name it was started by (lib/name.js). */
function me() {
  return commandName(process.env, process.argv[1]);
}

/** Name the login command that saves a key for future sandbox requests. */
function signIn() {
  return `Run: ${me()} login`;
}

function help() {
  const n = me();
  return `Usage: ${n} sandbox <command> [options]

A microVM with OpenCode inside. By default it reaches only TensorFactory's API and the hosts you allow.
For now --allow takes GitHub, PyPI and npm hosts, listed at https://tensorfactory.ai/docs/guides/sandboxes/

Commands:
  create [--size s|m|l|xl] [--model <id>] [--name <name>] [--allow <host>]... [--idle <seconds>] [--tools <a,b>]
         [--open opencode|omp|pi|shell|none] [-- <file or program> [args]...]
                                   Start a sandbox. By default size m, stopped after 300 s idle.
                                   Size xl comes later.
                                   --tools installs security tools at create (trivy, gitleaks, ...)
                                   In a terminal it then opens OpenCode in it, or what --open names.
                                   With a file or program after '--' it runs that, then stops the sandbox.
                                   Otherwise it prints the sandbox
  list                             Your sandboxes, running ones first
  get <id>                         One sandbox
  ssh <id> [-- <program> [args]...]
                                   A live terminal in the sandbox, bash -l unless you name a program.
                                   A stopped sandbox is resumed first
  run <id> <file or program> [args]...
                                   Run a program in the sandbox, or a local file uploaded to /workspace.
                                   Its output and exit code are yours, and so is your stdin when it is
                                   not a terminal. A stopped sandbox is resumed first
  exec <id> [--cwd <path>] [--timeout <s>] -- <command>...
                                   Run a command and exit with its exit code. Each word reaches the
                                   sandbox as one argument. For pipes or redirects: -- sh -c '<script>'
  stop <id>                        Stop it. A stopped sandbox is not charged
  resume <id>                      Start a stopped sandbox again
  rm <id>                          Delete it

Every command but ssh and run takes --json to print the API's answer unchanged.

Sign in with: ${n} login (or set TENSORFACTORY_API_KEY)
API address: TENSORFACTORY_BASE_URL (default ${DEFAULT_BASE_URL})
`;
}

/** Shell-quotes one word for the sandbox's sh: plain words stay as they are, anything else goes in single quotes. */
function shellQuote(word) {
  if (/^[A-Za-z0-9_@%+=:,./-]+$/.test(word)) return word;
  return `'${word.replace(/'/g, `'\\''`)}'`;
}

/** Text from the API shown in a terminal: control characters dropped so a name cannot move the cursor or recolour. */
function clean(value) {
  if (value === null || value === undefined || value === '') return '-';
  return String(value).replace(/[\u0000-\u001f\u007f-\u009f]/g, '');
}

function baseUrl() {
  const raw = process.env.TENSORFACTORY_BASE_URL || DEFAULT_BASE_URL;
  let u;
  try {
    u = new URL(raw);
  } catch {
    throw new Exit(1, `TENSORFACTORY_BASE_URL is not a URL: ${clean(raw)}`);
  }
  // Plain http would send the key unencrypted: allowed only to this machine, for local testing.
  if (!(u.protocol === 'https:' || (u.protocol === 'http:' && LOOPBACK.has(u.hostname)))) {
    throw new Exit(1, 'TENSORFACTORY_BASE_URL must be an https address (http only for localhost).');
  }
  if (u.username || u.password || u.search || u.hash) {
    throw new Exit(1, 'TENSORFACTORY_BASE_URL must be a plain address, with no user, query or fragment.');
  }
  const base = u.href.replace(/\/+$/, '');
  if (u.hostname !== 'api.tensorfactory.ai' && u.hostname !== 'tensorfactory.ai') {
    process.stderr.write(`tensorfactory: note: TENSORFACTORY_BASE_URL is ${base}, so your API key is sent there.\n`);
  }
  return base;
}

function apiKey() {
  let key = process.env.TENSORFACTORY_API_KEY || '';
  if (!key) {
    const file = path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'tensorfactory', 'api_key');
    let st;
    try {
      st = fs.lstatSync(file);
    } catch {
      st = null;
    }
    if (st && !st.isFile()) throw new Exit(1, `${file} isn't a plain file, so I won't use it.`);
    if (st) key = fs.readFileSync(file, 'utf8');
  }
  key = key.trim();
  if (!key) throw new Exit(1, `Not signed in. ${signIn()}`);
  if (!KEY_RE.test(key)) throw new Exit(1, `The API key has characters a key cannot have. ${signIn()}`);
  return key;
}

/** One API call. Answers {status, text, json}; json is null when the body is not JSON. */
async function request(ctx, method, route, body, timeoutMs, onTimeout = '') {
  const headers = { authorization: `Bearer ${ctx.key}`, accept: 'application/json', 'user-agent': USER_AGENT };
  if (body !== undefined) headers['content-type'] = 'application/json';
  let res;
  let text;
  try {
    res = await fetch(ctx.base + route, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(timeoutMs),
    });
    text = await res.text();
  } catch (err) {
    const code = err && err.cause && typeof err.cause.code === 'string' ? clean(err.cause.code) : 'network error';
    const why = err && err.name === 'TimeoutError' ? `no answer in ${Math.round(timeoutMs / 1000)} s` : code;
    const hint = err && err.name === 'TimeoutError' && onTimeout ? ` ${onTimeout}` : '';
    throw new Exit(1, `Couldn't reach ${ctx.base}: ${why}.${hint}`);
  }
  let json = null;
  try {
    json = JSON.parse(text);
  } catch {
    json = null;
  }
  return { status: res.status, text, json };
}

async function call(ctx, method, route, body, timeoutMs = 60_000, onTimeout = '') {
  const r = await request(ctx, method, route, body, timeoutMs, onTimeout);
  const ok = r.status >= 200 && r.status < 300;
  if (ok && r.json) return r;
  if (ok) throw new Exit(1, `TensorFactory sent an unexpected reply (not JSON) with HTTP ${r.status}.`);
  return fail(ctx, route, r);
}

/** Throws the Exit for an answer that is not a success: the API's message when it sent one. */
async function fail(ctx, route, r) {
  // A proxy that rejects a request may echo its Authorization header: an error body never shows the key.
  const hide = (s) => s.split(ctx.key).join('[your key]');
  const answer = r.json ? hide(r.text) : undefined;
  if (r.status === 404 && (route === '/sandboxes' || (await closed(ctx)))) {
    throw new Exit(1, 'Sandboxes are not available on this account yet.', answer);
  }
  const e = r.json && r.json.error;
  if (e && typeof e.message === 'string') {
    const wait = Number.isInteger(e.retry_after_s) ? ` Try again in ${e.retry_after_s} s.` : '';
    throw new Exit(1, `${clean(hide(e.message))}${wait}`, answer);
  }
  throw new Exit(1, `TensorFactory answered HTTP ${r.status}.`, answer);
}

/** A 404 on one sandbox means either "no such id" or "the feature is closed for you": the list route tells which. */
async function closed(ctx) {
  const r = await request(ctx, 'GET', '/sandboxes', undefined, 30_000);
  return r.status === 404;
}

function withNewline(text) {
  return text.endsWith('\n') ? text : `${text}\n`;
}

function seconds(ms) {
  return Number.isFinite(ms) ? `${(ms / 1000).toFixed(2)} s` : '-';
}

function price(usd) {
  return Number.isFinite(usd) ? `$${usd} an hour` : '-';
}

function rows(pairs) {
  const w = Math.max(...pairs.map(([k]) => k.length));
  return pairs.map(([k, v]) => `${k.padEnd(w)}  ${v}`).join('\n') + '\n';
}

function describe(s) {
  const pairs = [
    ['id', clean(s.id)],
    ['status', clean(s.status)],
    ['size', clean(s.size)],
    ['model', clean(s.model)],
    ['price', price(s.price_per_hour_usd)],
    ['ready in', seconds(s.ready_ms)],
  ];
  if (s.name) pairs.splice(1, 0, ['name', clean(s.name)]);
  if (Array.isArray(s.allow_hosts) && s.allow_hosts.length) pairs.push(['allows', s.allow_hosts.map(clean).join(', ')]);
  if (Number.isFinite(s.idle_timeout_s)) pairs.push(['idle stop', `${s.idle_timeout_s} s`]);
  pairs.push(['created', clean(s.created_at)]);
  if (s.error) pairs.push(['error', clean(s.error)]);
  return rows(pairs);
}

function table(list) {
  if (!list.length) return 'No sandboxes.\n';
  const head = ['ID', 'STATUS', 'SIZE', 'MODEL', 'NAME', 'CREATED'];
  const body = list.map((s) => [s.id, s.status, s.size, s.model, s.name, s.created_at].map(clean));
  const w = head.map((h, i) => Math.max(h.length, ...body.map((r) => r[i].length)));
  return [head, ...body].map((r) => r.map((c, i) => (i === r.length - 1 ? c : c.padEnd(w[i]))).join('  ')).join('\n') + '\n';
}

function wholeNumber(flag, value) {
  if (value === undefined) return undefined;
  if (!/^[0-9]{1,9}$/.test(value)) throw usageError(`${flag} must be a whole number of seconds.`);
  return Number(value);
}

function oneId(positionals, command) {
  if (positionals.length !== 1) throw usageError(`${command} needs exactly one sandbox id.`);
  const id = positionals[0];
  if (!ID_RE.test(id)) throw usageError(`'${clean(id)}' is not a sandbox id.`);
  return id;
}

function parse(args, options) {
  try {
    return parseArgs({ args, options: { json: { type: 'boolean' }, help: { type: 'boolean', short: 'h' }, ...options }, allowPositionals: true, strict: true });
  } catch (err) {
    throw usageError(err.message);
  }
}

function print(ctx, r, human) {
  process.stdout.write(ctx.json ? withNewline(r.text) : human(r.json));
}

/** Runs a shell command line in the sandbox, writes its output to ours, answers its exit code. */
async function exec(ctx, id, command, cwd, timeoutS) {
  const body = { command };
  if (cwd !== undefined) body.cwd = cwd;
  if (timeoutS !== undefined) body.timeout_s = timeoutS;
  // The API stops the command at timeout_s (default 120) and answers 504: wait a minute past that for the answer.
  const r = await call(ctx, 'POST', `/sandboxes/${id}/exec`, body, ((timeoutS ?? 120) + 60) * 1000);
  const out = r.json;
  if (ctx.json) {
    process.stdout.write(withNewline(r.text));
  } else {
    if (typeof out.stdout === 'string') process.stdout.write(out.stdout);
    if (typeof out.stderr === 'string') process.stderr.write(out.stderr);
    if (out.truncated) process.stderr.write('tensorfactory: the output was cut at 1 MiB per stream.\n');
  }
  return exitCode(out.exit_code);
}

function exitCode(code) {
  return Number.isInteger(code) && code >= 0 && code <= 255 ? code : 1;
}

/** Both ends are a terminal: what ssh needs, and what makes create open a harness. */
function terminal() {
  return Boolean(process.stdin.isTTY && process.stdout.isTTY);
}

/**
 * What run (and create's command) runs: {command, args}, plus {file, remote} when a local file is uploaded first.
 * null for anything that is neither a local file nor a program name (the old prompt form).
 */
function plan(words) {
  const [first, ...rest] = words;
  const at = INTERPRETERS.has(first) && rest.length ? 1 : 0;
  const local = words[at];
  let st = null;
  try {
    st = fs.statSync(local);
  } catch {
    st = null;
  }
  if (st && st.isFile()) {
    if (st.size > MAX_UPLOAD) throw new Exit(1, `${clean(local)} is larger than 50 MB, the most run uploads.`);
    const remote = `/workspace/${path.basename(local)}`;
    const after = words.slice(at + 1);
    if (at === 1) return { file: local, remote, command: first, args: [remote, ...after] };
    const runner = RUNNERS[path.extname(local).toLowerCase()];
    if (runner) return { file: local, remote, command: runner, args: [remote, ...after] };
    return { file: local, remote, command: 'sh', args: ['-c', 'chmod +x "$0" && exec "$0" "$@"', remote, ...after] };
  }
  if (!first || /\s/.test(first)) return null;
  return { file: null, command: first, args: rest };
}

/** Opens GET /sandboxes/{id}/attach, null when a signal came first (guarded). An answer other than 101 is shown as any other API error. */
async function connectAttach(ctx, id) {
  if (ctx.halted) return null;
  const route = `/sandboxes/${id}/attach`;
  ctx.ws = null;
  ctx.opening = new AbortController();
  let r;
  try {
    r = await attach.open(ctx.base + route, { authorization: `Bearer ${ctx.key}`, 'user-agent': USER_AGENT }, 60_000, ctx.opening.signal);
  } catch (err) {
    if (ctx.halted) return null;
    throw new Exit(1, `Couldn't reach ${ctx.base}: ${err && typeof err.code === 'string' ? clean(err.code) : 'network error'}.`);
  }
  if (r.socket) {
    ctx.ws = r.socket;
    return r.socket;
  }
  let json = null;
  try {
    json = JSON.parse(r.text);
  } catch {
    json = null;
  }
  return fail(ctx, route, { status: r.status, text: r.text, json });
}

/** The exit code of a finished session, or the Exit for an error from the API or a lost connection. */
function outcome(id, r) {
  if (r.error !== undefined) throw new Exit(1, clean(r.error));
  if (r.lost) throw new Exit(1, `Connection lost. The sandbox may still be running: ${me()} sandbox ssh ${id}`);
  return exitCode(r.code);
}

/** The sandbox, resumed first when it is stopped, with one line saying so. */
async function running(ctx, id) {
  const s = (await call(ctx, 'GET', `/sandboxes/${id}`)).json;
  if (s.status !== 'stopped') return s;
  process.stderr.write(`Sandbox ${id} is stopped. Resuming it.\n`);
  ctx.started = (await orSay(charged(s, 'may still run'), () => call(ctx, 'POST', `/sandboxes/${id}/resume`, undefined, 120_000))).json;
  return ctx.started;
}

/** For a sandbox this command started: that it `runs` and is charged, when it stops by itself and how to stop it. */
function charged(s, runs) {
  return `Sandbox ${clean(s.id)} ${runs} and is charged until it is idle for ${clean(s.idle_timeout_s)} s. Stop it now: ${me()} sandbox stop ${clean(s.id)}\n`;
}

/** After a failure: `charged` for the sandbox this command started (ctx.started), '' when the API says it does not run. */
async function leftRunning(ctx) {
  let now = null;
  try {
    now = (await call(ctx, 'GET', `/sandboxes/${ctx.started.id}`, undefined, 10_000)).json;
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
  }
  return now && now.status !== 'running' ? '' : charged(ctx.started, now ? 'runs' : 'may still run');
}

/** Runs `work` with SIGINT, SIGTERM and SIGHUP caught: `on` gets the exit code each stands for, 128 plus its number. */
async function catching(on, work) {
  const onSignal = (signal, number) => on(128 + number);
  for (const s of attach.SIGNALS) process.on(s, onSignal);
  try {
    return await work();
  } finally {
    for (const s of attach.SIGNALS) process.off(s, onSignal);
  }
}

/** Runs `work`. A signal meanwhile prints `text` and ends this command. */
function orSay(text, work) {
  return catching((code) => {
    process.stderr.write(text);
    process.exit(code);
  }, work);
}

/**
 * Runs `work` with the signals and a closed output caught. The first of them prints `note`, sets ctx.halted to our exit
 * code and ends the connection, open or opening, and with it the program. More of them change nothing, so `work` can
 * still stop its sandbox.
 */
function guarded(ctx, note, work) {
  const halt = (code) => {
    if (ctx.halted) return;
    ctx.halted = code;
    process.stderr.write(note);
    if (ctx.ws) ctx.ws.close(1000);
    else if (ctx.opening) ctx.opening.abort();
  };
  // for good: what is still written to a closed output would end this process
  for (const stream of [process.stdout, process.stderr]) stream.on('error', () => halt(1));
  return catching(halt, work);
}

/** Uploads a local file to `remote` through attach: sh -c 'cat > "$0"', 8 KiB stdin frames, then close_stdin. */
async function upload(ctx, id, file, remote) {
  const ws = await connectAttach(ctx, id);
  if (!ws) return;
  const r = await attach.session(ws, { type: 'start', command: 'sh', args: ['-c', 'cat > "$0"', remote], tty: false }, {
    ready: () => attach.pump(ws, fs.createReadStream(file, { highWaterMark: attach.CHUNK })),
    stdout: process.stdout,
    stderr: process.stderr,
  });
  if (ctx.halted) return;
  const code = outcome(id, r);
  if (code !== 0) throw new Exit(1, `Couldn't upload ${clean(file)} to ${remote} (exit ${code}).`);
}

/**
 * Runs one program without a tty: its stdout and stderr go to ours, our stdin goes to it when it is not a terminal.
 * Answers its exit code, or ctx.halted when a signal ended it (guarded).
 */
async function runProgram(ctx, id, p) {
  if (p.file) await upload(ctx, id, p.file, p.remote);
  const ws = await connectAttach(ctx, id);
  if (!ws) return ctx.halted;
  const piped = !process.stdin.isTTY;
  try {
    const r = await attach.session(ws, { type: 'start', command: p.command, args: p.args, tty: false }, {
      ready: () => (piped ? attach.pump(ws, process.stdin) : ws.send({ type: 'close_stdin' })),
      stdout: process.stdout,
      stderr: process.stderr,
    });
    return ctx.halted && r.lost ? ctx.halted : outcome(id, r);
  } finally {
    if (piped) process.stdin.destroy();
  }
}

/**
 * Opens `words` with a tty in our terminal. When it ends, says how long the sandbox stays up and how to come back,
 * also after the API ended it (as it does when nothing is typed or printed for the sandbox's idle time). The terminal is
 * already back to normal when anything is printed.
 */
async function openTerminal(ctx, s, words) {
  const id = s.id;
  const ws = await orSay(ctx.started ? charged(s, 'runs') : '', () => connectAttach(ctx, id));
  const term = TERM_RE.test(process.env.TERM || '') ? process.env.TERM : 'xterm-256color';
  const r = await attach.terminal(ws, { type: 'start', command: words[0], args: words.slice(1), tty: true, term });
  const n = me();
  const next = `Stop it now: ${n} sandbox stop ${id}. Open it again: ${n} sandbox ssh ${id}`;
  const back = `The sandbox runs until it is idle for ${clean(s.idle_timeout_s)} s. ${next}`;
  if (r.error !== undefined) {
    ctx.started = null; // said here
    // it may be the sandbox that ended, so this does not say that it runs
    throw new Exit(1, `${clean(r.error)}\nA sandbox stops when it is idle for ${clean(s.idle_timeout_s)} s. ${next}`);
  }
  const code = outcome(id, r);
  process.stderr.write(`${back}\n`);
  return code;
}

/** create's command form: runs the program, then stops the sandbox whatever happened, and says how to come back. */
async function runThenStop(ctx, id, p) {
  process.stderr.write(`Created sandbox ${id}.\n`);
  let code;
  try {
    code = await runProgram(ctx, id, p);
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    process.stderr.write(`${err.message}\n`);
    code = err.code;
  }
  const n = me();
  try {
    await call(ctx, 'POST', `/sandboxes/${id}/stop`, undefined, 120_000);
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    process.stderr.write(`Couldn't stop sandbox ${id}: ${err.message} Stop it: ${n} sandbox stop ${id}\n`);
    return code || 1;
  }
  process.stderr.write(`Stopped sandbox ${id}. It is not charged while stopped, and its files stay. Open it: ${n} sandbox ssh ${id}. Delete it: ${n} sandbox rm ${id}\n`);
  return code;
}

const COMMANDS = {
  async create(ctx, args) {
    const cut = args.indexOf('--');
    const { values, positionals } = parse(cut < 0 ? args : args.slice(0, cut), {
      size: { type: 'string' },
      model: { type: 'string' },
      name: { type: 'string' },
      allow: { type: 'string', multiple: true },
      idle: { type: 'string' },
      tools: { type: 'string' },
      open: { type: 'string' },
    });
    if (values.help) return help();
    if (positionals.length) throw usageError(`create takes options, and a file or program after '--' (got '${clean(positionals[0])}').`);
    const open = values.open ?? 'opencode';
    if (!Object.prototype.hasOwnProperty.call(HARNESSES, open)) throw usageError(`--open takes opencode, omp, pi, shell or none (got '${clean(open)}').`);
    const words = cut < 0 ? null : args.slice(cut + 1);
    if (words && values.json) throw usageError("create takes --json or a command after '--', not both.");
    const p = words && plan(words);
    if (words && !p) throw usageError("create takes a file or a program after '--'.");
    const body = {};
    if (values.size !== undefined) body.size = values.size;
    if (values.model !== undefined) body.model = values.model;
    if (values.name !== undefined) body.name = values.name;
    if (values.allow !== undefined) body.allow_hosts = values.allow;
    if (values.idle !== undefined) body.idle_timeout_s = wholeNumber('--idle', values.idle);
    if (values.tools !== undefined) body.tools = values.tools.split(',').map((t) => t.trim()).filter(Boolean);
    if ((open === 'omp' || open === 'pi') && !(body.tools || []).includes(open)) body.tools = [...(body.tools || []), open];
    Object.assign(ctx, connect());
    // The API answers once the sandbox has started (up to 60 s) and has installed each tool (up to 120 s each).
    // This waits well past that: 120 s plus 600 s a tool.
    const tools = body.tools ? body.tools.length : 0;
    const hint = `The sandbox may still be starting. Check it with: ${me()} sandbox list`;
    const make = () => call(ctx, 'POST', '/sandboxes', body, 120_000 + 600_000 * tools, hint);
    const checked = (id) => {
      if (!ID_RE.test(String(id))) throw new Exit(1, 'TensorFactory sent a sandbox id this command cannot use.');
      return id;
    };
    if (words) return guarded(ctx, 'Stopping the sandbox. This can take a moment.\n', async () => runThenStop(ctx, checked((await make()).json.id), p));
    const r = await orSay(`${hint}\n`, make);
    const s = r.json;
    if (ctx.json || open === 'none' || !terminal()) {
      print(ctx, r, describe);
      return 0;
    }
    checked(s.id);
    ctx.started = s;
    process.stdout.write(rows([['id', s.id], ['price', price(s.price_per_hour_usd)]]));
    process.stderr.write(`Opening ${NAMES[open]}.\n`);
    return openTerminal(ctx, s, HARNESSES[open]);
  },
  async list(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    if (positionals.length) throw usageError('list takes no arguments.');
    Object.assign(ctx, connect());
    const r = await call(ctx, 'GET', '/sandboxes');
    print(ctx, r, (j) => table(Array.isArray(j.sandboxes) ? j.sandboxes : []));
    return 0;
  },
  async get(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    const id = oneId(positionals, 'get');
    Object.assign(ctx, connect());
    print(ctx, await call(ctx, 'GET', `/sandboxes/${id}`), describe);
    return 0;
  },
  async exec(ctx, args) {
    const cut = args.indexOf('--');
    if (cut < 0) {
      if (parse(args, { cwd: { type: 'string' }, timeout: { type: 'string' } }).values.help) return help();
      throw usageError("exec needs the command after '--', for example: exec <id> -- uname -a");
    }
    const { values, positionals } = parse(args.slice(0, cut), { cwd: { type: 'string' }, timeout: { type: 'string' } });
    if (values.help) return help();
    const id = oneId(positionals, 'exec');
    const words = args.slice(cut + 1);
    if (!words.length) throw usageError("exec needs a command after '--'.");
    const timeout = wholeNumber('--timeout', values.timeout);
    Object.assign(ctx, connect());
    return exec(ctx, id, words.map(shellQuote).join(' '), values.cwd, timeout);
  },
  async ssh(ctx, args) {
    const cut = args.indexOf('--');
    const { values, positionals } = parse(cut < 0 ? args : args.slice(0, cut), {});
    if (values.help) return help();
    const id = oneId(positionals, 'ssh');
    if (values.json) throw usageError('ssh takes no --json.');
    const words = cut < 0 ? ['bash', '-l'] : args.slice(cut + 1);
    if (!words.length) throw usageError("ssh needs a program after '--'.");
    if (!terminal()) throw usageError(`ssh needs a terminal. Without one: ${me()} sandbox run ${id} <file or program>`);
    Object.assign(ctx, connect());
    return openTerminal(ctx, await running(ctx, id), words);
  },
  // Everything after the id belongs to the program, so its own options (python3 -c ...) are not read here.
  async run(ctx, args) {
    if (args[0] === '--help' || args[0] === '-h') return help();
    const [id, ...rest] = args;
    if (id === undefined) throw usageError('run needs a sandbox id and a file or program.');
    if (!ID_RE.test(id)) throw usageError(`'${clean(id)}' is not a sandbox id.`);
    const words = rest[0] === '--' ? rest.slice(1) : rest;
    if (!words.length) throw usageError('run needs a file or a program after the sandbox id.');
    const p = plan(words);
    if (!p) throw new Exit(2, `run takes a file or a program. To talk to OpenCode: ${me()} sandbox ssh ${id} -- opencode`);
    Object.assign(ctx, connect());
    await running(ctx, id);
    return guarded(ctx, '', async () => {
      const code = await runProgram(ctx, id, p);
      if (ctx.started) process.stderr.write(charged(ctx.started, 'runs'));
      return code;
    });
  },
  stop: (ctx, args) => change(ctx, args, 'stop', 'POST', '/stop'),
  resume: (ctx, args) => change(ctx, args, 'resume', 'POST', '/resume'),
  rm: (ctx, args) => change(ctx, args, 'rm', 'DELETE', ''),
};

async function change(ctx, args, command, method, suffix) {
  const { values, positionals } = parse(args, {});
  if (values.help) return help();
  const id = oneId(positionals, command);
  Object.assign(ctx, connect());
  const r = await call(ctx, method, `/sandboxes/${id}${suffix}`, undefined, 120_000);
  print(ctx, r, (s) => `${clean(s.id)}  ${clean(s.status)}\n`);
  return 0;
}

/** The key and address are read only once a command is known to need them, so --help works signed out. */
function connect() {
  const key = apiKey();
  return { base: baseUrl(), key };
}

/**
 * Entry point: argv after `sandbox`. Answers the exit code; the caller sets process.exitCode.
 * An error is printed once: with --json as JSON on stdout (the API's own answer when it sent one), else on stderr.
 */
async function main(argv) {
  const [command, ...args] = argv;
  const cut = args.indexOf('--');
  // run hands every word after its id to the program, so a --json there is the program's.
  const own = command === 'run' ? [] : cut < 0 ? args : args.slice(0, cut);
  const ctx = { json: own.includes('--json') };
  try {
    if (command === undefined || command === '--help' || command === '-h' || command === 'help') {
      process.stdout.write(help());
      return 0;
    }
    const fn = Object.prototype.hasOwnProperty.call(COMMANDS, command) ? COMMANDS[command] : null;
    if (!fn) throw usageError(`I don't know the sandbox command '${clean(command)}'.`);
    const result = await fn(ctx, args);
    if (typeof result === 'string') {
      process.stdout.write(result);
      return 0;
    }
    return result;
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    if (ctx.json) process.stdout.write(withNewline(err.body ?? JSON.stringify({ error: { type: 'cli', message: err.message } })));
    else process.stderr.write(`${err.message}\n${ctx.started ? await leftRunning(ctx) : ''}`);
    return err.code;
  }
}

module.exports = { main, shellQuote };
