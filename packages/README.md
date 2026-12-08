# The CLI packages

The same setup command from three doors. Each runs `install.sh`, shipped inside the package:

| Door | Package | Folder |
|---|---|---|
| `curl -fsSL .../install.sh \| sh` | none | `install.sh` |
| `npx tensorfactory` | npm `tensorfactory` | `npm/` |
| `uvx tensorfactory` or `pipx run tensorfactory` | PyPI `tensorfactory`, plus a small Python client | `python/` |

`scripts/build-packages.sh` copies `install.sh` in and builds both into `*/dist/`. CI builds them and runs each built
package. Neither is published yet: the first publish of each needs the owner's word.
