# Changelog

All notable changes to the npm package `tensorfactory` (commands `tensorfactory` and `tf`).

## 0.2.1 (unreleased)

- The README and the package page link to docs pages that exist.
- After a global install, hints name `tf` instead of the full install command.
- On Windows, `tf login` explains how to sign in.
- Wrong usage exits with code 2.
- `install.sh` saves the key record correctly.
- The hosted installer gives up on network calls that hang.
- Needs Node 18.3 or later, the first version with `util.parseArgs`.

## 0.2.0 (2026-12-15)

First public release.

- `npx tensorfactory` runs `install.sh`, which sets up TensorFactory models in your coding tools.
- `tf sandbox` starts and drives sandboxes: `create`, `list`, `get`, `exec`, `run`, `stop`, `resume` and `rm`.
- `tf --version` prints the version without a request.
