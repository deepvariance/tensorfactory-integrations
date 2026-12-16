# Contributing

Thanks for helping. Bug reports and questions go in [GitHub issues](https://github.com/deepvariance/tensorfactory-integrations/issues).

## Add or fix a guide

- A guide lives in `agents/<tool>/`, `sdks/<sdk>/` or `apps/<app>/` as a `README.md`, with any config files beside it.
- Put the setup first and a `## Status` section last: `Verified on <date>` with the tool's version, the models and what
  the run showed, or `Not run yet`.
- Use the three placeholders from the [quickstart](quickstart/README.md) (`BASE_URL`, `API_KEY`, `MODEL`), never a real key.
- Mark a guide **Verified** in [GUIDES.md](GUIDES.md) only after a recorded run. See [what Verified means](GUIDES.md#what-verified-means).

## Check your change

```sh
sh scripts/check.sh                 # every config parses and every guide has a Status section
npm test                            # the setup CLI's tests (npx @tensorfactory/vscode)
(cd extension && npm test)          # the VS Code extension's tests, for changes under extension/
(cd packages/npm && npm test)       # the npm CLI's tests (npx tensorfactory, tf)
(cd packages/python && uv run --no-project --python 3.9 python -m unittest discover -s tests)   # the PyPI package's tests
sh test/install/run.sh              # install.sh's tests
shellcheck -x -s sh install.sh scripts/*.sh test/install/*.sh
```

Changes to `install.sh` need a case in `test/install/`.

## Pull requests

One change per pull request, with a short description of what changed and how you checked it. By contributing you agree
your work is released under the [MIT license](LICENSE).

[SPEC.md](SPEC.md) holds the VS Code extension's design notes, for changes to the extension itself.
