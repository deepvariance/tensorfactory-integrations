# Changelog

All notable changes to the npm package `tensorfactory` (commands `tensorfactory` and `tf`).

## 0.2.5 (2026-12-18)

- `tf sandbox create --tools` waits for the tools to install: 2 minutes, plus 10 minutes for each tool. It used to give up after 2 minutes while the API was still installing them.
- When a create gets no answer in that time, the message says the sandbox may still be starting and to check it with `tf sandbox list`.

## 0.2.4 (2026-12-16)

- The wordmark is one line tall with its smoke between the f and the t. It draws from 61 columns.

## 0.2.3 (2026-12-16)

- `tf --help` and a first guided setup draw the TensorFactory wordmark. It shows on a terminal at least 64 columns wide in a UTF-8 locale, and never in output sent to a file or a pipe.
- Shorter messages in the guided setup, `doctor` and `uninstall`. The setup's last line reads `Status: tf status    Check: tf doctor    Undo: tf uninstall`.

## 0.2.2 (2026-12-16)

- The README no longer labels the package beta.

## 0.2.1 (2026-12-15)

First release on npm.

- The README and the package page link to docs pages that exist, and the CI badge shows again.
- Hints name the command you ran: `tf`, `tensorfactory` or `npx tensorfactory`.
- On Windows, `tf sandbox` says to set `TENSORFACTORY_API_KEY` and where to get a key, since sign-in needs a POSIX shell.
- Setup commands exit 2 instead of 1 on a usage mistake: an unknown option, tool or command, `--model` with no id, two commands at once, or no arguments with no terminal. Scripts that checked for exit 1 need updating. `--help` lists the exit codes.
- Setting `TENSORFACTORY_API_KEY` to your saved key, as setup advises for some tools, no longer loses the sign-in record. `uninstall` still turns the key off.
- `uninstall` says when a deleted key still works on TensorFactory and links the API keys page, including when the key file was swapped by hand after a browser sign-in.
- `tf sandbox --json` prints an error once, as JSON on stdout.
- A success reply that is not JSON reads as "unexpected reply (not JSON)".
- The npm package tests run on Windows in CI.
- Needs Node 18.3 or later, the first version with `util.parseArgs`.

## 0.2.0 (2026-12-15)

Prepared but never published to npm. Its changes ship in 0.2.1.

- `npx tensorfactory` runs `install.sh`, which sets up TensorFactory models in your coding tools.
- `tf sandbox` starts and drives sandboxes: `create`, `list`, `get`, `exec`, `run`, `stop`, `resume` and `rm`.
- `tf --version` prints the version without a request.
