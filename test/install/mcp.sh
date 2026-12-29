#!/bin/sh
# Installer tests for `mcp`, which connects an assistant to our MCP server. Usage: sh test/install/mcp.sh
# claude is a stand-in that keeps the entry in a file of the test's home, as the real one does in its own.
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

PATH_BEFORE=$PATH
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
says() { grep -q -- "$1" "$HOME/out"; }
seed() {
  new_home
  mkdir -p "$HOME/bin" "$HOME/.cursor" "$HOME/apps"
  TF_APPS=$HOME/apps PATH=$HOME/bin:$PATH_BEFORE; export TF_APPS PATH
  # shellcheck disable=SC2016  # expanded when the stand-ins run
  printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$HOME/claude-calls"' 'f=$HOME/claude-entry' \
    'case "$1 $2" in' '"mcp add-json") [ ! -e "$f" ] || { echo "already exists"; exit 1; }; printf "%s" "$6" > "$f" ;;' \
    '"mcp remove") [ -e "$f" ] || exit 1; rm "$f" ;; esac' > "$HOME/bin/claude"
  chmod +x "$HOME/bin/claude"
  unset CODEX_HOME 2>/dev/null || true
  X=$HOME/.codex/config.toml; mkdir -p "$HOME/.codex"
  printf 'approval_policy = "on-request"   # mine\n' > "$X"; cp "$X" "$HOME/codex-before"
  C=$HOME/.cursor/mcp.json
  printf '{\n  "mcpServers": { "mine": { "command": "x" } }\n}\n' > "$C"; cp "$C" "$HOME/cursor-before"
  if [ "$(uname)" = Darwin ]; then V="$HOME/Library/Application Support/Code/User/mcp.json"; else V=$CONF/Code/User/mcp.json; fi
}

seed
tf mcp claude-code codex cursor vscode
check "claude: for every folder, not only this one" grep -q '^mcp add-json -s user tensorfactory ' "$HOME/claude-calls"
check "claude: our server" jq_is "$HOME/claude-entry" '[.type, .url] | join(" ")' 'http https://tensorfactory.ai/mcp'
check "claude: its helper gives the key" [ "$(sh -c "$(jq -r .headersHelper "$HOME/claude-entry")" | jq -r .Authorization)" = "Bearer $KEY" ]
check "codex: our server, key by name" [ "$(grep -A2 '^\[mcp_servers.tensorfactory\]$' "$X" | tail -2 | tr '\n' ' ')" = \
  'url = "https://tensorfactory.ai/mcp" bearer_token_env_var = "TENSORFACTORY_API_KEY" ' ]
check "codex: the file parses" toml_ok "$X"
# shellcheck disable=SC2016  # the assistant fills it in
check "cursor: our server, key by name" jq_is "$C" '.mcpServers.TensorFactory | .url + " " + .headers.Authorization' \
  'https://tensorfactory.ai/mcp Bearer ${env:TENSORFACTORY_API_KEY}'
check "cursor: the user's server kept" jq_is "$C" .mcpServers.mine.command x
# shellcheck disable=SC2016
check "vscode: our server, key by name" jq_is "$V" '.servers.tensorfactory | .type + " " + .url + " " + .headers.Authorization' \
  'http https://tensorfactory.ai/mcp Bearer ${env:TENSORFACTORY_API_KEY}'
check "the key is in none of them" sh -c "! grep -q '$KEY' '$HOME/claude-entry' '$HOME/claude-calls' '$X' '$C' '$V'"
check "key never printed" no_key_in_output
check "says which need the shell line, and which doesn't" says '^Codex CLI, Cursor, VS Code: the key comes from TENSORFACTORY_API_KEY'
check "gives the undo command" says 'mcp --uninstall claude$'
tf status
check "status names them" says "Claude Code's MCP servers: connected on 20"
check "status: Claude Code itself is not set up" says 'Claude Code .*found (claude command), not set up'
before=$(snapshot "$C" "$V" "$HOME/claude-entry" "$X")
tf mcp claude codex cursor vscode
check "second run changes nothing" [ "$before" = "$(snapshot "$C" "$V" "$HOME/claude-entry" "$X")" ]
tf opencode; tf uninstall opencode
check "the key stays while an assistant needs it" [ -s "$CONF/tensorfactory/api_key" ]
tf mcp --uninstall cursor
check "undo one: byte-identical" same "$C" "$HOME/cursor-before"
check "undo one: the others stay" [ -e "$HOME/claude-entry" ]
tf mcp --uninstall
check "undo all: claude's entry gone" absent "$HOME/claude-entry"
check "undo all: codex's file is back" same "$X" "$HOME/codex-before"
check "undo all: the file we made is gone, its folder too" absent "$(dirname "$V")"
check "undo all: nothing of ours left" nothing_left

# a server added after ours stays, only our entry goes
seed
tf mcp cursor
jq '.mcpServers.later = {"command": "y"}' "$C" > "$HOME/x" && cat "$HOME/x" > "$C"
tf mcp --uninstall cursor
check "edited since: only our entry goes" jq_is "$C" '.mcpServers | keys | join(" ")' 'later mine'

# codex as a model provider and as an assistant share one file: each comes out on its own, in either order
for first in codex mcp; do
  seed
  if [ "$first" = codex ]; then tf setup codex; tf mcp codex; tf uninstall codex
  else tf mcp codex; tf setup codex; tf mcp --uninstall codex; fi
  check "$first out first: the other one stays" [ "$(grep -cE '^\[(mcp_servers|model_providers)\.tensorfactory\]$' "$X")" = 1 ]
  if [ "$first" = codex ]; then tf mcp --uninstall codex; else tf uninstall codex; fi
  check "$first out first: then the file is back" same "$X" "$HOME/codex-before"
done
seed
printf '[mcp_servers.tensorfactory]\nurl = "https://example.com"\n' >> "$X"; cp "$X" "$HOME/codex-before"
check "codex: a server of that name already there: fails" fails mcp codex
check "codex: a server of that name already there: untouched" same "$X" "$HOME/codex-before"

# Codex wrote a folder the user trusts into our block
seed
tf mcp codex; codex_writes "$X"; tf mcp codex; tf mcp --uninstall codex
printf 'approval_policy = "on-request"   # mine\n\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' > "$HOME/want"
check "codex, used since: only our entry goes" same "$X" "$HOME/want"

# remove takes them out too
seed
tf mcp claude cursor
tf remove --yes
check "remove: cursor's file is back" same "$C" "$HOME/cursor-before"
check "remove: claude's entry gone" absent "$HOME/claude-entry"
check "remove: nothing of ours left" nothing_left

# only_ours: no program of this computer but jq and the system's, so a real codex or code is not found
only_ours() { ln -s "$(command -v jq)" "$HOME/bin/jq"; PATH=$HOME/bin:/usr/bin:/bin; }

# failures leave nothing behind
seed; only_ours
rm "$HOME/bin/claude"
check "claude isn't here: fails" fails mcp claude
check "claude isn't here: says so" says "Claude Code isn't on this computer"
check "claude isn't here: nothing of ours left" nothing_left
printf '#!/bin/sh\necho "no luck"; exit 1\n' > "$HOME/bin/claude"; chmod +x "$HOME/bin/claude"
check "claude's command fails: fails and says why" sh -c "! sh '$SCRIPT' mcp claude > '$HOME/out' 2>&1 && grep -q 'claude mcp add-json failed: no luck' '$HOME/out'"
check "claude's command fails: nothing of ours left" nothing_left
printf '{ // mine\n}\n' > "$C"
check "a file with comments is left alone" fails mcp cursor
check "a file with comments: says so" says "so I won't touch it"
check "an unknown assistant is a usage error" sh -c "sh '$SCRIPT' mcp emacs > /dev/null 2>&1; [ \$? -eq 2 ]"
check "no name and no terminal: says what to type" sh -c "! TF_TTY_IN=/nonexistent sh '$SCRIPT' mcp > '$HOME/out' 2>&1 && grep -q 'mcp claude, codex, cursor or vscode' '$HOME/out'"

# the question: the found ones are ticked, Enter takes them
seed; only_ours
: > "$HOME/tty-out"; printf '\n' > "$HOME/tty-in"
TF_TTY_IN=$HOME/tty-in TF_TTY_OUT=$HOME/tty-out TF_PLAIN=1 tf mcp
check "menu: found assistants are ticked" sh -c "[ -e '$HOME/claude-entry' ] && grep -q mcp_servers '$X'"
check "menu: one that isn't here is not" absent "$V"

done_tests
