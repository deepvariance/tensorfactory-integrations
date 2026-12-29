#!/usr/bin/env node
/**
 * tensorfactory [command] [options], also installed as `tf` and run as `npx tensorfactory`: `sandbox ...`
 * is handled here in Node (lib/sandbox.js, API calls only, so it works on Windows too), and so is `--version`.
 * Everything else runs the platform installer with the original arguments and exits with its status.
 * `--help` adds the commands the installer
 * does not know (HELP_TAIL).
 */
'use strict';
const { spawnSync } = require('node:child_process');
const path = require('node:path');

const argv = process.argv.slice(2);
// How hints name this command: the name the user ran (tf, tensorfactory, or npx tensorfactory), lib/name.js.
process.env.TF_CMD = require('../lib/name.js').commandName(process.env, process.argv[1]);
const cmd = process.env.TF_CMD;
// The installer names this package's version in feedback, and says how to remove the command after `remove`.
process.env.TF_WRAPPER = 'npm';
process.env.TF_VERSION = require('../package.json').version;
// The menu's sandbox rows run this package again.
process.env.TF_NODE = process.execPath;
process.env.TF_BIN = __filename;

/** What --help adds under the installer's usage: the commands only this package has */
const HELP_TAIL = `
Sandboxes: microVMs with OpenCode inside.
  ${cmd} sandbox --help         list the sandbox commands
  ${cmd} --version              print the version
`;
const wantsHelp = argv[0] === '--help' || argv[0] === '-h';

if (argv[0] === '--version' || argv[0] === '-V') {
  process.stdout.write(`tensorfactory ${require('../package.json').version}\n`);
} else if (argv[0] === 'sandbox') {
  require('../lib/sandbox.js').main(argv.slice(1)).then((code) => {
    process.exitCode = code;
  });
} else {
  const windows = process.platform === 'win32';
  const executable = windows
    ? path.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
    : 'sh';
  // A previous pack can leave stale copies under packages/npm. Use the original in a checkout.
  const root = path.resolve(__dirname, '..');
  const source = root.endsWith(path.join(path.sep, 'packages', 'npm')) ? path.resolve(root, '..', '..') : root;
  // Windows blocks every script file until someone allows them. Bypass allows this one start of our own script, and
  // changes no setting; an administrator's policy still wins.
  const args = windows
    ? ['-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(source, 'install.ps1'), ...argv]
    : [path.join(source, 'install.sh'), ...argv];
  // Ctrl-C is the installer's, and a sandbox's stop under its menu: this waits for it.
  process.on('SIGINT', () => {});
  const run = spawnSync(executable, args, { stdio: 'inherit' });
  if (run.error) {
    console.error(`tensorfactory: couldn't start ${executable}: ${run.error.message}`);
    process.exit(1);
  }
  if (wantsHelp && run.status === 0) process.stdout.write(HELP_TAIL);
  process.exitCode = run.status ?? 1;
}
