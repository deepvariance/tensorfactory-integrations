#!/bin/sh
# Installer menu, guided setup, sign-in, status, repair, removal, service checks, speed tests and feedback.
# Menus are driven by a file of key presses (TF_TTY_IN); the API is file:// fixtures. Usage: sh test/install/cli.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

API=$FIX/api
# cli_home: new_home plus a PATH with no coding tools on it, no terminal, and the chat fixture
cli_home() {
  new_home
  mkdir -p "$HOME/bin" "$HOME/api/v1/chat" "$HOME/api/v1/cli"
  cp "$API/models-final.json" "$HOME/api/v1/models"
  cp "$API/chat-ok.json" "$HOME/api/v1/chat/completions"
  PATH=$HOME/bin:/usr/bin:/bin TF_APPS=$HOME/Applications
  TF_TTY_IN=$HOME/no-terminal TF_TTY_OUT=$HOME/tty-out TF_LOGIN_INTERVAL=0 TF_BROWSER=$HOME/bin/browser
  # shellcheck disable=SC2016  # the fake browser's script, expanded when it runs
  printf '#!/bin/sh\nprintf "%%s\\n" "$1" >> "$HOME/opened"\n' > "$HOME/bin/browser"; chmod +x "$HOME/bin/browser"
  export PATH TF_APPS TF_TTY_IN TF_TTY_OUT TF_LOGIN_INTERVAL TF_BROWSER
  unset TF_PLAIN 2>/dev/null || true
}
fake_tool() { printf '#!/bin/sh\nexit 0\n' > "$HOME/bin/$1"; chmod +x "$HOME/bin/$1"; }
# shellcheck disable=SC2059  # the key presses are a printf format on purpose
keys() { printf "$1" > "$HOME/keys"; TF_TTY_IN=$HOME/keys; export TF_TTY_IN; }  # $1: key presses, printf style
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
# tf_pty: run the guided setup on a real terminal (a pty), typing the key presses from keys(); screen in $HOME/tty-out
PY=$(command -v python3)
# shellcheck disable=SC2016  # expanded by the inner sh
tf_pty() {
  "$PY" "$ROOT/test/install/pty_run.py" "$HOME/keys" "$HOME/tty-out" -- \
    env TF_TTY_IN=/dev/tty TF_TTY_OUT=/dev/tty sh -c 'sh "$0" setup > "$HOME/out" 2>&1' "$SCRIPT" \
    || { cat "$HOME/out"; return 1; }
}
not_ok() { ! "$@"; }
fails_sh() { ! sh -c "$1" sh "$2" > "$HOME/out" 2>&1; }   # <script> <its $1>
says() { grep -q "$1" "$HOME/out"; }
not_in() { ! grep -q "$@"; }
OC=opencode/opencode.json

# several tools in one run, then uninstall of everything
cli_home
tf opencode crush
check "two tools: opencode set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "two tools: crush set up" grep -q 'provider add tensorfactory' "$CONF/crush/crushrc"
tf status
check "status: opencode set up with its model" says 'OpenCode.*set up with qwen/qwen4-35b-a3b'
check "status: zed not found" says 'Zed.*not found'
check "uninstall all: refused without a terminal or --yes" fails uninstall
check "uninstall all: nothing removed yet" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
tf uninstall --yes
check "uninstall all: opencode file gone" absent "$CONF/$OC"
check "uninstall all: crush file gone" absent "$CONF/crush/crushrc"
check "uninstall all: nothing of ours left" nothing_left

# one failing tool doesn't stop the others, and keeps nothing of its own
cli_home
mkdir -p "$CONF/zed"; printf '{\n  "language_models": {}\n}\n' > "$CONF/zed/settings.json"; cp "$CONF/zed/settings.json" "$HOME/zed-before"
check "a failing tool fails the run" fails zed opencode
check "the failing tool's file is untouched" same "$CONF/zed/settings.json" "$HOME/zed-before"
check "the next tool is still set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "the key stays for the tool that worked" [ -s "$CONF/tensorfactory/api_key" ]

# --yes sets up what it finds, and nothing else
cli_home; fake_tool codex
tf --yes
check "--yes: found tool set up" grep -q 'model_providers.tensorfactory' "$HOME/.codex/config.toml"
check "--yes: a tool that isn't here is left alone" absent "$CONF/$OC"
check "--yes: says what it found" says 'Found: codex'
cli_home
check "--yes with no tool found fails" fails --yes
check "--yes with no tool found: nothing of ours left" nothing_left

# the guided setup: the found tool is ticked, y confirms; a tool with a model list of its own gets no model question
cli_home; fake_tool opencode; keys '\ny'
tf setup
check "wizard: no model question for OpenCode" not_in 'which model?' "$HOME/tty-out"
check "wizard: found tool set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "wizard: shows the tool" says 'OpenCode'
check "wizard: test call answered" says '1-token test call to qwen/qwen4-35b-a3b answered'
check "wizard: key never printed" no_key_in_output

# a tool that holds one model asks which, and a tool beside it still gets the whole list, starting with that one
cli_home; fake_tool codex; keys 'jjjjjjjjjj \n\033[B\ny'
tf setup
check "wizard: asks for Codex's model" grep -q 'Codex CLI: which model?' "$HOME/tty-out"
check "wizard: the list showed the suggested model's context" grep -q 'qwen/qwen4-35b-a3b.*suggested, .*40K context' "$HOME/tty-out"
check "wizard: the picker flags a model without tool calls" grep -q 'deepseek-v4.1-flash.*no tool calls' "$HOME/tty-out"
check "wizard: Codex set up with the other model" grep -q '^model = "deepseek/deepseek-v4.1-flash"' "$HOME/.codex/config.toml"
check "wizard: Crush starts with it" grep -q 'model large tensorfactory/deepseek/deepseek-v4.1-flash' "$CONF/crush/crushrc"
check "wizard: Crush has the other model too" grep -q 'model add tensorfactory/qwen/qwen4-35b-a3b' "$CONF/crush/crushrc"

# found tools come first: with only Crush here, Enter sets up Crush; the rest just say "not installed"
cli_home; fake_tool crush; keys '\ny'
tf setup
check "order: found tool first and ticked" grep -q 'provider add tensorfactory' "$CONF/crush/crushrc"
check "order: Crush is the first row" [ "$(grep -m1 '\[' "$HOME/tty-out" | grep -c Crush)" = 1 ]
check "order: the rest say not installed" grep -q 'OpenCode *not installed' "$HOME/tty-out"

# a ticked tool that isn't installed: its own installer runs only on y (a fake curl serves a fake installer)
fake_installer() {  # $1 the tool, $2 part of its installer's URL: a fake curl serves a fake installer for that URL
  cat > "$HOME/bin/curl" <<EOF
#!/bin/sh
case "\$*" in
  *$2*)
    : > "\$HOME/installer-ran"; out=''; prev=''
    for a; do [ "\$prev" = -o ] && out=\$a; prev=\$a; done
    script='printf "#!/bin/sh\\nexit 0\\n" > "\$HOME/bin/$1"; chmod +x "\$HOME/bin/$1"
if [ -n "\${TENSORFACTORY_API_KEY:-}" ]; then : > "\$HOME/installer-saw-key"; fi'
    if [ -n "\$out" ]; then printf '%s\n' "\$script" > "\$out"; else printf '%s\n' "\$script"; fi
    exit 0 ;;
esac
exec /usr/bin/curl "\$@"
EOF
  chmod +x "$HOME/bin/curl"
}
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \nyy'
tf_pty
check "install: shows the tool's own command" says 'curl -fsSL https://opencode.ai/v2/install | bash'
check "install: the installer ran on y" [ -e "$HOME/installer-ran" ]
check "install: the tool is there now" [ -x "$HOME/bin/opencode" ]
check "install: says so" says 'Installed OpenCode'
check "install: settings set up too" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "install: the installer never sees the API key" absent "$HOME/installer-saw-key"
# the same answers from a file (not a terminal) can't approve an install
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \nyy'
tf setup
check "install: a file can't say yes" absent "$HOME/installer-ran"
check "install: says it needs a terminal" grep -q 'needs a terminal' "$HOME/tty-out"
check "install: file answers still set up the settings" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \ny\n'
tf_pty
check "install: Enter means no" absent "$HOME/installer-ran"
check "install: skipped, settings still set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
cli_home; fake_installer opencode opencode.ai/v2/install
tf opencode
check "named tool: never installs" absent "$HOME/installer-ran"
check "named tool: hints at its installer" says "OpenCode isn't installed on this computer. Its own installer: curl"
cli_home; fake_tool codex; fake_installer opencode opencode.ai/v2/install
tf --yes
check "--yes: never installs" absent "$HOME/installer-ran"
cli_home; fake_tool opencode; keys '\n'
tf setup
check "setup: end of input at confirmation means no" nothing_left
cli_home; fake_installer opencode opencode.ai/v2/install; keys '1\ny\n\n'; TF_PLAIN=1; export TF_PLAIN
tf_pty
check "install: numbered mode, Enter means no" absent "$HOME/installer-ran"
cli_home; fake_installer opencode opencode.ai/v2/install; keys '1\ny\ny\n'; TF_PLAIN=1; export TF_PLAIN
tf_pty
check "install: numbered mode, y installs" [ -e "$HOME/installer-ran" ]
unset TF_PLAIN
cli_home; printf '#!/bin/sh\ncase "$*" in *opencode.ai/v2/install*) exit 22 ;; esac\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
keys ' \nyy'
tf_pty
check "install: a failed download is not called installed" not_in 'Installed OpenCode' "$HOME/out"
check "install: says the installer stopped" says "installer stopped"
# a base URL on another host is allowed, with a note that the key goes there
cli_home; TENSORFACTORY_BASE_URL=https://example.test/v1 sh "$SCRIPT" status > "$HOME/out" 2>&1 || :
check "other host: says the key is sent there" says 'your API key is sent there'
cli_home; tf status
check "own host: no note" not_in 'is sent there' "$HOME/out"
# over http only to this computer, and nothing is asked before that is checked
for url in http://example.test/v1 http://localhost.example.test/v1 http://localhost:x@example.test/v1 https://tensorfactory.ai@example.test/v1; do
  cli_home
  TENSORFACTORY_BASE_URL=$url
  check "base URL $url: refused" fails status
  check "base URL $url: says why" grep -qE 'Use HTTPS for|plain address without' "$HOME/out"
done
for url in http://localhost:9/v1 http://127.0.0.1:9/v1 'http://[::1]:9/v1'; do
  cli_home
  TENSORFACTORY_BASE_URL=$url
  tf status
  check "base URL $url: taken, with the note" says 'your API key is sent there'
done
# one run at a time: a second one waits for the first, and nobody but the run that made the lock takes it away
no_lock() { for f in "$LOCK" "$LOCK".*; do if [ -e "$f" ] || [ -L "$f" ]; then return 1; fi; done; }
# setups <name>: two at the same moment. When a case fails it shows what both said. Each has the lock for half a second at
# least, so the second comes while the first has it, also on a slow computer.
setups() {
  # shellcheck disable=SC2016  # for the script it writes
  printf '#!/bin/sh\nsleep 0.5\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
  sh "$SCRIPT" setup aider > "$HOME/one" 2>&1 & one=$!
  sh "$SCRIPT" setup aider > "$HOME/two" 2>&1 & two=$!
  good=0; if wait "$one"; then good=1; fi; if wait "$two"; then good=$((good + 1)); fi
  { echo '-- one:'; cat "$HOME/one"; echo '-- two:'; cat "$HOME/two"; } > "$HOME/out"
  check "$1: one waited for the other" grep -q 'Waiting for it' "$HOME/one" "$HOME/two"
}
for round in 1 2 3 4 5 6; do
  cli_home; LOCK=$CONF/tensorfactory.lock
  # the mkdir of Ubuntu 26.04 says yes to both of two that start at once: this one does every time
  # shellcheck disable=SC2016  # for the script it writes
  [ "$round" -lt 4 ] || { printf '#!/bin/sh\n/bin/mkdir "$@" 2>/dev/null || { for d; do :; done; [ -d "$d" ]; }\n' > "$HOME/bin/mkdir"; chmod +x "$HOME/bin/mkdir"; }
  printf 'auto-commits: false\n' > "$HOME/.aider.conf.yml"; cp "$HOME/.aider.conf.yml" "$HOME/before"
  setups "two setups at once, round $round"
  check "two setups at once, round $round: both end well" [ "$good" = 2 ]
  check "two setups at once, round $round: no lock left" no_lock
  check "two setups at once, round $round: undo runs" tf uninstall aider
  check "two setups at once, round $round: undo brings the file back" same "$HOME/.aider.conf.yml" "$HOME/before"
done
# a setup that is stopped takes its lock away: Ctrl-C, kill, and a closed terminal window. The curl it waits for sends it
cli_home; LOCK=$CONF/tensorfactory.lock
printf 'auto-commits: false\n' > "$HOME/.aider.conf.yml"; cp "$HOME/.aider.conf.yml" "$HOME/before"
# shellcheck disable=SC2016  # for the scripts it writes
printf '#!/bin/sh\n[ ! -e "$HOME/tensorfactory-pid" ] || { ls "$HOME/.config/tensorfactory.lock" > "$HOME/had"; kill -"$SIGNAL" "$(cat "$HOME/tensorfactory-pid")"; }\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
export SIGNAL
for SIGNAL in HUP INT TERM; do
  rm -f "$HOME/had"
  # shellcheck disable=SC2016  # the inner sh's own number
  check "stopped by $SIGNAL: ends" fails_sh 'echo "$$" > "$HOME/tensorfactory-pid"; exec sh "$1" setup aider' "$SCRIPT"
  check "stopped by $SIGNAL: it had the lock" [ -s "$HOME/had" ]
  check "stopped by $SIGNAL: no lock left" no_lock
  check "stopped by $SIGNAL: nothing changed" same "$HOME/.aider.conf.yml" "$HOME/before"
done
rm "$HOME/bin/curl" "$HOME/tensorfactory-pid"
# nobody reads what it says any more (tf --yes | head -1): dash ended at the next word then, without cleaning up, so it runs
# in dash here. Python hands the signal on as it is in a terminal: some CI runners start their steps with it turned off
fake_tool codex
"$PY" -c 'import subprocess, sys; sys.exit(subprocess.call(sys.argv[1:]))' "$(command -v dash || command -v sh)" "$SCRIPT" --yes 2>&1 | :
check "nobody reads it: no lock left" no_lock
rm -f "$LOCK" "$HOME/bin/codex"; check "nobody reads it: the next setup works" tf setup aider
tf uninstall aider
# stopped as its record begins, by a mkdir that says so to the setup: when the folder is there, and when the empty list of
# files is too. A first setup leaves nothing that stops the next one, and a setup from before comes back whole
# shellcheck disable=SC2016  # for the script it writes
printf '#!/bin/sh\n/bin/mkdir "$@" || exit\ncase "$*" in *installs/aider) [ "$MOMENT" = folder ] || : > "$HOME/.config/tensorfactory/installs/aider/manifest"; : > "$HOME/told"; kill -TERM "$PPID" ;; esac\n' > "$HOME/told-mkdir"; chmod +x "$HOME/told-mkdir"
export MOMENT
for MOMENT in folder list; do
  cp "$HOME/told-mkdir" "$HOME/bin/mkdir"
  check "stopped at the $MOMENT of its record: ends" fails setup aider
  check "stopped at the $MOMENT of its record: it was told" [ -e "$HOME/told" ]
  rm -f "$HOME/bin/mkdir" "$HOME/told"
  check "stopped at the $MOMENT of its record: nothing changed" same "$HOME/.aider.conf.yml" "$HOME/before"
  check "stopped at the $MOMENT of its record: the next setup works" sh "$SCRIPT" setup aider
  rm -rf "$CONF/tensorfactory/installs/aider"; cp "$HOME/before" "$HOME/.aider.conf.yml"; tf setup aider
  cp "$HOME/.aider.conf.yml" "$HOME/ours"; cp -R "$CONF/tensorfactory" "$HOME/state"; cp "$HOME/told-mkdir" "$HOME/bin/mkdir"
  # in dash, where a rollback that reads a list that is not there ends half-way. The sh of macOS goes on
  # shellcheck disable=SC2016  # the inner sh's own words
  check "set up before, stopped at the $MOMENT: ends" fails_sh 'exec "$(command -v dash || command -v sh)" "$1" setup aider --model deepseek/deepseek-v4.1-flash' "$SCRIPT"
  check "set up before, stopped at the $MOMENT: it was told" [ -e "$HOME/told" ]
  rm -f "$HOME/bin/mkdir" "$HOME/told"
  check "set up before, stopped at the $MOMENT: the tool's file is as before" same "$HOME/.aider.conf.yml" "$HOME/ours"
  check "set up before, stopped at the $MOMENT: and so is our record" diff -r "$CONF/tensorfactory" "$HOME/state"
  rm -rf "$HOME/state"; tf uninstall aider
done
# the window is closed: at a question, where the terminal has to be set right again and is gone, and while a tool that was
# set up before is changed, which must be undone whole
closed() { "$PY" "$ROOT/test/install/pty_run.py" /dev/null "$HOME/tty-out" -- env TF_TTY_IN=/dev/tty TF_TTY_OUT=/dev/tty sh "$SCRIPT" "$@"; }
fake_tool codex; export PTY_CLOSE='Codex CLI'
check "window closed at a question: ends" not_ok closed setup
check "window closed at a question: it was asked" grep -q 'Codex CLI' "$HOME/tty-out"
check "window closed at a question: no lock left" no_lock
tf setup aider; cp "$HOME/.aider.conf.yml" "$HOME/before"; cp -R "$CONF/tensorfactory" "$HOME/state"
# shellcheck disable=SC2016  # for the script it writes
printf '#!/bin/sh\n{ echo half-way > /dev/tty; } 2>/dev/null\n/bin/sleep 1\nexec /bin/date "$@"\n' > "$HOME/bin/date"; chmod +x "$HOME/bin/date"
PTY_CLOSE=half-way
check "window closed half-way: ends" not_ok closed setup aider --model deepseek/deepseek-v4.1-flash
check "window closed half-way: it was half-way" grep -q half-way "$HOME/tty-out"
check "window closed half-way: the tool's file is as before" same "$HOME/.aider.conf.yml" "$HOME/before"
check "window closed half-way: and so is our record" diff -r "$CONF/tensorfactory" "$HOME/state"
check "window closed half-way: no lock left" no_lock
unset PTY_CLOSE; rm "$HOME/bin/date"; rm -rf "$HOME/state"
# a lock that is there and stays: another run's, one left by kill -9 with or without words in it, and one we can't read. Two
# at once wait, stop and name it, and touch neither it nor what is set up.
tf setup aider
cp "$HOME/.aider.conf.yml" "$HOME/before"; cp -R "$CONF/tensorfactory" "$HOME/state"
printf '#!/bin/sh\nexit 0\n' > "$HOME/bin/sleep"; chmod +x "$HOME/bin/sleep"
stays() {   # <what>: the lock is there
  setups "$1"
  check "$1: nobody goes in" [ "$good" = 0 ]
  check "$1: says what to delete" says "If none is running, delete $LOCK and run me again."
  check "$1: nothing set up is touched" diff -r "$CONF/tensorfactory" "$HOME/state"
  check "$1: nor the tool's own file" same "$HOME/.aider.conf.yml" "$HOME/before"
}
echo "$$" > "$LOCK"; stays "a lock"; check "a lock: stays" grep -qx "$$" "$LOCK"
/bin/sleep 0 & gone=$!; wait "$gone"   # the number of a run that has ended
echo "$gone" > "$LOCK"; : > "$LOCK.next"; touch -t 202601010000 "$LOCK" "$LOCK.next"
stays "an old lock with a .next"; check "an old lock with a .next: stays" grep -qx "$gone" "$LOCK"; check "and so does .next" [ -e "$LOCK.next" ]; rm "$LOCK.next"
: > "$LOCK"; stays "an empty lock"; check "an empty lock: stays" [ -e "$LOCK" ]
echo "$$" > "$LOCK"; chmod 000 "$LOCK"; stays "a lock we can't read"; chmod 600 "$LOCK"; check "a lock we can't read: stays" grep -qx "$$" "$LOCK"; rm "$LOCK"
# a link or a folder in the lock's place: refused at once, and it stays
echo 'not ours' > "$HOME/mine"
for target in "$HOME/mine" /dev/null "$HOME/nothing" folder; do
  if [ "$target" = folder ]; then mkdir "$LOCK"; else ln -s "$target" "$LOCK"; fi
  what="${target##*/} in the lock's place"
  check "$what: stops" fails setup aider
  check "$what: says which file" says "$LOCK isn't a plain file"
  check "$what: at once" not_in 'Waiting for it' "$HOME/out"
  if [ "$target" = folder ]; then check "$what: stays" rmdir "$LOCK"; else check "$what: stays" [ "$(readlink "$LOCK")" = "$target" ]; rm "$LOCK"; fi
  check "$what: nothing left beside it" no_lock
done
check "what the link led to: unchanged" grep -qx 'not ours' "$HOME/mine"; check "and not made" absent "$HOME/nothing"
check "in the lock's place: nothing set up is touched" diff -r "$CONF/tensorfactory" "$HOME/state"
echo "$$" > "$LOCK"
for words in 'uninstall aider' 'doctor --yes' 'mcp codex'; do
  # shellcheck disable=SC2086  # the command and its words
  check "a lock: $words stops" fails $words
  check "a lock: $words says so" says 'Another TensorFactory setup is running, or one was cut off.'
done
check "a lock: status still answers" sh "$SCRIPT" status
rm "$LOCK"; check "the lock deleted by hand: goes on" tf setup aider
if [ "$(id -u)" != 0 ]; then
  cli_home; LOCK=$CONF/tensorfactory.lock; mkdir -p "$CONF"; chmod 555 "$CONF"
  check "a folder that takes no files: stops" fails setup aider
  check "a folder that takes no files: says so" says "Couldn't write to $CONF"
  chmod 755 "$CONF"
fi
# more tools than the 12-row window: the last row can still be picked
cli_home; keys 'jjjjjjjjjjjjjj \nyn'
tf setup
check "long list: a row under the window (Factory Droid) set up" [ -s "$HOME/.factory/settings.json" ]
check "long list: the window scrolled" grep -q 'Factory Droid' "$HOME/tty-out"
cli_home; keys ' jjjjjjjjjj \nyn'
tf setup
check "no method here: says where to look" says 'see agents/'

# say no, or quit: nothing changes
cli_home; fake_tool opencode; keys '\nn'
tf setup
check "wizard: no at the end changes nothing" nothing_left
cli_home; fake_tool opencode; keys 'q'
check "wizard: q stops" fails setup
check "wizard: q changes nothing" nothing_left

# numbered questions for a terminal without arrow keys
cli_home; fake_tool codex; keys '\n\n2\ny\n'; TF_PLAIN=1; export TF_PLAIN
tf setup
check "plain: set up with the second model" grep -q '^model = "deepseek/deepseek-v4.1-flash"' "$HOME/.codex/config.toml"
unset TF_PLAIN

# browser sign-in: a code, the browser opened on it, the key saved privately
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\ny'
tf setup
check "login: key saved" [ "$(cat "$CONF/tensorfactory/api_key")" = "$KEY" ]
check "login: key file is private" [ -n "$(find "$CONF/tensorfactory/api_key" -perm 0600)" ]
check "login: browser opened on the code" grep -qx 'https://tensorfactory.ai/cli?code=WXYZ-2345' "$HOME/opened"
check "login: code shown" says 'WXYZ-2345'
check "login: key never printed" no_key_in_output
check "login: tool set up with it" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
tf status
check "login: status names the key" says 'CLI: testbox'
tf uninstall --yes
check "login: uninstall says the key is still active" says 'still active on TensorFactory'
check "login: uninstall leaves nothing of ours" nothing_left

# revoke_api: a fake curl that answers DELETE /keys/self with 204 and keeps the Authorization header it got in
# $HOME/revoked (file:// has no DELETE). Every other call goes to the real curl.
revoke_api() {
  # shellcheck disable=SC2016  # the fake curl's script, expanded when it runs
  printf '#!/bin/sh\ncase "$*" in *DELETE*keys/self*) for a; do case $p in -H) cat "${a#@}" >> "$HOME/revoked";; esac; p=$a; done; printf 204; exit 0;; esac\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"
  chmod +x "$HOME/bin/curl"
}
login_and_set_up() {  # a browser sign-in during the guided setup of opencode
  cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY; revoke_api
  cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
  keys '\n\n\ny'
  tf setup
  TF_TTY_IN=$HOME/no-terminal
}
# Esc after approval: revoke the newly made key before the private request files go away.
cli_home; fake_tool codex; unset TENSORFACTORY_API_KEY; revoke_api
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\n\033'
check "cancel after login: setup stops" fails setup
check "cancel after login: turns off the approved key" grep -qx "Authorization: Bearer $KEY" "$HOME/revoked"
check "cancel after login: no saved key or settings" nothing_left
check "cancel after login: no tool configured" absent "$CONF/$OC"
check "cancel after login: no key printed" no_key_in_output

# sign in, set up a tool, export the key file as the hints for Zed and others say, set up another tool: the sign-in
# record stays, so status still names the key and uninstall turns it off
login_and_set_up
TENSORFACTORY_API_KEY=$(cat "$CONF/tensorfactory/api_key"); export TENSORFACTORY_API_KEY
tf zed --yes
check "exported key: the second tool is set up" grep -q tensorfactory "$CONF/zed/settings.json"
check "exported key: the sign-in record stays" grep -q '^key_name=CLI: testbox' "$CONF/tensorfactory/key-info"
check "exported key: says nothing about another key" not_in 'another key' "$HOME/out"
tf status
check "exported key: status still names the key" says 'CLI: testbox'
tf uninstall --yes
check "exported key: uninstall turns the key off" says 'Turned off the key "CLI: testbox"'
check "exported key: the revoke sent that key" grep -q "Bearer $KEY" "$HOME/revoked"
check "exported key: uninstall leaves nothing of ours" nothing_left

# the same, with a different key in TENSORFACTORY_API_KEY: it replaces the signed-in key, which is never turned off
login_and_set_up
TENSORFACTORY_API_KEY=tf_other_key; export TENSORFACTORY_API_KEY
tf zed --yes
check "other key: replaces the saved key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_other_key ]
check "other key: the sign-in record goes" absent "$CONF/tensorfactory/key-info"
check "other key: says the signed-in key is still active" says 'replaces "CLI: testbox".*still active'
check "other key: names the API keys page" says 'tensorfactory.ai/settings/keys'
check "other key: says it on one line" [ "$(grep -c 'another key' "$HOME/out")" = 1 ]
tf uninstall --yes
check "other key: uninstall never revokes it" absent "$HOME/revoked"
check "other key: uninstall says the key is still active" says 'Deleted the saved key. It is still active'
check "other key: uninstall leaves nothing of ours" nothing_left

# a key from TENSORFACTORY_API_KEY set up and taken out in one go: no sign-in record, so uninstall says it still works
cli_home
tf opencode
tf uninstall --yes
check "env key: uninstall says the key is still active" says 'still active on TensorFactory: revoke it on the API keys page'
check "env key: uninstall leaves nothing of ours" nothing_left

# usage errors exit 2, other failures 1
cli_home
code_of() { set +e; sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; echo $?; set -e; }
check "usage: an unknown option exits 2" [ "$(code_of --nope)" = 2 ]
check "usage: an unknown tool exits 2" [ "$(code_of no-such-tool)" = 2 ]
check "usage: --model with no id exits 2" [ "$(code_of opencode --model)" = 2 ]
check "usage: two commands exit 2" [ "$(code_of status doctor)" = 2 ]
check "usage: a command with a tool name exits 2" [ "$(code_of status opencode)" = 2 ]
check "usage: no arguments and no terminal exits 2" [ "$(code_of)" = 2 ]
check "usage: without a terminal the menu gives usage" says 'install.sh status'
tf --help
check "usage: --help lists the exit codes" says '^Exit status: 0 .* 1 .* 2 '
check "failure: login with no terminal exits 1" [ "$(code_of login)" = 1 ]

# Serve pending exactly once. Only after curl has read it is the next reply made available.
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-pending.json" "$HOME/api/v1/cli/token"
cp "$API/cli-token-ok.json" "$HOME/approved"
cat > "$HOME/bin/curl" <<'EOF'
#!/bin/sh
/usr/bin/curl "$@" || exit $?
case "$*" in *cli/token*)
  if [ -f "$HOME/approved" ]; then
    printf 'pending\n' >> "$HOME/polls"; mv "$HOME/approved" "$HOME/api/v1/cli/token"
  else printf 'approved\n' >> "$HOME/polls"; fi ;;
esac
EOF
chmod +x "$HOME/bin/curl"; keys '\n\n\ny'
tf setup
check "login: polls again on pending, stops on approval" [ "$(paste -sd, "$HOME/polls")" = pending,approved ]
check "login: saves the approved key" [ "$(cat "$CONF/tensorfactory/api_key")" = "$KEY" ]

# a paste with more lines after `tf login`: the next lines answer neither of its two questions
paste_after_login() {
  PTY_AHEAD=$(printf '\ntf sandbox run\nls') PTY_WAIT=$1 "$PY" "$ROOT/test/install/pty_run.py" "$HOME/keys" "$HOME/tty-out" -- \
    env TERM=xterm TF_TTY_IN=/dev/tty TF_TTY_OUT=/dev/tty sh "$SCRIPT" login
}
cli_home; unset TENSORFACTORY_API_KEY; keys 'n'
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
mkdir -p "$CONF/tensorfactory"; printf 'tf_kept' > "$CONF/tensorfactory/api_key"; chmod 600 "$CONF/tensorfactory/api_key"
check "login: a paste goes on after it" paste_after_login 'Replace the saved key'
check "login: the paste doesn't replace the key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_kept ]
rm "$CONF/tensorfactory/api_key"; keys 'my box\n'
# shellcheck disable=SC2016  # the fake curl's script, expanded when it runs
printf '#!/bin/sh\nfor a; do case $a in @*login-req.json) cp "${a#@}" "$HOME/asked" ;; esac; done\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
check "login: a paste goes on after it, no key yet" paste_after_login 'Name for this computer'
check "login: the paste doesn't name this computer" jq_is "$HOME/asked" .machine 'my box'

# rate limited while polling: back off and keep waiting (a 429 has no file:// form, so a fake curl answers it once)
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
# shellcheck disable=SC2016  # the fake curl's script, expanded when it runs
printf '#!/bin/sh\ncase "$*" in *cli/token*) if [ ! -e "$HOME/limited" ]; then : > "$HOME/limited"; for a; do case $p in -o) printf "{\\"error\\":{\\"code\\":\\"rate_limited\\"}}" > "$a";; esac; p=$a; done; printf 429; exit 0; fi;; esac\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"
cat > "$HOME/bin/sleep" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$HOME/delays"
EOF
chmod +x "$HOME/bin/curl" "$HOME/bin/sleep"; keys '\n\n\ny'
tf setup
check "rate limited: backs off five seconds before retry" [ "$(paste -sd, "$HOME/delays")" = 0,5 ]
check "rate limited: still signs in" [ "$(cat "$CONF/tensorfactory/api_key")" = "$KEY" ]

# denied in the browser: nothing changes
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-denied.json" "$HOME/api/v1/cli/token"
keys '\n\n\n'
check "login denied: the run stops" fails setup
check "login denied: says so" says 'Deny'
check "login denied: nothing of ours left" nothing_left

# no sign-in route yet: paste a key instead
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
keys '\n\n\ntf_pasted_key\ny'
tf setup
check "no route: falls back to a pasted key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_pasted_key ]
check "no route: tool set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "no route: pasted key never printed" not_in tf_pasted_key "$HOME/out" "$HOME/tty-out"

# a sign-in page on another host is never opened: paste a key instead
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
jq '.verification_uri = "https://sign-in.example/cli" | .verification_uri_complete = "https://sign-in.example/cli?code=WXYZ-2345"' \
  "$API/cli-login.json" > "$HOME/api/v1/cli/login"
cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\ntf_pasted_key\ny'
tf setup
check "other host: browser not opened" absent "$HOME/opened"
check "other host: falls back to a pasted key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_pasted_key ]

# a key swapped in by hand after sign-in is never turned off by uninstall
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\ny'
tf setup
printf 'tf_my_own_key' > "$CONF/tensorfactory/api_key"
tf uninstall --yes
check "swapped key: uninstall doesn't try to turn it off" not_in 'Turned off' "$HOME/out"
check "swapped key: uninstall says the signed-in key is still active" says 'key "CLI: testbox" from your browser sign-in is still active'

# doctor: all good, a failed test call, a deleted file repaired
cli_home
tf opencode
tf doctor
check "doctor: all good" says 'All good'
cp "$API/chat-no-credit.json" "$HOME/api/v1/chat/completions"
check "doctor: failed call fails" fails doctor
check "doctor: says where to add credit" says 'Billing'
cp "$API/chat-ok.json" "$HOME/api/v1/chat/completions"
rm "$CONF/$OC"
check "doctor: a missing file fails" fails doctor
check "doctor: names the missing file" says "$OC is gone"
tf doctor --yes
check "doctor --yes: set up again" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "doctor --yes: says so" says 'set up again'
tf uninstall --yes
check "doctor: uninstall afterwards leaves nothing" nothing_left

# A missing file isn't necessarily one we created: repair needs to start from the user's original.
with_opencode() {
  cli_home
  mkdir -p "$CONF/opencode"; cp "$FIX/$OC" "$CONF/$OC"
  tf opencode
  record=$CONF/tensorfactory/installs/opencode
}
with_opencode
rm "$CONF/$OC"; mv "$record/backup/1" "$HOME/backup"
check "repair: without the original, fails safely" fails doctor --yes
check "repair: names the missing backup" says 'Missing backup'
check "repair: no empty replacement" absent "$CONF/$OC"
check "repair: still tracked" [ -s "$record/manifest" ]
mv "$HOME/backup" "$record/backup/1"
tf doctor --yes
check "repair: user's theme restored" jq_is "$CONF/$OC" .theme tokyonight
check "repair: provider added alongside the user's" jq_is "$CONF/$OC" '.provider | keys | join(",")' ollama,tensorfactory
tf remove --yes
check "repair: remove restores original bytes" same "$CONF/$OC" "$FIX/$OC"

# Don't confuse a lost manifest with a tool that was never set up. No operation may consume the only backup.
with_opencode
record_files() { snapshot "$CONF/$OC" "$record/info" "$record/backup/1" "$CONF/tensorfactory/api_key"; }
before=$(record_files)
mv "$record/manifest" "$HOME/original-manifest"
tf status
check "lost manifest: offline status names the tool and recovery path" says 'OpenCode.*installs/opencode/manifest'
check "lost manifest: doctor can't repair by guessing" fails doctor --yes
TENSORFACTORY_API_KEY=tf_other_key check "lost manifest: refuse setup before replacing the key" fails opencode
check "lost manifest: uninstall all refuses" fails uninstall --yes
keys 'jjjj\n'
check "lost manifest: take-out menu refuses" fails
TF_TTY_IN=$HOME/no-terminal
for damage in missing empty truncated; do
  case $damage in
    empty) : > "$record/manifest" ;;
    truncated) cut -f1,2 "$HOME/original-manifest" > "$record/manifest" ;;
  esac
  check "$damage manifest: remove refused" fails remove --yes
  check "$damage manifest: explicit uninstall refused" fails opencode --uninstall
  check "$damage manifest: config, info, original backup and saved key unchanged" [ "$before" = "$(record_files)" ]
done
mv "$HOME/original-manifest" "$record/manifest"
tf remove --yes
check "recovered manifest: retry restores the original bytes" same "$CONF/$OC" "$FIX/$OC"

# 0.2.5 uninstalled an edited file but kept its original in backup/ with no manifest, info or dirs.
old_uninstall() {
  cli_home
  record=$CONF/tensorfactory/installs/opencode
  mkdir -p "$record/backup" "$CONF/opencode"
  cp "$FIX/$OC" "$record/backup/1"
  jq '.theme = "nord"' "$FIX/$OC" > "$CONF/$OC"
}
reported_backup() {
  saved=$(sed -n 's/^Kept the earlier OpenCode backup in //p' "$HOME/out")
  same "$saved/1" "$FIX/$OC"
}
old_uninstall; fake_tool crush
tf status
check "upgrade: OpenCode is no longer set up" says 'OpenCode.*not set up'
keys ' \ny'  # untick OpenCode, set up only Crush
tf setup
check "upgrade: the other tool works" grep -q 'provider add tensorfactory' "$CONF/crush/crushrc"
check "upgrade: unrelated setup leaves the original in place" same "$record/backup/1" "$FIX/$OC"
keys '\nn'
tf setup
check "upgrade: declining setup leaves the original in place" same "$record/backup/1" "$FIX/$OC"
keys '\ny'
tf setup
check "upgrade: same-tool setup reports the archived original" reported_backup
tf remove --yes
check "upgrade: removing the new setup restores the user's edits" jq_is "$CONF/$OC" .theme nord
check "upgrade: the older original still exists" same "$saved/1" "$FIX/$OC"

old_uninstall
tf opencode --uninstall
check "upgrade: explicit uninstall saves the older original" reported_backup
tf opencode --uninstall
check "upgrade: repeating uninstall leaves that copy in place" same "$saved/1" "$FIX/$OC"

old_uninstall; keys 'n'
tf remove
check "upgrade: declining remove leaves the original in place" same "$record/backup/1" "$FIX/$OC"
tf remove --yes
check "upgrade: full remove reports the archived original" reported_backup
check "upgrade: removed the old records" nothing_left

old_uninstall; : > "$record/manifest"
check "upgrade: an empty manifest isn't a completed uninstall" fails remove --yes
check "upgrade: the original stays beside the damaged manifest" same "$record/backup/1" "$FIX/$OC"

# status needs neither the service nor an intact info file; doctor can recover the missing record.
cli_home; tf opencode crush
rm "$CONF/tensorfactory/installs/opencode/info"
printf '#!/bin/sh\n: > "%s/contacted"; exit 7\n' "$HOME" > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
tf status
check "status: points to doctor for an incomplete tool" says 'OpenCode.*incomplete.*doctor'
check "status: still shows the other tools" says 'Crush.*set up with'
check "status: works offline" absent "$HOME/contacted"
rm "$HOME/bin/curl"
check "doctor: reports the incomplete setup" fails doctor
check "doctor: offers repair" says 'OpenCode.*doctor --yes'
tf doctor --yes
tf status
check "doctor: repaired metadata" says 'OpenCode.*set up with qwen/qwen4-35b-a3b'

# the wordmark: on --help, the menu and the guided setup, on a terminal only. on_pty runs the script with its output on a real
# terminal (PTY_COLS columns, a UTF-8 locale, colour allowed whatever the caller's NO_COLOR says); the screen is in
# $HOME/tty-out and the script's exit status in PTY_RC. PTY_ENV: more settings for that run
ART='▀▀▀ ▀▀▀▀ ▀  ▀'
PTY_ENV='' PTY_COLS=80 PTY_RC=0
# shellcheck disable=SC2086  # PTY_ENV is a list of VAR=value words
on_pty() {
  PTY_RC=0
  ( unset NO_COLOR
    PTY_COLS=$PTY_COLS "$PY" "$ROOT/test/install/pty_run.py" "$HOME/keys" "$HOME/tty-out" -- \
      env TERM=xterm LC_ALL=C.UTF-8 TF_TTY_IN=/dev/tty TF_TTY_OUT=/dev/tty $PTY_ENV sh "$SCRIPT" "$@" ) || PTY_RC=$?
}
seen() { grep -q "$1" "$HOME/tty-out"; }
cli_home; keys ''
on_pty --help
check "wordmark: --help on a terminal exits 0" [ "$PTY_RC" = 0 ]
check "wordmark: --help on a terminal draws it" seen "$ART"
check "wordmark: the usage follows it" seen 'Set up TensorFactory in your coding tools'
check "wordmark: its trail is coloured" seen '38;5;141m'
PTY_ENV='NO_COLOR=1'; on_pty --help
check "wordmark: NO_COLOR draws it without colour" seen "$ART"
check "wordmark: NO_COLOR sends no colour code" not_in '38;5;141m' "$HOME/tty-out"
tf --help
check "wordmark: not in --help sent to a file" not_in '▀' "$HOME/out"
PTY_COLS=60; on_pty --help; PTY_COLS=80
check "wordmark: not on a terminal narrower than it" not_in '▀' "$HOME/tty-out"
check "wordmark: a narrow terminal still gets the usage" seen 'Set up TensorFactory in your coding tools'
PTY_COLS=61; on_pty --help; PTY_COLS=80
check "wordmark: drawn at 61 columns, its least width" seen "$ART"
PTY_ENV='LC_ALL=C'; on_pty --help
check "wordmark: not outside a UTF-8 locale" not_in '▀' "$HOME/tty-out"
PTY_ENV='TERM=dumb'; on_pty --help
check "wordmark: not on a dumb terminal" not_in '▀' "$HOME/tty-out"
PTY_ENV=''; on_pty status
check "wordmark: status on a terminal exits 0" [ "$PTY_RC" = 0 ]
check "wordmark: not on status" not_in '▀' "$HOME/tty-out"
# the main menu draws it each time, also through a wrapper (TF_CMD) once a tool is set up
cli_home; fake_tool opencode; keys 'q'
on_pty
check "wordmark: quitting the main menu exits 1" [ "$PTY_RC" = 1 ]
check "wordmark: the installer's menu draws it" seen "$ART"
check "wordmark: no second title under it" not_in '1mTensorFactory' "$HOME/tty-out"
check "wordmark: quitting says Stopped" seen 'Stopped\.'
PTY_ENV='TF_CMD=tf'; on_pty
check "wordmark: the first menu through tf draws it" seen "$ART"
tf opencode
on_pty
check "wordmark: quitting a later menu exits 1" [ "$PTY_RC" = 1 ]
check "wordmark: a later menu through tf draws it too" seen "$ART"
PTY_COLS=60; on_pty; PTY_COLS=80 PTY_ENV=''
check "wordmark: a narrow menu has the plain title" seen '1mTensorFactory'
check "wordmark: a narrow menu does not draw it" not_in '▀' "$HOME/tty-out"
tf uninstall --yes

# the menu: Enter on its first row is the guided setup; q leaves
cli_home; fake_tool opencode; keys '\n\ny'
tf
check "menu: asks what to do" grep -q 'What would you like to do' "$HOME/tty-out"
check "menu: lists remove and feedback" grep -q 'Remove TensorFactory completely.*' "$HOME/tty-out"
check "menu: its first row sets up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
cli_home; keys 'q'
check "menu: q stops" fails
check "menu: q changes nothing" nothing_left
# take TensorFactory out of some tools: tick OpenCode only
cli_home
tf opencode crush
keys 'jjjj\n \n'
tf
check "take out: the ticked tool's file is gone" absent "$CONF/$OC"
check "take out: the other tool stays" grep -q 'provider add tensorfactory' "$CONF/crush/crushrc"
check "take out: the key stays for it" [ -s "$CONF/tensorfactory/api_key" ]
cli_home; keys 'jjjj\n'
tf
check "take out: nothing set up says so" says 'nothing to take out'
TF_TTY_IN=$HOME/no-terminal
check "setup: needs a terminal" fails setup
check "setup: says how else" says 'Name the tools instead'

# type to search the models: "deep" leaves one row, Enter picks it
cli_home; fake_tool codex; keys '\ndeep\ny'
tf setup
check "search: the typed words picked the model" grep -q '^model = "deepseek/deepseek-v4.1-flash"' "$HOME/.codex/config.toml"
check "search: the list narrowed to it" grep -q '1 of 2' "$HOME/tty-out"
cli_home; fake_tool codex; keys '\nzzz\177\177\177qwen\ny'
tf setup
check "search: backspace widens it again" grep -q '^model = "qwen/qwen4-35b-a3b"' "$HOME/.codex/config.toml"
check "search: says when nothing matches" grep -q 'Nothing matches' "$HOME/tty-out"
cli_home; fake_tool codex; keys '\n\033'
check "search: Esc stops" fails setup
check "search: Esc changes nothing" nothing_left
# editing keys in the search line (left arrow, Delete, Ctrl+right, Home, F1) are read whole and ignored, not Esc
cli_home; fake_tool codex; keys '\ndeep\033[D\033[3~\033[1;5C\033[H\033OP\ny'
tf setup
check "search: editing keys don't stop it" grep -q '^model = "deepseek/deepseek-v4.1-flash"' "$HOME/.codex/config.toml"
check "search: editing keys leave nothing behind" not_in -e 'Search:.*deep[^_ ]' "$HOME/tty-out"

# models: the service and every model, the ones you can call first, a model that is coming soon last
models_fixture() {
  jq '.items += [{"id": "acme/later-1", "kind": "language", "status": "soon", "context_length": 8192}]
    | (.items[] | select(.id == "deepseek/deepseek-v4.1-flash")) |= . + {"price_per_million_tokens_usd": {"input": 0.125, "output": 0.75},
      "context_length": 1048576, "stats": {"p95_s": 3.1, "success_pct": 99.6}}' \
    "$API/models-final.json" > "$HOME/api/v1/models"
}
cli_home; models_fixture; unset TENSORFACTORY_API_KEY
tf models
check "models: says the API is up" says "API is up: it answered in [0-9]* ms. 4 models you can call, 1 coming soon"
check "models: needs no key" absent "$CONF/tensorfactory"
check "models: the price and context" says 'deepseek/deepseek-v4.1-flash *chat, [$]0.13 in / [$]0.75 out per 1M tokens, 1M context'
check "models: its recent record" says 'p95 3.1 s, 99.6% worked'
check "models: coming soon last" [ "$(tail -1 "$HOME/out" | grep -c 'acme/later-1 *coming soon')" = 1 ]
cli_home; rm "$HOME/api/v1/models"
check "models: a down API fails" fails models
check "models: says it isn't answering" says "API isn't answering"
cli_home
for catalog in '{"items":{}}' '{"items":[{"id":"ok"},null]}' '{"items":[{}]}' '{"data":[{"id":42}]}' '{"items":[{"id":""}]}' '{"data":[{"id":"  "}]}' ; do
  printf '%s\n' "$catalog" > "$HOME/api/v1/models"
  check "models: rejects $catalog" fails models
done
printf '{"data":[]}\n' > "$HOME/api/v1/models"
tf models
check "models: an empty catalog is valid" says 'API is up: .*0 models you can call'
# on a terminal: type to find one, Enter shows it, a key goes back, Esc leaves
cli_home; models_fixture; keys 'deep\rx\033'
on_pty models
check "models page: exits 0" [ "$PTY_RC" = 0 ]
check "models page: shows the model's price" seen 'Price: *[$]0.13 in / [$]0.75 out per 1M tokens'
check "models page: offers to time it" seen 't to time it'

# speedtest: three streamed replies, the first token's time and the speed, the cost from the usage
speed_fixture() {
    printf 'data: {"choices":[{"index":0,"delta":{"role":"assistant"}}]}\n\ndata: {"choices":[{"index":0,"delta":{"content":"1 2 3"}}]}\n\ndata: {"choices":[{"index":0,"finish_reason":"length","delta":{}}],"usage":{"prompt_tokens":21,"completion_tokens":64}}\n\ndata: [DONE]\n\n' \
    > "$HOME/api/v1/chat/completions"
}
cli_home; models_fixture; speed_fixture
tf speedtest --model deepseek/deepseek-v4.1-flash
check "speedtest: three runs" [ "$(grep -c '^  run [123]: first token in [0-9.]* s' "$HOME/out")" = 3 ]
check "speedtest: the middle values" says 'deepseek/deepseek-v4.1-flash: first token in [0-9.]* s, .* tokens per second (the middle of 3 runs)'
check "speedtest: the cost from the usage" says 'It used 63 input and 192 output tokens: about [$]0.000152'
check "speedtest: key never printed" no_key_in_output
check "speedtest: an unknown model fails" fails speedtest --model acme/nope
check "speedtest: says how to see the models" says 'See the models with'
check "speedtest: no model and no terminal fails" fails speedtest
cli_home; models_fixture; cp "$API/chat-no-credit.json" "$HOME/api/v1/chat/completions"
check "speedtest: a refused run fails" fails speedtest --model deepseek/deepseek-v4.1-flash
check "speedtest: says nothing finished" says 'No run finished'
cli_home; models_fixture; speed_fixture; keys 'deep\n'
tf speedtest
check "speedtest: picks the model from the list" says 'Timing .*deepseek/deepseek-v4.1-flash'

# A token alone isn't a finished run. Even a full-looking body can't override curl's failure status.
cli_home; models_fixture
reply=$HOME/api/v1/chat/completions
bad_run() {
  check "speedtest: $1 fails" fails speedtest --model deepseek/deepseek-v4.1-flash
  check "speedtest: $1 isn't counted" says 'No run finished'
  check "speedtest: $1 has no invented price" not_in 'It used' "$HOME/out"
}
speed_fixture; sed '/\[DONE\]/d' "$reply" > "$HOME/cut"; mv "$HOME/cut" "$reply"
bad_run 'truncated stream with usage'
speed_fixture; sed '/"usage"/d' "$reply" > "$HOME/cut"; mv "$HOME/cut" "$reply"
bad_run 'missing usage'
speed_fixture; sed 's/"prompt_tokens":21,//' "$reply" > "$HOME/cut"; mv "$HOME/cut" "$reply"
bad_run 'incomplete usage'
speed_fixture; sed '/\[DONE\]/i\
data: {"error":{"message":"stream stopped"}}\
' "$reply" > "$HOME/cut"; mv "$HOME/cut" "$reply"
bad_run 'error before DONE'
speed_fixture
cat > "$HOME/bin/curl" <<'EOF'
#!/bin/sh
/usr/bin/curl "$@" || exit $?
case "$*" in *--trace-ascii*) exit 28 ;; esac
EOF
chmod +x "$HOME/bin/curl"
bad_run 'curl timeout after receiving tokens'
check "speedtest: reports failed transfer" says 'transfer failed'

# Two timed chunks, with the first field split across receive buffers, and usage on a separate line.
cat > "$HOME/bin/curl" <<'EOF'
#!/bin/sh
case "$*" in *--trace-ascii*) ;; *) exec /usr/bin/curl "$@" ;; esac
while [ "$1" != -o ]; do shift; done
printf 'data: {"choices":[{"delta":{"reasoning" : "1"}}]}\r\n\r\ndata: {"choices":[{"delta":{"content" : "2"}}]}\r\n\r\ndata: {"usage": {"prompt_tokens": 21, "completion_tokens": 5}}\r\n\r\ndata: [DONE]\r\n\r\n' > "$2"
cat <<'TRACE'
12:00:00.000000 => Send data
12:00:00.100000 <= Recv data
0000: data: {"choices":[{"delta":{"reas
12:00:00.250000 <= Recv data
0000: oning" : "1"}}]}
12:00:00.750000 <= Recv data
0000: data: {"choices":[{"delta":{"content" : "2"}}]}
status=200
TRACE
EOF
tf speedtest --model deepseek/deepseek-v4.1-flash
check "speedtest: split reasoning counts at the first text" says 'first token in 0.25 s, 8 tokens per second'
check "speedtest: spaced usage counted" says 'It used 63 input and 15 output tokens'

# remove: every tool, the key, the records, and the folders setup made; never without a terminal or --yes
cli_home
tf opencode crush
check "remove: refused without a terminal or --yes" fails remove
check "remove: nothing removed yet" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
TF_WRAPPER=npm; export TF_WRAPPER
tf remove --yes
unset TF_WRAPPER
check "remove: opencode's folder is gone, setup made it" absent "$CONF/opencode"
check "remove: crush's folder is gone" absent "$CONF/crush"
check "remove: nothing of ours left" nothing_left
check "remove: says the key still works" says 'Deleted the saved key. It is still active'
check "remove: says how to remove the command" says 'npm uninstall -g tensorfactory'
tf remove --yes
check "remove: twice says there is nothing" says "Nothing of TensorFactory's is on this computer"
login_and_set_up
# shellcheck disable=SC2016  # the profile line as a person writes it
printf 'export TENSORFACTORY_API_KEY="$(cat %s)"\n' "$CONF/tensorfactory/api_key" > "$HOME/.zshrc"
tf remove --yes
check "remove: a signed-in key is turned off" says 'Turned off the key "CLI: testbox"'
# shellcheck disable=SC2088  # the message shows ~
check "remove: names the profile line" says '~/.zshrc still reads the key'
check "remove: the profile is left as it is" grep -q TENSORFACTORY_API_KEY "$HOME/.zshrc"
check "remove: nothing of ours left after sign-in" nothing_left
with_opencode
jq '.theme = "nord" | .model = "ollama/llama3"' "$CONF/$OC" > "$HOME/edit"; mv "$HOME/edit" "$CONF/$OC"
tf remove --yes
check "remove: user's new default stays" jq_is "$CONF/$OC" .model ollama/llama3
check "remove: unrelated edit stays" jq_is "$CONF/$OC" .theme nord
check "remove: provider removed" jq_is "$CONF/$OC" '.provider | keys | join(",")' ollama
copy=$(sed -n 's/^.*(your copy from before: \(.*\))$/\1/p' "$HOME/out")
check "remove: advertised backup survives" same "$copy" "$FIX/$OC"
check "remove: old setup no longer tracked" nothing_left

# The last tool has a broken block. Don't remove earlier tools, the key or the records until it can be retried.
cli_home; mkdir -p "$CONF/zed"; cp "$FIX/zed/settings.json" "$CONF/zed/"
tf opencode zed
zed=$CONF/zed/settings.json
cp "$zed" "$HOME/intact"; grep -v '<<< tensorfactory' "$HOME/intact" > "$zed"; cp "$zed" "$HOME/damaged"
check "remove: broken block fails" fails remove --yes
check "remove: warns about the damaged block" says "isn't intact"
check "remove: doesn't claim success" not_in 'Removed TensorFactory' "$HOME/out"
check "remove: damaged file untouched" same "$zed" "$HOME/damaged"
check "remove: other tool still configured" [ -f "$CONF/$OC" ]
check "remove: key retained for retry" [ -s "$CONF/tensorfactory/api_key" ]
check "remove: original backup retained" same "$CONF/tensorfactory/installs/zed/backup/1" "$FIX/zed/settings.json"
keys 'jjjj\nj \n'
check "take out: the menu also fails for the damaged tool" [ "$(code_of)" = 1 ]
check "take out: the menu says why" says "isn't intact"
cp "$HOME/intact" "$zed"; tf remove --yes
check "remove: retry restores original Zed settings" same "$zed" "$FIX/zed/settings.json"
check "remove: retry removes other tool" absent "$CONF/$OC"
check "remove: retry clears records and key" nothing_left

# a folder that was there before setup stays after uninstall
cli_home; mkdir -p "$CONF/opencode"
tf opencode
tf opencode --uninstall
check "uninstall: a folder from before stays" [ -d "$CONF/opencode" ]

# a leftover folder is no sign of a tool: empty, or holding only a setup's files
cli_home; mkdir -p "$CONF/kilo"
tf status
check "found: an empty folder isn't Kilo Code" says 'Kilo Code *not found'
check "found: --yes finds nothing from it" fails --yes
printf '{}\n' > "$CONF/kilo/kilo.json"
tf status
check "found: a file of the tool's own is" says 'Kilo Code *found (settings in ~/.config/kilo)'
cli_home
tf kilo
tf kilo --uninstall
check "found: uninstall takes away the folder setup made" absent "$CONF/kilo"
tf status
check "found: so Kilo Code is not found after" says 'Kilo Code *not found'

# updates: the newest version from the registry, installed with what installed this copy. The curl and npm are fakes, and
# the script runs from a package folder, as npm's own copy does.
# shellcheck disable=SC2016  # the fakes' scripts, expanded when they run
update_home() {  # $1 the newest version, $2 the version npm leaves behind
  cli_home; unset TENSORFACTORY_API_KEY
  mkdir -p "$HOME/global/tensorfactory"; cp "$ROOT/install.sh" "$HOME/global/tensorfactory/"
  SCRIPT=$HOME/global/tensorfactory/install.sh
  printf '#!/bin/sh\necho "$*" >> "$HOME/asked"\nprintf "{\\"version\\":\\"%s\\"}"\n' "$1" > "$HOME/bin/curl"
  printf '#!/bin/sh\nif [ "$1" = root ]; then echo "$HOME/global"; exit; fi\necho "$*" >> "$HOME/npm-ran"\necho "{\\"version\\":\\"%s\\"}" > "$HOME/global/tensorfactory/package.json"\n' "$2" > "$HOME/bin/npm"
  chmod +x "$HOME/bin/curl" "$HOME/bin/npm"
}
export TF_WRAPPER=npm TF_VERSION=0.4.9 TF_CMD=tf
update_home 0.4.9 0.4.9; tf update
check "update: already the newest" says 'You have the newest version, 0.4.9'
update_home 0.4.10 0.4.10; tf update
check "update: 0.4.10 is newer than 0.4.9" says 'Version 0.4.10 is out. You have 0.4.9'
check "update: no terminal only says how" says 'Update with: npm install -g tensorfactory@latest'
check "update: nothing installed without a yes" absent "$HOME/npm-ran"
check "update: no key is sent" not_in 'Authorization\|auth' "$HOME/asked"
tf update --yes
check "update: --yes runs npm" [ "$(cat "$HOME/npm-ran")" = 'install -g tensorfactory@latest' ]
check "update: says it is updated" says 'Updated to 0.4.10'
update_home 0.5.0 0.4.9
check "update: a failed update fails" fails update --yes
check "update: and says what to run" says "Couldn't update. Run: npm install -g tensorfactory@latest"
update_home 0.5.0 0.5.0; keys 'n'; tf update
check "update: declined installs nothing" absent "$HOME/npm-ran"
check "update: declined says how" says 'Update with: npm install -g tensorfactory@latest'
mv "$HOME/global/tensorfactory" "$HOME/elsewhere"; SCRIPT=$HOME/elsewhere/install.sh; tf update --yes
check "update: another package manager's copy is left alone" says 'Update it with the tool you installed it with'
check "update: npm not run for it" absent "$HOME/npm-ran"
d='\033[B'; update_home 0.4.9 0.4.9; keys "$d$d$d$d$d$d$d$d$d\n"; tf
check "update: last row of the menu" says 'You have the newest version, 0.4.9'
check "update: the menu shows the version" grep -q 'Check for updates.*you have 0.4.9' "$HOME/tty-out"
update_home '<html>' 0.4.9
check "update: a strange answer is no version" fails update
check "update: says to check the connection" says "Couldn't look for updates"
# pip: a stand-in for Python writes down where it ran. python -m looks in the current folder first, so never the user's
update_home 0.5.0 0.5.0; SCRIPT=$HOME/site-packages/tensorfactory/install.sh
mkdir -p "${SCRIPT%/*}"; cp "$ROOT/install.sh" "$SCRIPT"
# shellcheck disable=SC2016  # expanded when it runs
printf '#!/bin/sh\ncase $* in "-m pip"*) pwd > "$HOME/pip-ran-in" ;; "$HOME/main.py --version") echo "tensorfactory 0.5.0" ;; esac\n' > "$HOME/bin/py"
chmod +x "$HOME/bin/py"; TF_WRAPPER=pypi TF_PYTHON=$HOME/bin/py TF_BIN=$HOME/main.py; export TF_PYTHON TF_BIN
tf update --yes
check "update: pip updates it, and the package says its version by its own path" says 'Updated to 0.5.0'
check "update: pip runs in a folder of its own, not in the user's" grep -q '/tensorfactory\.[^/]*$' "$HOME/pip-ran-in"
unset TF_WRAPPER TF_VERSION TF_CMD TF_PYTHON TF_BIN
update_home 0.5.0 0.5.0; tf update
check "update: the script on its own says where to get it" says "doesn't update itself"
SCRIPT=$ROOT/install.sh

# sandboxes: two rows of the menu, in the npm and Python commands. A stand-in for tf sandbox answers, and writes down
# what it was asked in $HOME/ran
# shellcheck disable=SC2016  # $0.135 is a price
sandbox_rows() {
box_home() {
  cli_home; TF_BIN=$HOME/box; export TF_BIN
  cat > "$HOME/box" <<'EOF'
shift; echo "$*" >> "$HOME/ran"
case $* in
  'settings --json') cat "$HOME/settings.json"; if grep -q error "$HOME/settings.json"; then exit 1; fi
    # the default is changed on the page while the menu asks
    echo '{"on_exit":"stop","open":"opencode","size":"l","idle_timeout_s":300,"price_per_hour_usd":0.27}' > "$HOME/settings.json" ;;
  'list --json') cat "$HOME/list.json" ;;
  'run --size'*) exit 7 ;;
esac
EOF
  echo '{"on_exit":"stop","open":"opencode","size":"m","idle_timeout_s":300,"price_per_hour_usd":0.135}' > "$HOME/settings.json"
  echo '{"sandboxes":[{"id":"sbx_1","name":"my box","status":"running","price_per_hour_usd":0.135},
    {"id":"sbx_2","name":null,"status":"stopped","price_per_hour_usd":0.068},
    {"id":"sbx_3","name":"a name that is as long as a name of a sandbox can be, 64 letters","status":"failed","price_per_hour_usd":0.135}]}' > "$HOME/list.json"
}
ran() { [ "$(cat "$HOME/ran")" = "$1" ]; }
TF_WRAPPER=npm TF_VERSION=0.4.9 TF_CMD=tf TF_NODE=sh; export TF_WRAPPER TF_VERSION TF_CMD TF_NODE
box_home; keys 'j\ny'
check "sandbox: a start exits as the command does" [ "$(code_of)" = 7 ]
check "sandbox: a start says the price first" says 'of size m costs $0.135 an hour while it runs'
check "sandbox: a yes starts the size it said, though the default changed meanwhile" ran 'settings --json
run --size m'
for price in '' ',"price_per_hour_usd":null' ',"price_per_hour_usd":"free"'; do
  box_home; keys 'j\ny'; echo "{\"on_exit\":\"stop\",\"open\":\"opencode\",\"size\":\"m\",\"idle_timeout_s\":300$price}" > "$HOME/settings.json"
  check "sandbox: no price ($price) exits 1" [ "$(code_of)" = 1 ]
  check "sandbox: no price ($price) says so" says "didn't say what a sandbox costs, so nothing was started"
  check "sandbox: no price ($price) starts nothing" ran 'settings --json'
done
box_home; echo '{"sandboxes":[{"id":"sbx_1","name":"my box","status":"running"},{"id":"sbx_2","name":"old","status":"stopped","price_per_hour_usd":null}]}' > "$HOME/list.json"
keys 'jj\nj\n\n'; tf
check "sandbox: one without a price is listed without one" grep -q 'my box  *running$' "$HOME/tty-out"
check "sandbox: and opens, by its id" ran 'list --json
run --in sbx_2'
check "sandbox: no empty price is shown" not_in 'an hour' "$HOME/tty-out"
box_home; keys 'j\nn'; tf
check "sandbox: a no starts nothing" ran 'settings --json'
check "sandbox: a no says so" says 'Nothing started'
box_home; keys 'j\ny'; printf '%s\n' '{"error":{"type":"cli","message":"Not signed in.\n\n  Sign in   tf login"}}' > "$HOME/settings.json"
check "sandbox: not signed in fails" fails
check "sandbox: not signed in has the command's words" says '  Sign in   tf login'
check "sandbox: not signed in starts nothing" ran 'settings --json'
box_home; keys 'jj\n\n\n'; tf
check "sandbox: the list shows what runs and its price" grep -q 'my box .*running, $0.135 an hour' "$HOME/tty-out"
check "sandbox: the list shows what is stopped" grep -q 'sbx_2 .*stopped, costs nothing' "$HOME/tty-out"
check "sandbox: every row fits 80 columns, or the redraw breaks" not_in -E '^    .{77}' "$HOME/tty-out"
check "sandbox: open goes into the one picked, by its id" ran 'list --json
run --in sbx_1'
box_home; keys 'jj\nj\n\n'; tf
check "sandbox: opening a stopped one says its price" grep -q 'starts it again, $0.068 an hour' "$HOME/tty-out"
check "sandbox: a stopped one can't be stopped" not_in 'Stop it' "$HOME/tty-out"
check "sandbox: a stopped one opens" ran 'list --json
run --in sbx_2'
box_home; keys 'jj\n\nj\n'; tf
check "sandbox: stop stops it" ran 'list --json
stop sbx_1'
check "sandbox: stop says until when the files stay" says 'until it is deleted, which can be 7 days after it was made'
box_home; keys 'jj\njj\n\n'; tf
check "sandbox: a failed one can only be deleted, never without a terminal" ran 'list --json'
box_home; keys 'jj\n\njj\ny'; on_pty
check "sandbox: delete deletes it after a yes" ran 'list --json
rm sbx_1'
box_home; keys 'jj\n\njj\n\n'; on_pty
check "sandbox: Enter does not delete" ran 'list --json'
box_home; echo '{"sandboxes":[]}' > "$HOME/list.json"; keys 'jj\n'; tf
check "sandbox: none says so" says 'You have no sandboxes'
unset TF_WRAPPER TF_VERSION TF_CMD TF_NODE TF_BIN
}
sandbox_rows
cli_home; keys 'q'
check "sandbox: the script on its own opens its menu" fails
check "sandbox: and has none in it" not_in 'andbox' "$HOME/tty-out"

# setup <tool>, uninstall <tool>, and words it does not know
cli_home; tf setup opencode crush
check "setup <tool>: sets up the tools named" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "setup <tool>: says how to undo it" says 'Undo: install.sh uninstall opencode'
check "setup <tool>: refuses --uninstall" fails setup opencode --uninstall
check "setup <tool>: and says what to run" says 'install.sh uninstall <tool>'
tf uninstall opencode
check "uninstall <tool>: takes that one out" absent "$CONF/$OC"
check "uninstall <tool>: leaves the other" grep -q 'provider add tensorfactory' "$CONF/crush/crushrc"
cli_home
near() { check "words: $1 exits 2" [ "$(code_of "$1")" = 2 ]; check "words: $1 says $2" says "^  $2\$"; }
near auth 'Sign in   install.sh login'
check "words: it is no command, and never a tool" says '^tensorfactory: auth is not a command\.$'
near logni 'Did you mean   install.sh login'
near stats 'Did you mean   install.sh status'
near opencod 'Did you mean   install.sh setup opencode'
near upgrade 'Did you mean   install.sh update'
near sandbox 'See them all   install.sh --help'
near constantinople 'See them all   install.sh --help'
check "words: nothing changed" nothing_left
# two names in one quoted word are no name, though they stand side by side in our lists
fake_tool opencode
for two in 'uninstall remove' 'setup status' 'remove feedback' 'opencode cline'; do
  check "words: \"$two\" --yes exits 2" [ "$(code_of "$two" --yes)" = 2 ]
  check "words: \"$two\" is not a command" says "^tensorfactory: $two is not a command"
  check "words: \"$two\" sets up nothing" nothing_left
done
check "words: one after a command that takes none exits 2" [ "$(code_of login github)" = 2 ]
check "words: and says so" says "login takes no other words (got 'github')"
tf setup opencode codex --model deepseek/deepseek-v4.1-flash
check "setup <tool>: --model counts for every tool named" jq_is "$CONF/$OC" .model tensorfactory/deepseek/deepseek-v4.1-flash
check "setup <tool>: also in the one that holds one model" grep -q '^model = "deepseek/deepseek-v4.1-flash"' "$HOME/.codex/config.toml"
check "words: an unknown tool fails" fails setup opencod
check "words: it is an unknown tool" says "I don't know the tool 'opencod'. Pick one of: opencode "
tf --help
check "words: --help shows no bare tool name" not_in 'install.sh <tool>' "$HOME/out"

# feedback: written here, opened filled in, never sent from here
cli_home; keys '\nIt hangs on step 2\n\n'
TF_VERSION=9.9.9; export TF_VERSION
tf feedback
unset TF_VERSION
check "feedback: opened a GitHub issue" grep -q '^https://github.com/deepvariance/tensorfactory-integrations/issues/new?title=Problem%3A%20It%20hangs%20on%20step%202&body=' "$HOME/opened"
check "feedback: the version goes in" grep -q 'tensorfactory%209.9.9' "$HOME/opened"
check "feedback: the key never goes in" not_in "$KEY" "$HOME/opened"
check "feedback: says nothing is sent yet" says 'Nothing is sent until you press Submit'
cli_home; keys 'jj\nan idea\nj\n'
tf feedback
check "feedback: email opens the mail app" grep -q '^mailto:support@tensorfactory.ai?subject=Feedback%3A%20an%20idea' "$HOME/opened"
cli_home; keys '\n\n'
tf feedback
check "feedback: an empty message sends nothing" says 'Nothing written'
TF_TTY_IN=$HOME/no-terminal
check "feedback: needs a terminal" fails feedback

done_tests
