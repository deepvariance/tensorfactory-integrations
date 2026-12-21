'use strict';
const fs = require('node:fs');
const path = require('node:path');

// npm runs prepack with cmd.exe on Windows. Keep both installers byte-for-byte intact.
const source = path.resolve(__dirname, '..', '..');
for (const file of ['install.sh', 'install.ps1', 'LICENSE']) {
  fs.copyFileSync(path.join(source, file), path.join(__dirname, file));
}
const helpers = path.join(source, 'windows');
const destination = path.join(__dirname, 'windows');
fs.rmSync(destination, { recursive: true, force: true });
fs.mkdirSync(destination);
for (const file of ['state.ps1', 'json.ps1', 'tools.ps1', 'service.ps1']) fs.accessSync(path.join(helpers, file));
for (const file of fs.readdirSync(helpers)) {
  if (file.endsWith('.ps1')) fs.copyFileSync(path.join(helpers, file), path.join(destination, file));
}
