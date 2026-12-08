import assert from 'node:assert/strict';
import { test } from 'node:test';

import { DEFAULT_CONTEXT, chatModels, contextLength, pickDefaultModel, supportsImages, toChatInformation } from '../src/models.js';

/** The final /v1/models shape: context_length at the top, capabilities {tools, json_schema, inputs}. */
const LIST = {
  items: [
    { id: 'image/a', kind: 'image' },
    { id: 'chat/no-tools', kind: 'language', context_length: 65536, capabilities: { tools: false, json_schema: true, inputs: ['text'] } },
    { id: 'chat/coder', kind: 'language', name: 'Coder', context_length: 262144, capabilities: { tools: true, json_schema: true, inputs: ['text', 'image'] } },
    { id: 'chat/small', kind: 'language', context_length: 131072, capabilities: { tools: true, json_schema: false, inputs: ['text'] } },
  ],
  data: [],
  most_run: ['image/a', 'chat/no-tools', 'chat/small', 'chat/coder'],
};

test('only chat models count; image models are skipped', () => {
  assert.deepEqual(chatModels(LIST).map((m) => m.id), ['chat/no-tools', 'chat/coder', 'chat/small']);
  // `data` is read when `items` is absent, and kind "chat" counts like "language" (as install.sh does).
  assert.deepEqual(chatModels({ data: [{ id: 'x', kind: 'chat' }] }).map((m) => m.id), ['x']);
});

test('default: the first most_run chat model that calls tools', () => {
  assert.equal(pickDefaultModel(LIST), 'chat/small', 'chat/no-tools is more run but cannot call tools');
});

test('default: no most_run match falls back to the first tool-capable chat model', () => {
  assert.equal(pickDefaultModel({ ...LIST, most_run: ['image/a'] }), 'chat/coder');
  assert.equal(pickDefaultModel({ items: LIST.items }), 'chat/coder');
});

test('default: with no tools flag anywhere, the first most_run chat model, else the first chat model', () => {
  const plain = { items: [{ id: 'a', kind: 'language' }, { id: 'b', kind: 'language' }], most_run: ['b'] };
  assert.equal(pickDefaultModel(plain), 'b');
  assert.equal(pickDefaultModel({ items: plain.items }), 'a');
});

test('default: a top-level tools flag counts when capabilities has none', () => {
  const list = { items: [{ id: 'a', kind: 'language', tools: false }, { id: 'b', kind: 'language', tools: true }], most_run: ['a', 'b'] };
  assert.equal(pickDefaultModel(list), 'b');
});

test('default: flags present but none true still picks a chat model', () => {
  const list = { items: [{ id: 'a', kind: 'language', capabilities: { tools: false } }], most_run: [] };
  assert.equal(pickDefaultModel(list), 'a');
});

test('default: no chat model at all is null, not a crash', () => {
  assert.equal(pickDefaultModel({ items: [{ id: 'image/a', kind: 'image' }] }), null);
  assert.equal(pickDefaultModel(null), null);
  assert.equal(pickDefaultModel({}), null);
});

test('context: context_length, else capabilities.context, else 32768', () => {
  assert.equal(contextLength({ context_length: 1000, capabilities: { context: 2000 } }), 1000);
  assert.equal(contextLength({ capabilities: { context: 2000 } }), 2000);
  assert.equal(contextLength({ context_length: null, capabilities: { context: null } }), DEFAULT_CONTEXT);
  assert.equal(contextLength({}), 32768);
});

test('images only when capabilities.inputs lists them', () => {
  assert.equal(supportsImages({ capabilities: { inputs: ['text', 'image'] } }), true);
  assert.equal(supportsImages({ capabilities: { inputs: ['text'] } }), false);
  assert.equal(supportsImages({}), false);
});

test('chat information: one entry per chat model, capabilities from the list', () => {
  const info = toChatInformation(LIST);
  assert.deepEqual(info.map((m) => m.id), ['chat/no-tools', 'chat/coder', 'chat/small']);

  const coder = info.find((m) => m.id === 'chat/coder');
  assert.equal(coder.name, 'Coder');
  assert.deepEqual(coder.capabilities, { toolCalling: true, imageInput: true });
  assert.equal(coder.maxInputTokens + coder.maxOutputTokens, 262144);

  assert.equal(info.find((m) => m.id === 'chat/no-tools').capabilities.toolCalling, false);
  assert.equal(info.find((m) => m.id === 'chat/small').name, 'chat/small', 'the id stands in for a missing name');
});

test('chat information: a small context still leaves room for input', () => {
  const [model] = toChatInformation({ items: [{ id: 'tiny', kind: 'language', context_length: 4096 }] });
  assert.equal(model.maxOutputTokens, 2048);
  assert.equal(model.maxInputTokens, 2048);
});

test('a plain `data` list, with no kind, still finds the chat models by their context size', () => {
  const body = {
    data: [
      { id: 'qwen-image/text-to-image', object: 'model' },
      { id: 'chat/a', object: 'model', context_length: 131072 },
      { id: 'chat/b', object: 'model', capabilities: { context: 32768, tools: true } },
    ],
    most_run: ['chat/b'],
  };
  assert.deepEqual(chatModels(body).map((m) => m.id), ['chat/a', 'chat/b']);
  assert.equal(pickDefaultModel(body), 'chat/b');
});

test('default: a listed context of at least 64,000 wins over a more-run small one', () => {
  const list = {
    most_run: ['small', 'big'],
    items: [
      { id: 'small', kind: 'language', context_length: 32768, capabilities: { tools: true } },
      { id: 'big', kind: 'language', context_length: 262144, capabilities: { tools: true } },
    ],
  };
  assert.equal(pickDefaultModel(list), 'big');
  assert.equal(pickDefaultModel({ ...list, items: [list.items[0]] }), 'small', 'small only: still a default');
});

test('coming-soon chat models are neither listed nor the default', () => {
  const list = {
    most_run: ['soon'],
    items: [
      { id: 'soon', kind: 'language', status: 'soon', context_length: 262144, capabilities: { tools: true } },
      { id: 'now', kind: 'language', status: 'available', context_length: 262144, capabilities: { tools: true } },
    ],
  };
  assert.equal(pickDefaultModel(list), 'now');
  assert.deepEqual(chatModels(list).map((entry) => entry.id), ['now']);
});
