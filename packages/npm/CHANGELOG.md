# Changelog

All notable changes to the npm package `tensorfactory` (commands `tensorfactory` and `tf`).

## 0.2.1 (unreleased)

- The README and the package page link to docs pages that exist, and the CI badge shows again.
- Hints name the command you ran: `tf`, `tensorfactory` or `npx tensorfactory`.
- On Windows, `tf sandbox` says to set `TENSORFACTORY_API_KEY` and where to get a key, since sign-in needs a POSIX shell.
- Usage errors (an unknown option, tool or command) exit 2 instead of 1. `--help` lists the exit codes.
- Setting `TENSORFACTORY_API_KEY` to your saved key, as setup advises for some tools, no longer loses the sign-in record. `uninstall` still turns the key off.
- `uninstall` says when a deleted key still works on TensorFactory and links the API keys page.
- `tf sandbox --json` prints an error once, as JSON on stdout.
- A success reply that is not JSON reads as "unexpected reply (not JSON)".
- The npm package tests run on Windows in CI.
- Needs Node 18.3 or later, the first version with `util.parseArgs`.

## 0.2.0 (2026-12-15)

First public release.

- `npx tensorfactory` runs `install.sh`, which sets up TensorFactory models in your coding tools.
- `tf sandbox` starts and drives sandboxes: `create`, `list`, `get`, `exec`, `run`, `stop`, `resume` and `rm`.
- `tf --version` prints the version without a request.
