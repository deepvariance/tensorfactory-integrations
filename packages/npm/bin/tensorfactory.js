#!/usr/bin/env node
/**
 * npx tensorfactory [tools or command] [options], also installed as `tf`: `sandbox ...` is handled here in Node
 * (lib/sandbox.js, API calls only, so it works on Windows too). Everything else runs the TensorFactory installer
 * (install.sh, shipped in this package; from a checkout, the repo's own copy) with sh, passing every argument
 * through. Exits with its status.
 */
'use strict';
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const argv = process.argv.slice(2);
// How hints name this command: `tf` when started by that name, else the npx form install.sh has always printed.
const invoked = path.basename(process.argv[1] || '') === 'tf' ? 'tf' : 'npx tensorfactory';
process.env.TF_CMD = process.env.TF_CMD || invoked;

if (argv[0] === 'sandbox') {
  require('../lib/sandbox.js').main(argv.slice(1)).then((code) => {
    process.exitCode = code;
  });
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
  process.exit(run.status ?? 1);
}
