import { chmod, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

/**
 * How the CLI hands the user's key to the extension.
 *
 * The extension moves this into VS Code's SecretStorage on activation and deletes the file,
 * so the key sits in plaintext for seconds rather than forever. Written 0600.
 */
export function handoffPath(home = homedir()) {
  return join(home, '.tensorfactory', 'vscode-handoff.json');
}

/**
 * @param {object} handoff
 * @param {string} handoff.apiKey the user's TensorFactory key
 * @param {string} handoff.baseUrl the API base, ending in /v1
 * @param {string} handoff.model the default model the CLI picked from GET /models
 * @param {boolean} handoff.agents the CLI's answer about the agent window: those are VS Code
 *   settings, so only the extension can apply them, and only the CLI can ask
 */
export async function writeHandoff({ apiKey, baseUrl, model, agents = false, path = handoffPath() }) {
  await mkdir(dirname(path), { recursive: true, mode: 0o700 });
  await writeFile(path, `${JSON.stringify({ apiKey, baseUrl, model, agents }, null, 2)}\n`, { mode: 0o600 });
  // `mode` applies only when the file is created; a leftover file keeps whatever mode it had.
  await chmod(path, 0o600);
  return path;
}

/** Returns the handoff and removes it, or null when there is nothing to import. */
export async function consumeHandoff(path = handoffPath()) {
  let raw;
  try {
    raw = await readFile(path, 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }

  let parsed = null;
  try {
    parsed = JSON.parse(raw);
  } catch {
    parsed = null; // a corrupt handoff is not worth keeping around
  }

  await rm(path, { force: true });

  return parsed?.apiKey ? parsed : null;
}
