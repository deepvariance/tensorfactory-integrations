## What changed

<!-- One change per pull request. Say what changed and why. -->

## How you checked it

<!-- Tick what you ran. See CONTRIBUTING.md. -->

- [ ] `sh scripts/check.sh`
- [ ] `npm test`
- [ ] `(cd extension && npm test)`, for changes under `extension/`
- [ ] `(cd packages/npm && npm test)`, for changes under `packages/npm/`
- [ ] `sh test/install/run.sh`, for changes to `install.sh` (with a new case in `test/install/`)
- [ ] `shellcheck -x -s sh install.sh scripts/*.sh test/install/*.sh`, for shell changes
