import assert from 'node:assert/strict';
import { test } from 'node:test';

import { DEFAULT_BASE_URL, checkHealth, keyFromEnv, listModels, normalizeBaseUrl } from '../src/api.js';

const BASE = 'https://tensorfactory.example/v1';
const KEY = 'tf-test-key-not-real';

/** Minimal fetch double: returns the given status/body, records the call. */
function stubFetch({ status = 200, body = '', throws = null } = {}) {
  const calls = [];
  const impl = async (url, init) => {
    calls.push({ url, init });
    if (throws) throw throws;
    return {
      ok: status >= 200 && status < 300,
      status,
      text: async () => body,
      json: async () => JSON.parse(body),
    };
  };
  impl.calls = calls;
  return impl;
}

test('the default base URL is TensorFactory /v1', () => {
  assert.equal(DEFAULT_BASE_URL, 'https://api.tensorfactory.ai/v1');
});

test('normalizeBaseUrl strips trailing slashes so paths never double up', () => {
  assert.equal(normalizeBaseUrl(`${BASE}/`), BASE);
  assert.equal(normalizeBaseUrl(`${BASE}///`), BASE);
});

test('keyFromEnv reads TENSORFACTORY_API_KEY and treats blank as missing', () => {
  assert.equal(keyFromEnv({ TENSORFACTORY_API_KEY: `  ${KEY}\n` }), KEY);
  assert.equal(keyFromEnv({ TENSORFACTORY_API_KEY: '   ' }), '');
  assert.equal(keyFromEnv({}), '');
});

test('health: any status below 500 means TensorFactory is answering (a 401 included)', async () => {
  for (const status of [200, 401, 404]) {
    const fetchImpl = stubFetch({ status });
    const health = await checkHealth({ baseUrl: BASE, fetchImpl });
    assert.equal(health.ok, true, `HTTP ${status} should count as reachable`);
    assert.equal(fetchImpl.calls[0].url, `${BASE}/models`, 'there is no /health route');
  }
});

test('health: 5xx means TensorFactory is down', async () => {
  for (const status of [500, 502, 530]) {
    const health = await checkHealth({ baseUrl: BASE, fetchImpl: stubFetch({ status }) });
    assert.equal(health.ok, false, `HTTP ${status} should count as down`);
    assert.match(health.detail, new RegExp(String(status)));
  }
});

test('health: a transport failure is down, not a crash', async () => {
  const boom = Object.assign(new Error('getaddrinfo ENOTFOUND'), { name: 'TypeError' });
  const health = await checkHealth({ baseUrl: BASE, fetchImpl: stubFetch({ throws: boom }) });
  assert.equal(health.ok, false);
  assert.match(health.detail, /Cannot reach/);
});

test('listModels sends the key as a Bearer token to /models', async () => {
  const fetchImpl = stubFetch({ body: JSON.stringify({ items: [], data: [], most_run: [] }) });
  const body = await listModels({ baseUrl: `${BASE}/`, apiKey: KEY, fetchImpl });

  assert.deepEqual(body.most_run, []);
  assert.equal(fetchImpl.calls[0].url, `${BASE}/models`);
  assert.equal(fetchImpl.calls[0].init.headers.Authorization, `Bearer ${KEY}`);
});

test('listModels: a rejected key says where to get one, and never echoes the key', async () => {
  for (const status of [401, 403]) {
    const fetchImpl = stubFetch({ status, body: `{"error":"bad key ${KEY}"}` });
    const error = await listModels({ baseUrl: BASE, apiKey: KEY, fetchImpl }).catch((e) => e);
    assert.match(error.message, /rejected the API key/);
    assert.match(error.message, /API keys page/);
    assert.ok(!error.message.includes(KEY), 'the key must never appear in a message');
  }
});

test('listModels: an error body that echoes the key is masked', async () => {
  const fetchImpl = stubFetch({ status: 500, body: `upstream failed for ${KEY}` });
  const error = await listModels({ baseUrl: BASE, apiKey: KEY, fetchImpl }).catch((e) => e);
  assert.match(error.message, /HTTP 500/);
  assert.match(error.message, /\[key\]/);
  assert.ok(!error.message.includes(KEY), 'the key must never appear in a message');
});

test('listModels rejects a 2xx that is not a JSON object (no raw TypeError)', async () => {
  for (const body of ['null', 'not json', '42']) {
    await assert.rejects(listModels({ baseUrl: BASE, apiKey: KEY, fetchImpl: stubFetch({ body }) }), /non-JSON|no model list/);
  }
});

test('listModels turns a transport failure into a readable error', async () => {
  const boom = Object.assign(new Error('getaddrinfo ENOTFOUND'), { name: 'TypeError' });
  await assert.rejects(listModels({ baseUrl: BASE, apiKey: KEY, fetchImpl: stubFetch({ throws: boom }) }), /Could not reach/);
});
