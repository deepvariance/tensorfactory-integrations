# The CLI packages

The same setup command from three doors. Each runs `install.sh`, shipped inside the package:

| Door | Package | Folder |
|---|---|---|
| `curl -fsSL .../install.sh \| sh` | none | `install.sh` |
| `npx tensorfactory` | npm `tensorfactory` | `npm/` |
| `uvx tensorfactory` or `pipx run tensorfactory` | PyPI `tensorfactory`, plus the Python client for the API | `python/` |

`scripts/build-packages.sh` copies `install.sh` in and builds both into `*/dist/`. CI builds them and runs each built
package. CI publishes each package when its version is not on its registry yet: npm (job `publish-cli`, from
`npm/package.json`) and PyPI (job `publish-pypi`, from `python/pyproject.toml`).

Both packages install one program under two names, `tensorfactory` and `tf`. Both answer `--version` and the `sandbox`
commands themselves, with API calls only (`npm/lib/sandbox.js` and `python/src/tensorfactory/sandbox.py`, the same
commands, output and exit codes, see SPEC.md §4.6). Every other command goes to `install.sh` unchanged. The Python
package is also the API client (`python/src/tensorfactory/client.py`, SPEC.md §4.7).
