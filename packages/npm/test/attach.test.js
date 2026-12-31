'use strict';
// ssh, run and create's command form against a local stand-in that speaks the attach contract's frames.
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { spawn, spawnSync } = require('node:child_process');
const { createServer } = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');

const attach = require('../lib/attach.js');
const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');
const KEY = 'tf_test_key_not_real_0123456789';
const ID = 'sbx_0123456789abcdef0123456789abcdef';
const BOX = { id: ID, name: null, status: 'running', size: 'm', model: 'qwen-test', allow_hosts: [], idle_timeout_s: 300, price_per_hour_usd: 0.135, created_at: '2026-12-23T00:00:00Z', ready_ms: 900, error: null };
const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const posix = { skip: process.platform === 'win32' };

let server;
let baseUrl;
let seen; // every HTTP request and every upgrade: {method, url, auth}
let sessions; // every WebSocket: {url, auth, frames: [client frames], masked, pongs}
let reply; // (request) => [status, body] for plain routes, or a promise of it; [0] leaves an upgrade unanswered
let program; // (conn, start) => void: the stand-in program behind one WebSocket

/** One accepted WebSocket on the server side. */
class Conn {
  constructor(socket, rec) {
    this.socket = socket;
    this.rec = rec;
    this.buf = Buffer.alloc(0);
    this.handlers = [];
    socket.on('data', (d) => this.read(d));
    socket.on('error', () => {});
  }

  read(d) {
    this.buf = Buffer.concat([this.buf, d]);
    for (;;) {
      const b = this.buf;
      if (b.length < 2) return;
      let len = b[1] & 0x7f;
      let at = 2;
      if (len === 126) {
        if (b.length < 4) return;
        len = b.readUInt16BE(2);
        at = 4;
      } else if (len === 127) {
        if (b.length < 10) return;
        len = Number(b.readBigUInt64BE(2));
        at = 10;
      }
      const masked = (b[1] & 0x80) !== 0;
      if (b.length < at + (masked ? 4 : 0) + len) return;
      if (!masked) this.rec.unmasked = true;
      const mask = masked ? b.subarray(at, at + 4) : Buffer.alloc(4);
      const start = at + (masked ? 4 : 0);
      const payload = Buffer.from(b.subarray(start, start + len)).map((x, i) => x ^ mask[i & 3]);
      this.buf = b.subarray(start + len);
      const op = b[0] & 0x0f;
      if (op === 0xa) this.rec.pongs.push(payload.toString());
      else if (op === 0x9) {
        this.rec.pings += 1;
        if (!this.deaf) this.frame(0xa, payload);
      } else if (op === 0x8) {
        this.rec.closed = payload.length >= 2 ? payload.readUInt16BE(0) : 1005;
        this.socket.end();
      } else if (op === 0x1) {
        const msg = JSON.parse(payload.toString());
        this.rec.frames.push(msg);
        for (const h of this.handlers) h(msg);
      }
    }
  }

  frame(op, data, fin = true) {
    const n = data.length;
    let head;
    if (n < 126) head = Buffer.from([(fin ? 0x80 : 0) | op, n]);
    else if (n < 65536) {
      head = Buffer.from([(fin ? 0x80 : 0) | op, 126, 0, 0]);
      head.writeUInt16BE(n, 2);
    } else {
      head = Buffer.alloc(10);
      head[0] = (fin ? 0x80 : 0) | op;
      head[1] = 127;
      head.writeBigUInt64BE(BigInt(n), 2);
    }
    this.socket.write(Buffer.concat([head, data]));
  }

  /** Sends a JSON message, in `parts` fragments with a ping between the first two when parts > 1. */
  send(obj, parts = 1) {
    const data = Buffer.from(JSON.stringify(obj));
    if (parts === 1) return this.frame(0x1, data);
    const step = Math.ceil(data.length / parts);
    for (let i = 0; i < parts; i++) {
      this.frame(i === 0 ? 0x1 : 0x0, data.subarray(i * step, (i + 1) * step), i === parts - 1);
      if (i === 0) this.frame(0x9, Buffer.from('are you there'));
    }
  }

  out(text, stream = 'stdout', parts = 1) {
    this.send({ type: stream, data: Buffer.from(text).toString('base64') }, parts);
  }

  exit(code) {
    this.send({ type: 'exit', exit_code: code });
    const c = Buffer.alloc(2);
    c.writeUInt16BE(1000, 0);
    this.frame(0x8, c);
  }

  on(fn) {
    this.handlers.push(fn);
  }
}

const CREATED = `Created sandbox ${ID}. It is deleted when the program ends. To keep it: --keep\n`;
const DELETED = `Deleted sandbox ${ID} and its files.\n`;
const STOPPED = `Stopped sandbox ${ID}.

  Open it     tensorfactory sandbox ssh ${ID}
  Delete it   tensorfactory sandbox rm ${ID}

It costs nothing while stopped.
Its files stay until it is deleted, which can be 7 days after it was made.
`;
const LEFT = `Sandbox ${ID} runs and is charged until it is idle for 5 minutes.\n\n  Stop it now   tensorfactory sandbox stop ${ID}\n`;

/** Collects stdin frames until close_stdin, then calls done(bytes). Each frame is taken at once, as a quick program would. */
function readStdin(conn, done) {
  const parts = [];
  conn.on((m) => {
    if (m.type === 'stdin') {
      parts.push(Buffer.from(m.data, 'base64'));
      conn.send({ type: 'taken', bytes: parts.at(-1).length });
    }
    if (m.type === 'close_stdin') done(Buffer.concat(parts));
  });
}

before(async () => {
  server = createServer((req, res) => {
    let raw = '';
    req.on('data', (c) => (raw += c));
    req.on('end', async () => {
      const r = { method: req.method, url: req.url, auth: req.headers.authorization, body: raw ? JSON.parse(raw) : undefined };
      seen.push(r);
      const [status, body] = await reply(r);
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    });
  });
  server.on('upgrade', (req, socket) => {
    const r = { method: 'UPGRADE', url: req.url, auth: req.headers.authorization };
    seen.push(r);
    const [status, body] = reply(r);
    if (status === 0) return;
    if (status !== 101) {
      const text = JSON.stringify(body);
      const location = status === 302 ? 'location: https://example.com/elsewhere\r\n' : '';
      socket.end(`HTTP/1.1 ${status} No\r\ncontent-type: application/json\r\n${location}content-length: ${Buffer.byteLength(text)}\r\nconnection: close\r\n\r\n${text}`);
      return;
    }
    const accept = crypto.createHash('sha1').update(req.headers['sec-websocket-key'] + GUID).digest('base64');
    socket.write(`HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: Upgrade\r\nsec-websocket-accept: ${accept}\r\n\r\n`);
    const rec = { url: req.url, auth: req.headers.authorization, frames: [], pings: 0, pongs: [], unmasked: false };
    sessions.push(rec);
    const conn = new Conn(socket, rec);
    let started = false;
    conn.on((m) => {
      if (started || m.type !== 'start') return;
      started = true;
      program(conn, m);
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
  sessions = [];
  reply = (r) => (r.method === 'UPGRADE' ? [101] : [200, BOX]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.exit(0);
  };
});

const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'tf-attach-'));

/** Runs the CLI with `input` on its stdin (a pipe). Output is kept as bytes too. `spawned` gets the child process. */
function cli(args, { env = {}, input = '', cwd, spawned = () => {} } = {}) {
  const home = tmp();
  const base = { ...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'), TENSORFACTORY_API_KEY: KEY, TENSORFACTORY_BASE_URL: baseUrl };
  delete base.TF_CMD;
  delete base.npm_command;
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [bin, ...args], { env: { ...base, ...env }, cwd });
    spawned(child);
    const out = [];
    const err = [];
    child.stdout.on('data', (c) => out.push(c));
    child.stderr.on('data', (c) => err.push(c));
    child.stdin.on('error', () => {});
    child.stdin.end(input);
    const kill = setTimeout(() => child.kill('SIGKILL'), 20_000);
    child.on('close', (status) => {
      clearTimeout(kill);
      const stdout = Buffer.concat(out);
      const stderr = Buffer.concat(err).toString();
      assert.ok(!stdout.includes(KEY) && !stderr.includes(KEY), 'the key never reaches the output');
      const note = `tensorfactory: note: TENSORFACTORY_BASE_URL is ${baseUrl}, so your API key is sent there.\n`;
      resolve({ status, out: stdout, stdout: stdout.toString(), stderr: stderr.split(note).join('') });
    });
  });
}

const starts = () => sessions.map((s) => s.frames[0]);

test('run passes stdout, stderr and the exit code through, and a piped stdin reaches the program', async () => {
  program = (conn, start) => {
    conn.send({ type: 'ready' });
    readStdin(conn, (bytes) => {
      conn.out(`got ${bytes.length} bytes: ${bytes.toString()}`, 'stdout', 3);
      conn.out('a warning\n', 'stderr');
      conn.exit(7);
    });
  };
  const r = await cli(['sandbox', 'run', '--in', ID, 'grep', '-n', '--json', 'x'], { input: 'line one\nline two\n' });
  assert.equal(r.status, 7, r.stderr);
  assert.equal(r.stdout, 'got 18 bytes: line one\nline two\n');
  assert.equal(r.stderr, 'a warning\n');
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), [`GET /v1/sandboxes/${ID}`, `UPGRADE /v1/sandboxes/${ID}/attach`]);
  assert.equal(sessions[0].auth, `Bearer ${KEY}`);
  assert.deepEqual(starts(), [{ type: 'start', command: 'grep', args: ['-n', '--json', 'x'], tty: false }]);
  assert.deepEqual(sessions[0].pongs, ['are you there'], 'a ping is answered with its payload');
  assert.equal(sessions[0].unmasked, false, 'every client frame is masked');
});

test('a local file is uploaded byte for byte in 8 KiB frames, then run with python3', async () => {
  const dir = tmp();
  const file = path.join(dir, 'job.py');
  const bytes = crypto.randomBytes(1024 * 1024);
  fs.writeFileSync(file, bytes);
  let uploaded = null;
  let biggest = 0;
  program = (conn, start) => {
    conn.send({ type: 'ready' });
    if (start.command === 'sh') {
      conn.on((m) => {
        if (m.type === 'stdin') biggest = Math.max(biggest, Buffer.from(m.data, 'base64').length);
      });
      readStdin(conn, (b) => {
        uploaded = b;
        conn.exit(0);
      });
    } else {
      // The whole file back as one large frame, so a big server frame is read too.
      conn.send({ type: 'stdout', data: uploaded.toString('base64') });
      conn.exit(0);
    }
  };
  const r = await cli(['sandbox', 'run', '--in', ID, file, '--fast']);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(uploaded && uploaded.equals(bytes), 'the uploaded bytes are the file');
  assert.equal(biggest, 8192);
  assert.ok(r.out.equals(bytes), 'a 1 MiB stdout frame arrives whole');
  assert.deepEqual(starts(), [
    { type: 'start', command: 'sh', args: ['-c', 'cat > "$0"', '/workspace/job.py'], tty: false },
    { type: 'start', command: 'python3', args: ['/workspace/job.py', '--fast'], tty: false },
  ]);
});

test('each kind of file runs with its interpreter, or made executable', async () => {
  const dir = tmp();
  for (const f of ['a.sh', 'b.mjs', 'tool', 'c.txt']) fs.writeFileSync(path.join(dir, f), 'x');
  const cases = [
    [['a.sh', '1'], 'bash', ['/workspace/a.sh', '1']],
    [['b.mjs'], 'node', ['/workspace/b.mjs']],
    [['tool', '-v'], 'sh', ['-c', 'chmod +x "$0" && exec "$0" "$@"', '/workspace/tool', '-v']],
    [['python', 'c.txt'], 'python', ['/workspace/c.txt']],
  ];
  program = (conn, start) => {
    conn.send({ type: 'ready' });
    if (start.command === 'sh' && start.args[1] === 'cat > "$0"') readStdin(conn, () => conn.exit(0));
    else conn.exit(0);
  };
  for (const [words, command, args] of cases) {
    sessions = [];
    const r = await cli(['sandbox', 'run', '--in', ID, ...words], { cwd: dir });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(starts().length, 2, words.join(' '));
    assert.deepEqual(starts()[1], { type: 'start', command, args, tty: false });
  }
});

test('a failed upload stops before the run and shows the exit code', async () => {
  const file = path.join(tmp(), 'job.py');
  fs.writeFileSync(file, 'print(1)\n');
  program = (conn) => {
    conn.send({ type: 'ready' });
    readStdin(conn, () => {
      conn.out('sh: cannot create /workspace/job.py: Read-only file system\n', 'stderr');
      conn.exit(2);
    });
  };
  const r = await cli(['sandbox', 'run', '--in', ID, file]);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Read-only file system\nCouldn't upload .*job\.py to \/workspace\/job\.py \(exit 2\)\.\n$/);
  assert.equal(sessions.length, 1);
});

test('a missing id says so and opens nothing', async () => {
  const notFound = [404, { error: { type: 'not_found', message: 'No such sandbox.', field: null, retry_after_s: null } }];
  reply = (q) => (q.url === '/v1/sandboxes' ? [200, { sandboxes: [] }] : notFound);
  const r = await cli(['sandbox', 'run', '--in', ID, 'uname']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'No such sandbox.\n');
  assert.equal(sessions.length, 0);
});

test('a stopped sandbox is resumed first, with one line, and one at the end says that it is left running', async () => {
  reply = (q) => {
    if (q.method === 'UPGRADE') return [101];
    if (q.url.endsWith('/resume')) return [200, BOX];
    return [200, { ...BOX, status: 'stopped' }];
  };
  const r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stderr, `Sandbox ${ID} is stopped. Resuming it.\n${LEFT}`);
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), [`GET /v1/sandboxes/${ID}`, `POST /v1/sandboxes/${ID}/resume`, `UPGRADE /v1/sandboxes/${ID}/attach`]);
});

test('an HTTP error on the upgrade shows the API message without the key, and a redirect is not followed', async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [409, { error: { type: 'conflict', message: `Not running for ${q.auth}. Resume it first.`, field: null, retry_after_s: null } }] : [200, BOX]);
  let r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'Not running for Bearer [your key]. Resume it first.\n');
  seen = [];
  reply = (q) => (q.method === 'UPGRADE' ? [302, {}] : [200, BOX]);
  r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'TensorFactory answered HTTP 302.\n');
  assert.equal(seen.length, 2);
});

test('the prompt form is refused before any call', async () => {
  const r = await cli(['sandbox', 'run', '--in', ID, 'Review the code in /workspace']);
  assert.equal(r.status, 2);
  assert.equal(r.stderr, "run takes a file or a program.\n\n  Give OpenCode a task   tensorfactory sandbox run --keep opencode run '<task>'\n");
  assert.equal(seen.length, 0);
});

test('run refuses before any call what it cannot do, and says what to type', async () => {
  for (const [args, message] of [
    [[], /^Without a terminal, run needs a file or a program\.\n\n {2}For example {3}tensorfactory sandbox run job\.py\n\nSee: tensorfactory sandbox --help\n$/],
    [['--bg'], /^--bg needs a file or a program to start\./],
    [['--open', 'omp', 'job.py'], /^run takes --open or a program, not both\./],
    [['--open', 'none'], /^--open takes opencode, omp, pi or shell/],
    [['--open', 'constructor'], /^--open takes opencode, omp, pi or shell/],
    [['--in', 'sleepy-otter', '--keep', 'true'], /^--in uses a sandbox you have, so it takes no --keep\./],
    [['--in', 'sleepy-otter', '--rm', 'true'], /^--in uses a sandbox you have, so it takes no --rm\./],
    [['--keep', '--rm', 'true'], /^run takes --keep or --rm, not both\./],
    [['--bg', '--rm', 'true'], /^--bg leaves the program running, so it takes no --rm\./],
    [['--in', 'sleepy-otter', '--size', 's', 'true'], /^--in uses a sandbox you have, so it takes no --size\./],
    [['--sise', 's', 'true'], /--sise/],
    [[ID, 'job.py'], new RegExp(`^${ID} is a sandbox, not a program\\.\n\n  Run in it   tensorfactory sandbox run --in ${ID} <file or program>\n`)],
  ]) {
    const r = await cli(['sandbox', 'run', ...args]);
    assert.equal(r.status, 2, args.join(' '));
    assert.match(r.stderr, message);
  }
  const r = await cli(['sandbox', 'create', '--', 'job.py']);
  assert.deepEqual([r.status, r.stderr.split('\n').slice(0, 3)], [2, ["create takes options only (got 'job.py').", '', '  Run something   tensorfactory sandbox run <file or program>']]);
  assert.equal(seen.length, 0);
});

const OTTER = { ...BOX, name: 'sleepy-otter' };

test('a command takes a name: found in the list, shown in place of the id, and only the id reaches a URL', async () => {
  const other = { ...BOX, id: `sbx_${'1'.repeat(32)}`, name: '../keys' };
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url === '/v1/sandboxes' ? [200, { sandboxes: [other, OTTER] }] : [200, { ...OTTER, status: 'stopped' }]);
  let r = await cli(['sandbox', 'stop', 'sleepy-otter']);
  assert.deepEqual([r.status, r.stdout], [0, 'sleepy-otter  stopped\n']);
  r = await cli(['sandbox', 'run', '--in', 'sleepy-otter', 'true']);
  assert.deepEqual([r.status, r.stderr], [0, '']);
  r = await cli(['sandbox', 'rm', '../keys']);
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), [
    'GET /v1/sandboxes', `POST /v1/sandboxes/${ID}/stop`,
    'GET /v1/sandboxes', `UPGRADE /v1/sandboxes/${ID}/attach`,
    'GET /v1/sandboxes', `DELETE /v1/sandboxes/${other.id}`,
  ]);
  r = await cli(['sandbox', 'get', 'sleepy-ottre']);
  assert.deepEqual([r.status, r.stderr], [1, 'You have no sandbox named sleepy-ottre.\n\n  See them   tensorfactory sandbox list\n']);
  reply = () => [200, { sandboxes: [OTTER, { ...other, name: 'sleepy-otter' }] }];
  seen = [];
  r = await cli(['sandbox', 'rm', 'sleepy-otter']);
  assert.deepEqual([r.status, r.stderr, seen.length], [1, `2 sandboxes are named sleepy-otter. Use an id: ${ID} or ${other.id}\n`, 1]);
  // one that failed to start does not count while another has the name
  reply = (q) => [200, q.method === 'GET' ? { sandboxes: [{ ...other, name: 'sleepy-otter', status: 'failed' }, OTTER] } : OTTER];
  r = await cli(['sandbox', 'rm', 'sleepy-otter']);
  assert.deepEqual([r.status, seen.at(-1).url], [0, `/v1/sandboxes/${ID}`], r.stderr);
});

test('run --bg: the program starts by a command, its name alone on stdout, an hour of idle time, how to go back in', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'job.py'), 'print(1)\n');
  let stdout = '';
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url.endsWith('/exec') ? [200, { exit_code: 0, stdout, stderr: '', duration_ms: 1000, truncated: false }] : [201, { ...OTTER, idle_timeout_s: 3600 }]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    readStdin(conn, () => conn.exit(0));
  };
  let r = await cli(['sandbox', 'run', '--bg', '--size', 's', 'job.py', '--size', '9'], { cwd: dir });
  assert.deepEqual([r.status, r.stdout], [0, 'sleepy-otter\n'], r.stderr);
  assert.match(r.stderr, /^job\.py runs in the background in sandbox sleepy-otter\.\n\n {2}Go into it {9}tensorfactory sandbox attach sleepy-otter\n {2}Stop the sandbox {3}tensorfactory sandbox stop sleepy-otter\n\nIn it, Ctrl-B, then D, leaves the program running\.\nIt costs \$0\.135 an hour until it stops: when you stop it, or after 60 minutes with nobody connected\.\n/);
  assert.deepEqual(seen.map((q) => q.method + q.url.split(ID).at(-1)), ['POST/v1/sandboxes', 'UPGRADE/attach', 'POST/exec']);
  assert.deepEqual(seen[0].body, { size: 's', idle_timeout_s: 3600 });
  assert.match(seen[2].body.command, / sh python3 \/workspace\/job\.py --size 9$/);
  stdout = 'ended 5\nlast words\n';
  r = await cli(['sandbox', 'run', '--bg', '--idle', '60', 'true', 'a;', ';', 'b;c']);
  assert.deepEqual([r.status, r.stdout], [5, '']);
  assert.match(r.stderr, /^last words\ntrue has already ended, with exit code 5\.\nDeleted sandbox sleepy-otter and its files\./);
  assert.equal(seen[3].body.idle_timeout_s, 60);
  assert.ok(seen[4].body.command.endsWith(" sh true 'a\\;' '\\;' 'b;c'"), seen[4].body.command);
  assert.deepEqual(seen.slice(3).map((q) => q.method + q.url.split(ID).at(-1)), ['POST/v1/sandboxes', 'POST/exec', 'DELETE']);
});

test('run --bg in a new sandbox deletes it only when the program failed or never started, and stops it in every doubt', async () => {
  let exec;
  reply = (q) => (q.url.endsWith('/exec') ? exec : [q.method === 'POST' && !q.url.endsWith('/stop') ? 201 : 200, BOX]);
  const exits = (exit_code, stdout = '') => [200, { exit_code, stdout, stderr: 'no space', duration_ms: 1, truncated: false }];
  for (const [answer, status, message, end] of [
    [exits(0, 'ended 0\n'), 0, 'nginx has already ended, with exit code 0.\n', STOPPED],
    [exits(0, 'ended 4\n'), 4, 'nginx has already ended, with exit code 4.\n', DELETED],
    [exits(0, 'ended 137\n'), 137, 'nginx was killed.\n', STOPPED],
    [exits(0, 'ended \n'), 1, 'nginx was killed.\n', STOPPED],
    [exits(126), 1, "Couldn't start nginx in the background: no space\n", DELETED],
    [exits(137), 1, 'The start of nginx was cut off. It may run in the background.\n', STOPPED],
    [[503, { error: { type: 'sandbox_unavailable', message: 'It may have run.' } }], 1, 'It may have run.\n', STOPPED],
  ]) {
    exec = answer;
    const r = await cli(['sandbox', 'run', '--bg', 'nginx']);
    assert.deepEqual([r.status, r.stdout, r.stderr], [status, '', message + end]);
  }
});

test('run deletes its sandbox only for the exit code of a program that ended by itself, and says when somebody deleted it', async () => {
  let sent;
  let gone = false;
  reply = (q) => {
    if (q.method === 'UPGRADE') return [101];
    if (gone && q.url !== '/v1/sandboxes') return [404, { error: { type: 'not_found', message: 'No such sandbox.' } }];
    return q.method === 'POST' && q.url === '/v1/sandboxes' ? [201, BOX] : [200, q.url === '/v1/sandboxes' ? { sandboxes: [] } : BOX];
  };
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.exit(sent);
  };
  for (const [raw, status, end] of [[0, 0, DELETED], [128, 128, DELETED], [129, 129, STOPPED], [137, 137, STOPPED], [143, 143, STOPPED], [-1, 1, STOPPED], [null, 1, STOPPED]]) {
    sent = raw;
    const r = await cli(['sandbox', 'run', 'job']);
    assert.deepEqual([r.status, r.stderr], [status, CREATED + end], String(raw));
  }
  gone = true;
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.send({ type: 'error', message: 'The connection to the sandbox ended.' });
  };
  const r = await cli(['sandbox', 'run', 'job']);
  assert.deepEqual([r.status, r.stderr], [1, `${CREATED}The connection to the sandbox ended.\nSandbox ${ID} was deleted meanwhile.\n`]);
});

test('a sandbox somebody stopped during the run is not deleted, and an unreadable file makes none', async () => {
  reply = (q) => {
    if (q.method === 'UPGRADE') return [101];
    if (q.url.endsWith('/stop')) return [409, { error: { type: 'conflict', message: 'The sandbox is not running.' } }];
    return [q.method === 'POST' ? 201 : 200, { ...BOX, status: q.method === 'GET' ? 'stopped' : 'running' }];
  };
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.send({ type: 'error', message: 'The connection to the sandbox ended.' });
  };
  let r = await cli(['sandbox', 'run', 'sleep', '600']);
  assert.deepEqual([r.status, r.stderr], [1, `${CREATED}The connection to the sandbox ended.\n${STOPPED}`]);
  if (process.platform === 'win32' || process.getuid() === 0) return;
  const file = path.join(tmp(), 'job.py');
  fs.writeFileSync(file, 'print(1)\n', { mode: 0o000 });
  seen = [];
  r = await cli(['sandbox', 'run', file]);
  assert.deepEqual([r.status, r.stderr, seen.length], [1, `Couldn't read ${file}.\n`, 0]);
});

test('run --bg in a sandbox without tmux says so: a new one is deleted, one you have stays', async () => {
  reply = (q) => (q.url.endsWith('/exec') ? [200, { exit_code: 127, stdout: '', stderr: '' }] : [q.url === '/v1/sandboxes' ? 201 : 200, OTTER]);
  const message = 'This sandbox was made before programs could run in the background. Make a new one.\n';
  let r = await cli(['sandbox', 'run', '--bg', 'sleep', '60']);
  assert.deepEqual([r.status, r.stdout], [1, '']);
  assert.ok(r.stderr.startsWith(`${message}Deleted sandbox sleepy-otter`), r.stderr);
  seen = [];
  r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'sleep', '60']);
  assert.deepEqual([r.status, r.stderr], [1, message]);
  assert.deepEqual(seen.map((q) => q.method), ['GET', 'POST']);
});

test('run --bg --in a stopped sandbox: Ctrl-C says that the sandbox it resumed runs on', posix, async () => {
  let child;
  reply = (q) => {
    if (!q.url.endsWith('/exec')) return [200, { ...BOX, status: q.method === 'GET' ? 'stopped' : 'running' }];
    child.kill('SIGINT');
    return new Promise((resolve) => setTimeout(resolve, 200, [200, { exit_code: 0, stdout: '', stderr: '' }]));
  };
  const r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'sleep', '60'], { spawned: (c) => (child = c) });
  assert.deepEqual([r.status, r.stdout, r.stderr], [130, '', `Sandbox ${ID} is stopped. Resuming it.\n${LEFT}`]);
});

test('the script of --bg and attach against a real tmux: starts, reports an early end with its output, keeps every program', { skip: spawnSync('tmux', ['-V']).status !== 0 }, async () => {
  const dir = tmp();
  const tmux = (...args) => spawnSync('tmux', args, { env, encoding: 'utf8' }).stdout;
  const env = { ...process.env, TMUX_TMPDIR: dir };
  delete env.TMUX;
  let answer;
  reply = (q) => {
    if (!q.url.endsWith('/exec')) return [200, OTTER];
    const x = spawnSync('sh', ['-s'], { input: q.body.command.replaceAll('/workspace', dir), env, encoding: 'utf8' });
    answer = x;
    return [200, { exit_code: x.status, stdout: x.stdout, stderr: x.stderr, duration_ms: 1, truncated: false }];
  };
  try {
    let r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'sh', '-c', 'sleep 60;']);
    assert.deepEqual([r.status, answer.stdout], [0, ''], r.stderr + answer.stderr);
    r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'sh', '-c', "echo first; echo 'last $words'; exit 5"]);
    assert.equal(r.status, 5, r.stderr);
    assert.match(r.stderr, /^first\nlast \$words\nsh has already ended, with exit code 5\.\n/);
    r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'nosuchprogram']);
    assert.equal(r.status, 127);
    assert.match(r.stderr, /nosuchprogram.*\n[^]*nosuchprogram has already ended, with exit code 127\.\n$/);
    r = await cli(['sandbox', 'run', '--in', ID, '--bg', 'sh', '-c', 'kill -9 $$']);
    assert.deepEqual([r.status, r.stderr], [1, 'sh was killed.\n']);
    assert.equal(tmux('list-windows', '-t', '=bg', '-F', '#{pane_dead}'), '0\n1\n1\n1\n');
    assert.match(tmux('list-keys', '-T', 'root', 'C-z'), /if-shell -F .*pane_start_command.* detach-client "send-keys C-z"\n$/);
  } finally {
    tmux('kill-server');
  }
});

test('a lost connection says the sandbox may still run, and exits 1', async () => {
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out('half');
    setTimeout(() => conn.socket.destroy(), 50);
  };
  const r = await cli(['sandbox', 'run', '--in', ID, 'sleep', '100']);
  assert.equal(r.status, 1);
  assert.equal(r.stdout, 'half');
  assert.equal(r.stderr, `Connection lost. The sandbox may still be running.\n\n  Go back to it   tensorfactory sandbox ssh ${ID}\n`);
});

test('a quiet program is kept alive by pings, and a server that answers none of them is a lost connection', async () => {
  const quiet = async (deaf) => {
    program = (conn) => {
      conn.deaf = deaf;
      conn.send({ type: 'ready' });
      setTimeout(() => conn.exit(5), 600);
    };
    const { socket } = await attach.open(`${baseUrl}/sandboxes/${BOX.id}/attach`, { authorization: `Bearer ${KEY}` }, 5000);
    clearInterval(socket.pings);
    socket.keepAlive(50);
    return attach.session(socket, { type: 'start', command: 'sleep' }, { ready() {}, stdout: process.stdout, stderr: process.stderr });
  };
  assert.deepEqual(await quiet(false), { code: 5 });
  assert.ok(sessions[0].pings >= 5, `only ${sessions[0].pings} pings`);
  assert.deepEqual(await quiet(true), { lost: true });
  assert.equal(sessions[1].pings, 3);
});

test('without a tty a silent program gets a ping frame each interval and its exit code; a tty session sends none', async () => {
  const silent = async (tty) => {
    program = (conn) => {
      conn.send({ type: 'ready' });
      setTimeout(() => conn.exit(7), 500);
    };
    const { socket } = await attach.open(`${baseUrl}/sandboxes/${BOX.id}/attach`, { authorization: `Bearer ${KEY}` }, 5000);
    const start = { type: 'start', command: 'sleep', tty };
    return attach.session(socket, start, { ready() {}, stdout: process.stdout, stderr: process.stderr, every: 50 });
  };
  const pings = (n) => sessions[n].frames.filter((m) => m.type === 'ping').length;
  assert.deepEqual(await silent(false), { code: 7 });
  assert.ok(pings(0) >= 5, `only ${pings(0)} ping frames`);
  assert.deepEqual(await silent(true), { code: 7 });
  assert.equal(pings(1), 0, 'a tty session sends no ping frame');
});

test('10 MB of output arrives whole through a stdout nobody reads for a while, and needs no answer', posix, async () => {
  const total = 10 * 1024 * 1024;
  const data = crypto.randomBytes(total);
  program = (conn) => {
    conn.send({ type: 'ready' });
    for (let i = 0; i < total; i += 64 * 1024) conn.out(data.subarray(i, i + 64 * 1024));
    conn.exit(0);
  };
  const home = tmp();
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'), TENSORFACTORY_API_KEY: KEY, TENSORFACTORY_BASE_URL: baseUrl };
  delete env.TF_CMD;
  delete env.npm_command;
  // stdout is a named pipe that nothing reads yet, so only the pipe's own buffer takes output. This end is held open
  // unread so the pipe can be opened for writing, and cat reads it later.
  const fifo = path.join(home, 'out');
  spawnSync('mkfifo', [fifo]);
  const idle = fs.openSync(fifo, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
  const writerFd = fs.openSync(fifo, 'w');
  const child = spawn(process.execPath, [bin, 'sandbox', 'run', '--in', ID, 'cat', 'big'], { env, stdio: ['ignore', writerFd, 'ignore'] });
  fs.closeSync(writerFd);
  const kill = setTimeout(() => child.kill('SIGKILL'), 30_000);
  await new Promise((resolve) => setTimeout(resolve, 1000));
  assert.equal(child.exitCode, null, 'it waits while nothing is read');
  const out = [];
  const cat = spawn('cat', [fifo], { stdio: ['ignore', 'pipe', 'ignore'] });
  cat.stdout.on('data', (c) => out.push(c));
  const status = await new Promise((resolve) => child.on('close', resolve));
  fs.closeSync(idle);
  await new Promise((resolve) => cat.on('close', resolve));
  clearTimeout(kill);
  assert.equal(status, 0);
  assert.ok(Buffer.concat(out).equals(data), 'the output arrives whole once it is read');
  assert.deepEqual([...new Set(sessions[0].frames.map((m) => m.type))], ['start', 'close_stdin'], 'nothing answers the output');
});

test('a full stdout stops the socket from being read until it drains', () => {
  const { session } = require('../lib/attach.js');
  const { EventEmitter } = require('node:events');
  const { Writable } = require('node:stream');
  const calls = [];
  const ws = Object.assign(new EventEmitter(), { send() {}, close() {}, pause: () => calls.push('pause'), resume: () => calls.push('resume') });
  let release;
  const stdout = new Writable({ highWaterMark: 1, write(chunk, enc, done) { release = done; } });
  session(ws, { type: 'start', command: 'x' }, { ready() {}, stdout, stderr: stdout });
  ws.emit('message', { type: 'stdout', data: Buffer.from('more than one byte').toString('base64') });
  ws.emit('message', { type: 'stdout', data: Buffer.from('and more').toString('base64') });
  assert.deepEqual(calls, ['pause'], 'paused once while full');
  release();
  return new Promise((resolve) => setImmediate(resolve)).then(() => {
    release();
    return new Promise((resolve) => setImmediate(resolve));
  }).then(() => {
    assert.deepEqual(calls, ['pause', 'resume'], 'read again on drain');
    ws.emit('end'); // ends the session and its timer
  });
});

/** A stand-in socket for pump: records each stdin frame and when it was sent. */
function frameRecorder() {
  const frames = [];
  return {
    frames,
    ended: false,
    closed: false,
    async stdin(buf) { frames.push({ at: Date.now(), data: Buffer.from(buf) }); },
    async send(m) { if (m.type === 'close_stdin') this.closed = true; },
    close() {},
  };
}

test('without a tty, 20,000 lines written one by one arrive whole and in order in far fewer frames', async () => {
  const { Readable } = require('node:stream');
  const lines = Array.from({ length: 20_000 }, (_, i) => `line ${i}\n`);
  let i = 0;
  // One line a turn of the event loop, as a program that flushes after every line gives them to us.
  const input = new Readable({ read() { setImmediate(() => this.push(i < lines.length ? lines[i++] : null)); } });
  const ws = frameRecorder();
  await attach.pump(ws, input);
  assert.equal(Buffer.concat(ws.frames.map((f) => f.data)).toString(), lines.join(''));
  assert.ok(ws.closed, 'close_stdin after the last line');
  assert.ok(ws.frames.length < 1000, `${ws.frames.length} frames`);
  assert.ok(ws.frames.every((f) => f.data.length <= 8192), 'no frame over 8 KiB');
});

test('without a tty, one lone line goes at once, with the input still open', async () => {
  const { PassThrough } = require('node:stream');
  const input = new PassThrough();
  const ws = frameRecorder();
  const done = attach.pump(ws, input);
  const start = Date.now();
  input.write('only line\n');
  while (!ws.frames.length && Date.now() - start < 5000) await new Promise((resolve) => setTimeout(resolve, 2));
  assert.equal(ws.frames.length, 1);
  assert.equal(ws.frames[0].data.toString(), 'only line\n');
  // it waits 10 ms for more. A busy CI machine took 69
  assert.ok(ws.frames[0].at - start < 1000, `${ws.frames[0].at - start} ms`);
  input.end();
  await done;
  assert.ok(ws.closed);
});

test('5 MB of input reaches a program that takes it slowly, with never more than 1 MiB untaken', async () => {
  const total = 5 * 1024 * 1024;
  const input = crypto.randomBytes(total);
  let most = 0;
  program = (conn) => {
    const parts = [];
    let got = 0;
    let taken = 0;
    // Takes 64 KiB every 10 ms.
    const timer = setInterval(() => {
      const n = Math.min(64 * 1024, got - taken);
      if (n <= 0) return;
      taken += n;
      conn.send({ type: 'taken', bytes: n });
    }, 10);
    conn.on((m) => {
      if (m.type === 'stdin') {
        parts.push(Buffer.from(m.data, 'base64'));
        got += parts.at(-1).length;
        most = Math.max(most, got - taken);
      }
      if (m.type === 'close_stdin') {
        clearInterval(timer);
        conn.out(crypto.createHash('sha256').update(Buffer.concat(parts)).digest('hex'));
        conn.exit(0);
      }
    });
    conn.send({ type: 'ready' });
  };
  const r = await cli(['sandbox', 'run', '--in', ID, 'sha256sum'], { input });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stdout, crypto.createHash('sha256').update(input).digest('hex'));
  assert.ok(most <= 1024 * 1024, `${most} bytes untaken at most`);
  assert.ok(most > 512 * 1024, `the window was used: ${most} bytes untaken at most`);
});

test('an error frame shows its message and exits 1', async () => {
  program = (conn) => {
    conn.send({ type: 'error', message: 'The sandbox failed.\u001b[31m' });
    const c = Buffer.alloc(2);
    c.writeUInt16BE(1011, 0);
    conn.frame(0x8, c);
  };
  const r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, 'The sandbox failed.[31m\n');
});

test('create without a terminal prints the sandbox as before, and --open omp adds the tool', async () => {
  reply = () => [201, BOX];
  const r = await cli(['sandbox', 'create', '--open', 'omp']);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, new RegExp(`^id +${ID}$`, 'm'));
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), ['POST /v1/sandboxes']);
  assert.deepEqual(seen[0].body, { tools: ['omp'] });
  const bad = await cli(['sandbox', 'create', '--open', 'vim']);
  assert.equal(bad.status, 2);
  assert.match(bad.stderr, /--open takes opencode, omp, pi, shell or none/);
});

test('a signal during the create, the upload or the run stops the sandbox first, and a second one does not end that', posix, async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'job.py'), 'print(1)\n');
  const { signals } = os.constants;
  for (const [when, signal] of [['create', 'SIGINT'], ['opening', 'SIGINT'], ['upload', 'SIGINT'], ['upload', 'SIGHUP'], ['run', 'SIGTERM'], ['run', 'SIGINT']]) {
    seen = [];
    sessions = [];
    let child;
    reply = (q) => {
      if (q.method === 'UPGRADE' && when === 'opening') child.kill(signal);
      if (q.method === 'UPGRADE') return when === 'opening' ? [0] : [101];
      const stop = q.url.endsWith('/stop');
      if (stop) child.kill('SIGTERM');
      else if (when === 'create') child.kill(signal);
      // the signal is there before the answer
      return new Promise((resolve) => setTimeout(resolve, 200, stop ? [200, { ...BOX, status: 'stopped' }] : [201, BOX]));
    };
    program = (conn, start) => {
      conn.send({ type: 'ready' });
      if (start.command === 'sh' && when === 'run') readStdin(conn, () => conn.exit(0));
      else child.kill(signal);
    };
    const r = await cli(['sandbox', 'run', 'job.py'], { cwd: dir, spawned: (c) => (child = c) });
    assert.equal(r.status, 128 + signals[signal], `${when} ${signal}: ${r.stderr}`);
    const attaches = { create: 0, opening: 1, upload: 1, run: 2 }[when];
    assert.deepEqual(seen.map((q) => q.method + q.url.split(ID).at(-1)), ['POST/v1/sandboxes', ...Array(attaches).fill('UPGRADE/attach'), 'POST/stop'], when);
    const lines = [CREATED, 'Stopping the sandbox. This can take a moment.\n'];
    assert.equal(r.stderr, (when === 'create' ? lines.reverse() : lines).join('') + STOPPED);
  }
});

test('an output closed early (| head) still stops the sandbox', posix, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : [201, BOX]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    const more = setInterval(() => conn.out('line\n'), 20);
    conn.socket.on('close', () => clearInterval(more));
  };
  const r = await cli(['sandbox', 'run', 'yes'], { spawned: (c) => c.stdout.once('data', () => c.stdout.destroy()) });
  assert.equal(r.status, 1);
  assert.equal(r.stderr, `${CREATED}Stopping the sandbox. This can take a moment.\n${STOPPED}`);
  assert.equal(seen.at(-1).url, `/v1/sandboxes/${ID}/stop`);
});

test('Ctrl-C while a plain create waits says how to find the sandbox; in run it says that a resumed one runs on', posix, async () => {
  let child;
  const spawned = (c) => (child = c);
  const later = (answer) => new Promise((resolve) => setTimeout(resolve, 300, answer));
  reply = () => {
    child.kill('SIGINT');
    return later([201, BOX]);
  };
  let r = await cli(['sandbox', 'create'], { spawned });
  assert.deepEqual([r.status, r.stdout, r.stderr], [130, '', 'The sandbox may still be starting.\n\n  Check it   tensorfactory sandbox list\n']);
  // while the resume waits, while the connection opens, and while the program runs
  const resuming = `Sandbox ${ID} is stopped. Resuming it.\n`;
  for (const when of ['resume', 'opening', 'run']) {
    reply = (q) => {
      if (q.method === 'GET') return [200, { ...BOX, status: 'stopped' }];
      const now = q.method === 'UPGRADE' ? 'opening' : 'resume';
      if (now === when) child.kill('SIGINT');
      if (now === 'resume') return later([200, BOX]);
      return when === 'opening' ? [0] : [101];
    };
    program = (conn) => {
      conn.send({ type: 'ready' });
      child.kill('SIGINT');
    };
    r = await cli(['sandbox', 'run', '--in', ID, 'sleep', '99'], { spawned });
    assert.deepEqual([r.status, r.stderr], [130, resuming + (when === 'resume' ? LEFT.replace('runs', 'may still run') : LEFT)], when);
  }
});

test('a program that cannot start in a sandbox this command resumed: says that it runs, is charged, and how to stop it', async () => {
  const refused = [503, { error: { type: 'sandbox_unavailable', message: 'Sandboxes are not available right now.' } }];
  let status = 'stopped';
  let after = 'running';
  reply = (q) => {
    if (q.method === 'UPGRADE') return refused;
    if (q.url.endsWith('/resume')) {
      status = after;
      return [200, { ...BOX, status: 'running' }];
    }
    return status === 'gone' ? [500, {}] : [200, { ...BOX, status }];
  };
  let r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.status, 1);
  assert.equal(r.stderr, `Sandbox ${ID} is stopped. Resuming it.\nSandboxes are not available right now.\n${LEFT}`);
  // it was running before: nothing this command started
  r = await cli(['sandbox', 'run', '--in', ID, 'true']);
  assert.equal(r.stderr, 'Sandboxes are not available right now.\n');
  // the API can't be asked, and the API says it does not run
  for (const [state, end] of [['gone', LEFT.replace('runs', 'may still run')], ['failed', '']]) {
    [status, after] = ['stopped', state];
    r = await cli(['sandbox', 'run', '--in', ID, 'true']);
    assert.equal(r.stderr, `Sandbox ${ID} is stopped. Resuming it.\nSandboxes are not available right now.\n${end}`);
  }
});

test('run in a new sandbox deletes it afterwards, also when the program fails, and --keep stops it', async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url.endsWith('/stop') ? [200, { ...BOX, status: 'stopped' }] : [201, BOX]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    readStdin(conn, (b) => {
      conn.out(b.toString().toUpperCase());
      conn.exit(3);
    });
  };
  let r = await cli(['sandbox', 'run', '--size', 's', 'tr', 'a-z', 'A-Z'], { input: 'quiet\n' });
  assert.equal(r.status, 3);
  assert.equal(r.stdout, 'QUIET\n');
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url}`), ['POST /v1/sandboxes', `UPGRADE /v1/sandboxes/${ID}/attach`, `DELETE /v1/sandboxes/${ID}`]);
  assert.deepEqual(seen[0].body, { size: 's' });
  assert.equal(r.stderr, `${CREATED}${DELETED}`);
  r = await cli(['sandbox', 'run', '--keep', 'omp', '-p', 'hi'], { input: '' });
  assert.deepEqual([r.status, r.stderr], [3, `Created sandbox ${ID}.\n${STOPPED}`]);
  assert.deepEqual(seen[3].body, { tools: ['omp'] });
});

test('run in a new sandbox stops it after a lost connection too', async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url.endsWith('/stop') ? [200, { ...BOX, status: 'stopped' }] : [201, BOX]);
  program = (conn) => conn.socket.destroy();
  const r = await cli(['sandbox', 'run', 'true']);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^Created sandbox .*\nConnection lost\.[^]*\nStopped sandbox /);
  assert.equal(seen.at(-1).url, `/v1/sandboxes/${ID}/stop`);
});

test('ssh needs a terminal, and --json goes with neither ssh nor run', async () => {
  let r = await cli(['sandbox', 'ssh', ID]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, new RegExp(`^ssh needs a terminal\\.\n\n  Without one   tensorfactory sandbox run --in ${ID} <file or program>\n`));
  r = await cli(['sandbox', 'attach', ID]);
  assert.deepEqual([r.status, r.stderr.split('\n')[0]], [2, 'attach needs a terminal.']);
  r = await cli(['sandbox', 'run', '--json', 'true']);
  assert.equal(r.status, 2);
  assert.equal(seen.length, 0);
});

// The live terminal through a real pty: python3's pty module drives it, so this needs python3.
const python = process.platform === 'win32' ? null : ['python3', 'python'].find((p) => spawnSync(p, ['-c', 'import pty'], { stdio: 'ignore' }).status === 0);

const RESET = '\x1b[?1049l\x1b[?25h\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l';

/**
 * Runs `sandbox ssh` (or `args`) in a real pty, 24x80, from a shell that saves `stty -a` before and after. The driver types Ctrl-C
 * once `typeAt` shows (never, for a text that does not: a key at the cut would reach the CLI itself), and resizes to 50x132 once "ctrl-c reached" shows. Answers the exit status, all
 * the pty showed, and whether the terminal's modes came back as they were.
 */
async function sshInPty(args = ['ssh', ID], typeAt = 'hello from the sandbox', term = 'xterm-256color', keys = ['\x03']) {
  const dir = tmp();
  const driver = path.join(dir, 'drive.py');
  fs.writeFileSync(driver, `
import fcntl, os, pty, select, struct, sys, termios, time
def size(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
pid, fd = pty.fork()
if pid == 0:
    size(0, 24, 80)
    os.execvp(sys.argv[1], sys.argv[1:])
out, step, end, at = b"", 0, time.time() + 20, os.environ["TYPE_AT"].encode()
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        out += data
    if step == 0 and at in out:
        time.sleep(0.3)
        lflag = termios.tcgetattr(fd)[3]
        if not lflag & (termios.ICANON | termios.ECHO | termios.ISIG):
            out += b"[raw mode on]"
        for key in os.environ["KEYS"].split(" "):
            os.write(fd, key.encode())
            time.sleep(0.2)
        step = 1
    if step == 1 and b"ctrl-c reached" in out:
        size(fd, 50, 132)
        step = 2
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(os.WEXITSTATUS(status))
`);
  const before = path.join(dir, 'before');
  const afterFile = path.join(dir, 'after');
  const script = 'trap : INT; stty -a > "$1"; f="$2"; shift 2; "$@"; echo "exit=$?"; stty -a > "$f"';
  const home = tmp();
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'), TENSORFACTORY_API_KEY: KEY, TENSORFACTORY_BASE_URL: baseUrl, TERM: term, TYPE_AT: typeAt, KEYS: keys.join(' ') };
  delete env.TF_CMD;
  delete env.npm_command;
  const r = await new Promise((resolve) => {
    const child = spawn(python, [driver, 'sh', '-c', script, 'sh', before, afterFile, process.execPath, bin, 'sandbox', ...args], { env });
    let stdout = '';
    child.stdout.on('data', (c) => (stdout += c));
    child.stderr.on('data', (c) => (stdout += c));
    const kill = setTimeout(() => child.kill('SIGKILL'), 30_000);
    child.on('close', (status) => {
      clearTimeout(kill);
      resolve({ status, stdout });
    });
  });
  // The size line differs by the resize. macOS sets PENDIN for a moment whenever canonical mode comes back.
  const modes = [before, afterFile].map((f) => fs.readFileSync(f, 'utf8').split('\n').slice(1).join('\n').replace(/-?pendin/g, ''));
  return { ...r, restored: modes[0] === modes[1] };
}

test('ssh in a real terminal: raw mode, size and resize, Ctrl-C reaches the program, terminal restored', { skip: posix.skip || !python }, async () => {
  const seenStdin = [];
  program = (conn, start) => {
    conn.send({ type: 'ready' });
    conn.out('hello from the sandbox\r\n');
    conn.on((m) => {
      if (m.type === 'stdin') {
        const b = Buffer.from(m.data, 'base64');
        seenStdin.push(b);
        if (b.includes(3)) conn.out('ctrl-c reached\r\n');
      }
      if (m.type === 'resize') conn.exit(0);
    });
  };
  const r = await sshInPty();
  assert.equal(r.status, 0, r.stdout);
  assert.ok(!r.stdout.includes(KEY));
  assert.match(r.stdout, /\[raw mode on\]/);
  assert.match(r.stdout, /ctrl-c reached/);
  assert.match(r.stdout, /exit=0/);
  assert.ok(r.stdout.replace(/\r/g, '').includes(`Sandbox ${ID} runs until it is idle for 5 minutes.\n\n  Stop it now     tensorfactory sandbox stop ${ID}\n  Open it again   tensorfactory sandbox ssh ${ID}\nexit=0`), r.stdout);
  const frames = sessions[0].frames;
  assert.deepEqual(frames[0], { type: 'start', command: 'bash', args: ['-l'], tty: true, term: 'xterm-256color', rows: 24, cols: 80 });
  assert.ok(seenStdin.some((b) => b.length === 1 && b[0] === 3), 'the Ctrl-C key went at once, in a frame of its own');
  assert.deepEqual(frames.find((m) => m.type === 'resize'), { type: 'resize', rows: 50, cols: 132 });
  assert.ok(r.restored, 'the terminal is put back as it was');
  assert.ok(!r.stdout.includes(RESET), 'a program that exits by itself cleans up its own screen');
});

test('create in a terminal that cannot open it says that the sandbox runs, is charged, and how to stop it', { skip: posix.skip || !python }, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [404, { error: { type: 'not_found', message: 'No such endpoint.' } }] : q.method === 'POST' ? [201, BOX] : [200, q.url.endsWith(ID) ? BOX : { sandboxes: [BOX] }]);
  const r = await sshInPty(['create']);
  assert.ok(r.stdout.replace(/\r/g, '').includes(`No such endpoint.\n${LEFT}exit=1`), r.stdout);
});

test('run in a terminal opens OpenCode in a new sandbox, and leaving it stops the sandbox', { skip: posix.skip || !python }, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : [201, OTTER]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out('hello from the sandbox\r\n');
    conn.exit(0);
  };
  const r = await sshInPty(['run'], 'nobody types');
  assert.match(r.stdout, /name +sleepy-otter\r?\nprice +\$0\.135 an hour\r?\nOpening OpenCode\. When you leave it, the sandbox stops\. Its files stay until it is deleted\.\r?\n/);
  assert.ok(r.stdout.replace(/\r/g, '').includes(`${STOPPED.replace(`ssh ${ID}`, 'run --in sleepy-otter').replaceAll(ID, 'sleepy-otter')}exit=0`), r.stdout);
  assert.equal(starts()[0].command, 'opencode');
  assert.deepEqual(seen.map((q) => q.method + q.url.split(ID).at(-1)), ['GET/v1/sandbox-settings', 'POST/v1/sandboxes', 'UPGRADE/attach', 'POST/stop']);
  assert.deepEqual(seen[1].body, {});
  const pi = await sshInPty(['run', 'pi'], 'nobody types', 'xterm-ghostty');
  assert.deepEqual([starts()[1].command, starts()[1].tty, starts()[1].term], ['pi', true, 'xterm-256color']);
  assert.deepEqual(seen[5].body, { tools: ['pi'] });
  assert.match(pi.stdout, / {2}Open it {5}tensorfactory sandbox run --in sleepy-otter --open pi\r?\n/);
});

test("the account's settings choose what run opens and whether leaving deletes, and an option typed wins", { skip: posix.skip || !python }, async () => {
  let settings = [200, { on_exit: 'delete', open: 'pi', size: 's', idle_timeout_s: 900 }];
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url === '/v1/sandbox-settings' ? settings : [q.url === '/v1/sandboxes' ? 201 : 200, OTTER]);
  /** What `args` opened, the create's body, the call that ended it and what was printed */
  const left = async (args, code = 0) => {
    seen = [];
    sessions = [];
    program = (conn) => {
      conn.send({ type: 'ready' });
      conn.exit(code);
    };
    const { stdout } = await sshInPty(args, 'nobody types');
    const { method, url } = seen.at(-1);
    return [starts()[0].command, seen.find((q) => q.method === 'POST').body, method + url.split(ID).at(-1), stdout.replaceAll('\r', '')];
  };
  const [opened, body, end, text] = await left(['run']);
  assert.deepEqual([opened, body, end], ['pi', { tools: ['pi'] }, 'DELETE']);
  assert.match(text, /When you leave it, the sandbox and its files are deleted\. To keep them: --keep\n/);
  assert.match(text, /Deleting sandbox sleepy-otter\.\nDeleted sandbox sleepy-otter and its files\.\nexit=0/);
  const killed = await left(['run'], 137);
  assert.equal(killed[2], 'POST/stop', 'a killed program never deletes');
  assert.match(killed[3], /Not deleting sandbox sleepy-otter, because the program ended with code 137\.\nStopped sandbox sleepy-otter\./);
  assert.equal((await left(['run', '--keep']))[2], 'POST/stop');
  assert.deepEqual((await left(['run', '--open', 'opencode'])).slice(0, 3), ['opencode', {}, 'DELETE']);
  const made = await left(['create']);
  assert.deepEqual([made[0], made[2]], ['pi', 'POST/stop'], 'create follows what opens, and never deletes');
  const answer = reply;
  reply = (q) => (q.method === 'DELETE' ? [503, { error: { type: 'x', message: 'Not now.' } }] : answer(q));
  assert.match((await left(['run']))[3], /Couldn't delete sandbox sleepy-otter: Not now\.\nIt may still run, and is charged until it is idle for 5 minutes\.\n\n {2}Delete it {3}tensorfactory sandbox rm sleepy-otter\nexit=1/);
  reply = answer;
  settings = [200, { ...settings[1], on_exit: 'stop', open: 'opencode' }];
  assert.equal((await left(['run', '--rm']))[2], 'DELETE');
  // one that can't be read, or that this version doesn't know, is ours: a stop loses nothing
  for (settings of [[503, { error: { type: 'x', message: 'No.' } }], [200, { on_exit: 'later', open: 'vim' }], [200, { open: ['pi'] }], [200, [1]], [200, null]]) {
    assert.deepEqual((await left(['run'])).slice(0, 3), ['opencode', {}, 'POST/stop']);
  }
});

test('a closed window never deletes, also when the shell ignores HUP and the program ends well later', { skip: posix.skip || !python }, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : [q.url === '/v1/sandboxes' ? 201 : 200, OTTER]);
  let ended;
  const over = new Promise((resolve) => (ended = resolve));
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out('up');
    setTimeout(() => {
      conn.exit(0);
      ended();
    }, 2000);
  };
  // stderr goes to a file: tf would end at its first message to a terminal that is gone
  const driver = `
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("sh", ["sh", "-c", 'trap "" HUP; "$@" 2>/dev/null; :', "sh", *sys.argv[1:]])
out, end = b"", time.time() + 20
while b"up" not in out and time.time() < end:
    if select.select([fd], [], [], 0.1)[0]:
        out += os.read(fd, 4096)
time.sleep(0.3)
os.close(fd)
os.waitpid(pid, 0)
`;
  const home = tmp();
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'), TENSORFACTORY_API_KEY: KEY, TENSORFACTORY_BASE_URL: baseUrl, TERM: 'xterm' };
  const child = spawn(python, ['-c', driver, process.execPath, bin, 'sandbox', 'run', '--rm', '--open', 'shell'], { env, stdio: 'ignore' });
  await Promise.all([over, new Promise((resolve) => child.on('close', resolve))]);
  assert.deepEqual(seen.map((q) => q.method), ['POST', 'UPGRADE']);
});

test('leaving OpenCode does not wait for a slow stop, and says when a stop was refused', { skip: posix.skip || !python }, async () => {
  const slow = () => new Promise((resolve) => setTimeout(resolve, 8000, [200, OTTER]));
  let stop = slow;
  let get = () => [200, OTTER];
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url.endsWith('/stop') ? stop() : q.method === 'GET' ? get() : [201, OTTER]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.exit(0);
  };
  const began = Date.now();
  // OpenCode is gone when the first Ctrl-C arrives here, as with the second of two quick ones
  let r = await sshInPty(['run'], 'until it is deleted.');
  assert.ok(Date.now() - began < 5500, 'back before the stop is answered');
  assert.match(r.stdout, /\^CStopping sandbox sleepy-otter\. This can take a minute\.\r?\n\r?\n {2}Open it {5}tensorfactory [^]* rm sleepy-otter\r?\n[^]*after it was made\.\r?\nIf the stop fails, it stops by itself after 5 minutes idle\.\r?\nexit=0/);
  get = () => [200, { ...OTTER, status: 'stopped' }];
  r = await sshInPty(['run'], 'nobody types');
  assert.match(r.stdout, /Stopped sandbox sleepy-otter\.\r?\n[^]*after it was made\.\r?\nexit=0/);
  get = slow; // the network is gone: nothing says that the stop was ever asked for
  r = await sshInPty(['run'], 'nobody types');
  assert.match(r.stdout, /Sandbox sleepy-otter may still be running: Couldn't reach [^\r\n]*: no answer in 3 s\.\r?\n\r?\n {2}Stop it {3}tensorfactory sandbox stop sleepy-otter\r?\nexit=1/);
  assert.doesNotMatch(r.stdout, /Stopping|Stopped/);
  get = () => [200, OTTER];
  stop = () => [200, { ...OTTER, status: 'failed', error: 'lost' }];
  r = await sshInPty(['run'], 'nobody types');
  assert.match(r.stdout, /Sandbox sleepy-otter is lost, and its files with it\.\r?\nexit=1/);
  stop = () => [503, { error: { type: 'sandbox_unavailable', message: 'Not right now.' } }];
  r = await sshInPty(['run'], 'nobody types');
  assert.match(r.stdout, /Couldn't stop sandbox sleepy-otter: Not right now\.\r?\n\r?\n {2}Stop it {3}tensorfactory sandbox stop sleepy-otter\r?\nexit=1/);
});

test('run --in opens OpenCode and stops the sandbox after it only when it had to resume it', { skip: posix.skip || !python }, async () => {
  let status = 'running';
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url === '/v1/sandboxes' ? [200, { sandboxes: [{ ...OTTER, status }] }] : [200, OTTER]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.exit(0);
  };
  let r = await sshInPty(['run', '--in', 'sleepy-otter'], 'nobody types');
  assert.match(r.stdout, /Sandbox sleepy-otter runs until it is idle for 5 minutes\./);
  assert.ok(!seen.some((q) => q.url.endsWith('/stop')));
  status = 'stopped';
  r = await sshInPty(['run', '--in', 'sleepy-otter'], 'nobody types');
  assert.match(r.stdout, /Stopped sandbox sleepy-otter\./);
  assert.ok(seen.at(-1).url.endsWith('/stop'));
});

test('Ctrl-Z is taken out of each read beside other keys, and never out of a paste', () => {
  const { withoutCtrlZ } = require('../lib/attach');
  for (const [reads, want] of [
    [['a\x1ab'], ['ab']],
    [['\x1b\x1a', '\x1b', 'x\x1b\x1ay'], ['', '\x1b', 'xy']],
    [['\x1b[<0;9;9M\x1a', '\x1a'], ['\x1b[<0;9;9M', '']],
    [['\x1b[122;5u\x1b[122;5:3uq\x1b[27;5;122~'], ['q']],
    [['\x1b[122;1uz\x1b[121;5u'], ['\x1b[122;1uz\x1b[121;5u']],
    [['\x1a\x1b[200~x\x1ay\x1b[201~\x1az'], ['\x1b[200~x\x1ay\x1b[201~z']],
    [['\x1b[200~x\x1a', 'y\x1a\x1b[20', '1~\x1az'], ['\x1b[200~x\x1a', 'y\x1a\x1b[20', '1~z']],
    [['\x1b[20', '0~\x1a\x1b[201~\x1a'], ['\x1b[20', '0~\x1a\x1b[201~']],
    [['caf\u00e9\x1a'], ['caf\u00e9']],
  ]) {
    const typed = withoutCtrlZ();
    assert.deepEqual(reads.map((r) => typed(Buffer.from(r)).toString()), want);
  }
});

test('Ctrl-Z goes to a shell but not to OpenCode, which would pause itself with no shell to wake it', { skip: posix.skip || !python }, async () => {
  for (const [args, want] of [[['ssh', ID], '\x1a\x1b[122;5uz\x03'], [['ssh', ID, '--', 'opencode'], 'z\x03']]) {
    let typed = '';
    program = (conn) => {
      conn.send({ type: 'ready' });
      conn.out('hello from the sandbox\r\n');
      conn.on((m) => {
        if (m.type === 'stdin') typed += Buffer.from(m.data, 'base64');
        if (typed.includes('\x03')) conn.exit(0);
      });
    };
    await sshInPty(args, undefined, undefined, ['\x1a', '\x1b[122;5u', 'z', '\x03']);
    assert.equal(typed, want);
  }
});

test('attach resumes a stopped sandbox and goes into the program that --bg started', { skip: posix.skip || !python }, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [101] : q.url === '/v1/sandboxes' ? [200, { sandboxes: [{ ...OTTER, status: 'stopped' }] }] : [200, OTTER]);
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.exit(0);
  };
  const r = await sshInPty(['attach', 'sleepy-otter'], 'nobody types');
  assert.match(r.stdout, /Sandbox sleepy-otter is stopped\. Resuming it\.\r?\n[^]*Open it again {3}tensorfactory sandbox attach sleepy-otter\r?\nexit=0/);
  assert.match(starts()[0].args[1], /exec tmux -u attach -t =bg$/);
  assert.deepEqual(seen.map((q) => q.method + q.url.split(ID).at(-1)), ['GET/v1/sandboxes', 'POST/resume', 'UPGRADE/attach']);
});

test('Ctrl-C while create opens the terminal says that the sandbox runs and how to stop it', { skip: posix.skip || !python }, async () => {
  reply = (q) => (q.method === 'UPGRADE' ? [0] : [201, BOX]);
  const r = await sshInPty(['create'], 'until it is deleted.');
  assert.ok(r.stdout.replace(/\r/g, '').endsWith(`${LEFT}exit=130\n`), r.stdout);
});

test('a cut connection in a live terminal undoes what the program did to the screen', { skip: posix.skip || !python }, async () => {
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out('\x1b[?1049h\x1b[?25lhello from the sandbox');
    setTimeout(() => conn.socket.destroy(), 300);
  };
  const r = await sshInPty(['ssh', ID], 'nobody types');
  assert.match(r.stdout, /Connection lost\.[^]*\r?\nexit=1/);
  assert.ok(r.stdout.indexOf(RESET) > 0 && r.stdout.indexOf(RESET) < r.stdout.indexOf('Connection lost'), 'before the message');
  assert.ok(r.restored);
});

test('a live terminal the API ends for idleness says how to open it again, after the terminal is back', { skip: posix.skip || !python }, async () => {
  const message = 'Nothing was sent or received for 60 seconds, so the connection was closed.';
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out('hello from the sandbox\r\n');
    setTimeout(() => {
      conn.send({ type: 'error', message });
      conn.frame(0x8, Buffer.from([0x03, 0xf3]));
    }, 300);
  };
  const r = await sshInPty(['ssh', ID], 'nobody types');
  assert.equal(r.status, 0, r.stdout);
  assert.ok(r.stdout.replace(/\r/g, '').includes(`${message}\nA sandbox stops when it is idle for 5 minutes.\n\n  Stop it now     tensorfactory sandbox stop ${ID}\n  Open it again   tensorfactory sandbox ssh ${ID}\nexit=1`), r.stdout);
  assert.ok(r.restored, 'the terminal is put back first');
  assert.ok(r.stdout.indexOf(RESET) > 0 && r.stdout.indexOf(RESET) < r.stdout.indexOf(message), 'and so is the screen');
});

/** The stand-in runs cp's script with a real sh and tar, `dir` in place of /workspace. */
const packs = (dir, env = {}) => (conn, start) => {
  conn.send({ type: 'ready' });
  const [flag, script, remote] = start.args;
  const x = spawnSync(start.command, [flag, script, remote.replace('/workspace', dir)], { env: { ...process.env, COPYFILE_DISABLE: '1', ...env }, maxBuffer: 1e8 });
  for (let i = 0; i < x.stdout.length; i += 65536) conn.out(x.stdout.subarray(i, i + 65536));
  if (x.stderr.length) conn.out(x.stderr, 'stderr');
  conn.exit(x.status);
};

/** A .tar.gz of [name, type, text or link target, mode] entries, for archives no honest tar makes. Types: 0 file, 2 link, 5 folder, 6 pipe. */
function tarball(...entries) {
  const blocks = entries.flatMap(([name, type, text = '', mode = 0o755]) => {
    const head = Buffer.alloc(512);
    const put = (at, s) => head.write(s, at, 'latin1');
    const body = type === '0' ? Buffer.from(text) : Buffer.alloc(0);
    put(0, name);
    put(100, `${mode.toString(8).padStart(7, '0')}\0`);
    put(108, '0000000\0');
    put(116, '0000000\0');
    put(124, `${body.length.toString(8).padStart(11, '0')}\0`);
    put(136, '00000000000\0');
    put(148, '        ');
    put(156, type);
    if (type === '2') put(157, text);
    put(257, 'ustar\x0000');
    put(148, `${head.reduce((a, b) => a + b, 0).toString(8).padStart(6, '0')}\0 `);
    return [head, body, Buffer.alloc((512 - (body.length % 512)) % 512)];
  });
  return zlib.gzipSync(Buffer.concat([...blocks, Buffer.alloc(1024)]));
}

/** The stand-in sends `bytes` as what the sandbox packed, then ends with `code`. */
const sends = (bytes, code = 0) => (conn) => {
  conn.send({ type: 'ready' });
  conn.out(bytes);
  conn.exit(code);
};

test('cp brings a folder or a file as it is, and never over something there', posix, async () => {
  const box = tmp();
  const big = crypto.randomBytes(3 * 1024 * 1024);
  fs.mkdirSync(path.join(box, '-my results', 'deep'), { recursive: true });
  fs.writeFileSync(path.join(box, '-my results', 'deep', 'big.bin'), big);
  fs.writeFileSync(path.join(box, '-my results', 'go.sh'), 'echo go\n', { mode: 0o755 });
  fs.symlinkSync('deep/big.bin', path.join(box, '-my results', 'latest'));
  fs.symlinkSync('-my results', path.join(box, 'link'));
  program = packs(box);
  const cwd = tmp();
  let r = await cli(['sandbox', 'cp', `${ID}:-my results/`], { cwd });
  assert.deepEqual([r.status, r.stdout, r.stderr], [0, 'Saved -my results\n', '']);
  assert.ok(fs.readFileSync(path.join(cwd, '-my results', 'deep', 'big.bin')).equals(big));
  assert.equal(fs.statSync(path.join(cwd, '-my results', 'go.sh')).mode & 0o777, 0o755);
  assert.equal(fs.readlinkSync(path.join(cwd, '-my results', 'latest')), 'deep/big.bin');
  assert.deepEqual(starts()[0].args.slice(2), ['/workspace/-my results']);

  // one file, by its full path, under a new name; then a link, into a folder that is there
  r = await cli(['sandbox', 'cp', `${ID}:/workspace/-my results/go.sh`, 'mine.sh'], { cwd });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(fs.readFileSync(path.join(cwd, 'mine.sh'), 'utf8'), 'echo go\n');
  fs.mkdirSync(path.join(cwd, 'out'));
  r = await cli(['sandbox', 'cp', `${ID}:link`, 'out'], { cwd });
  assert.equal(r.stdout, `Saved ${path.join('out', 'link')}\n`, r.stderr);
  assert.ok(fs.lstatSync(path.join(cwd, 'out', 'link')).isDirectory(), 'what the link points to, not the link');

  seen = [];
  fs.writeFileSync(path.join(cwd, 'mine.sh'), 'changed by me\n');
  r = await cli(['sandbox', 'cp', `${ID}:go.sh`, 'mine.sh'], { cwd });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /mine\.sh is there already\. Name another place, or move it away\.\n$/);
  r = await cli(['sandbox', 'cp', `${ID}:go.sh`, 'no/such/place'], { cwd });
  assert.match(r.stderr, /^There is no folder .*such\.\n$/);
  assert.deepEqual(seen, [], 'both are known before anything is asked');
  assert.equal(fs.readFileSync(path.join(cwd, 'mine.sh'), 'utf8'), 'changed by me\n');
  assert.deepEqual(fs.readdirSync(cwd).sort(), ['-my results', 'mine.sh', 'out'], 'nothing else is left');
});

test('cp starts a stopped sandbox and stops it again, also when the copy fails', async () => {
  reply = (r) => (r.method === 'UPGRADE' ? [101] : [200, { ...BOX, status: r.url.endsWith('/resume') ? 'running' : 'stopped' }]);
  program = sends(tarball(['a.txt', '0', 'hi']));
  const cwd = tmp();
  let r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd });
  assert.deepEqual([r.status, r.stdout, r.stderr], [0, 'Saved a.txt\n', `Sandbox ${ID} is stopped. Resuming it.\n${STOPPED}`]);
  assert.equal(fs.readFileSync(path.join(cwd, 'a.txt'), 'utf8'), 'hi');
  assert.deepEqual(seen.map((q) => `${q.method} ${q.url.split(ID)[1]}`), ['GET ', 'POST /resume', 'UPGRADE /attach', 'POST /stop']);
  program = sends('', 66);
  r = await cli(['sandbox', 'cp', `${ID}:b.txt`], { cwd });
  assert.deepEqual([r.status, r.stderr], [1, `Sandbox ${ID} is stopped. Resuming it.\n${STOPPED}There is no /workspace/b.txt in sandbox ${ID}.\n`]);
});

test('cp starts nothing that costs when this computer has no tar', { skip: process.platform !== 'linux' }, async () => {
  reply = () => [200, { ...BOX, status: 'stopped' }];
  const none = tmp();
  const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd: tmp(), env: { PATH: none } });
  assert.deepEqual([r.status, r.stderr, seen], [1, 'cp needs the program tar on this computer.\n', []]);
});

test("a sandbox's words during cp can't work the terminal", async () => {
  program = (conn) => {
    conn.send({ type: 'ready' });
    const said = Buffer.from('tar: caf\u00e9: \x1b]52;c;ZXZpbA==\x07\x1b[2J\u009b2Jno\r such\tfile\nline two\n');
    conn.out(said.subarray(0, 9), 'stderr'); // in the middle of a letter
    conn.out(said.subarray(9), 'stderr');
    conn.exit(2);
  };
  const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd: tmp() });
  assert.equal(r.stderr, "tar: caf\u00e9: ]52;c;ZXZpbA==[2J2Jno suchfile\nline two\nCouldn't copy /workspace/a.txt (exit 2).\n");
});

test('cp takes read-only and closed folders with their rights, and leaves none behind when it refuses', posix, async () => {
  const cwd = tmp();
  const mode = (...at) => fs.lstatSync(path.join(cwd, ...at)).mode & 0o777;
  const folder = [['r', '5', '', 0o555], ['r/closed', '5', '', 0o100], ['r/closed/a', '0', 'x', 0o400]];
  program = sends(tarball(...folder));
  let r = await cli(['sandbox', 'cp', `${ID}:r`], { cwd });
  assert.deepEqual([r.status, r.stdout, r.stderr], [0, 'Saved r\n', '']);
  assert.deepEqual([mode('r'), mode('r', 'closed'), fs.readdirSync(cwd)], [0o555, 0o100, ['r']]);
  fs.chmodSync(path.join(cwd, 'r', 'closed'), 0o700);
  assert.equal(fs.readFileSync(path.join(cwd, 'r', 'closed', 'a'), 'utf8'), 'x');
  fs.chmodSync(path.join(cwd, 'r'), 0o700);
  fs.rmSync(path.join(cwd, 'r'), { recursive: true });
  // a link out of it keeps its target's rights
  const out = tmp();
  fs.chmodSync(out, 0o500);
  program = sends(tarball(...folder, ['r/closed/out', '2', out], ['r/pipe', '6']));
  r = await cli(['sandbox', 'cp', `${ID}:r`], { cwd });
  assert.deepEqual([r.status, r.stderr, fs.readdirSync(cwd)], [1, 'r/pipe is no file, folder or link. Nothing was saved.\n', []]);
  assert.equal(fs.statSync(out).mode & 0o777, 0o500);
});

test('cp loses no file to a disk that takes two names for one', async () => {
  const cwd = tmp();
  fs.writeFileSync(path.join(cwd, 'Aa'), '');
  const same = fs.existsSync(path.join(cwd, 'aA'));
  program = sends(tarball(['r', '5'], ['r/Aa', '0', '1'], ['r/aA', '0', '2'], ['r/new\nline', '0', '3']));
  if (process.platform === 'win32') program = sends(tarball(['r', '5'], ['r/Aa', '0', '1'], ['r/aA', '0', '2']));
  const r = await cli(['sandbox', 'cp', `${ID}:r`], { cwd });
  if (same) {
    assert.match(r.stderr, /^\/workspace\/r has names that this computer's disk can't tell apart, such as A and a\. Nothing was saved\.\n/);
    assert.deepEqual([r.status, fs.readdirSync(cwd)], [1, ['Aa']]);
  } else assert.deepEqual([r.status, fs.readdirSync(path.join(cwd, 'r')).length], [0, 3], r.stderr);
  // two that differ are two on every disk
  program = sends(tarball(['r', '5'], ['r/._b', '0', '1'], ['r/b', '0', '2']));
  const two = await cli(['sandbox', 'cp', `${ID}:r`, 'two'], { cwd });
  assert.deepEqual([two.status, fs.readdirSync(path.join(cwd, 'two')).sort()], [0, ['._b', 'b']], two.stderr);
});

test('cp says what went wrong and leaves nothing behind', async () => {
  const whole = tarball(['a.txt', '0', crypto.randomBytes(200_000).toString('hex')]);
  const cut = (conn) => {
    conn.send({ type: 'ready' });
    conn.out(whole.subarray(0, 100_000));
    setTimeout(() => conn.socket.destroy(), 100);
  };
  for (const [what, says] of [
    [sends('', 66), new RegExp(`^There is no /workspace/a\\.txt in sandbox ${ID}\\.\n$`)],
    [sends(whole, 2), /^Couldn't copy \/workspace\/a\.txt \(exit 2\)\.\n$/],
    [sends(whole.subarray(0, 100_000)), /^Couldn't write a\.txt: \S.*\n$/],
    [sends('no archive at all, whatever it says it is'), /^Couldn't write a\.txt: \S.*\n$/],
    [cut, /^Connection lost\. The sandbox may still be running\./],
  ]) {
    program = what;
    const cwd = tmp();
    const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd });
    assert.equal(r.status, 1, r.stderr);
    assert.match(r.stderr, says);
    assert.deepEqual([r.stdout, fs.readdirSync(cwd)], ['', []], r.stderr);
  }
  // an empty place is this folder, and // is /: the same in both packages
  program = sends('', 66);
  const odd = await cli(['sandbox', 'cp', `${ID}://b.txt`, ''], { cwd: tmp() });
  assert.deepEqual([odd.status, odd.stderr], [1, `There is no /b.txt in sandbox ${ID}.\n`]);
  // tar's 1: a file changed while it was read. The copy is there, and the person knows.
  program = sends(whole, 1);
  const cwd = tmp();
  const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd });
  assert.deepEqual([r.status, r.stdout, fs.readdirSync(cwd)], [0, 'Saved a.txt\n', ['a.txt']]);
  assert.match(r.stderr, /^Some files changed while they were copied\./);
});

test('cp does not follow a link to the whole sandbox', posix, async () => {
  const box = tmp();
  fs.symlinkSync('/', path.join(box, 'results'));
  // in place of tar on the sandbox's side: this computer's / must never be packed
  fs.writeFileSync(path.join(box, 'tar'), `#!/bin/sh\n: > '${box}/packed'\n`, { mode: 0o755 });
  program = packs(box, { PATH: `${box}:${process.env.PATH}` });
  const cwd = tmp();
  const r = await cli(['sandbox', 'cp', `${ID}:results`], { cwd });
  assert.ok(!fs.existsSync(path.join(box, 'packed')), 'nothing is packed');
  assert.deepEqual([r.status, r.stdout, r.stderr], [1, '', '/workspace/results is a link to the whole sandbox. cp needs a file or a folder.\n']);
  assert.deepEqual(fs.readdirSync(cwd), []);
});

test('cp never writes over what came to its place while it copied', async () => {
  const file = tarball(['r', '0', 'from the sandbox']);
  const folder = tarball(['r', '5'], ['r/a', '0', 'from the sandbox']);
  const aFile = (at) => fs.writeFileSync(at, 'mine');
  const aFolder = (at) => {
    fs.mkdirSync(at);
    fs.writeFileSync(path.join(at, 'a'), 'mine');
  };
  for (const [bytes, make, mine] of [[file, aFile, 'r'], [folder, aFile, 'r'], [file, aFolder, 'r/a'], [folder, aFolder, 'r/a']]) {
    const cwd = tmp();
    program = (conn, start) => {
      make(path.join(cwd, 'r'));
      sends(bytes)(conn, start);
    };
    const r = await cli(['sandbox', 'cp', `${ID}:r`], { cwd });
    assert.equal(fs.readFileSync(path.join(cwd, mine), 'utf8'), 'mine');
    assert.deepEqual([r.status, r.stdout, r.stderr], [1, '', 'r is there already. Name another place, or move it away.\n']);
    assert.deepEqual(fs.readdirSync(cwd), ['r'], 'nothing else is left');
  }
});

test('cp: no archive writes outside its folder, whatever a sandbox sends', async () => {
  for (const [what, make] of [
    ['a name that goes up', () => [['../evil', '0', 'x']]],
    ['a full path', (out) => [[path.join(out, 'evil').replaceAll('\\', '/'), '0', 'x']]],
    ['a link out, then a file through it', (out) => [['r', '5'], ['r/l', '2', out], ['r/l/evil', '0', 'x']]],
    ['a link up, then a file through it', () => [['r', '5'], ['r/l', '2', '../..'], ['r/l/evil', '0', 'x']]],
    ['a link in place of the folder', (out) => [['r', '2', out]]],
    ['two things', () => [['r', '0', 'x'], ['.zshrc', '0', 'x']]],
    ['nothing', () => []],
  ]) {
    const cwd = tmp();
    const out = tmp();
    program = sends(tarball(...make(out)));
    const r = await cli(['sandbox', 'cp', `${ID}:r`], { cwd });
    const left = fs.readdirSync(cwd);
    assert.deepEqual(fs.readdirSync(out), [], `${what}: outside is untouched`);
    assert.ok(!left.includes('evil') && !left.includes('.zshrc') && !left.some((f) => f.startsWith('.tf-cp-')), `${what}: ${left}`);
    assert.ok(!left.includes('r') || !fs.lstatSync(path.join(cwd, 'r')).isSymbolicLink(), `${what}: no link in its place`);
    if (r.status !== 0) assert.deepEqual(left, [], what);
  }
});

test('Ctrl-C during cp ends it with nothing left', posix, async () => {
  const cwd = tmp();
  let child;
  program = (conn) => {
    conn.send({ type: 'ready' });
    conn.out(tarball(['a.txt', '0', 'hi']).subarray(0, 20));
    setTimeout(() => child.kill('SIGINT'), 200);
  };
  const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd, spawned: (c) => (child = c) });
  assert.deepEqual([r.status, r.stdout, r.stderr, fs.readdirSync(cwd)], [130, '', '', []]);
});

test('cp into a folder that takes no files says so', { skip: posix.skip || process.getuid() === 0 }, async () => {
  const cwd = tmp();
  fs.chmodSync(cwd, 0o555);
  const r = await cli(['sandbox', 'cp', `${ID}:a.txt`], { cwd });
  assert.deepEqual([r.status, r.stderr], [1, "Couldn't write a.txt: EACCES\n"]);
  assert.equal(sessions.length, 0);
});

test('cp asked wrongly says how it goes, and asks nothing', async () => {
  for (const args of [[], [ID], ['a.txt', `${ID}:a.txt`], [`${ID}:`], [':a.txt'], [`${ID}:a`, 'b', 'c'], [`${ID}:/`], [`${ID}:..`], ['--json', `${ID}:a`]]) {
    const r = await cli(['sandbox', 'cp', ...args], { cwd: tmp() });
    assert.equal(r.status, 2, args.join(' '));
  }
  assert.deepEqual(seen, []);
});
