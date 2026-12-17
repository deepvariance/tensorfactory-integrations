/**
 * tf sandbox <command>: TensorFactory sandboxes over the API (POST/GET /v1/sandboxes and friends, SPEC.md
 * "Sandbox commands"). Node built-ins only, so it runs from the npm package with no install step and on Windows.
 *
 * The key comes from TENSORFACTORY_API_KEY or the installer's key file and leaves this process only as the
 * Authorization header of a request to the base URL: never printed, never in argv, never in an error message
 * (fetch puts an invalid header value in its error text, so the key is checked before it reaches fetch).
 * Redirects are refused so the header cannot follow one to another host. No retries: a create is not idempotent.
 */
'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { commandName } = require('./name.js');

const DEFAULT_BASE_URL = 'https://api.tensorfactory.ai/v1';
const KEYS_URL = 'https://tensorfactory.ai/settings/keys';
const VERSION = require('../package.json').version;
const USER_AGENT = `tensorfactory-cli/${VERSION}`;
// An id goes into the URL path: plain characters only, so `..` or `/` cannot reach another route.
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const KEY_RE = /^[\x21-\x7e]+$/;
const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]']);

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

/** How to sign in. Login runs the installer, which needs a POSIX shell, so on Windows the key goes in the variable. */
function signIn() {
  if (process.platform === 'win32') return `Set TENSORFACTORY_API_KEY to a key from the API keys page: ${KEYS_URL}`;
  return `Run: ${me()} login`;
}

function help() {
  const n = me();
  const signInLine = process.platform === 'win32'
    ? `Sign in: set TENSORFACTORY_API_KEY to a key from the API keys page (${KEYS_URL})`
    : `Sign in with: ${n} login (or set TENSORFACTORY_API_KEY)`;
  return `Usage: ${n} sandbox <command> [options]

An isolated microVM with OpenCode inside. It can reach TensorFactory's API and the hosts you allow, nothing else.

Commands:
  create [--size s|m|l|xl] [--model <id>] [--name <name>] [--allow <host>]... [--idle <seconds>] [--tools <a,b>]
                                   Start a sandbox. By default size m, stopped after 300 s idle.
                                   --tools installs security tools at create (trivy, gitleaks, ...)
  list                             Your sandboxes, newest first
  get <id>                         One sandbox
  exec <id> [--cwd <path>] [--timeout <s>] -- <command>...
                                   Run a command and exit with its exit code. Each word reaches the
                                   sandbox as one argument. For pipes or redirects: -- sh -c '<script>'
  run <id> <prompt>                Ask OpenCode in the sandbox (opencode run, up to 600 s)
  stop <id>                        Stop it. A stopped sandbox is not charged
  resume <id>                      Start a stopped sandbox again
  rm <id>                          Delete it

Every command takes --json to print the API's answer unchanged.

${signInLine}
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
  const code = out.exit_code;
  return Number.isInteger(code) && code >= 0 && code <= 255 ? code : 1;
}

const COMMANDS = {
  async create(ctx, args) {
    const { values, positionals } = parse(args, {
      size: { type: 'string' },
      model: { type: 'string' },
      name: { type: 'string' },
      allow: { type: 'string', multiple: true },
      idle: { type: 'string' },
      tools: { type: 'string' },
    });
    if (values.help) return help();
    if (positionals.length) throw usageError(`create takes no arguments, only options (got '${clean(positionals[0])}').`);
    const body = {};
    if (values.size !== undefined) body.size = values.size;
    if (values.model !== undefined) body.model = values.model;
    if (values.name !== undefined) body.name = values.name;
    if (values.allow !== undefined) body.allow_hosts = values.allow;
    if (values.idle !== undefined) body.idle_timeout_s = wholeNumber('--idle', values.idle);
    if (values.tools !== undefined) body.tools = values.tools.split(',').map((t) => t.trim()).filter(Boolean);
    Object.assign(ctx, connect());
    // The API answers once the sandbox has started (up to 60 s) and has installed each tool (up to 600 s each):
    // wait 120 s plus 600 s a tool.
    const tools = body.tools ? body.tools.length : 0;
    const hint = `The sandbox may still be starting. Check it with: ${me()} sandbox list`;
    const r = await call(ctx, 'POST', '/sandboxes', body, 120_000 + 600_000 * tools, hint);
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
  async run(ctx, args) {
    const { values, positionals } = parse(args, {});
    if (values.help) return help();
    if (positionals.length < 2) throw usageError('run needs a sandbox id and a prompt.');
    const id = oneId(positionals.slice(0, 1), 'run');
    const prompt = positionals.slice(1).join(' ');
    Object.assign(ctx, connect());
    // Always single-quoted (not shellQuote's bare form) so the prompt is one literal argument to opencode.
    return exec(ctx, id, `opencode run '${prompt.replace(/'/g, `'\\''`)}'`, '/workspace', 600);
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
  const ctx = { json: (cut < 0 ? args : args.slice(0, cut)).includes('--json') };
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
    else process.stderr.write(`${err.message}\n`);
    return err.code;
  }
}

module.exports = { main, shellQuote };
