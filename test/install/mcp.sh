#!/bin/sh
# Installer tests for `mcp`, which connects an assistant to our MCP server. Usage: sh test/install/mcp.sh
# claude is a stand-in that keeps its servers in ~/.claude.json, as the real one does.
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

PATH_BEFORE=$PATH
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
says() { grep -q -- "$1" "$HOME/out"; }
# claude_has: the entry named tensorfactory in Claude Code, or nothing
claude_has() { jq -c '.mcpServers.tensorfactory // empty' "$HOME/.claude.json"; }
no_claude() { [ -z "$(claude_has)" ]; }
seed() {
  new_home
  mkdir -p "$HOME/bin" "$HOME/.cursor" "$HOME/apps"
  TF_APPS=$HOME/apps PATH=$HOME/bin:$PATH_BEFORE; export TF_APPS PATH
  # shellcheck disable=SC2016  # expanded when the stand-ins run
  printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$HOME/claude-calls"' 'f=$HOME/.claude.json' \
    'has() { jq -e .mcpServers.tensorfactory "$f" > /dev/null; }' 'case "$1 $2" in' \
    '"mcp add-json") if has; then echo "already exists"; exit 1; fi; new=$(jq --argjson e "$6" ".mcpServers.tensorfactory = \$e" "$f") ;;' \
    '"mcp remove") has || exit 1; new=$(jq "del(.mcpServers.tensorfactory)" "$f") ;; esac' 'echo "$new" > "$f"' > "$HOME/bin/claude"
  echo '{"mcpServers":{"mine":{"command":"x"}}}' > "$HOME/.claude.json"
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
check "claude: our server" [ "$(claude_has | jq -r '.type + " " + .url')" = 'http https://tensorfactory.ai/mcp' ]
check "claude: its helper gives the key" [ "$(sh -c "$(claude_has | jq -r .headersHelper)" | jq -r .Authorization)" = "Bearer $KEY" ]
check "claude: the user's server kept" jq_is "$HOME/.claude.json" .mcpServers.mine.command x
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
check "the key is in none of them" sh -c "! grep -q '$KEY' '$HOME/.claude.json' '$HOME/claude-calls' '$X' '$C' '$V'"
check "key never printed" no_key_in_output
check "says which need the shell line, and which doesn't" says '^Codex CLI, Cursor, VS Code: the key comes from TENSORFACTORY_API_KEY'
check "gives the undo command" says 'mcp --uninstall claude$'
tf status
check "status names them" says "Claude Code's MCP servers: connected on 20"
check "status: Claude Code itself is not set up" says 'Claude Code .*found (claude command), not set up'
before=$(snapshot "$C" "$V" "$HOME/.claude.json" "$X")
tf mcp claude codex cursor vscode
check "second run changes nothing" [ "$before" = "$(snapshot "$C" "$V" "$HOME/.claude.json" "$X")" ]
tf opencode; tf uninstall opencode
check "the key stays while an assistant needs it" [ -s "$CONF/tensorfactory/api_key" ]
tf mcp --uninstall cursor
check "undo one: byte-identical" same "$C" "$HOME/cursor-before"
check "undo one: the others stay" [ -n "$(claude_has)" ]
tf mcp --uninstall
check "undo all: claude's entry gone" no_claude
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
# a server of that name in every form TOML has, and all servers on one line: a second definition would stop Codex from starting
for form in '[mcp_servers.tensorfactory]\nurl = "u"' '[ mcp_servers . "tensorfactory" ]\nurl = "u"' "[mcp_servers.'tensorfactory'.env]\na = \"b\"" \
  '[mcp_servers] # all\ntensorfactory = { url = "u" }' '[mcp_servers]\n"tensorfactory".url = "u"' \
  'mcp_servers.tensorfactory.url = "u"' 'mcp_servers = { docs = { url = "u" } }'; do
  seed
  # shellcheck disable=SC2059  # the forms hold line breaks
  printf "$form\n" > "$X"; cp "$X" "$HOME/codex-before"
  check "codex has $form: fails" fails mcp codex
  check "codex has $form: untouched" same "$X" "$HOME/codex-before"
done
# other servers, and that name elsewhere, are no reason to refuse
seed
printf 'mcp_servers.a.url = "u"\n\n[mcp_servers]\nb = { url = "u" } # tensorfactory = 1\n\n[tools]\ntensorfactory = true\n' > "$X"
tf mcp codex
check "codex has other servers: connected" grep -q '^\[mcp_servers.tensorfactory\]$' "$X"

# Codex wrote a folder the user trusts into our block
seed
tf mcp codex; codex_writes "$X"; tf mcp codex; tf mcp --uninstall codex
printf 'approval_policy = "on-request"   # mine\n\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' > "$HOME/want"
check "codex, used since: only our entry goes" same "$X" "$HOME/want"

# the user's own server of that name in Claude Code: refused, theirs stays, and nothing later takes it out
seed
echo '{"mcpServers":{"tensorfactory":{"url":"https://example.com/mine"}}}' > "$HOME/.claude.json"; cp "$HOME/.claude.json" "$HOME/claude-before"
check "claude: a server of that name already there: fails" fails mcp claude
check "claude: a server of that name already there: says so" says "already exists"
check "claude: a server of that name already there: untouched" same "$HOME/.claude.json" "$HOME/claude-before"
check "claude: a server of that name already there: nothing of ours left" nothing_left
tf mcp --uninstall claude; tf remove --yes
check "claude: uninstall and remove leave theirs" same "$HOME/.claude.json" "$HOME/claude-before"
# the user put their own in the place of ours later, also with our address and their own way to sign in: a second run and
# undo leave it too
U='"type":"http","url":"https://tensorfactory.ai/mcp"'
for theirs in '{"url":"https://example.com/mine"}' "{$U,\"headers\":{\"Authorization\":\"Bearer mine\"}}" \
  "{$U,\"headersHelper\":\"my-helper\"}" "{$U}"; do
  for again in second-run undo; do
    seed
    tf mcp claude; echo "{\"mcpServers\":{\"tensorfactory\":$theirs}}" > "$HOME/.claude.json"
    if [ "$again" = undo ]; then
      tf mcp --uninstall claude
      check "claude, theirs since, undo: says so" says "isn't ours any more, so it stays"
      check "claude, theirs since, undo: nothing of ours left" nothing_left
    else
      check "claude, theirs since, second run: fails" fails mcp claude
      check "claude, theirs since, second run: no record, the saved key stays" \
        [ "$(ls "$CONF/tensorfactory")" = api_key ]
    fi
    check "claude, theirs since, $again: stays: $theirs" [ "$(claude_has)" = "$theirs" ]
  done
done

# remove takes them out too
seed
tf mcp claude cursor
tf remove --yes
check "remove: cursor's file is back" same "$C" "$HOME/cursor-before"
check "remove: claude's entry gone" no_claude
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
check "menu: found assistants are ticked" [ "$(claude_has | jq -r .type)$(grep -c '^\[mcp_servers' "$X")" = http1 ]
check "menu: one that isn't here is not" absent "$V"

done_tests
