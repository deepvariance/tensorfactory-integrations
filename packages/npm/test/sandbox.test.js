'use strict';
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { spawn, spawnSync } = require('node:child_process');
const { createServer } = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');
const KEY = 'tf_test_key_not_real_0123456789';
const ID = 'sbx_0123456789abcdef0123456789abcdef';
const BOX = {
  id: ID,
  name: 'scan',
  status: 'running',
  size: 'm',
  model: 'qwen-test',
  allow_hosts: [],
  idle_timeout_s: 300,
  price_per_hour_usd: 0.135,
  created_at: '2026-12-11T00:00:00Z',
  started_at: '2026-12-11T00:00:01Z',
  stopped_at: null,
  ready_ms: 1220,
  error: null,
};

// A stub of the sandbox routes. Each test sets `reply` to choose the answer; `seen` records every request.
let server;
let baseUrl;
let seen;
let reply;

before(async () => {
  server = createServer((req, res) => {
    let raw = '';
    req.on('data', (c) => (raw += c));
    req.on('end', () => {
      const r = { method: req.method, url: req.url, auth: req.headers.authorization, raw, body: raw ? JSON.parse(raw) : undefined };
      seen.push(r);
      const answer = reply(r);
      if (answer === null) return; // never answers: the CLI's own timeout fires
      const [status, body] = answer;
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(typeof body === 'string' ? body : JSON.stringify(body));
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  baseUrl = `http://127.0.0.1:${server.address().port}/v1`;
});
after(() => {
  server.closeAllConnections();
  server.close();
});
beforeEach(() => {
  seen = [];
  reply = () => [200, BOX];
});

const emptyHome = () => fs.mkdtempSync(path.join(os.tmpdir(), 'tf-sbx-'));
// Loaded with node -r: the CLI then takes the Windows branches on any OS.
const asWindows = path.join(emptyHome(), 'as-windows.js');
fs.writeFileSync(asWindows, "Object.defineProperty(process, 'platform', { value: 'win32' });\n");

// Record the real deadline. Only the no-answer case needs a signal that expires immediately.
const recordTimeout = path.join(emptyHome(), 'record-timeout.js');
fs.writeFileSync(recordTimeout, `
  const timeout = AbortSignal.timeout.bind(AbortSignal);
  AbortSignal.timeout = (ms) => {
    process.stderr.write('timeout-ms ' + ms + '\\n');
    return timeout(process.env.TF_TEST_NO_ANSWER === '1' ? 0 : ms);
  };
`);

/** Runs the CLI with no real key or config in reach; a hang fails the test instead of stalling the run. */
function cli(args, env = {}, nodeArgs = []) {
  const home = emptyHome();
  const base = { ...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'), TENSORFACTORY_API_KEY: KEY, TENSORFACTORY_BASE_URL: baseUrl };
  // Started directly, not by npx (npm test sets npm_command=test), so hints name it tensorfactory.
  delete base.TF_CMD;
  delete base.npm_command;
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [...nodeArgs, bin, ...args], { env: { ...base, ...env } });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (c) => (stdout += c));
    child.stderr.on('data', (c) => (stderr += c));
    const kill = setTimeout(() => child.kill('SIGKILL'), 15_000);
    child.on('close', (status) => {
      clearTimeout(kill);
      assert.ok(!stdout.includes(KEY) && !stderr.includes(KEY), 'the key never reaches the output');
      // The stub is not TensorFactory's host, so every run notes where the key goes: kept out of the comparisons.
      const note = `tensorfactory: note: TENSORFACTORY_BASE_URL is ${baseUrl}, so your API key is sent there.\n`;
      resolve({ status, stdout, stderr: stderr.replace(note, ''), noted: stderr.includes(note) });
    });
  });
}

test('create sends exactly the given flags as the body, with the bearer key', async () => {
  reply = () => [201, { ...BOX, allow_hosts: ['pypi.org', '*.github.com'] }];
  const r = await cli(['sandbox', 'create', '--size', 'l', '--model', 'qwen-test', '--name', 'scan', '--allow', 'pypi.org', '--allow', '*.github.com', '--idle', '600']);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(seen.length, 1);
  assert.equal(seen[0].method, 'POST');
  assert.equal(seen[0].url, '/v1/sandboxes');
  assert.equal(seen[0].auth, `Bearer ${KEY}`);
  assert.deepEqual(seen[0].body, { size: 'l', model: 'qwen-test', name: 'scan', allow_hosts: ['pypi.org', '*.github.com'], idle_timeout_s: 600 });
  assert.match(r.stdout, new RegExp(`^id +${ID}$`, 'm'));
  assert.match(r.stdout, /^status +running$/m);
  assert.match(r.stdout, /^price +\$0\.135 an hour$/m);
  assert.match(r.stdout, /^ready in +1\.22 s$/m);
});

test('create with no flags sends an empty body, so the API picks the defaults', async () => {
  reply = () => [201, BOX];
  const r = await cli(['sandbox', 'create']);
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(seen[0].body, {});
});

test('create --tools sends the tools list, comma-separated', async () => {
  reply = () => [201, BOX];
  const r = await cli(['sandbox', 'create', '--tools', 'trivy, gitleaks']);
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(seen[0].body, { tools: ['trivy', 'gitleaks'] });
});

test('create refuses a non-numeric --idle before calling the API', async () => {
  const r = await cli(['sandbox', 'create', '--idle', '5m']);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /--idle must be a whole number/);
  assert.equal(seen.length, 0);
});

test('exec passes output through and exits with the remote exit code', async () => {
  reply = () => [200, { exit_code: 7, stdout: 'out line\n', stderr: 'err line\n', duration_ms: 12, truncated: false }];
  const r = await cli(['sandbox', 'exec', ID, '--cwd', '/tmp', '--timeout', '30', '--', 'sh', '-c', 'exit 7']);
  assert.equal(r.status, 7);
  assert.equal(r.stdout, 'out line\n');
  assert.equal(r.stderr, 'err line\n');
  assert.equal(seen[0].url, `/v1/sandboxes/${ID}/exec`);
  assert.deepEqual(seen[0].body, { command: "sh -c 'exit 7'", cwd: '/tmp', timeout_s: 30 });
});

test('exec notes a cut output on stderr', async () => {
  reply = () => [200, { exit_code: 0, stdout: 'x', stderr: '', duration_ms: 1, truncated: true }];
  const r = await cli(['sandbox', 'exec', ID, '--', 'cat', 'big']);
  assert.equal(r.status, 0);
  assert.match(r.stderr, /cut at 1 MiB/);
});

test('exec keeps each word one argument, so a word cannot start a second command', async () => {
  reply = () => [200, { exit_code: 0, stdout: '', stderr: '', duration_ms: 1, truncated: false }];
  await cli(['sandbox', 'exec', ID, '--', 'echo', 'a; rm -rf /', '$(id)']);
  assert.equal(seen[0].body.command, "echo 'a; rm -rf /' '$(id)'");
});

test('run quotes the prompt so the remote shell hands it to opencode literally', async () => {
  reply = () => [200, { exit_code: 0, stdout: 'ready\n', stderr: '', duration_ms: 5, truncated: false }];
  const prompt = `it's $(touch /tmp/tf-pwned) and \`id\` "too"`;
  const r = await cli(['sandbox', 'run', ID, prompt]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stdout, 'ready\n');
  const { command, cwd, timeout_s } = seen[0].body;
  assert.equal(cwd, '/workspace');
  assert.equal(timeout_s, 600);
  assert.equal(command, `opencode run 'it'\\''s $(touch /tmp/tf-pwned) and \`id\` "too"'`);
  if (process.platform === 'win32') return;
  // Run what the sandbox would run, against a stand-in opencode that prints its arguments.
  const dir = emptyHome();
  fs.writeFileSync(path.join(dir, 'opencode'), '#!/bin/sh\nprintf "%s\\n" "$@"\n', { mode: 0o755 });
  const sh = spawnSync('sh', ['-c', command], { encoding: 'utf8', env: { PATH: `${dir}:/usr/bin:/bin` } });
  assert.equal(sh.stdout, `run\n${prompt}\n`);
});

test('no key: says how to sign in, exits 1, calls nothing', async () => {
  const r = await cli(['sandbox', 'list'], { TENSORFACTORY_API_KEY: '' });
  assert.equal(r.status, 1);
  if (process.platform !== 'win32') assert.equal(r.stderr, 'Not signed in. Run: tensorfactory login\n');
  assert.equal(seen.length, 0);
});

test('on Windows, where login cannot run, no key says to set the variable and where to get a key', async () => {
  const r = await cli(['sandbox', 'list'], { TENSORFACTORY_API_KEY: '' }, ['-r', asWindows]);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'Not signed in. Set TENSORFACTORY_API_KEY to a key from the API keys page: https://tensorfactory.ai/settings/keys\n');
  const h = await cli(['sandbox', '--help'], { TENSORFACTORY_API_KEY: '' }, ['-r', asWindows]);
  assert.match(h.stdout, /Sign in: set TENSORFACTORY_API_KEY to a key from the API keys page/);
  assert.doesNotMatch(h.stdout, / login/);
});

test('the key file under XDG_CONFIG_HOME is used when the variable is unset', async () => {
  const conf = emptyHome();
  fs.mkdirSync(path.join(conf, 'tensorfactory'));
  fs.writeFileSync(path.join(conf, 'tensorfactory', 'api_key'), `${KEY}\n`, { mode: 0o600 });
  reply = () => [200, { sandboxes: [] }];
  const r = await cli(['sandbox', 'list'], { TENSORFACTORY_API_KEY: '', XDG_CONFIG_HOME: conf });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(seen[0].auth, `Bearer ${KEY}`);
  assert.equal(r.stdout, 'No sandboxes.\n');
});

test('--json prints the API answer unchanged', async () => {
  const body = `{"sandboxes":[${JSON.stringify(BOX)}],"extra":{"kept":true}}`;
  reply = () => [200, body];
  const r = await cli(['sandbox', 'list', '--json']);
  assert.equal(r.status, 0);
  assert.equal(r.stdout, `${body}\n`);
  assert.ok(r.noted, 'a key sent to another host is noted on stderr');
});

test('an API error prints its message and exits 1', async () => {
  reply = () => [409, { error: { type: 'conflict', message: 'The sandbox is stopped. Resume it first.', field: null, retry_after_s: null } }];
  const r = await cli(['sandbox', 'exec', ID, '--', 'true']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'The sandbox is stopped. Resume it first.\n');
  assert.equal(r.stdout, '');
});

test('with --json an error is printed once, as JSON on stdout', async () => {
  const body = '{"error":{"type":"conflict","message":"The sandbox is stopped.","field":null,"retry_after_s":null}}';
  reply = () => [409, body];
  let r = await cli(['sandbox', 'stop', ID, '--json']);
  assert.equal(r.status, 1);
  assert.equal(r.stdout, `${body}\n`);
  assert.equal(r.stderr, '');
  // an error of the CLI's own (here: no key) has the same shape
  r = await cli(['sandbox', 'list', '--json'], { TENSORFACTORY_API_KEY: '' });
  assert.equal(r.status, 1);
  assert.equal(r.stderr, '');
  const e = JSON.parse(r.stdout).error;
  assert.equal(e.type, 'cli');
  assert.match(e.message, /^Not signed in\./);
});

test('a 2xx answer that is not JSON reads as an unexpected reply, not as a status', async () => {
  reply = () => [200, '<html>proxy page</html>'];
  const r = await cli(['sandbox', 'list']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'TensorFactory sent an unexpected reply (not JSON) with HTTP 200.\n');
});

test('an error body that echoes the key is shown without it, in both output modes', async () => {
  reply = (q) => [401, { error: { type: 'unauthorized', message: `rejected ${q.auth}`, field: null, retry_after_s: null } }];
  let r = await cli(['sandbox', 'get', ID]);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'rejected Bearer [your key]\n');
  r = await cli(['sandbox', 'get', ID, '--json']);
  assert.equal(r.status, 1);
  assert.match(r.stdout, /rejected Bearer \[your key\]/);
  assert.equal(r.stderr, '');
});

test('a 404 reads as "not available" only when the list route is 404 too', async () => {
  const notFound = [404, { error: { type: 'not_found', message: 'No such sandbox.', field: null, retry_after_s: null } }];
  reply = () => notFound;
  let r = await cli(['sandbox', 'get', ID]);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'Sandboxes are not available on this account yet.\n');
  reply = (q) => (q.url === '/v1/sandboxes' ? [200, { sandboxes: [] }] : notFound);
  r = await cli(['sandbox', 'rm', ID]);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'No such sandbox.\n');
});

test('stop, resume and rm call their routes and print the new status', async () => {
  reply = () => [200, { ...BOX, status: 'stopped' }];
  let r = await cli(['sandbox', 'stop', ID]);
  assert.equal(r.status, 0);
  assert.equal(r.stdout, `${ID}  stopped\n`);
  r = await cli(['sandbox', 'resume', ID]);
  r = await cli(['sandbox', 'rm', ID]);
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), [`POST /v1/sandboxes/${ID}/stop`, `POST /v1/sandboxes/${ID}/resume`, `DELETE /v1/sandboxes/${ID}`]);
});

test('an id that could change the route is refused before any call', async () => {
  const r = await cli(['sandbox', 'get', '../keys']);
  assert.equal(r.status, 2);
  assert.equal(seen.length, 0);
});

test('plain http to another host is refused, so the key never travels unencrypted', async () => {
  const r = await cli(['sandbox', 'list'], { TENSORFACTORY_BASE_URL: 'http://example.com/v1' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /must be an https address/);
});

test('help works signed out and names the command it was started as', async () => {
  const r = await cli(['sandbox', '--help'], { TENSORFACTORY_API_KEY: '' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /Usage: tensorfactory sandbox <command>/);
  const viaNpx = await cli(['sandbox', '--help'], { TENSORFACTORY_API_KEY: '', npm_command: 'exec' });
  assert.match(viaNpx.stdout, /Usage: npx tensorfactory sandbox <command>/);
  if (process.platform === 'win32') return;
  const tf = path.join(emptyHome(), 'tf');
  fs.symlinkSync(bin, tf);
  const viaTf = spawnSync(process.execPath, [tf, 'sandbox', '--help'], { encoding: 'utf8', env: { ...process.env, TF_CMD: '', TENSORFACTORY_API_KEY: '' } });
  assert.equal(viaTf.status, 0);
  assert.match(viaTf.stdout, /Usage: tf sandbox <command>/);
});

test('create with 2 tools waits for both installs before it gives up', async () => {
  reply = () => [201, BOX];
  const r = await cli(['sandbox', 'create', '--tools', 'trivy,gitleaks'], { TF_TEST_NO_ANSWER: '0' }, ['-r', recordTimeout]);
  assert.equal(r.status, 0, r.stderr);
  const ms = Number(/timeout-ms (\d+)/.exec(r.stderr)[1]);
  assert.ok(ms >= 1_320_000, `timeout ${ms} ms`);
});

test('create that gets no answer says the sandbox may still be starting', async () => {
  reply = () => null;
  const r = await cli(['sandbox', 'create'], { TF_TEST_NO_ANSWER: '1' }, ['-r', recordTimeout]);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /timeout-ms 120000/);
  assert.match(r.stderr, /may still be starting\. Check it with: tensorfactory sandbox list/);
});
