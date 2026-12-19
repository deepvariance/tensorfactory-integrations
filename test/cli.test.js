import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, readdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { after, before, test } from 'node:test';

const CLI = join(dirname(fileURLToPath(import.meta.url)), '..', 'bin', 'cli.js');

const GOOD_KEY = 'tf-good-key-not-real';
const BAD_KEY = 'tf-bad-key-not-real';

// A stub TensorFactory API: /v1/models answers 401 to any key but GOOD_KEY. No test talks to production.
let server;
let baseUrl;
let modelList = { items: [], data: [], most_run: [] };
const seen = [];

before(async () => {
  server = createServer((req, res) => {
    seen.push({ url: req.url, auth: req.headers.authorization });
    if (req.url === '/v1/models') {
      if (req.headers.authorization !== `Bearer ${GOOD_KEY}`) {
        res.writeHead(401, { 'content-type': 'application/json' });
        res.end('{"error":"invalid api key"}');
        return;
      }
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify(modelList));
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  baseUrl = `http://127.0.0.1:${server.address().port}/v1`;
});

after(() => server?.close());

/**
 * Run the CLI with a dead stdin, a temp HOME and a hard kill, so a hang shows up as a failure, not a
 * stuck test. TENSORFACTORY_* are blanked so a real key in the developer's shell never reaches a test.
 */
function runCli(args, env = {}) {
  return new Promise(async (resolve) => {
    const home = await mkdtemp(join(tmpdir(), 'tf-cli-'));
    const child = spawn(process.execPath, [CLI, ...args], {
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, HOME: home, TENSORFACTORY_API_KEY: '', TENSORFACTORY_BASE_URL: '', ...env },
    });
    let out = '';
    child.stdout.on('data', (d) => (out += d));
    child.stderr.on('data', (d) => (out += d));

    // Generous: a CLI that reaches detectEditors probes real editor CLIs, and one can sit at its ~12s
    // timeout. We only care that the process EXITS (a hang is the bug), not how fast.
    const killer = setTimeout(() => {
      child.kill('SIGKILL');
      resolve({ code: 'TIMEOUT', out, home });
    }, 30000);

    child.on('close', (code) => {
      clearTimeout(killer);
      resolve({ code, out, home });
    });
  });
}

// With --yes there is nobody to type a key. The CLI must EXIT before it touches anything: no request,
// no editor install, no handoff, no argv.json.
test('--yes with no key exits, and leaves nothing written', async () => {
  seen.length = 0;
  const { code, out, home } = await runCli(['--yes', '--base-url', baseUrl]);
  assert.notEqual(code, 'TIMEOUT', 'the CLI hung on a prompt that can never be answered');
  assert.notEqual(code, 0, 'should fail, not hang, when --yes is given with no key');
  assert.match(out, /TENSORFACTORY_API_KEY/);
  assert.deepEqual(await readdir(home), [], 'a missing key must leave HOME untouched');
  assert.equal(seen.length, 0, 'no request without a key');
});

test('the key from TENSORFACTORY_API_KEY is sent as a Bearer token and never printed', async () => {
  seen.length = 0;
  const { code, out, home } = await runCli(['--yes', '--base-url', baseUrl], { TENSORFACTORY_API_KEY: BAD_KEY });
  assert.notEqual(code, 'TIMEOUT');
  assert.notEqual(code, 0, 'a rejected key must stop setup');
  assert.deepEqual(seen, [{ url: '/v1/models', auth: `Bearer ${BAD_KEY}` }]);
  assert.match(out, /rejected the API key/);
  assert.ok(!out.includes(BAD_KEY), 'the key must never be printed');
  assert.deepEqual(await readdir(home), [], 'a rejected key must leave HOME untouched');
});

test('TENSORFACTORY_BASE_URL works like --base-url', async () => {
  seen.length = 0;
  const { code } = await runCli(['--yes'], { TENSORFACTORY_API_KEY: BAD_KEY, TENSORFACTORY_BASE_URL: baseUrl });
  assert.notEqual(code, 'TIMEOUT');
  assert.equal(seen.length, 1, 'the request must go to the overridden base URL');
});

test('a list with no chat model stops setup before anything is written', async () => {
  modelList = { items: [{ id: 'image/a', kind: 'image' }], data: [], most_run: ['image/a'] };
  const { code, out, home } = await runCli(['--yes', '--base-url', baseUrl], { TENSORFACTORY_API_KEY: GOOD_KEY });
  assert.notEqual(code, 'TIMEOUT');
  assert.notEqual(code, 0);
  assert.match(out, /no chat model/);
  assert.ok(!out.includes(GOOD_KEY), 'the key must never be printed');
  assert.deepEqual(await readdir(home), []);
});

test('an unknown flag prints a message and the help, not a raw stack trace', async () => {
  const { code, out } = await runCli(['--nope']);
  assert.notEqual(code, 'TIMEOUT');
  assert.notEqual(code, 0);
  assert.doesNotMatch(out, /at parseArgs|node:internal/, 'a raw Node stack trace leaked to the user');
  assert.match(out, /Usage/);
});

test('the old gateway flags are gone', async () => {
  for (const flag of ['--email', '--invite', '--gateway']) {
    const { code, out } = await runCli([flag, 'x']);
    assert.notEqual(code, 0, `${flag} should be refused`);
    assert.match(out, /Usage/);
  }
});
