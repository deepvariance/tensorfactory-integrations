import assert from 'node:assert/strict';
import { chmod, mkdtemp, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { consumeHandoff, writeHandoff } from '../src/handoff.js';

test('the handoff is written 0600 and consumed exactly once', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'dv-h-'));
  const path = join(dir, 'handoff.json');

  await writeHandoff({ apiKey: 'tf-x', baseUrl: 'https://tensorfactory.example/v1', model: 'chat/coder', agents: true, path });
  assert.equal((await stat(path)).mode & 0o777, 0o600, 'the key must not be world-readable');

  const first = await consumeHandoff(path);
  assert.deepEqual(first, { apiKey: 'tf-x', baseUrl: 'https://tensorfactory.example/v1', model: 'chat/coder', agents: true });

  // The extension deletes it, so a second read finds nothing: the key does not linger.
  assert.equal(await consumeHandoff(path), null);
});

test('a leftover handoff with a looser mode is tightened to 0600', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'tf-h-'));
  const path = join(dir, 'handoff.json');
  await writeFile(path, '{}');
  await chmod(path, 0o644);

  await writeHandoff({ apiKey: 'tf-x', baseUrl: 'https://tensorfactory.example/v1', model: 'm', path });
  assert.equal((await stat(path)).mode & 0o777, 0o600);
});

test('a corrupt handoff is discarded rather than half-applied', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'dv-h-'));
  const path = join(dir, 'handoff.json');
  await writeFile(path, '{ broken');

  assert.equal(await consumeHandoff(path), null);
  assert.equal(await consumeHandoff(path), null);
});
