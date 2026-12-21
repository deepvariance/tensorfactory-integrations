# Security policy

## Supported versions

We fix security issues in the latest release and on `main`. Older releases do not get fixes.

## Scope

This policy covers everything this repo ships:

- `install.sh`, the macOS and Linux script served at `tensorfactory.ai/install.sh` and attached to installer releases
- `install.ps1` and `windows/*.ps1`, the Windows installer and its helpers. Review these together. Report any
  exposure of the saved key, tool credentials or private backups. Never attach those files to a report.
- the npm package `tensorfactory`, which installs the commands `tensorfactory` and `tf`, including the sandbox commands
- the PyPI package `tensorfactory` and its Python client
- the VS Code setup (`npx @tensorfactory/vscode`) and the TensorFactory VS Code extension
- the guides and config files in this repo

If you are not sure whether an issue belongs here, report it anyway.

## Report a vulnerability

Report it privately through GitHub: open the [Security tab](https://github.com/deepvariance/tensorfactory-integrations/security)
and choose "Report a vulnerability", or go straight to
[the report form](https://github.com/deepvariance/tensorfactory-integrations/security/advisories/new).

Do not open a public issue, pull request or discussion about it.

Please include:

- what is affected (`install.sh`, `install.ps1`, the npm or PyPI package, the VS Code setup, a guide or a config file) and its
  version or commit
- steps to reproduce it, and what an attacker could do with it
- your OS and shell, if it matters

We reply within a few working days, keep you updated while we fix it, and credit you in the advisory if you want.
