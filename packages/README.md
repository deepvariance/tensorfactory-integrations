# The CLI packages

The npm and Python packages bundle `install.sh` for macOS and Linux, and `install.ps1` with its `windows/` helpers
for Windows. From a source checkout, run `.\install.ps1` in PowerShell at the repo root.

| Door | Package | Folder |
|---|---|---|
| `curl -fsSL .../install.sh \| sh` | none | `install.sh` |
| `npx tensorfactory` (PowerShell: `npx.cmd tensorfactory`) | npm `tensorfactory` | `npm/` |
| `uvx tensorfactory` or `pipx run tensorfactory` | PyPI `tensorfactory`, plus the Python client for the API | `python/` |

See [Windows setup](../docs/install.md#windows) for prerequisites and examples. Native setup requires a package
built with the PowerShell installer. Version 0.3.0 does not include it.

`scripts/build-packages.sh` stages the installers and builds both into `*/dist/`. CI builds them and runs each built
package. CI publishes each package when its version is not on its registry yet: npm (job `publish-cli`, from
`npm/package.json`) and PyPI (job `publish-pypi`, from `python/pyproject.toml`).

Both packages install one program under two names, `tensorfactory` and `tf`. Both answer `--version` and the `sandbox`
commands themselves, with API calls only (`npm/lib/sandbox.js` and `python/src/tensorfactory/sandbox.py`, the same
commands, output and exit codes, see SPEC.md §4.6). Every other command goes to the platform installer unchanged. The Python
package is also the API client (`python/src/tensorfactory/client.py`, SPEC.md §4.7).
