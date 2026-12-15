# The CLI packages

The same setup command from three doors. Each runs `install.sh`, shipped inside the package:

| Door | Package | Folder |
|---|---|---|
| `curl -fsSL .../install.sh \| sh` | none | `install.sh` |
| `npx tensorfactory` | npm `tensorfactory` | `npm/` |
| `uvx tensorfactory` or `pipx run tensorfactory` | PyPI `tensorfactory`, plus a small Python client | `python/` |

`scripts/build-packages.sh` copies `install.sh` in and builds both into `*/dist/`. CI builds them and runs each built
package. The npm package is published by CI (job `publish-cli`), its first publish by hand on the owner's word of
2026-12-14. The Python package is not published: its first publish needs the owner's word.

The npm package installs one program under two names, `tensorfactory` and `tf`. It alone has the `sandbox` commands
(`npm/lib/sandbox.js`, API calls only, see SPEC.md §4.6). Every other command goes to `install.sh` unchanged.
