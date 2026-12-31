/**
 * tf sandbox <command>: TensorFactory sandboxes over the API (POST/GET /v1/sandboxes and friends, SPEC.md
 * "Sandbox commands"). Node built-ins only, so it runs from the npm package with no install step and on Windows.
 *
 * The key comes from TENSORFACTORY_API_KEY or the installer's key file and leaves this process only as the
 * Authorization header of a request to the base URL: never printed, never in argv, never in an error message
 * (fetch puts an invalid header value in its error text, so the key is checked before it reaches fetch).
 * Redirects are refused so the header cannot follow one to another host. No retries: a create is not idempotent.
 * ssh, run, cp and create's command form talk to one program in the sandbox over a WebSocket (lib/attach.js).
 */
'use strict';
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { StringDecoder } = require('node:string_decoder');
const { parseArgs } = require('node:util');
const { commandName } = require('./name.js');
const attach = require('./attach.js');

const DEFAULT_BASE_URL = 'https://api.tensorfactory.ai/v1';
const SETTINGS_URL = 'https://tensorfactory.ai/settings/sandbox-configuration';
const VERSION = require('../package.json').version;
const USER_AGENT = `tensorfactory-cli/${VERSION}`;
// An id goes into the URL path: plain characters only, so `..` or `/` cannot reach another route.
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
// What a command takes as an id. Any other word is a sandbox's name (find): the API refuses names that start with sbx_.
const SANDBOX_ID = /^sbx_[A-Za-z0-9_-]{1,124}$/;
const KEY_RE = /^[\x21-\x7e]+$/;
const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]']);
// What run and create open in a terminal (--open). omp and pi are tools the create call installs first.
const HARNESSES = { opencode: ['opencode'], omp: ['omp'], pi: ['pi'], shell: ['bash', '-l'], none: null };
const NAMES = { opencode: 'OpenCode', omp: 'omp', pi: 'pi', shell: 'a shell' };
// run <one of these> in a terminal opens it, as --open does.
const AGENTS = ['opencode', 'omp', 'pi'];
// A first word that names one of these takes the local file as its second word.
const INTERPRETERS = new Set(['python', 'python3', 'node', 'bash', 'sh']);
const RUNNERS = { '.py': 'python3', '.js': 'node', '.mjs': 'node', '.cjs': 'node', '.sh': 'bash' };
const MAX_UPLOAD = 50 * 1024 * 1024;
// The terminals a sandbox knows. Another one (Ghostty, Kitty, Alacritty) goes as xterm-256color, which they all follow:
// tmux, less and others refuse a name they do not know.
const TERMS = /^((xterm|screen|tmux)(-256color)?|xterm-color|linux|vt100|vt220|dumb)$/;
// The options that make a sandbox, for run and create.
const MAKE = {
  size: { type: 'string' },
  model: { type: 'string' },
  name: { type: 'string' },
  allow: { type: 'string', multiple: true },
  idle: { type: 'string' },
  tools: { type: 'string' },
  open: { type: 'string' },
};
// The longest idle time the API takes: a program in the background does not keep its sandbox awake.
const BACKGROUND_IDLE_S = 3600;
// A stop takes the API 20 to 35 s, and it finishes one whose caller has left. A refusal comes well within this time.
const STOP_MS = 3_000;
// Starts "$@" in tmux's session bg, each program in a window of its own that stays when the program ends, so attach shows
// its last output. One that ends within a second is reported: `ended <exit code>`, then what it printed. env, because
// tmux gives a single word to a shell. 127: a sandbox made before the image had tmux. 126: tmux did not start it.
// Ctrl-Z leaves a coding agent running, as Ctrl-B, then D, does: it would pause itself, and no shell could wake it.
const BACKGROUND = `command -v tmux >/dev/null || exit 127
set -- env "$@"
if tmux has-session -t =bg 2>/dev/null; then tmux new-window -t =bg: -c /workspace "$@"
else tmux start-server \\; set -g remain-on-exit on \\; set -g status off \\; set -g mouse on \\; set -g window-size latest \\; bind -n C-z if -F '#{m/r:^env ([^ ]*/)?(opencode|omp|pi)( |$),#{pane_start_command}}' detach-client 'send-keys C-z' \\; new-session -d -s bg -x 120 -y 32 -c /workspace "$@"
fi || exit 126
sleep 1
[ "$(tmux display -p -t =bg: '#{pane_dead}')" = 1 ] || exit 0
tmux display -p -t =bg: 'ended #{pane_dead_status}'
tmux capture-pane -p -S - -t =bg: | sed '/^$/d;/^Pane is dead/d' | tail -n 20`;
const NO_TMUX = 'This sandbox was made before programs could run in the background. Make a new one.';
// -u: the image sets no UTF-8 locale, and tmux would draw underscores for a program's lines and symbols.
const ATTACH = ['sh', '-c', `command -v tmux >/dev/null || { echo '${NO_TMUX}'; exit 1; }; tmux has-session -t =bg || { echo 'Nothing was started in the background here.'; exit 1; }; exec tmux -u attach -t =bg`];

// cp: packs one file or folder, under its own name, a link as what it points to. 66: there is none. 67: a link to /.
const PACK = '[ -e "$0" ] || exit 66; p=$(realpath -- "$0") || exit 2; [ "$p" != / ] || exit 67; cd -- "$(dirname -- "$p")" && exec tar -czf - -- "$(basename -- "$p")"';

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

/** What to run next, under a message: each [what, command] on a line of its own, so a command can be copied whole. */
function steps(...pairs) {
  const w = Math.max(...pairs.map(([what]) => what.length));
  return `\n\n${pairs.map(([what, command]) => `  ${what.padEnd(w)}   ${command}`).join('\n')}`;
}

/** Name the login command that saves a key for future sandbox requests. */
function signIn() {
  return steps(['Sign in', `${me()} login`]);
}

/** A sandbox's idle time as people say it: 5 minutes, or 90 seconds. */
function idleTime(s) {
  const n = s.idle_timeout_s;
  if (!Number.isInteger(n / 60)) return `${clean(n)} seconds`;
  return n === 60 ? '1 minute' : `${n / 60} minutes`;
}

function help() {
  const n = me();
  return `Usage: ${n} sandbox <command> [options]

A microVM with OpenCode inside. By default it reaches only TensorFactory's API and the hosts you allow.
For now --allow takes GitHub, PyPI and npm hosts, listed at https://tensorfactory.ai/docs/guides/sandboxes/

  ${n} sandbox run                 A new sandbox, with OpenCode open in your terminal. Leaving it stops the sandbox.
                                 Choose your own defaults at ${SETTINGS_URL}
  ${n} sandbox run job.py          Run a file or a program in a new sandbox, then delete it
  ${n} sandbox run --bg opencode   Start a program in the background and leave it running
  ${n} sandbox attach sleepy-otter Go into that program. Ctrl-B, then D, leaves it running
  ${n} sandbox ssh sleepy-otter    A terminal in a sandbox you have

Commands:
  run [options] [<file or program> [args]...]
                         A local file is uploaded to /workspace first. Output, exit code and piped input are yours.
                         Without one it opens OpenCode. Leaving it stops the sandbox, which also ends ssh and attach
                         in other terminals
      --open omp|pi|shell    Open this in place of OpenCode
      --bg                   Start the program in the background. attach shows it
      --in <name>            Use a sandbox you have. One that runs already is left running
      --keep                 At the end, stop the new sandbox in place of deleting it
      --rm                   When you leave it, delete the new sandbox in place of stopping it. The files of ssh and
                             attach in other terminals go too
      --name <name>          Your own name. Without it a new sandbox gets a random one
      --size s|m|l           0.5, 1 or 2 cores (your own default, else m). xl comes later
      --allow <host>         A host it may reach. Repeat it for more
      --idle <seconds>       It stops after this long with nothing going on (your own default, else 300.
                             With --bg 3600)
      --tools <a,b>          Security tools to install (trivy, gitleaks, ...)
      --model <id>           The model OpenCode starts on
  attach <name>          Go into the program run --bg started. Ctrl-B, then D, leaves it running
  ssh <name> [-- <program> [args]...]
                         A new terminal, bash unless you name a program
  exec <name> [--cwd <path>] [--timeout <s>] -- <command>...
                         Run one command, for scripts. For pipes or redirects: -- sh -c '<script>'
  cp <name>:<path> [<here>]
                         Copy a file or folder out of a sandbox to this computer, into the current folder unless you
                         name a place. A path without a / at the start is in /workspace. A stopped sandbox is resumed
                         for the copy and stopped again. This needs tar here: macOS, Linux and Windows have it
  create [options]       Make a sandbox and open it, as run does. In a script, or with --open none or --json,
                         it only prints it
  list, get <name>       Your sandboxes, or one of them
  stop, resume <name>    A stopped sandbox is not charged. Its files stay until it is deleted, which can be 7 days
                         after it was made. A program in the background goes on after a resume. attach, ssh, cp
                         and run --in resume it first
  rm <name>              Delete it
  settings               What a new sandbox gets without options, and its price

<name> is a sandbox's name or its id. Every command but run, attach, ssh and cp takes --json to print the API's answer unchanged.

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
  if (!key) throw new Exit(1, `Not signed in.${signIn()}`);
  if (!KEY_RE.test(key)) throw new Exit(1, `The API key has characters a key cannot have.${signIn()}`);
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
    const late = Boolean(err && err.name === 'TimeoutError');
    throw Object.assign(new Exit(1, `Couldn't reach ${ctx.base}: ${why}.${late && onTimeout ? ` ${onTimeout}` : ''}`), { late });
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
    throw Object.assign(new Exit(1, `${clean(hide(e.message))}${wait}`, answer), { gone: r.status === 404 });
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
  if (s.name) pairs.unshift(['name', clean(s.name)]);
  if (Array.isArray(s.allow_hosts) && s.allow_hosts.length) pairs.push(['allows', s.allow_hosts.map(clean).join(', ')]);
  if (Number.isFinite(s.idle_timeout_s)) pairs.push(['idle stop', `${s.idle_timeout_s} s`]);
  pairs.push(['created', clean(s.created_at)]);
  if (s.error) pairs.push(['error', clean(s.error)]);
  return rows(pairs);
}

function table(list) {
  if (!list.length) return 'No sandboxes.\n';
  const head = ['NAME', 'STATUS', 'SIZE', 'MODEL', 'CREATED', 'ID'];
  const body = list.map((s) => [s.name, s.status, s.size, s.model, s.created_at, s.id].map(clean));
  const w = head.map((h, i) => Math.max(h.length, ...body.map((r) => r[i].length)));
  return [head, ...body].map((r) => r.map((c, i) => (i === r.length - 1 ? c : c.padEnd(w[i]))).join('  ')).join('\n') + '\n';
}

function wholeNumber(flag, value) {
  if (value === undefined) return undefined;
  if (!/^[0-9]{1,9}$/.test(value)) throw usageError(`${flag} must be a whole number of seconds.`);
  return Number(value);
}

function oneName(positionals, command) {
  if (positionals.length !== 1 || !positionals[0]) throw usageError(`${command} needs exactly one sandbox name.`);
  return positionals[0];
}

/** How messages name a sandbox: its name when it has one, else its id, ready to paste into a shell. */
function label(s) {
  return shellQuote(clean(s.name || s.id));
}

/** A sandbox from the API, its id fit for a URL path. */
function checked(s) {
  if (!s || !ID_RE.test(String(s.id))) throw new Exit(1, 'TensorFactory sent a sandbox id this command cannot use.');
  return s;
}

/** The sandbox a command names: {id} for an id, else the one of the account's list with that name. */
async function find(ctx, word) {
  if (SANDBOX_ID.test(word)) return { id: word };
  const { sandboxes } = (await call(ctx, 'GET', '/sandboxes')).json;
  const named = (Array.isArray(sandboxes) ? sandboxes : []).filter((s) => s && s.name === word);
  // one that failed to start keeps its name in the list, and only counts when no other has it
  const live = named.filter((s) => s.status !== 'failed');
  const hits = live.length ? live : named;
  if (hits.length > 1) throw new Exit(1, `${hits.length} sandboxes are named ${clean(word)}. Use an id: ${hits.map((s) => clean(s.id)).join(' or ')}`);
  if (!hits.length) throw new Exit(1, `You have no sandbox named ${clean(word)}.${steps(['See them', `${me()} sandbox list`])}`);
  return checked(hits[0]);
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

/** Whether a program ended by itself: past 128 a signal killed it, and -1 stands for no exit code at all. */
const byItself = (code) => code >= 0 && code <= 128;

/** Both ends are a terminal: what ssh and run's OpenCode need, and what makes create open a harness. */
function terminal() {
  return Boolean(process.stdin.isTTY && process.stdout.isTTY);
}

/**
 * What run runs: {command, args}, plus {file, remote} when a local file is uploaded first.
 * null for anything that is neither a local file nor a program name (a prompt).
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
    try {
      fs.accessSync(local, fs.constants.R_OK);
    } catch {
      throw new Exit(1, `Couldn't read ${clean(local)}.`);
    }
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
function outcome(s, r) {
  if (r.error !== undefined) throw new Exit(1, clean(r.error));
  if (r.lost) throw new Exit(1, `Connection lost. The sandbox may still be running.${steps(['Go back to it', `${me()} sandbox ssh ${label(s)}`])}`);
  return Number.isInteger(r.code) ? r.code : -1;
}

/** The sandbox `word` names, resumed first when it is stopped, with one line saying so. */
async function running(ctx, word) {
  const found = await find(ctx, word);
  const s = found.status ? found : checked((await call(ctx, 'GET', `/sandboxes/${found.id}`)).json);
  if (s.status !== 'stopped') return s;
  process.stderr.write(`Sandbox ${label(s)} is stopped. Resuming it.\n`);
  ctx.started = checked((await orSay(charged(s, 'may still run'), () => call(ctx, 'POST', `/sandboxes/${s.id}/resume`, undefined, 120_000))).json);
  return ctx.started;
}

/**
 * Stops a sandbox and says how that went, without waiting more than STOP_MS for the answer. `open` is the command that
 * opens it again. Answers false when it may still run, or when it and its files are lost.
 */
async function stopSoon(ctx, s, open) {
  const it = label(s);
  const stopIt = steps(['Stop it', `${me()} sandbox stop ${it}`]);
  let now;
  let stopping = false;
  try {
    now = (await call(ctx, 'POST', `/sandboxes/${s.id}/stop`, undefined, STOP_MS)).json;
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    now = err.gone ? { status: 'deleted' } : await look(ctx, s, STOP_MS);
    // without an answer to this either, the stop may never have reached the API
    if (err.late && !now) {
      process.stderr.write(`Sandbox ${it} may still be running: ${err.message}${stopIt}\n`);
      return false;
    }
    stopping = err.late && now.status === 'running';
    // somebody may have stopped it already, which also ends the connection
    if (!stopping && !['stopped', 'failed', 'deleted'].includes(now?.status)) {
      process.stderr.write(`Couldn't stop sandbox ${it}: ${err.message}${stopIt}\n`);
      return false;
    }
  }
  if (now.status === 'deleted') {
    process.stderr.write(`Sandbox ${it} was deleted meanwhile.\n`);
    return true;
  }
  if (now.status === 'failed') {
    process.stderr.write(`Sandbox ${it} is lost, and its files with it.\n`);
    return false;
  }
  process.stderr.write(`${stopping ? `Stopping sandbox ${it}. This can take a minute.` : `Stopped sandbox ${it}.`}${steps(['Open it', open], ['Delete it', `${me()} sandbox rm ${it}`])}

It costs nothing while stopped.
Its files stay until it is deleted, which can be 7 days after it was made.
${stopping ? `If the stop fails, it stops by itself after ${idleTime(s)} idle.\n` : ''}`);
  return true;
}

/** For a sandbox this command started: that it `runs` and is charged, when it stops by itself and how to stop it. */
function charged(s, runs) {
  return `Sandbox ${label(s)} ${runs} and is charged until it is idle for ${idleTime(s)}.${steps(['Stop it now', `${me()} sandbox stop ${label(s)}`])}\n`;
}

/** The sandbox as the API sees it now, null without an answer. */
async function look(ctx, s, timeoutMs = 10_000) {
  try {
    return (await call(ctx, 'GET', `/sandboxes/${s.id}`, undefined, timeoutMs)).json;
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    return err.gone ? { status: 'deleted' } : null;
  }
}

/** After a failure: `charged` for the sandbox this command started (ctx.started), '' when the API says it does not run. */
async function leftRunning(ctx) {
  const now = await look(ctx, ctx.started);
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
async function upload(ctx, s, file, remote) {
  const ws = await connectAttach(ctx, s.id);
  if (!ws) return;
  const r = await attach.session(ws, { type: 'start', command: 'sh', args: ['-c', 'cat > "$0"', remote], tty: false }, {
    ready: () => attach.pump(ws, fs.createReadStream(file, { highWaterMark: attach.CHUNK })),
    stdout: process.stdout,
    stderr: process.stderr,
  });
  if (ctx.halted) return;
  const code = outcome(s, r);
  if (code !== 0) throw new Exit(1, `Couldn't upload ${clean(file)} to ${remote} (exit ${code}).`);
}

const taken = (target) => new Exit(1, `${clean(target)} is there already. Name another place, or move it away.`);
const unwritten = (target, why) => new Exit(1, `Couldn't write ${clean(target)}: ${clean(why)}`);

/**
 * Runs this computer's own tar. Answers its exit code (null: there is none here), how many lines it printed and the first
 * it said on stderr.
 */
function tar(args) {
  const [command, ...always] = {
    // Windows would take a tar.exe in the current folder first
    win32: [path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe')],
    // Apple's takes a file named ._x for a part of x without this option, which GNU tar doesn't know
    darwin: ['/usr/bin/tar', '--options=!mac-ext'],
  }[process.platform] ?? ['tar'];
  return new Promise((resolve) => {
    // TAR_OPTIONS could switch GNU tar's care off
    const child = spawn(command, [...always, ...args], { stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, TAR_OPTIONS: '' } });
    let lines = 0;
    let said = '';
    child.stdout.on('data', (d) => {
      for (const byte of d) if (byte === 10) lines += 1;
    });
    child.stderr.on('data', (d) => {
      if (said.length < 1000) said += d;
    });
    child.on('error', () => resolve({ code: null }));
    child.on('close', (code) => resolve({ code: code ?? -1, lines, said: said.trim().split('\n')[0] || 'tar was ended' }));
  });
}

/**
 * Goes through what cp unpacked, never through a link, with every folder open to its owner: one of a sandbox can be
 * read-only or closed. Answers how many files, folders and links there are, the first that is something else (a pipe), and
 * `close`, which gives the folders their rights back.
 */
function openUp(top) {
  const todo = [top];
  const opened = [];
  let count = 0;
  let odd = null;
  while (todo.length) {
    const file = todo.pop();
    const st = fs.lstatSync(file);
    count += 1;
    if (st.isDirectory()) {
      if ((st.mode & 0o700) !== 0o700) {
        fs.chmodSync(file, (st.mode & 0o777) | 0o700);
        opened.push([file, st.mode & 0o777]);
      }
      for (const name of fs.readdirSync(file)) todo.push(path.join(file, name));
    } else if (!st.isFile() && !st.isSymbolicLink()) odd ??= file;
  }
  return { count, odd, close: () => opened.reverse().forEach(([file, mode]) => fs.chmodSync(file, mode)) };
}

/** Moves a file or folder to `target`, but never over what came there since cp looked: a rename would replace a file. */
function place(from, target) {
  const st = fs.lstatSync(from);
  if (st.isDirectory()) {
    if (fs.lstatSync(target, { throwIfNoEntry: false })) throw taken(target);
    fs.chmodSync(from, 0o700); // a read-only folder can't be moved
    fs.renameSync(from, target);
    fs.chmodSync(target, st.mode & 0o777);
    return;
  }
  try {
    try {
      fs.linkSync(from, target);
    } catch (err) {
      if (err.code === 'EEXIST') throw err;
      fs.copyFileSync(from, target, fs.constants.COPYFILE_EXCL); // a disk without hard links, such as a USB stick
    }
  } catch (err) {
    throw err.code === 'EEXIST' ? taken(target) : err;
  }
}

/** What can stop a copy on this computer, asked before a stopped sandbox is started for it. */
async function canCopy(target) {
  try {
    fs.rmdirSync(fs.mkdtempSync(path.join(path.dirname(target), '.tf-cp-')));
  } catch (err) {
    throw unwritten(target, err.code);
  }
  if ((await tar(['--version'])).code === null) throw new Exit(1, 'cp needs the program tar on this computer.');
}

/** Our stderr for a sandbox's words: only text and line ends, so they can't work the terminal, its clipboard for one. */
function plainStderr() {
  const utf8 = new StringDecoder('utf8');
  return {
    write: (b) => process.stderr.write(utf8.write(b).replace(/[\u0000-\u0009\u000b-\u001f\u007f-\u009f]/g, '')),
    once: (event, f) => process.stderr.once(event, f),
  };
}

/**
 * Copies `remote` out of the sandbox to `target`, which does not exist yet. The sandbox packs it, and this computer's tar
 * unpacks it in a new folder beside the target, so nothing you have is touched and a copy cut off leaves nothing. What
 * comes is not trusted: tar writes nothing outside that folder, and only one file or folder is taken, of files, folders
 * and links, and only when each name in the archive is there: a disk can take A and a for one.
 */
async function download(ctx, s, remote, target) {
  let dir = null;
  try {
    dir = fs.mkdtempSync(path.join(path.resolve(path.dirname(target)), '.tf-cp-'));
    const ws = await connectAttach(ctx, s.id);
    if (!ws) return ctx.halted;
    const archive = path.join(dir, 'archive');
    const file = fs.createWriteStream(archive);
    const written = new Promise((resolve) => {
      file.on('close', () => resolve(null));
      file.on('error', (err) => {
        ws.close(1000);
        resolve(err);
      });
    });
    const r = await attach.session(ws, { type: 'start', command: 'sh', args: ['-c', PACK, remote], tty: false }, {
      ready: () => ws.send({ type: 'close_stdin' }),
      stdout: file,
      stderr: plainStderr(),
    });
    file.end();
    const failed = await written;
    if (ctx.halted) return ctx.halted;
    if (failed) throw failed;
    const code = outcome(s, r);
    if (code === 66) throw new Exit(1, `There is no ${clean(remote)} in sandbox ${label(s)}.`);
    if (code === 67) throw new Exit(1, `${clean(remote)} is a link to the whole sandbox. cp needs a file or a folder.`);
    // 1: a file changed while tar read it
    if (code !== 0 && code !== 1) throw new Exit(1, `Couldn't copy ${clean(remote)} (exit ${code}).`);
    const files = path.join(dir, 'files');
    fs.mkdirSync(files);
    const own = process.getuid && process.getuid() === 0 ? ['--no-same-owner', '--no-same-permissions'] : [];
    const list = await tar(['-tzf', archive]);
    const out = list.code === 0 ? await tar(['-xzf', archive, ...own, '-C', files]) : list;
    if (ctx.halted) return ctx.halted;
    if (out.code !== 0) throw unwritten(target, out.said);
    const [name, ...more] = fs.readdirSync(files);
    if (!name || more.length || fs.lstatSync(path.join(files, name)).isSymbolicLink()) {
      throw new Exit(1, `The sandbox sent something else than ${clean(remote)}. Nothing was saved.`);
    }
    const got = openUp(path.join(files, name));
    if (got.odd) throw new Exit(1, `${clean(path.relative(files, got.odd))} is no file, folder or link. Nothing was saved.`);
    if (got.count !== list.lines) {
      throw new Exit(1, `${clean(remote)} has names that this computer's disk can't tell apart, such as A and a. Nothing was saved.\nPack it in the sandbox and copy the archive.`);
    }
    got.close();
    place(path.join(files, name), target);
    if (code === 1) process.stderr.write('Some files changed while they were copied. Copy again when nothing writes to them.\n');
    return 0;
  } catch (err) {
    throw err.syscall ? unwritten(target, err.code) : err;
  } finally {
    try {
      if (dir) {
        openUp(dir);
        fs.rmSync(dir, { recursive: true, force: true });
      }
    } catch {
      process.stderr.write(`Couldn't delete ${clean(dir)}, a copy that is not whole.\n`);
    }
  }
}

/**
 * Runs one program without a tty: its stdout and stderr go to ours, our stdin goes to it when it is not a terminal.
 * Answers its exit code, or ctx.halted when a signal ended it (guarded).
 */
async function runProgram(ctx, s, p) {
  if (p.file) await upload(ctx, s, p.file, p.remote);
  const ws = await connectAttach(ctx, s.id);
  if (!ws) return ctx.halted;
  const piped = !process.stdin.isTTY;
  try {
    const r = await attach.session(ws, { type: 'start', command: p.command, args: p.args, tty: false }, {
      ready: () => (piped ? attach.pump(ws, process.stdin) : ws.send({ type: 'close_stdin' })),
      stdout: process.stdout,
      stderr: process.stderr,
    });
    return ctx.halted && r.lost ? ctx.halted : outcome(s, r);
  } finally {
    if (piped) process.stdin.destroy();
  }
}

/**
 * run --bg: starts the program and answers null, with the sandbox's name on stdout alone, for a script, and what to do
 * next on stderr. A program that ends at once shows its output, and its exit code is the answer.
 */
async function background(ctx, s, p) {
  if (p.file) await upload(ctx, s, p.file, p.remote);
  if (ctx.halted) return ctx.halted;
  const what = path.basename(p.file || p.command);
  // a word that ends in ; would end tmux's own command there
  const words = [p.command, ...p.args].map((w) => w.replace(/;$/, '\\;'));
  const command = ['sh', '-c', BACKGROUND, 'sh', ...words].map(shellQuote).join(' ');
  const out = (await call(ctx, 'POST', `/sandboxes/${s.id}/exec`, { command, timeout_s: 30 }, 90_000)).json;
  if (ctx.halted) return ctx.halted;
  if (out.exit_code === 127 || out.exit_code === 126) {
    const err = new Exit(1, out.exit_code === 127 ? NO_TMUX : `Couldn't start ${clean(what)} in the background: ${clean(out.stderr)}`);
    throw Object.assign(err, { unstarted: true });
  }
  if (out.exit_code !== 0) throw new Exit(1, `The start of ${clean(what)} was cut off. It may run in the background.`);
  const ended = /^ended (\d*)\n([^]*)$/.exec(out.stdout);
  if (ended) {
    const code = Number(ended[1] || -1); // tmux has none for a program that a signal killed
    process.stderr.write(`${ended[2]}${clean(what)} ${byItself(code) ? `has already ended, with exit code ${code}` : 'was killed'}.\n`);
    return code;
  }
  const n = me();
  const it = label(s);
  process.stdout.write(`${clean(s.name || s.id)}\n`);
  process.stderr.write(`${clean(what)} runs in the background in sandbox ${it}.${steps(['Go into it', `${n} sandbox attach ${it}`], ['Stop the sandbox', `${n} sandbox stop ${it}`])}

In it, Ctrl-B, then D, leaves the program running.
It costs ${price(s.price_per_hour_usd)} until it stops: when you stop it, or after ${idleTime(s)} with nobody connected.
The program pauses then, and goes on when you attach again.
`);
  return null;
}

/**
 * Opens `words` with a tty in our terminal. When it ends, says how long the sandbox stays up and how to come back,
 * also after the API ended it (as it does when nothing is typed or printed for the sandbox's idle time). `leave` stops or
 * deletes the sandbox instead: it gets the program's raw exit code and answers whether that worked. The terminal is
 * already back to normal when anything is printed. Ctrl-Z does not go to a coding agent: it would pause itself, and no
 * shell is there to wake it.
 */
async function openTerminal(ctx, s, words, again = 'ssh', leave = null) {
  const ws = await orSay(ctx.started ? charged(s, 'runs') : '', () => connectAttach(ctx, s.id));
  const term = TERMS.test(process.env.TERM || '') ? process.env.TERM : 'xterm-256color';
  const start = { type: 'start', command: words[0], args: words.slice(1), tty: true, term };
  const r = await attach.terminal(ws, start, AGENTS.includes(path.basename(words[0])));
  const n = me();
  const next = steps(['Stop it now', `${n} sandbox stop ${label(s)}`], ['Open it again', `${n} sandbox ${again} ${label(s)}`]);
  const back = `Sandbox ${label(s)} runs until it is idle for ${idleTime(s)}.${next}`;
  if (r.error !== undefined) {
    ctx.started = null; // said here
    // it may be the sandbox that ended, so this does not say that it runs
    throw new Exit(1, `${clean(r.error)}\nA sandbox stops when it is idle for ${idleTime(s)}.${next}`);
  }
  const raw = outcome(s, r);
  const code = exitCode(raw);
  if (!leave) process.stderr.write(`${back}\n`);
  // the second of two quick Ctrl-C comes here, after the first ended the program
  else if (!(await catching(() => {}, () => leave(raw)))) return code || 1;
  return code;
}

/** Deletes a sandbox and says how that went. Answers false when it may still be there. */
async function remove(ctx, s) {
  try {
    await call(ctx, 'DELETE', `/sandboxes/${s.id}`, undefined, 30_000);
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    if (err.gone) {
      process.stderr.write(`Sandbox ${label(s)} was deleted meanwhile.\n`);
      return true;
    }
    const what = err.late ? `Sandbox ${label(s)} may still be there` : `Couldn't delete sandbox ${label(s)}`;
    process.stderr.write(`${what}: ${err.message}\nIt may still run, and is charged until it is idle for ${idleTime(s)}.${steps(['Delete it', `${me()} sandbox rm ${label(s)}`])}\n`);
    return false;
  }
  process.stderr.write(`Deleted sandbox ${label(s)} and its files.\n`);
  return true;
}

/**
 * run in a new sandbox: runs the program, then deletes the sandbox, but only when the program is known to have ended by
 * itself or never started. After a signal, an error or a lost connection, and with --keep, it stops it: that costs
 * nothing and loses no work. A program that --bg started and that runs on keeps its sandbox running.
 */
async function runInNew(ctx, s, p, { bg, keep }) {
  if (!bg) process.stderr.write(`Created sandbox ${label(s)}.${keep ? '' : ' It is deleted when the program ends. To keep it: --keep'}\n`);
  let code;
  let over;
  try {
    const raw = await (bg ? background : runProgram)(ctx, s, p);
    if (raw === null) return 0;
    code = exitCode(raw);
    // one that ended well at once in the background may have left a server running
    over = byItself(raw) && !(bg && raw === 0);
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    process.stderr.write(`${err.message}\n`);
    code = err.code;
    over = err.unstarted === true;
  }
  const done = keep || ctx.halted || !over ? await stopSoon(ctx, s, `${me()} sandbox ssh ${label(s)}`) : await remove(ctx, s);
  return done ? code : code || 1;
}

/** The account's settings that this command follows: what a new sandbox opens, and whether leaving it deletes it. Without
 *  an answer they are ours: a stop loses nothing, and the create after this says what is wrong. */
async function defaults(ctx) {
  try {
    const mine = (await call(ctx, 'GET', '/sandbox-settings', undefined, 5000)).json ?? {};
    return { open: typeof mine.open === 'string' && Object.hasOwn(NAMES, mine.open) ? mine.open : 'opencode', rm: mine.on_exit === 'delete' };
  } catch (err) {
    if (!(err instanceof Exit)) throw err;
    return { open: 'opencode', rm: false };
  }
}

/** The create call's body from the options given, so the API owns every other default. */
function madeOf(values) {
  const body = {};
  if (values.size !== undefined) body.size = values.size;
  if (values.model !== undefined) body.model = values.model;
  if (values.name !== undefined) body.name = values.name;
  if (values.allow !== undefined) body.allow_hosts = values.allow;
  if (values.idle !== undefined) body.idle_timeout_s = wholeNumber('--idle', values.idle);
  if (values.tools !== undefined) body.tools = values.tools.split(',').map((t) => t.trim()).filter(Boolean);
  return body;
}

/** `body` with the tool that `open`, what opens or runs in the sandbox, needs. */
function withTool(body, open) {
  if ((open === 'omp' || open === 'pi') && !(body.tools || []).includes(open)) body.tools = [...(body.tools || []), open];
  return body;
}

const starting = () => `The sandbox may still be starting.${steps(['Check it', `${me()} sandbox list`])}`;

/** POST /sandboxes. It answers once the sandbox has started (up to 60 s) and has installed each tool (up to 120 s each).
 *  This waits well past that: 120 s plus 600 s a tool. */
function make(ctx, body) {
  return call(ctx, 'POST', '/sandboxes', body, 120_000 + 600_000 * (body.tools ? body.tools.length : 0), starting());
}

/** Opens `open` in the sandbox just made, after its name and price. */
function opened(ctx, s, open, rm = false) {
  ctx.started = s;
  process.stdout.write(rows([[s.name ? 'name' : 'id', clean(s.name || s.id)], ['price', price(s.price_per_hour_usd)]]));
  return openStopped(ctx, s, open, rm);
}

/** Opens `open` in a sandbox that this command started, and stops the sandbox when the user leaves it. With `rm` it
 *  deletes it, but only when the program is known to have ended by itself. */
function openStopped(ctx, s, open, rm = false) {
  process.stderr.write(`Opening ${NAMES[open]}. When you leave it, ${rm ? 'the sandbox and its files are deleted. To keep them: --keep' : 'the sandbox stops. Its files stay until it is deleted.'}\n`);
  const again = `${me()} sandbox run --in ${label(s)}${open === 'opencode' ? '' : ` --open ${open}`}`;
  return openTerminal(ctx, s, HARNESSES[open], 'ssh', (raw) => {
    if (rm && byItself(raw)) {
      process.stderr.write(`Deleting sandbox ${label(s)}.\n`);
      return remove(ctx, s);
    }
    if (rm) process.stderr.write(`Not deleting sandbox ${label(s)}, because the program ended ${raw < 0 ? 'without an exit code' : `with code ${raw}`}.\n`);
    return stopSoon(ctx, s, again);
  });
}

/** Where run's own options end: at '--' or at the first word, both the program's. */
function ownEnd(args, options) {
  let i = 0;
  while (i < args.length && args[i] !== '--' && args[i].startsWith('-')) {
    const o = options[args[i].slice(2)];
    i += o && o.type === 'string' ? 2 : 1;
  }
  return Math.min(i, args.length);
}

const COMMANDS = {
  // Everything from the program's name on belongs to it, so its own options (python3 -c ...) are not read here.
  async run(ctx, args) {
    const options = { ...MAKE, in: { type: 'string' }, bg: { type: 'boolean' }, keep: { type: 'boolean' }, rm: { type: 'boolean' } };
    const cut = ownEnd(args, options);
    const { values } = parse(args.slice(0, cut), options);
    if (values.help) return help();
    if (values.json) throw usageError('run takes no --json.');
    let words = args.slice(args[cut] === '--' ? cut + 1 : cut);
    if (SANDBOX_ID.test(words[0])) throw usageError(`${words[0]} is a sandbox, not a program.${steps(['Run in it', `${me()} sandbox run --in ${words[0]} <file or program>`])}\n`);
    let { open } = values;
    if (words.length === 1 && AGENTS.includes(words[0]) && open === undefined && !values.bg && terminal()) [[open], words] = [words, []];
    if (open !== undefined && !Object.hasOwn(NAMES, open)) throw usageError(`--open takes opencode, omp, pi or shell (got '${clean(open)}').`);
    if (words.length && open !== undefined) throw usageError('run takes --open or a program, not both.');
    if (values.keep && values.rm) throw usageError('run takes --keep or --rm, not both.');
    if (values.bg && values.rm) throw usageError('--bg leaves the program running, so it takes no --rm.');
    if (!words.length && values.bg) throw usageError('--bg needs a file or a program to start.');
    if (!words.length && !terminal()) throw usageError(`Without a terminal, run needs a file or a program.${steps(['For example', `${me()} sandbox run job.py`])}\n`);
    const extra = values.in !== undefined && [...Object.keys(MAKE), 'keep', 'rm'].find((k) => k !== 'open' && values[k] !== undefined);
    if (extra) throw usageError(`--in uses a sandbox you have, so it takes no --${extra}.`);
    const p = words.length ? plan(words) : null;
    if (words.length && !p) throw new Exit(2, `run takes a file or a program.${steps(['Give OpenCode a task', `${me()} sandbox run --keep opencode run '<task>'`])}`);
    const body = madeOf(values);
    Object.assign(ctx, connect());
    if (values.in !== undefined) {
      open ??= 'opencode';
      const s = await running(ctx, values.in);
      if (!p) return ctx.started ? openStopped(ctx, s, open) : openTerminal(ctx, s, HARNESSES[open]);
      return guarded(ctx, '', async () => {
        const code = await (values.bg ? background : runProgram)(ctx, s, p);
        if (code === null) return 0;
        if (ctx.started) process.stderr.write(charged(ctx.started, 'runs'));
        return exitCode(code);
      });
    }
    if (values.bg) body.idle_timeout_s ??= BACKGROUND_IDLE_S;
    if (p) {
      withTool(body, p.command);
      return guarded(ctx, 'Stopping the sandbox. This can take a moment.\n', async () => runInNew(ctx, checked((await make(ctx, body)).json), p, values));
    }
    const mine = open !== undefined && (values.keep || values.rm) ? {} : await defaults(ctx);
    open ??= mine.open;
    withTool(body, open);
    return opened(ctx, checked((await orSay(`${starting()}\n`, () => make(ctx, body))).json), open, values.rm || (mine.rm && !values.keep));
  },
  async create(ctx, args) {
    const { values, positionals } = parse(args, MAKE);
    if (values.help) return help();
    if (positionals.length) throw usageError(`create takes options only (got '${clean(positionals[0])}').${steps(['Run something', `${me()} sandbox run <file or program>`])}\n`);
    let { open } = values;
    if (open !== undefined && !Object.hasOwn(HARNESSES, open)) throw usageError(`--open takes opencode, omp, pi, shell or none (got '${clean(open)}').`);
    const body = madeOf(values);
    Object.assign(ctx, connect());
    const live = !ctx.json && open !== 'none' && terminal();
    if (live) open ??= (await defaults(ctx)).open;
    withTool(body, open);
    const r = await orSay(`${starting()}\n`, () => make(ctx, body));
    if (live) return opened(ctx, checked(r.json), open);
    print(ctx, r, describe);
    return 0;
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
    const name = oneName(positionals, 'get');
    Object.assign(ctx, connect());
    print(ctx, await call(ctx, 'GET', `/sandboxes/${(await find(ctx, name)).id}`), describe);
    return 0;
  },
  async exec(ctx, args) {
    const cut = args.indexOf('--');
    if (cut < 0) {
      if (parse(args, { cwd: { type: 'string' }, timeout: { type: 'string' } }).values.help) return help();
      throw usageError(`exec needs the command after '--'.${steps(['For example', `${me()} sandbox exec <name> -- uname -a`])}\n`);
    }
    const { values, positionals } = parse(args.slice(0, cut), { cwd: { type: 'string' }, timeout: { type: 'string' } });
    if (values.help) return help();
    const name = oneName(positionals, 'exec');
    const words = args.slice(cut + 1);
    if (!words.length) throw usageError("exec needs a command after '--'.");
    const timeout = wholeNumber('--timeout', values.timeout);
    Object.assign(ctx, connect());
    return exec(ctx, (await find(ctx, name)).id, words.map(shellQuote).join(' '), values.cwd, timeout);
  },
  async attach(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    const name = oneName(positionals, 'attach');
    if (values.json) throw usageError('attach takes no --json.');
    if (!terminal()) throw usageError('attach needs a terminal.');
    Object.assign(ctx, connect());
    return openTerminal(ctx, await running(ctx, name), ATTACH, 'attach');
  },
  async ssh(ctx, args) {
    const cut = args.indexOf('--');
    const { values, positionals } = parse(cut < 0 ? args : args.slice(0, cut), {});
    if (values.help) return help();
    const name = oneName(positionals, 'ssh');
    if (values.json) throw usageError('ssh takes no --json.');
    const words = cut < 0 ? ['bash', '-l'] : args.slice(cut + 1);
    if (!words.length) throw usageError("ssh needs a program after '--'.");
    if (!terminal()) throw usageError(`ssh needs a terminal.${steps(['Without one', `${me()} sandbox run --in ${shellQuote(clean(name))} <file or program>`])}\n`);
    Object.assign(ctx, connect());
    return openTerminal(ctx, await running(ctx, name), words);
  },
  async cp(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    if (values.json) throw usageError('cp takes no --json.');
    const from = positionals[0] || '';
    const to = positionals[1] || '.';
    const at = from.indexOf(':');
    if (positionals.length > 2 || at < 1 || at === from.length - 1) {
      throw usageError(`cp copies out of a sandbox to this computer.${steps(['For example', `${me()} sandbox cp <name>:results`])}\n`);
    }
    const remote = path.posix.resolve('/workspace', from.slice(at + 1));
    if (remote === '/') throw usageError('cp needs a file or a folder, not the whole sandbox.');
    const look = (file, stat) => {
      try {
        return stat(file);
      } catch {
        return null;
      }
    };
    const target = look(to, fs.statSync)?.isDirectory() ? path.join(to, path.posix.basename(remote)) : path.resolve(to);
    if (look(target, fs.lstatSync)) throw taken(target);
    if (!look(path.dirname(target), fs.statSync)?.isDirectory()) throw new Exit(1, `There is no folder ${clean(path.dirname(target))}.`);
    Object.assign(ctx, connect());
    await canCopy(target);
    const s = await running(ctx, from.slice(0, at));
    return guarded(ctx, '', async () => {
      try {
        const code = await download(ctx, s, remote, target);
        if (code === 0) process.stdout.write(`Saved ${clean(target)}\n`);
        return code;
      } finally {
        if (ctx.started) await stopSoon(ctx, s, `${me()} sandbox ssh ${label(s)}`);
        ctx.started = null; // said there
      }
    });
  },
  stop: (ctx, args) => change(ctx, args, 'stop', 'POST', '/stop'),
  resume: (ctx, args) => change(ctx, args, 'resume', 'POST', '/resume'),
  rm: (ctx, args) => change(ctx, args, 'rm', 'DELETE', ''),
  async settings(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    if (positionals.length) throw usageError(`settings takes no arguments. Change them at ${SETTINGS_URL}`);
    Object.assign(ctx, connect());
    print(ctx, await call(ctx, 'GET', '/sandbox-settings'), (s) => `${rows([
      ['opens', NAMES[s.open] ?? clean(s.open)],
      ['when you leave', s.on_exit === 'delete' ? 'deleted' : 'stopped'],
      ['size', clean(s.size)],
      ['price', price(s.price_per_hour_usd)],
      ['idle stop', idleTime(s)],
    ])}\nChange them at ${SETTINGS_URL}\n`);
    return 0;
  },
};

async function change(ctx, args, command, method, suffix) {
  const { values, positionals } = parse(args, {});
  if (values.help) return help();
  const name = oneName(positionals, command);
  Object.assign(ctx, connect());
  const r = await call(ctx, method, `/sandboxes/${(await find(ctx, name)).id}${suffix}`, undefined, 120_000);
  print(ctx, r, (s) => `${clean(s.name || s.id)}  ${clean(s.status)}\n`);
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
  // run takes no --json, and one after the program's name is the program's.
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
