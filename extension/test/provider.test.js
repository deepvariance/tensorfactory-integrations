'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const Module = require('node:module');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');

/** The part classes VS Code hands a provider. The bundle uses `instanceof` against these. */
class LanguageModelTextPart {
  constructor(value) {
    this.value = value;
  }
}
class LanguageModelToolCallPart {
  constructor(callId, name, input) {
    Object.assign(this, { callId, name, input });
  }
}
class LanguageModelToolResultPart {
  constructor(callId, content) {
    Object.assign(this, { callId, content });
  }
}
class LanguageModelDataPart {
  constructor(data, mimeType) {
    Object.assign(this, { data, mimeType });
  }
}

const vscodeStub = {
  LanguageModelTextPart,
  LanguageModelToolCallPart,
  LanguageModelToolResultPart,
  LanguageModelDataPart,
  LanguageModelChatMessageRole: { User: 1, Assistant: 2 },
  LanguageModelChatToolMode: { Auto: 1, Required: 2 },
  EventEmitter: class {
    constructor() {
      this.fired = 0;
      this.event = () => ({ dispose() {} });
    }
    fire() {
      this.fired++;
    }
  },
  lm: { registerLanguageModelChatProvider: () => ({ dispose() {} }) },
  commands: { registerCommand: () => ({ dispose() {} }) },
  window: { showInformationMessage: async () => undefined },
  workspace: { getConfiguration: () => ({ inspect: () => undefined, update: async () => {} }) },
  ConfigurationTarget: { Global: 1, Workspace: 2, WorkspaceFolder: 3 },
  ProgressLocation: { Notification: 15 },
};

function load() {
  const original = Module._load;
  Module._load = (request, ...rest) => (request === 'vscode' ? vscodeStub : original(request, ...rest));
  try {
    delete require.cache[require.resolve('../dist/test-entry.cjs')];
    return require('../dist/test-entry.cjs');
  } finally {
    Module._load = original;
  }
}

const { toOpenAIMessages, toOpenAITools, TensorFactoryProvider, ensureAgentWindow, ensureByokUtilityDefault, ensureDefaultModel, activate } =
  load();
const USER = 1;
const ASSISTANT = 2;

/** Fake `chat` configuration: records update() calls, seeds inspect(). */
function fakeConfig(inspectResult) {
  const updates = [];
  return {
    inspect: () => inspectResult,
    update: async (key, value, target) => updates.push({ key, value, target }),
    updates,
  };
}

test('byok utility: flips the default none -> mainAgent so agent mode does not error', async () => {
  const cfg = fakeConfig({ defaultValue: 'none', globalValue: undefined });
  const changed = await ensureByokUtilityDefault(cfg);
  assert.equal(changed, true);
  assert.deepEqual(cfg.updates, [{ key: 'byokUtilityModelDefault', value: 'mainAgent', target: 1 }]);
});

test('byok utility: never overrides a value the user set', async () => {
  const cfg = fakeConfig({ defaultValue: 'none', globalValue: 'copilot' });
  assert.equal(await ensureByokUtilityDefault(cfg), false);
  assert.deepEqual(cfg.updates, [], 'must not touch a user-chosen value');
});

test('byok utility: no-op when the setting is absent (older VS Code)', async () => {
  const cfg = fakeConfig(undefined); // inspect() returns undefined -> setting not registered
  assert.equal(await ensureByokUtilityDefault(cfg), false);
  assert.deepEqual(cfg.updates, [], 'update() would throw on an unregistered key');
});

/** Fake `chat` config keyed per setting, so the two agent-window keys can differ. */
function fakeConfigByKey(inspectByKey) {
  const updates = [];
  return {
    inspect: (key) => inspectByKey[key],
    update: async (key, value, target) => updates.push({ key, value, target }),
    updates,
  };
}

test('agent window: turns on both settings, which are off by default on stable VS Code', async () => {
  // A BYOK model reaches the agent host only when both are true; neither is by default on stable.
  const cfg = fakeConfigByKey({
    'agentHost.enabled': { defaultValue: false },
    'agentHost.byokModels.enabled': { defaultValue: false },
  });

  assert.deepEqual(await ensureAgentWindow(cfg), ['agentHost.enabled', 'agentHost.byokModels.enabled']);
  assert.deepEqual(cfg.updates, [
    { key: 'agentHost.enabled', value: true, target: 1 },
    { key: 'agentHost.byokModels.enabled', value: true, target: 1 },
  ]);
});

test('agent window: leaves alone what is already on by default (Insiders)', async () => {
  const cfg = fakeConfigByKey({
    'agentHost.enabled': { defaultValue: true }, // Insiders: quality !== 'stable'
    'agentHost.byokModels.enabled': { defaultValue: false },
  });

  assert.deepEqual(await ensureAgentWindow(cfg), ['agentHost.byokModels.enabled'], 'only the one that is actually off');
});

test('agent window: never overrides a user or policy choice', async () => {
  const cfg = fakeConfigByKey({
    'agentHost.enabled': { defaultValue: false, globalValue: false }, // user turned it off on purpose
    'agentHost.byokModels.enabled': { defaultValue: false, policyValue: false },
  });

  assert.deepEqual(await ensureAgentWindow(cfg), []);
  assert.deepEqual(cfg.updates, [], 'an explicit "off" is an answer, not an omission');
});

test('agent window: no-op where the settings do not exist (older VS Code, Cursor)', async () => {
  // Cursor's base is VS Code 1.105 and has no chat.agentHost.* at all.
  const cfg = fakeConfigByKey({});
  assert.deepEqual(await ensureAgentWindow(cfg), []);
  assert.deepEqual(cfg.updates, [], 'update() would throw on an unregistered key');
});

test('default model: fills the empty default so a new chat starts on our model', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: undefined });
  assert.equal(await ensureDefaultModel('chat/coder', null, cfg), 'set');
  // VS Code matches this against the model id, case-insensitively: it must be an id we register.
  assert.deepEqual(cfg.updates, [{ key: 'defaultModel', value: 'chat/coder', target: 1 }]);
});

test('default model: nothing to write without a picked model', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: undefined });
  assert.equal(await ensureDefaultModel(undefined, null, cfg), false);
  assert.deepEqual(cfg.updates, []);
});

test('default model: never overrides a model the user picked', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: 'gpt-4o' });
  assert.equal(await ensureDefaultModel('chat/coder', null, cfg), false);
  assert.deepEqual(cfg.updates, [], 'must not touch a user-chosen model');
});

test('default model: never overrides an enterprise policy', async () => {
  const cfg = fakeConfig({ defaultValue: '', policyValue: 'gpt-4o', globalValue: undefined });
  assert.equal(await ensureDefaultModel('chat/coder', null, cfg), false);
  assert.deepEqual(cfg.updates, [], 'policy wins; writing would be pointless or throw');
});

test('default model: no-op when the setting is absent (older VS Code)', async () => {
  const cfg = fakeConfig(undefined);
  assert.equal(await ensureDefaultModel('chat/coder', null, cfg), false);
  assert.deepEqual(cfg.updates, [], 'update() would throw on an unregistered key');
});

test('default model: replaces the old gateway model when TensorFactory does not serve it', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: 'qwen-coder' });
  assert.equal(await ensureDefaultModel('chat/coder', ['chat/coder', 'chat/other'], cfg), 'replaced');
  assert.deepEqual(cfg.updates, [{ key: 'defaultModel', value: 'chat/coder', target: 1 }]);
});

test('default model: keeps an old gateway model that TensorFactory still serves', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: 'qwen-coder' });
  assert.equal(await ensureDefaultModel('chat/coder', ['chat/coder', 'QWEN-CODER'], cfg), false);
  assert.deepEqual(cfg.updates, []);
});

test('default model: keeps the user\'s own pick even when TensorFactory does not serve it', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: 'gpt-4o' });
  let asked = false;
  assert.equal(await ensureDefaultModel('chat/coder', async () => ((asked = true), ['chat/coder']), cfg), false);
  assert.deepEqual(cfg.updates, []);
  assert.equal(asked, false, 'the model list is read only when an old gateway id is found');
});

test('default model: leaves the old id when the model list cannot be read', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: 'qwen-coder' });
  assert.equal(await ensureDefaultModel('chat/coder', async () => null, cfg), false);
  assert.deepEqual(cfg.updates, []);
});

test('default model: leaves an old id set for one workspace only', async () => {
  const cfg = fakeConfig({ defaultValue: '', globalValue: undefined, workspaceValue: 'qwen-coder' });
  assert.equal(await ensureDefaultModel('chat/coder', ['chat/coder'], cfg), false);
  assert.deepEqual(cfg.updates, []);
});

test('default model: writes nothing when a folder or language scope already sets it', async () => {
  for (const scope of ['workspaceFolderValue', 'workspaceFolderLanguageValue', 'globalLanguageValue']) {
    const cfg = fakeConfig({ defaultValue: '', globalValue: undefined, [scope]: 'qwen-coder' });
    assert.equal(await ensureDefaultModel('chat/coder', ['chat/coder'], cfg), false, scope);
    assert.deepEqual(cfg.updates, [], scope);
  }
});

/** Runs activate() against a temp HOME seeded with the given handoff; records what the user saw. */
async function activateWithHandoff(handoff, { agentSettingsAreOff = true, oldDefault } = {}) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'tf-handoff-'));
  fs.mkdirSync(path.join(home, '.tensorfactory'));
  fs.writeFileSync(path.join(home, '.tensorfactory', 'vscode-handoff.json'), JSON.stringify(handoff));

  const realHome = process.env.HOME;
  const realWindow = vscodeStub.window;
  const realWorkspace = vscodeStub.workspace;
  const realCommands = vscodeStub.commands;
  const messages = [];
  const executed = [];
  const updated = [];
  const secrets = new Map();
  const state = new Map();

  process.env.HOME = home;
  vscodeStub.window = {
    showInformationMessage: async (message, ...actions) => {
      messages.push({ message, actions });
      return actions[0]; // the user clicks the offered button
    },
  };
  // Stable VS Code's real defaults: everything we manage is off/unset out of the box.
  const DEFAULTS = {
    byokUtilityModelDefault: 'none',
    defaultModel: '',
    'agentHost.enabled': false, // `quality !== "stable"` is false on stable
    'agentHost.byokModels.enabled': false,
  };

  vscodeStub.workspace = {
    getConfiguration: () => ({
      inspect: (key) =>
        key === 'defaultModel' && oldDefault
          ? { defaultValue: '', globalValue: oldDefault }
          : agentSettingsAreOff && key in DEFAULTS
            ? { defaultValue: DEFAULTS[key] }
            : undefined,
      update: async (key, value) => updated.push({ key, value }),
    }),
  };
  vscodeStub.commands = { registerCommand: () => ({ dispose() {} }), executeCommand: async (c) => executed.push(c) };

  try {
    await activate({
      subscriptions: [],
      secrets: { get: async (k) => secrets.get(k), store: async (k, v) => secrets.set(k, v), delete: async (k) => secrets.delete(k) },
      globalState: { get: (k) => state.get(k), update: async (k, v) => state.set(k, v) },
    });
    const handoffGone = !fs.existsSync(path.join(home, '.tensorfactory', 'vscode-handoff.json'));
    return { messages, executed, updated, secrets, state, handoffGone };
  } finally {
    process.env.HOME = realHome;
    vscodeStub.window = realWindow;
    vscodeStub.workspace = realWorkspace;
    vscodeStub.commands = realCommands;
    fs.rmSync(home, { recursive: true, force: true });
  }
}

test('handoff replaces the old gateway default model and says so once', async () => {
  const real = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, auth: init?.headers?.Authorization });
    const body = { items: [{ id: 'chat/coder', kind: 'language' }, { id: 'img/one', kind: 'image' }] };
    return { ok: true, status: 200, text: async () => JSON.stringify(body) };
  };
  try {
    const { messages, updated } = await activateWithHandoff(
      { apiKey: 'tf-x', baseUrl: 'https://tensorfactory.example/v1', model: 'chat/coder', agents: false },
      { oldDefault: 'qwen-coder' },
    );
    assert.deepEqual(updated.find((u) => u.key === 'defaultModel'), { key: 'defaultModel', value: 'chat/coder' });
    assert.deepEqual(calls, [{ url: 'https://tensorfactory.example/v1/models', auth: 'Bearer tf-x' }]);
    const told = messages.filter((m) => /old default model/.test(m.message));
    assert.equal(told.length, 1, 'the user is told once');
    assert.match(told[0].message, /chat\/coder/);
    assert.ok(!messages.some((m) => m.message.includes('tf-x')), 'the key is never shown');
  } finally {
    globalThis.fetch = real;
  }
});

test('handoff with agents:yes turns the agent window on and offers the reload it needs', async () => {
  // The agent host only starts at window load, so settings written now need one more restart.
  const { messages, executed, updated, secrets, state, handoffGone } = await activateWithHandoff({
    apiKey: 'tf-x',
    baseUrl: 'https://tensorfactory.example/v1',
    model: 'chat/coder',
    agents: true,
  });

  assert.ok(handoffGone, 'the plaintext key must not be left on disk');
  assert.equal(secrets.get('tensorfactory.apiKey'), 'tf-x', 'the key goes into SecretStorage');
  assert.equal(state.get('tensorfactory.baseUrl'), 'https://tensorfactory.example/v1');
  assert.deepEqual(updated.find((u) => u.key === 'defaultModel'), { key: 'defaultModel', value: 'chat/coder' });
  assert.deepEqual(
    updated.map((u) => u.key).sort(),
    ['agentHost.byokModels.enabled', 'agentHost.enabled', 'byokUtilityModelDefault', 'defaultModel'],
  );
  assert.match(messages.at(-1).message, /Reload/, 'must tell them a reload is needed');
  assert.deepEqual(messages.at(-1).actions, ['Reload Window']);
  assert.deepEqual(executed, ['workbench.action.reloadWindow'], 'clicking it must actually reload');
});

test('handoff with agents:no leaves the agent window alone and does not nag about reloading', async () => {
  const { messages, executed, updated } = await activateWithHandoff({
    apiKey: 'tf-x',
    baseUrl: 'https://tensorfactory.example/v1',
    model: 'chat/coder',
    agents: false,
  });

  assert.deepEqual(
    updated.map((u) => u.key).sort(),
    ['byokUtilityModelDefault', 'defaultModel'],
    'a "no" must not touch chat.agentHost.*',
  );
  assert.deepEqual(executed, [], 'nothing to reload for');
  assert.doesNotMatch(messages.at(-1).message, /Reload/);
});

test('activation resolves our models, so Agent Sessions can see them', async () => {
  // Registering a provider does not populate VS Code's model cache: only resolving a vendor does,
  // and the only triggers are the regular Chat picker or the provider's change event. The agent-host
  // bridge behind Agent Sessions just reads that cache, so without this fire it finds nothing and
  // offers only "Auto".
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'tf-activate-')); // keep the real handoff safe
  const realHome = process.env.HOME;
  const realRegister = vscodeStub.lm.registerLanguageModelChatProvider;
  let registered;

  process.env.HOME = home;
  vscodeStub.lm.registerLanguageModelChatProvider = (vendor, provider) => {
    registered = { vendor, provider };
    return { dispose() {} };
  };

  try {
    await activate({
      subscriptions: [],
      secrets: { get: async () => 'tf-x', store: async () => {}, delete: async () => {} },
      globalState: { get: () => undefined, update: async () => {} },
    });

    assert.equal(registered.vendor, 'tensorfactory');
    assert.ok(registered.provider._onDidChange.fired > 0, 'activate() must fire the change event or Agent Sessions only offers "Auto"');
  } finally {
    process.env.HOME = realHome;
    vscodeStub.lm.registerLanguageModelChatProvider = realRegister;
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('a plain user turn becomes a plain string message', () => {
  const out = toOpenAIMessages([{ role: USER, content: [new LanguageModelTextPart('hello')] }]);
  assert.deepEqual(out, [{ role: 'user', content: 'hello' }]);
});

test('an image turn becomes an OpenAI image_url data URI', () => {
  const out = toOpenAIMessages([
    {
      role: USER,
      content: [new LanguageModelTextPart('what is this?'), new LanguageModelDataPart(Buffer.from([1, 2, 3]), 'image/png')],
    },
  ]);

  assert.equal(out.length, 1);
  assert.equal(out[0].content[0].type, 'text');
  assert.equal(out[0].content[1].type, 'image_url');
  assert.match(out[0].content[1].image_url.url, /^data:image\/png;base64,AQID$/);
});

test('an assistant tool call becomes tool_calls with stringified arguments', () => {
  const out = toOpenAIMessages([
    { role: ASSISTANT, content: [new LanguageModelToolCallPart('call_1', 'get_weather', { city: 'Paris' })] },
  ]);

  assert.equal(out[0].role, 'assistant');
  assert.deepEqual(out[0].tool_calls, [
    { id: 'call_1', type: 'function', function: { name: 'get_weather', arguments: '{"city":"Paris"}' } },
  ]);
});

test('a tool result becomes its own tool message keyed by call id', () => {
  const out = toOpenAIMessages([
    { role: ASSISTANT, content: [new LanguageModelToolCallPart('call_1', 'get_weather', { city: 'Paris' })] },
    { role: USER, content: [new LanguageModelToolResultPart('call_1', [new LanguageModelTextPart('18C')])] },
  ]);

  assert.equal(out.length, 2);
  assert.deepEqual(out[1], { role: 'tool', tool_call_id: 'call_1', content: '18C' });
});

test('a tool result followed by user text keeps the tool message first', () => {
  const out = toOpenAIMessages([
    {
      role: USER,
      content: [new LanguageModelToolResultPart('call_1', [new LanguageModelTextPart('18C')]), new LanguageModelTextPart('thanks')],
    },
  ]);

  assert.deepEqual(out.map((m) => m.role), ['tool', 'user'], 'the tool result must precede the user turn');
});

test('tools are converted, and a tool with no schema still gets a valid one', () => {
  const tools = toOpenAITools([
    { name: 'a', description: 'does a', inputSchema: { type: 'object', properties: { x: { type: 'string' } } } },
    { name: 'b', description: 'does b' },
  ]);

  assert.equal(tools[0].function.parameters.properties.x.type, 'string');
  assert.deepEqual(tools[1].function.parameters, { type: 'object', properties: {} });
  assert.equal(toOpenAITools([]), undefined);
});

/** A context whose SecretStorage and globalState are plain maps. */
function fakeContext({ key, state = {} } = {}) {
  const store = new Map(Object.entries(state));
  return {
    secrets: { get: async () => key },
    globalState: { get: (k) => store.get(k), update: async (k, v) => store.set(k, v) },
    store,
  };
}

/** The final /v1/models shape. */
const MODEL_LIST = {
  items: [
    { id: 'image/a', kind: 'image' },
    { id: 'chat/coder', kind: 'language', name: 'Coder', context_length: 262144, capabilities: { tools: true, json_schema: true, inputs: ['text', 'image'] } },
    { id: 'chat/plain', kind: 'language', capabilities: { tools: false, json_schema: false, inputs: ['text'] } },
  ],
  data: [],
  most_run: ['chat/coder'],
};

/** Swap globalThis.fetch for the length of `fn`; records every call. */
async function withFetch(impl, fn) {
  const real = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, init });
    return impl(url, init);
  };
  try {
    return await fn(calls);
  } finally {
    globalThis.fetch = real;
  }
}

const jsonResponse = (body, status = 200) => ({ ok: status < 300, status, text: async () => JSON.stringify(body) });

test('no model is offered, and nothing is fetched, until a key exists', async () => {
  await withFetch(
    () => jsonResponse(MODEL_LIST),
    async (calls) => {
      const provider = new TensorFactoryProvider(fakeContext({ key: undefined }));
      assert.deepEqual(await provider.provideLanguageModelChatInformation({ silent: true }), []);
      assert.equal(calls.length, 0);
    },
  );
});

test('the picker lists every chat model from /v1/models, with its capabilities', async () => {
  await withFetch(
    () => jsonResponse(MODEL_LIST),
    async (calls) => {
      const provider = new TensorFactoryProvider(fakeContext({ key: 'tf-x', state: { 'tensorfactory.baseUrl': 'https://tensorfactory.example/v1/' } }));
      const models = await provider.provideLanguageModelChatInformation({ silent: true });

      assert.equal(calls[0].url, 'https://tensorfactory.example/v1/models');
      assert.equal(calls[0].init.headers.Authorization, 'Bearer tf-x');
      assert.deepEqual(models.map((m) => m.id), ['chat/coder', 'chat/plain'], 'chat models only, no pinned id');
      assert.deepEqual(models[0].capabilities, { toolCalling: true, imageInput: true });
      assert.deepEqual(models[1].capabilities, { toolCalling: false, imageInput: false });
      assert.equal(models[0].maxInputTokens + models[0].maxOutputTokens, 262144);
      assert.equal(models[1].maxInputTokens + models[1].maxOutputTokens, 32768, 'no context in the list means 32768');

      await provider.provideLanguageModelChatInformation({ silent: true });
      assert.equal(calls.length, 1, 'read once until refresh()');
      provider.refresh();
      await provider.provideLanguageModelChatInformation({ silent: true });
      assert.equal(calls.length, 2, 'refresh() reads the list again');
    },
  );
});

test('the default base URL is TensorFactory', async () => {
  await withFetch(
    () => jsonResponse(MODEL_LIST),
    async (calls) => {
      await new TensorFactoryProvider(fakeContext({ key: 'tf-x' })).provideLanguageModelChatInformation({ silent: true });
      assert.equal(calls[0].url, 'https://api.tensorfactory.ai/v1/models');
    },
  );
});

test('when the list cannot be read, the last one that loaded keeps the picker filled', async () => {
  const context = fakeContext({ key: 'tf-x' });
  await withFetch(() => jsonResponse(MODEL_LIST), () => new TensorFactoryProvider(context).provideLanguageModelChatInformation({}));

  const offline = await withFetch(
    () => {
      throw new TypeError('fetch failed');
    },
    () => new TensorFactoryProvider(context).provideLanguageModelChatInformation({}),
  );
  assert.deepEqual(offline.map((m) => m.id), ['chat/coder', 'chat/plain']);

  const neverLoaded = await withFetch(
    () => jsonResponse({}, 503),
    () => new TensorFactoryProvider(fakeContext({ key: 'tf-x' })).provideLanguageModelChatInformation({}),
  );
  assert.deepEqual(neverLoaded, [], 'nothing cached and nothing loaded means no model, not a crash');
});

/** Runs activate() and hands back the registered command handlers and what the user saw. */
async function activateForCommands({ env = {}, inputBox, taken = [] } = {}) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'tf-setup-')); // keep the real handoff safe
  const realHome = process.env.HOME;
  const realKey = process.env.TENSORFACTORY_API_KEY;
  const realWindow = vscodeStub.window;
  const realCommands = vscodeStub.commands;
  const handlers = {};
  const shown = [];
  const secrets = new Map();
  const state = new Map();

  process.env.HOME = home;
  if (env.TENSORFACTORY_API_KEY === undefined) delete process.env.TENSORFACTORY_API_KEY;
  else process.env.TENSORFACTORY_API_KEY = env.TENSORFACTORY_API_KEY;
  vscodeStub.window = {
    showInformationMessage: async (m) => shown.push(m),
    showErrorMessage: async (m) => shown.push(m),
    showInputBox: async (options) => {
      shown.push(options);
      return inputBox;
    },
    withProgress: async (_options, task) => task(),
  };
  const executed = [];
  vscodeStub.commands = {
    registerCommand: (id, fn) => {
      if (taken.includes(id)) throw new Error(`command '${id}' already exists`);
      handlers[id] = fn;
      return { dispose() {} };
    },
    executeCommand: async (id) => executed.push(id),
  };

  const restore = () => {
    process.env.HOME = realHome;
    if (realKey === undefined) delete process.env.TENSORFACTORY_API_KEY;
    else process.env.TENSORFACTORY_API_KEY = realKey;
    vscodeStub.window = realWindow;
    vscodeStub.commands = realCommands;
    fs.rmSync(home, { recursive: true, force: true });
  };

  try {
    await activate({
      subscriptions: [],
      secrets: { get: async (k) => secrets.get(k), store: async (k, v) => secrets.set(k, v), delete: async (k) => secrets.delete(k) },
      globalState: { get: (k) => state.get(k), update: async (k, v) => state.set(k, v) },
    });
  } catch (error) {
    restore();
    throw error;
  }
  return { handlers, shown, secrets, state, executed, restore };
}

test('setup command: a key from TENSORFACTORY_API_KEY is checked, then stored', async () => {
  const run = await activateForCommands({ env: { TENSORFACTORY_API_KEY: 'tf-env-key' } });
  try {
    await withFetch(
      () => jsonResponse(MODEL_LIST),
      async (calls) => {
        await run.handlers['tensorfactory.setup']();
        assert.equal(calls[0].url, 'https://api.tensorfactory.ai/v1/models');
        assert.equal(calls[0].init.headers.Authorization, 'Bearer tf-env-key');
      },
    );
    assert.equal(run.secrets.get('tensorfactory.apiKey'), 'tf-env-key');
    assert.ok(!run.shown.some((m) => typeof m === 'object'), 'no input box when the env var has the key');
    assert.ok(!run.shown.some((m) => String(m).includes('tf-env-key')), 'the key is never shown');
  } finally {
    run.restore();
  }
});

test('setup command: no key leaves nothing written and makes no request', async () => {
  const run = await activateForCommands({ inputBox: undefined }); // the user pressed Escape
  try {
    await withFetch(
      () => jsonResponse(MODEL_LIST),
      async (calls) => {
        await run.handlers['tensorfactory.setup']();
        assert.equal(calls.length, 0);
      },
    );
    assert.equal(run.shown.find((m) => typeof m === 'object').password, true, 'the key is typed into a password box');
    assert.equal(run.secrets.size, 0, 'nothing stored');
    assert.equal(run.state.size, 0, 'nothing stored');
  } finally {
    run.restore();
  }
});

test('setup command: a rejected key is not stored', async () => {
  const run = await activateForCommands({ inputBox: 'tf-bad' });
  try {
    await withFetch(() => jsonResponse({ error: 'invalid api key' }, 401), () => run.handlers['tensorfactory.setup']());
    assert.equal(run.secrets.size, 0);
    assert.match(run.shown.at(-1), /rejected the API key/);
    assert.ok(!run.shown.at(-1).includes('tf-bad'), 'the key is never shown');
  } finally {
    run.restore();
  }
});

test('commands: the old deepvariance.* ids still run the new ones', async () => {
  const run = await activateForCommands();
  try {
    assert.equal(typeof run.handlers['tensorfactory.setup'], 'function');
    assert.equal(typeof run.handlers['tensorfactory.signOut'], 'function');
    await run.handlers['deepvariance.setup']();
    await run.handlers['deepvariance.signOut']();
    assert.deepEqual(run.executed, ['tensorfactory.setup', 'tensorfactory.signOut']);
  } finally {
    run.restore();
  }
});

test('commands: activation finishes when the old extension still owns the old ids', async () => {
  const run = await activateForCommands({ taken: ['deepvariance.setup', 'deepvariance.signOut'] });
  try {
    assert.equal(typeof run.handlers['tensorfactory.setup'], 'function');
    assert.equal(run.handlers['deepvariance.setup'], undefined);
  } finally {
    run.restore();
  }
});

test('manifest: vendor and commands are TensorFactory\'s, and the old ids are not listed', async () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'));
  assert.equal(`${manifest.publisher}.${manifest.name}`, 'tensorfactory.tensorfactory-vscode');
  assert.deepEqual(manifest.contributes.languageModelChatProviders.map((p) => p.vendor), ['tensorfactory']);
  assert.deepEqual(manifest.contributes.commands.map((c) => c.command), ['tensorfactory.setup', 'tensorfactory.signOut']);
});

test('a streamed response emits text parts and a completed tool call', async () => {
  const chunks = [
    'data: {"choices":[{"delta":{"content":"Hel"}}]}\n',
    'data: {"choices":[{"delta":{"content":"lo"}}]}\n',
    'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"get_weather","arguments":"{\\"ci"}}]}}]}\n',
    'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"ty\\":\\"Paris\\"}"}}]}}]}\n',
    'data: [DONE]\n',
  ];

  const real = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url, init) => (calls.push({ url, init }), {
    ok: true,
    status: 200,
    body: {
      getReader() {
        let i = 0;
        return {
          read: async () =>
            i < chunks.length ? { done: false, value: new TextEncoder().encode(chunks[i++]) } : { done: true, value: undefined },
        };
      },
    },
  });

  try {
    const provider = new TensorFactoryProvider(fakeContext({ key: 'tf-x' }));

    const reported = [];
    await provider.provideLanguageModelChatResponse(
      { id: 'chat/coder', maxOutputTokens: 100 },
      [{ role: USER, content: [new LanguageModelTextPart('hi')] }],
      { tools: [], toolMode: 1 },
      { report: (part) => reported.push(part) },
      { onCancellationRequested: () => ({ dispose() {} }) },
    );

    const text = reported.filter((p) => p instanceof LanguageModelTextPart).map((p) => p.value).join('');
    assert.equal(text, 'Hello', 'streamed text must arrive in order');

    const call = reported.find((p) => p instanceof LanguageModelToolCallPart);
    assert.equal(call.name, 'get_weather');
    assert.deepEqual(call.input, { city: 'Paris' }, 'argument fragments must be reassembled across chunks');

    assert.equal(calls[0].url, 'https://api.tensorfactory.ai/v1/chat/completions');
    assert.equal(calls[0].init.headers.Authorization, 'Bearer tf-x');
    assert.equal(JSON.parse(calls[0].init.body).model, 'chat/coder');
  } finally {
    globalThis.fetch = real;
  }
});

test('a 401 tells the user how to fix it', async () => {
  const real = globalThis.fetch;
  globalThis.fetch = async () => ({ ok: false, status: 401, text: async () => '{"detail":"invalid or disabled api key"}' });

  try {
    const provider = new TensorFactoryProvider(fakeContext({ key: 'tf-bad' }));
    await assert.rejects(
      provider.provideLanguageModelChatResponse(
        { id: 'chat/coder', maxOutputTokens: 100 },
        [{ role: USER, content: [new LanguageModelTextPart('hi')] }],
        { tools: [] },
        { report() {} },
        { onCancellationRequested: () => ({ dispose() {} }) },
      ),
      (error) => /TensorFactory: Set Up/.test(error.message) && /API keys page/.test(error.message) && !error.message.includes('tf-bad'),
    );
  } finally {
    globalThis.fetch = real;
  }
});

test('a chat error body that echoes the key is masked', async () => {
  const real = globalThis.fetch;
  globalThis.fetch = async () => ({ ok: false, status: 500, text: async () => 'failed for tf-secret' });

  try {
    const provider = new TensorFactoryProvider(fakeContext({ key: 'tf-secret' }));
    await assert.rejects(
      provider.provideLanguageModelChatResponse(
        { id: 'chat/coder', maxOutputTokens: 100 },
        [{ role: USER, content: [new LanguageModelTextPart('hi')] }],
        { tools: [] },
        { report() {} },
        { onCancellationRequested: () => ({ dispose() {} }) },
      ),
      (error) => /HTTP 500/.test(error.message) && !error.message.includes('tf-secret'),
    );
  } finally {
    globalThis.fetch = real;
  }
});

test('images are capped per request, keeping the most recent', () => {
  // The cap is per request, and a request carries the whole conversation.
  const img = (n) => new LanguageModelDataPart(Buffer.from([n]), 'image/png');
  const messages = [
    { role: USER, content: [new LanguageModelTextPart('first'), img(1), img(2)] },
    { role: USER, content: [img(3), img(4), img(5), new LanguageModelTextPart('what is this?')] },
  ];

  const out = toOpenAIMessages(messages);
  const parts = out.flatMap((m) => (Array.isArray(m.content) ? m.content : []));
  const images = parts.filter((p) => p.type === 'image_url');
  const notes = parts.filter((p) => p.type === 'text' && p.text.includes('left out'));

  assert.equal(images.length, 4, 'never send more images than the cap');
  assert.equal(notes.length, 1, 'the dropped image is announced, not silently swallowed');

  // The kept images must be the LAST four (2,3,4,5): the oldest is the one dropped.
  const kept = images.map((i) => i.image_url.url.split(',')[1]);
  assert.deepEqual(kept, [2, 3, 4, 5].map((n) => Buffer.from([n]).toString('base64')));
});

test('a conversation under the cap is untouched', () => {
  const img = new LanguageModelDataPart(Buffer.from([9]), 'image/png');
  const out = toOpenAIMessages([{ role: USER, content: [new LanguageModelTextPart('hi'), img] }]);
  const parts = out.flatMap((m) => (Array.isArray(m.content) ? m.content : []));

  assert.equal(parts.filter((p) => p.type === 'image_url').length, 1);
  assert.equal(parts.filter((p) => p.type === 'text' && p.text.includes('left out')).length, 0);
});

test('an image inside a tool result becomes a short placeholder, not a byte blob', () => {
  const out = toOpenAIMessages([
    {
      role: USER,
      content: [new LanguageModelToolResultPart('call_1', [new LanguageModelDataPart(Buffer.from([1, 2, 3, 4]), 'image/png')])],
    },
  ]);

  const toolMsg = out.find((m) => m.role === 'tool');
  assert.equal(toolMsg.content, '[tool returned an image]');
  assert.ok(!/\d,\d/.test(toolMsg.content), 'must not dump the raw Uint8Array');
});
