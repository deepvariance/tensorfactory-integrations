import * as vscode from 'vscode';

import { DEFAULT_BASE_URL, KEYS_HINT, keyFromEnv, listModels } from '../../src/api.js';
import { consumeHandoff } from '../../src/handoff.js';
import { pickDefaultModel } from '../../src/models.js';
import { LEGACY_SECRET_API_KEY, SECRET_API_KEY, STATE_BASE_URL, VENDOR } from './constants.js';
import { TensorFactoryProvider } from './provider.js';

async function storeKey(context, { apiKey, baseUrl }) {
  await context.secrets.store(SECRET_API_KEY, apiKey);
  await context.globalState.update(STATE_BASE_URL, baseUrl || DEFAULT_BASE_URL);
}

/**
 * VS Code 1.128+ agent mode calls a small "utility model" for background tasks (titles, etc.). With
 * a BYOK model and no Copilot plan its default `copilot-utility-small` is unavailable, so agent mode
 * errors: "No utility model is configured for 'copilot-utility-small' …". The fix is the setting
 * `chat.byokUtilityModelDefault: mainAgent`, which routes utility calls to the selected BYOK model.
 * We set it on the user's behalf so testers don't have to.
 *
 * Guarded: skip if the setting doesn't exist in this VS Code version (update() would throw), and
 * never override a value the user set themselves — only flip the default `none`.
 */
export async function ensureByokUtilityDefault(configuration = vscode.workspace.getConfiguration('chat')) {
  const info = configuration.inspect('byokUtilityModelDefault');
  if (!info || info.defaultValue === undefined) return false; // setting not in this VS Code version
  const current = info.globalValue ?? info.workspaceValue ?? info.defaultValue;
  if (current !== 'none') return false; // user chose one, or already non-default — leave it
  await configuration.update('byokUtilityModelDefault', 'mainAgent', vscode.ConfigurationTarget.Global);
  return true;
}

/**
 * The agent window ("Agent Sessions") is an experimental VS Code feature that is **off by default on
 * stable**, and a BYOK model needs both of these before it reaches the agent host at all:
 *
 *   chat.agentHost.enabled            default `!isWeb && quality !== 'stable'` → false on stable
 *   chat.agentHost.byokModels.enabled default false, and read with a strict `=== true`
 *
 * Turning on someone's experimental editor features is not ours to assume, so the CLI asks first
 * (defaulting to yes) and passes the answer through the handoff — we only get here on a yes.
 * Absent in VS Code < 1.126 and in forks like Cursor, where `inspect()` returns undefined.
 */
const AGENT_WINDOW_SETTINGS = ['agentHost.enabled', 'agentHost.byokModels.enabled'];

export async function ensureAgentWindow(configuration = vscode.workspace.getConfiguration('chat')) {
  const changed = [];

  for (const key of AGENT_WINDOW_SETTINGS) {
    const info = configuration.inspect(key);
    if (!info || info.defaultValue === undefined) continue; // not in this VS Code version, or a fork
    if ((info.policyValue ?? info.globalValue ?? info.workspaceValue) !== undefined) continue; // already chosen
    if (info.defaultValue === true) continue; // already on (Insiders) — nothing to write
    await configuration.update(key, true, vscode.ConfigurationTarget.Global);
    changed.push(key);
  }

  return changed;
}

/**
 * Make our model the one a new chat starts on, so testers don't have to find it in the picker.
 * VS Code matches `chat.defaultModel` against a model id or family, case-insensitively; `modelId` is
 * the default picked from GET /models, an id the provider registers.
 *
 * VS Code applies this only to an empty session and never over an explicit pick of the user's, so
 * the blast radius is "which model a fresh chat opens with". Same guards as above: skip if the
 * setting doesn't exist in this VS Code version, and only fill in the empty default; never
 * overwrite a value the user or an enterprise policy chose.
 * @param {string} modelId the model to start new chats on
 */
export async function ensureDefaultModel(modelId, configuration = vscode.workspace.getConfiguration('chat')) {
  if (!modelId) return false;
  const info = configuration.inspect('defaultModel');
  if (!info || info.defaultValue === undefined) return false; // setting not in this VS Code version
  const current = info.policyValue ?? info.globalValue ?? info.workspaceValue ?? info.defaultValue;
  if (current !== '') return false; // somebody chose a model already, so leave it alone
  await configuration.update('defaultModel', modelId, vscode.ConfigurationTarget.Global);
  return true;
}

/**
 * The CLI leaves the key in ~/.tensorfactory/vscode-handoff.json. Move it into SecretStorage and
 * delete the file, so the plaintext copy lives for seconds rather than forever.
 */
async function importHandoff(context, provider) {
  const handoff = await consumeHandoff();
  if (!handoff) return false;

  await storeKey(context, handoff);

  // Best-effort, like every settings write: it must not cost them the key we just imported.
  try {
    await ensureDefaultModel(handoff.model);
  } catch {
    /* they can still pick it in the model picker */
  }

  // Only when the CLI asked and the user said yes. Best-effort: a config write must not cost them
  // the key we just imported.
  let turnedOnAgentWindow = false;
  if (handoff.agents) {
    try {
      turnedOnAgentWindow = (await ensureAgentWindow()).length > 0;
    } catch {
      /* they can still turn it on by hand */
    }
  }

  provider.refresh();

  // The agent host only starts when a window loads, so settings we just wrote don't take effect
  // until the next one. Without this the tester quits, reopens, finds the agent window empty and
  // reports it broken — the settings are right, they're just one restart early.
  if (turnedOnAgentWindow) {
    const RELOAD = 'Reload Window';
    const choice = await vscode.window.showInformationMessage(
      'TensorFactory is ready. Reload to finish turning on the agent window.',
      RELOAD,
    );
    if (choice === RELOAD) await vscode.commands.executeCommand('workbench.action.reloadWindow');
    return true;
  }

  vscode.window.showInformationMessage(
    handoff.model ? `TensorFactory is ready. ${handoff.model} is your default model in Chat.` : 'TensorFactory is ready. Pick a model in the Chat model picker.',
  );
  return true;
}

/**
 * Fallback when someone installs the extension without running the CLI. The key comes from
 * TENSORFACTORY_API_KEY when VS Code was started with it, else from a password box. It is checked
 * against GET /models before anything is stored.
 */
async function setupCommand(context, provider) {
  const baseUrl = context.globalState.get(STATE_BASE_URL) ?? DEFAULT_BASE_URL;

  const apiKey =
    keyFromEnv() ||
    (
      await vscode.window.showInputBox({
        title: 'Set up TensorFactory',
        prompt: `Your TensorFactory API key. ${KEYS_HINT}`,
        password: true,
        ignoreFocusOut: true,
        validateInput: (value) => (value.trim() ? null : 'Paste your key.'),
      })
    )?.trim();

  if (!apiKey) return;

  try {
    const list = await vscode.window.withProgress(
      { location: vscode.ProgressLocation.Notification, title: `Checking your key with ${baseUrl}…` },
      () => listModels({ baseUrl, apiKey }),
    );

    await storeKey(context, { apiKey, baseUrl });
    const model = pickDefaultModel(list);
    try {
      await ensureDefaultModel(model);
    } catch {
      /* they can still pick it in the model picker */
    }
    provider.refresh();
    vscode.window.showInformationMessage(
      model ? `TensorFactory is ready. ${model} is your default model in Chat.` : 'TensorFactory is ready. Pick a model in the Chat model picker.',
    );
  } catch (error) {
    vscode.window.showErrorMessage(`Setup failed: ${error.message} Nothing was stored.`);
  }
}

async function signOutCommand(context, provider) {
  await context.secrets.delete(SECRET_API_KEY);
  provider.refresh();
  vscode.window.showInformationMessage('TensorFactory key removed.');
}

export async function activate(context) {
  const provider = new TensorFactoryProvider(context);

  context.subscriptions.push(
    vscode.lm.registerLanguageModelChatProvider(VENDOR, provider),
    vscode.commands.registerCommand('deepvariance.setup', () => setupCommand(context, provider)),
    vscode.commands.registerCommand('deepvariance.signOut', () => signOutCommand(context, provider)),
  );

  // Best-effort: never let a config write break activation.
  try {
    await ensureByokUtilityDefault();
  } catch {
    /* leave it to the user's manual setting */
  }

  // A key from the old gateway is useless on TensorFactory; drop it rather than keep a dead secret.
  try {
    await context.secrets.delete(LEGACY_SECRET_API_KEY);
  } catch {
    /* nothing to clean up */
  }

  await importHandoff(context, provider);

  // Registering a provider does not make VS Code ask it for models: it fills its model cache only
  // when a vendor is *resolved*. Opening the regular Chat picker resolves every vendor, but the
  // agent-host bridge behind Agent Sessions only reads that cache — so without a nudge our model is
  // missing there until the regular picker happens to be opened first. Firing the change event is
  // what triggers a resolve (see SPEC §5.5).
  provider.refresh();
}

export function deactivate() {}
