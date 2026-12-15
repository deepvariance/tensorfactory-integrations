/**
 * How hints name this command, so a hint can be pasted back as it is: `tf` when started by that name,
 * `npx tensorfactory` when npx (npm exec) started it, else `tensorfactory`. A TF_CMD already set wins.
 */
'use strict';
const path = require('node:path');

/** `env` is process.env, `script` is process.argv[1]: the bin's path as it was started (a symlink keeps its name). */
function commandName(env, script) {
  if (env.TF_CMD) return env.TF_CMD;
  const file = script || '';
  // On Windows a .cmd shim starts bin/tensorfactory.js for both names, so `tf` is known only from a symlink (POSIX).
  if (path.basename(file) === 'tf') return 'tf';
  // npm 7+ sets npm_command=exec for npx and npm exec. The npx cache folder (_npx) covers an npm that does not.
  if (env.npm_command === 'exec' || /[\\/]_npx[\\/]/.test(file)) return 'npx tensorfactory';
  return 'tensorfactory';
}

module.exports = { commandName };
