#!/usr/bin/env node
/**
 * npx tensorfactory [tools or command] [options], also installed as `tf`: `sandbox ...` is handled here in Node
 * (lib/sandbox.js, API calls only, so it works on Windows too), and so is `--version`. Everything else runs the
 * TensorFactory installer (install.sh, shipped in this package; from a checkout, the repo's own copy) with sh, passing
 * every argument through. Exits with its status. `--help` adds the commands the installer does not know (HELP_TAIL).
 */
'use strict';
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const argv = process.argv.slice(2);
// How hints name this command: `tf` when started by that name, else the npx form install.sh has always printed.
const invoked = path.basename(process.argv[1] || '') === 'tf' ? 'tf' : 'npx tensorfactory';
process.env.TF_CMD = process.env.TF_CMD || invoked;
const cmd = process.env.TF_CMD;

/** What --help adds under the installer's usage: the commands only this package has */
const HELP_TAIL = `
Sandboxes: isolated microVMs with OpenCode inside.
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
} else if (process.platform === 'win32' && wantsHelp) {
  // the installer can't run here, so its usage can't print: say what does work
  process.stdout.write(HELP_TAIL);
} else {
  if (process.platform === 'win32') {
    console.error('tensorfactory: this needs a POSIX shell. On Windows, run it inside WSL.');
    process.exit(1);
  }
  const shipped = path.join(__dirname, '..', 'install.sh');
  const script = fs.existsSync(shipped) ? shipped : path.join(__dirname, '..', '..', '..', 'install.sh');
  const run = spawnSync('sh', [script, ...argv], { stdio: 'inherit', env: process.env });
  if (run.error) {
    console.error(`tensorfactory: couldn't start sh: ${run.error.message}`);
    process.exit(1);
  }
  if (wantsHelp && run.status === 0) process.stdout.write(HELP_TAIL);
  process.exitCode = run.status ?? 1;
}
