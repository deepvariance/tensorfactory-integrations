import assert from 'node:assert/strict';
import { chmod, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { uninstallExtension } from '../src/editor.js';

const OLD = 'deepvariance.deepvariance-vscode';

/** A stand-in for the `code` CLI: lists the given extensions and logs every call. */
async function fakeEditor(installed, { failUninstall = false } = {}) {
  const dir = await mkdtemp(join(tmpdir(), 'tf-editor-'));
  const bin = join(dir, 'code');
  const log = join(dir, 'calls');
  await writeFile(
    bin,
    `#!/bin/sh
echo "$*" >> "${log}"
case "$1" in
  --list-extensions) printf '%s\\n' ${installed.map((id) => `'${id}'`).join(' ')} ;;
  --uninstall-extension) ${failUninstall ? 'exit 1' : 'exit 0'} ;;
esac
`,
  );
  await chmod(bin, 0o755);
  return { bin, calls: async () => (await readFile(log, 'utf8')).trim().split('\n') };
}

const skip = process.platform === 'win32' ? 'POSIX shell stand-in' : false;

test('uninstallExtension removes the old extension when it is installed', { skip }, async () => {
  const editor = await fakeEditor(['ms-python.python', 'DeepVariance.deepvariance-vscode']);
  assert.equal(uninstallExtension(editor.bin, OLD), 'removed');
  assert.deepEqual(await editor.calls(), ['--list-extensions', `--uninstall-extension ${OLD}`]);
});

test('uninstallExtension does nothing when the old extension is absent', { skip }, async () => {
  const editor = await fakeEditor(['ms-python.python']);
  assert.equal(uninstallExtension(editor.bin, OLD), 'absent');
  assert.deepEqual(await editor.calls(), ['--list-extensions']);
});

test('uninstallExtension reports failed, without throwing, when the editor refuses', { skip }, async () => {
  const editor = await fakeEditor([OLD], { failUninstall: true });
  assert.equal(uninstallExtension(editor.bin, OLD), 'failed');
});

test('uninstallExtension reports failed when the editor cannot list its extensions', () => {
  assert.equal(uninstallExtension('/nonexistent/code', OLD), 'failed');
});
