/**
 * A live connection to one program in a sandbox: GET /v1/sandboxes/{id}/attach (SPEC.md "Sandbox commands").
 * Node 18 has no WebSocket of its own, so this is a small RFC 6455 client over node:https (node:http only for
 * localhost, as baseUrl() demands). Every frame is JSON text, `data` is base64.
 *
 * The caller passes the Authorization header. A redirect is not followed: any answer other than 101 is handed back.
 * Uploads and piped input go out in 8 KiB frames, and each frame waits for the socket to drain, so a large file is
 * never held in memory. At most INPUT_WINDOW bytes of input are out that the server has not yet said it took. Output
 * needs no answer: while our stdout or stderr is full the socket is not read, and the server waits for us.
 */
'use strict';
const crypto = require('node:crypto');
const { EventEmitter } = require('node:events');
const http = require('node:http');
const https = require('node:https');
const os = require('node:os');

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const CHUNK = 8 * 1024;
// Input bytes sent that the server has not yet confirmed with a `taken` frame, at most. The server closes at twice this.
const INPUT_WINDOW = 1024 * 1024;
// Without a tty, input under JOIN_BYTES waits up to JOIN_MS for more, so a program that writes line by line does not
// cost a frame a line: the server ends a session with too many small frames.
const JOIN_BYTES = 1024;
const JOIN_MS = 10;
const PING_MS = 20_000;
// Without a tty, a {"type":"ping"} frame this often tells the server we are still here, so a quiet program keeps running.
const HERE_MS = 30_000;
const MAX_MISSED = 3;
const SIGNALS = ['SIGINT', 'SIGTERM', 'SIGHUP'];
// Undoes what a full-screen program set and could not undo when it was cut off: the alternate screen, a hidden cursor,
// mouse reports and bracketed paste.
const RESET = '\x1b[?1049l\x1b[?25h\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l';
// Ctrl-Z as a terminal sends it: the plain byte, or the two longer forms a program can ask for (Kitty's and xterm's).
// With Alt the byte has an Escape before it, which alone would interrupt a coding agent.
const CTRL_Z = /\x1b?\x1a|\x1b\[122(:\d*)*;(5|69|133|197)(:\d)?u|\x1b\[27;5;122~/g;
const PASTE_START = '\x1b[200~';
const PASTE_END = '\x1b[201~';

/** Takes Ctrl-Z out of what is typed, read by read, and leaves a paste as it is. A paste and its marks may span reads. */
function withoutCtrlZ() {
  let pasting = false;
  let tail = ''; // the end of the last read, which may be the start of a mark
  return (d) => {
    let rest = d.toString('latin1');
    let out = '';
    while (rest) {
      const all = tail + rest;
      const at = all.indexOf(pasting ? PASTE_END : PASTE_START);
      const upTo = at < 0 ? rest.length : at + PASTE_END.length - tail.length;
      const part = rest.slice(0, upTo);
      out += pasting ? part : part.replace(CTRL_Z, '');
      rest = rest.slice(upTo);
      tail = at < 0 ? all.slice(1 - PASTE_END.length) : '';
      if (at >= 0) pasting = !pasting;
    }
    return Buffer.from(out, 'latin1');
  };
}

/**
 * Asks for the WebSocket. Answers {socket} on 101, or {status, text} for any other answer.
 * Rejects with the network error (its `code` names it) when nothing usable came back in `timeoutMs`, or once `signal`
 * (an AbortSignal) says so.
 */
function open(url, headers, timeoutMs, signal) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const key = crypto.randomBytes(16).toString('base64');
    const lib = u.protocol === 'https:' ? https : http;
    const req = lib.request(u, {
      method: 'GET',
      signal,
      headers: { ...headers, connection: 'Upgrade', upgrade: 'websocket', 'sec-websocket-version': '13', 'sec-websocket-key': key },
    });
    req.setTimeout(timeoutMs, () => req.destroy(Object.assign(new Error('no answer'), { code: `no answer in ${Math.round(timeoutMs / 1000)} s` })));
    req.on('error', reject);
    req.on('upgrade', (res, socket, head) => {
      socket.setTimeout(0);
      const want = crypto.createHash('sha1').update(key + GUID).digest('base64');
      if (res.statusCode !== 101 || res.headers['sec-websocket-accept'] !== want) {
        socket.destroy();
        reject(Object.assign(new Error('bad handshake'), { code: 'not a WebSocket answer' }));
        return;
      }
      socket.setNoDelay(true);
      const ws = new Socket(socket, head);
      ws.keepAlive();
      resolve({ socket: ws });
    });
    req.on('response', (res) => {
      let text = '';
      res.setEncoding('utf8');
      res.on('data', (c) => (text += c));
      res.on('end', () => resolve({ status: res.statusCode, text }));
      res.on('error', reject);
    });
    req.end();
  });
}

/** One WebSocket. Emits 'message' (a parsed JSON object) and, once, 'end' when the connection is gone. */
class Socket extends EventEmitter {
  constructor(sock, head) {
    super();
    this.sock = sock;
    this.buf = Buffer.alloc(0);
    this.parts = null;
    this.closing = false;
    this.ended = false;
    this.missed = 0;
    this.pings = null;
    this.untaken = 0;
    this.waiting = [];
    sock.on('data', (d) => {
      this.missed = 0;
      this.read(d);
    });
    sock.on('error', () => {}); // 'close' follows and ends the session
    sock.on('close', () => {
      this.ended = true;
      clearInterval(this.pings);
      this.taken(0);
      this.emit('end');
    });
    // Frames that came with the 101 are read once the caller has its listeners.
    if (head && head.length) setImmediate(() => this.read(head));
  }

  /**
   * Pings the server every `every` ms: a program that prints nothing for minutes is not cut off by an idle limit on the
   * way, and after MAX_MISSED pings without a byte back the connection ends, so a terminal never hangs on a dead network.
   */
  keepAlive(every = PING_MS) {
    this.pings = setInterval(() => {
      if (this.sock.isPaused()) this.missed = 0; // our own output is full: nothing is read, so nothing can answer
      else if (this.missed >= MAX_MISSED) this.fail();
      else {
        this.missed += 1;
        this.write(0x9, Buffer.alloc(0));
      }
    }, every);
    this.pings.unref();
  }

  read(d) {
    this.buf = this.buf.length ? Buffer.concat([this.buf, d]) : d;
    while (this.buf.length >= 2 && !this.ended) {
      const b = this.buf;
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
      // A server never masks its frames (RFC 6455 5.1).
      if (b[1] & 0x80) return this.fail();
      if (b.length < at + len) return;
      this.buf = b.subarray(at + len);
      this.frame((b[0] & 0x80) !== 0, b[0] & 0x0f, b.subarray(at, at + len));
    }
  }

  frame(fin, op, payload) {
    if (op === 0x8) {
      this.close(payload.length >= 2 ? payload.readUInt16BE(0) : 1000);
      return;
    }
    if (op === 0x9) {
      this.write(0xa, payload);
      return;
    }
    if (op === 0xa) return;
    if (op === 0x1 || op === 0x2) this.parts = [payload];
    else if (op === 0x0 && this.parts) this.parts.push(payload);
    else return this.fail();
    if (!fin) return;
    const text = Buffer.concat(this.parts).toString('utf8');
    this.parts = null;
    let msg;
    try {
      msg = JSON.parse(text);
    } catch {
      return;
    }
    if (msg && typeof msg === 'object') this.emit('message', msg);
  }

  /** Writes one masked frame. Answers a promise that settles once the socket can take more. */
  write(op, data) {
    if (this.ended || (this.closing && op !== 0x8)) return Promise.resolve();
    const n = data.length;
    const head = n < 126 ? Buffer.from([0x80 | op, 0x80 | n]) : Buffer.alloc(n < 65536 ? 4 : 10);
    if (n >= 126 && n < 65536) {
      head[0] = 0x80 | op;
      head[1] = 0x80 | 126;
      head.writeUInt16BE(n, 2);
    } else if (n >= 65536) {
      head[0] = 0x80 | op;
      head[1] = 0x80 | 127;
      head.writeBigUInt64BE(BigInt(n), 2);
    }
    const mask = crypto.randomBytes(4);
    const body = Buffer.allocUnsafe(n);
    for (let i = 0; i < n; i++) body[i] = data[i] ^ mask[i & 3];
    if (this.sock.write(Buffer.concat([head, mask, body]))) return Promise.resolve();
    return new Promise((resolve) => {
      const done = () => {
        this.sock.off('drain', done);
        this.sock.off('close', done);
        resolve();
      };
      this.sock.on('drain', done);
      this.sock.on('close', done);
    });
  }

  send(obj) {
    return this.write(0x1, Buffer.from(JSON.stringify(obj)));
  }

  /** Sends input as one stdin frame, once the server has taken enough that it fits in INPUT_WINDOW. */
  async stdin(buf) {
    while (!this.ended && !this.closing && this.untaken + buf.length > INPUT_WINDOW) {
      await new Promise((resolve) => this.waiting.push(resolve));
    }
    if (this.ended || this.closing) return;
    this.untaken += buf.length;
    await this.send({ type: 'stdin', data: buf.toString('base64') });
  }

  /** The server took `n` input bytes: input waiting for room goes on. */
  taken(n) {
    this.untaken = Math.max(0, this.untaken - n);
    for (const resolve of this.waiting.splice(0)) resolve();
  }

  /** Sends a close frame once and ends our side; the server's close or a short wait ends the socket. */
  close(code = 1000) {
    if (this.closing || this.ended) return;
    this.closing = true;
    this.taken(0);
    const c = Buffer.alloc(2);
    c.writeUInt16BE(code === 1005 ? 1000 : code, 0);
    this.write(0x8, c);
    this.sock.end();
    setTimeout(() => this.sock.destroy(), 2000).unref();
  }

  fail() {
    this.ended = true;
    this.sock.destroy();
  }

  pause() {
    this.sock.pause();
  }

  resume() {
    this.sock.resume();
  }
}

/** What the read `pending` gives if it comes within `ms`, else null. The read stays pending for the next call. */
function within(pending, ms) {
  let timer;
  const late = new Promise((resolve) => (timer = setTimeout(resolve, ms, null)));
  return Promise.race([pending, late]).finally(() => clearTimeout(timer));
}

/**
 * Sends a readable stream as stdin frames of at most 8 KiB, each within the input window and after the last has
 * drained, then close_stdin. A chunk under JOIN_BYTES waits up to JOIN_MS for more, and what came goes together; the
 * end of the input sends what is waiting at once. A stream that fails to read ends the connection, so the program is
 * not left waiting.
 */
async function pump(ws, input) {
  const it = input[Symbol.asyncIterator]();
  try {
    let next = it.next();
    for (;;) {
      const r = await next;
      if (r.done || ws.ended) break;
      let buf = r.value;
      next = it.next();
      if (buf.length < JOIN_BYTES) {
        const until = Date.now() + JOIN_MS;
        while (buf.length < CHUNK && Date.now() < until) {
          const more = await within(next, until - Date.now());
          if (!more || more.done) break;
          buf = Buffer.concat([buf, more.value]);
          next = it.next();
        }
      }
      for (let i = 0; i < buf.length && !ws.ended; i += CHUNK) await ws.stdin(buf.subarray(i, i + CHUNK));
    }
    if (!ws.ended) await ws.send({ type: 'close_stdin' });
  } catch {
    ws.close(1000);
  }
}

/** Writes to a stream; when it is full, the socket stops reading until it drains, and so the server waits. */
function writer(ws, stream) {
  let full = false;
  return (buf) => {
    if (stream.write(buf) || full) return;
    full = true;
    ws.pause();
    stream.once('drain', () => {
      full = false;
      ws.resume();
    });
  };
}

/**
 * Runs one program over an open socket: sends `start`, calls `ready()` once it runs, passes its output to `stdout`
 * and `stderr`. Answers {code} when it exited, {error} when the API sent an error, {lost: true} when the connection
 * ended without either. Without a tty it sends a ping frame every `every` ms until then, also while our output is
 * blocked or our input has ended: the server ends a connection that stays silent, and a frozen client should not hold
 * one open.
 */
function session(ws, start, { ready, stdout, stderr, every = HERE_MS }) {
  return new Promise((resolve) => {
    const out = writer(ws, stdout);
    const err = writer(ws, stderr);
    const here = start.tty ? null : setInterval(() => ws.send({ type: 'ping' }), every);
    const end = (result) => {
      clearInterval(here);
      resolve(result);
    };
    ws.on('message', (m) => {
      if (m.type === 'ready') ready();
      else if (m.type === 'stdout' && typeof m.data === 'string') out(Buffer.from(m.data, 'base64'));
      else if (m.type === 'stderr' && typeof m.data === 'string') err(Buffer.from(m.data, 'base64'));
      else if (m.type === 'taken' && Number.isInteger(m.bytes) && m.bytes > 0) ws.taken(m.bytes);
      else if (m.type === 'exit') {
        end({ code: m.exit_code });
        ws.close(1000);
      } else if (m.type === 'error') {
        end({ error: String(m.message) });
        ws.close(1000);
      }
    });
    ws.on('end', () => end({ lost: true }));
    ws.send(start);
  });
}

/** The terminal's size for start and resize frames, whole numbers from 1 to 1000. */
function size(output) {
  const fit = (n, d) => (Number.isInteger(n) && n > 0 ? Math.min(n, 1000) : d);
  return { rows: fit(output.rows, 24), cols: fit(output.columns, 80) };
}

/**
 * Runs `start` with a tty, our terminal in raw mode: every key, Ctrl-C too, goes to the program in the sandbox, and a
 * resize of our window is sent on. The terminal is put back on a normal end, an error, SIGINT, SIGTERM and SIGHUP,
 * with RESET first unless the program exited by itself.
 */
async function terminal(ws, start, dropCtrlZ = false) {
  const input = process.stdin;
  const output = process.stdout;
  let restored = false;
  let exited = false;
  const typed = dropCtrlZ ? withoutCtrlZ() : (d) => d;
  const onData = async (data) => {
    const d = typed(data);
    if (!d.length) return;
    // A paste can be large: stop reading until its frames are out, within the input window.
    input.pause();
    for (let i = 0; i < d.length; i += CHUNK) await ws.stdin(d.subarray(i, i + CHUNK));
    if (!restored) input.resume();
  };
  const onResize = () => ws.send({ type: 'resize', ...size(output) });
  const restore = () => {
    if (restored) return;
    restored = true;
    input.off('data', onData);
    input.off('end', onGone);
    input.off('error', onGone);
    output.off('resize', onResize);
    if (!exited) output.write(RESET);
    if (input.isTTY) input.setRawMode(false);
    input.pause();
  };
  const onSignal = (signal) => {
    restore();
    ws.close(1000);
    process.exit(128 + (os.constants.signals[signal] || 1));
  };
  // raw mode has no end of input: the terminal is gone, also when the shell ignores SIGHUP
  const onGone = () => onSignal('SIGHUP');
  input.on('end', onGone);
  input.on('error', onGone);
  for (const s of SIGNALS) process.on(s, onSignal);
  process.on('exit', restore);
  try {
    input.setRawMode(true);
    output.on('resize', onResize);
    const r = await session(ws, { ...start, ...size(output) }, {
      ready: () => {
        input.on('data', onData);
        input.resume();
      },
      stdout: output,
      stderr: process.stderr,
    });
    exited = r.code !== undefined;
    return r;
  } finally {
    restore();
    for (const s of SIGNALS) process.off(s, onSignal);
    process.off('exit', restore);
  }
}

module.exports = { open, pump, session, terminal, withoutCtrlZ, CHUNK, SIGNALS };
