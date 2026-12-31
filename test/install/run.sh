#!/bin/sh
# Runs every installer test. Usage: sh test/install/run.sh
cd "$(dirname "$0")" || exit 1
rc=0
for t in opencode cline kilo zed goose aider pi interpreter codex qwen crush omp hermes openclaw droid claude mcp cli; do sh "./$t.sh" || rc=1; done
exit $rc
