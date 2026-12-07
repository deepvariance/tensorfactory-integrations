#!/usr/bin/env node
import { parseArgs } from 'node:util';

import { cancel, confirm, intro, isCancel, log, note, outro, password, select, spinner } from '@clack/prompts';

import { DEFAULT_BASE_URL, KEYS_HINT, checkHealth, keyFromEnv, listModels } from '../src/api.js';
import { enableProposedApi } from '../src/argv.js';
import { VSCODE_DOWNLOAD_URL, detectEditors, installVsix, uninstallExtension, vsixPath } from '../src/editor.js';
import { writeHandoff } from '../src/handoff.js';
import { pickDefaultModel } from '../src/models.js';

const PROVIDER_EXTENSION_ID = 'tensorfactory.tensorfactory-vscode';
/** The same extension before its rename. */
const OLD_EXTENSION_ID = 'deepvariance.deepvariance-vscode';

/**
 * The agent window is a VS Code feature. Its settings don't exist in forks (Cursor's base is
 * VS Code 1.105 and has no `chat.agentHost.*` at all), so don't offer it where it can't work.
 */
const HAS_AGENT_WINDOW = new Set(['code', 'code-insiders']);

const HELP = `
  tensorfactory-vscode: set up TensorFactory in VS Code Chat

  Usage
    npx @tensorfactory/vscode [options]

  Options
    --health           Only check that TensorFactory is up, then exit
    --base-url <url>   API base URL (default: ${DEFAULT_BASE_URL})
    --yes              Ask nothing; take the defaults
    --help             Show this message

  Environment
    TENSORFACTORY_API_KEY    Your API key (otherwise you are asked for it)
    TENSORFACTORY_BASE_URL   Same as --base-url
`;

let values;
try {
  ({ values } = parseArgs({
    options: {
      health: { type: 'boolean', default: false },
      'base-url': { type: 'string' },
      yes: { type: 'boolean', default: false },
      help: { type: 'boolean', default: false },
    },
    strict: true,
  }));
} catch (error) {
  // A bad flag should print a clear message and the help, not a raw Node stack trace.
  console.error(`${error.message}\n${HELP}`);
  process.exit(1);
}

if (values.help) {
  console.log(HELP);
  process.exit(0);
}

/** Any cancelled prompt (Ctrl+C) exits cleanly rather than continuing with undefined. */
function required(value) {
  if (isCancel(value)) {
    cancel('Setup cancelled. Nothing was changed.');
    process.exit(0);
  }
  return value;
}

async function main() {
  const baseUrl = values['base-url'] || process.env.TENSORFACTORY_BASE_URL || DEFAULT_BASE_URL;

  if (values.health) {
    intro('TensorFactory health check');
    const s = spinner();
    s.start(`Checking ${baseUrl}`);
    const health = await checkHealth({ baseUrl });
    s.stop(health.detail, health.ok ? 0 : 1);
    if (health.ok) {
      outro('TensorFactory is up.');
      return;
    }
    cancel('TensorFactory is down. Nothing was installed or configured.');
    process.exit(1);
  }

  intro('Setting up TensorFactory for VS Code');

  // The key comes first, before the editor or the filesystem is touched. --yes (and any non-TTY,
  // e.g. CI) means don't prompt: @clack's prompts never resolve without a TTY.
  let apiKey = keyFromEnv();
  if (!apiKey && (values.yes || !process.stdin.isTTY)) {
    cancel(`No API key. Set TENSORFACTORY_API_KEY and run this again. ${KEYS_HINT} Nothing was changed.`);
    process.exit(1);
  }
  if (!apiKey) {
    log.info(KEYS_HINT);
    apiKey = String(
      required(
        await password({
          message: 'Your TensorFactory API key',
          validate: (value) => (String(value ?? '').trim() ? undefined : 'Paste your key, or press Ctrl+C to stop.'),
        }),
      ),
    ).trim();
  }

  // Reading the model list checks the key and finds the default model in one call. Fail here, before
  // anything is installed or written.
  const s = spinner();
  s.start(`Checking your key with ${baseUrl}`);
  let model;
  try {
    model = pickDefaultModel(await listModels({ baseUrl, apiKey }));
  } catch (error) {
    s.stop('Could not read the model list', 1);
    cancel(`${error.message} Nothing was changed.`);
    process.exit(1);
  }
  if (!model) {
    s.stop('No chat model found', 1);
    cancel(`${baseUrl}/models lists no chat model. Nothing was changed.`);
    process.exit(1);
  }
  s.stop(`Key accepted. Default model: ${model}`);

  const editors = detectEditors();
  if (editors.length === 0) {
    cancel(`No VS Code install found. Install it from ${VSCODE_DOWNLOAD_URL}, then re-run.`);
    process.exit(1);
  }

  const editor =
    editors.length === 1 || values.yes
      ? editors[0] // --yes means ask nothing: take the first match (VS Code before its forks)
      : required(
          await select({
            message: 'Which editor should it be installed into?',
            options: editors.map((e) => ({ value: e, label: e.name, hint: e.bin })),
          }),
        );

  if (!values.yes) {
    const proceed = required(await confirm({ message: `Add TensorFactory to ${editor.name}?` }));
    if (!proceed) {
      cancel('Setup cancelled. Nothing was changed.');
      process.exit(0);
    }
  }

  // The agent window is experimental and off by default on stable VS Code, and a BYOK model needs
  // two settings flipped before it shows up there at all. That's their editor to change, so ask,
  // defaulting to yes, since running the model in agent mode is why most testers are here.
  // --yes (and any non-TTY) takes that default rather than hanging on a prompt nobody can answer.
  const agents =
    HAS_AGENT_WINDOW.has(editor.bin) &&
    (values.yes || !process.stdin.isTTY
      ? true
      : required(
          await confirm({
            message: `Turn on the ${editor.name} agent window for TensorFactory?`,
            initialValue: true,
          }),
        ));

  s.start(`Adding TensorFactory to ${editor.name}`);
  try {
    // The extension IS the model provider, so it stays installed. Only the key handoff is
    // transient: the extension moves it into SecretStorage and deletes the file.
    installVsix(editor.bin, vsixPath());
    await writeHandoff({ apiKey, baseUrl, model, agents });
    // Releases before the rename installed under another id; left in place it shows a second, dead
    // provider in the model picker. Removed only once the new one is in, so a failed install never
    // leaves the user with neither.
    const old = uninstallExtension(editor.bin, OLD_EXTENSION_ID);
    s.stop(`Installed the TensorFactory provider into ${editor.name}`);
    if (old === 'removed') log.info('Removed the old DeepVariance extension it replaces');
    if (old === 'failed') {
      log.warn(`Couldn't check for or remove the old DeepVariance extension. If ${editor.name} lists it, uninstall it: "${editor.bin}" --uninstall-extension ${OLD_EXTENSION_ID}`);
    }
  } catch (error) {
    s.stop('Could not install the TensorFactory provider', 1);
    cancel(error.message);
    process.exit(1);
  }

  // Showing the model's chain of thought needs a proposed API, which VS Code only grants to an
  // extension named in argv.json. Takes effect on a full restart.
  try {
    const argv = await enableProposedApi({ extensionId: PROVIDER_EXTENSION_ID, replaces: [OLD_EXTENSION_ID] });
    if (argv.changed) log.info(`Enabled the thinking view (${argv.path})`);
  } catch (error) {
    log.warn(`${error.message}\nThe model will still work; you just won't see it think.`);
  }

  // A full restart, not a reload: argv.json is only read when Electron launches.
  const ready = [
    `Quit and reopen ${editor.name}.`,
    `${model} will be selected for you in Chat${agents ? ', and the agent window is turned on' : ''}.`,
  ].join(' ');

  note(ready, 'You are set');

  outro('Happy coding!');
}

main().catch((error) => {
  cancel(error?.stack ?? String(error));
  process.exit(1);
});
