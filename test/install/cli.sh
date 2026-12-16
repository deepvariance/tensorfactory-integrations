#!/bin/sh
# Installer tests for the guided setup, browser sign-in, several tools at once, status, doctor and uninstall-all.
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
    env TF_TTY_IN=/dev/tty TF_TTY_OUT=/dev/tty sh -c 'sh "$0" > "$HOME/out" 2>&1' "$SCRIPT" \
    || { cat "$HOME/out"; return 1; }
}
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
check "no arguments and no terminal: usage" fails
check "no arguments and no terminal: shows usage" says 'install.sh status'

# the guided setup: the found tool is ticked, Enter takes the default model, y confirms
cli_home; fake_tool opencode; keys '\n\ny'
tf
check "wizard: found tool set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "wizard: shows the tool" says 'OpenCode'
check "wizard: test call answered" says '1-token test call to qwen/qwen4-35b-a3b answered'
check "wizard: key never printed" no_key_in_output
check "wizard: the menu showed the model's context" grep -q 'Use qwen/qwen4-35b-a3b.*40K context' "$HOME/tty-out"

# pick another model, and tick a different tool
cli_home; fake_tool opencode; keys ' jjjjjjjjjj \nj\nj\ny'
tf
check "wizard: the picker flags a model without tool calls" grep -q 'deepseek-v4.1-flash.*no tool calls' "$HOME/tty-out"
check "wizard: unticked tool left alone" absent "$CONF/$OC"
check "wizard: ticked tool set up with the other model" grep -q 'tensorfactory/deepseek/deepseek-v4.1-flash' "$CONF/crush/crushrc"

# found tools come first: with only Crush here, Enter sets up Crush; the rest just say "not installed"
cli_home; fake_tool crush; keys '\n\ny'
tf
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
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \n\nyy'
tf_pty
check "install: shows the tool's own command" says 'curl -fsSL https://opencode.ai/v2/install | bash'
check "install: the installer ran on y" [ -e "$HOME/installer-ran" ]
check "install: the tool is there now" [ -x "$HOME/bin/opencode" ]
check "install: says so" says 'Installed OpenCode'
check "install: settings set up too" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "install: the installer never sees the API key" absent "$HOME/installer-saw-key"
# the same answers from a file (not a terminal) can't approve an install
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \n\nyy'
tf
check "install: a file can't say yes" absent "$HOME/installer-ran"
check "install: says it needs a terminal" grep -q 'needs a terminal' "$HOME/tty-out"
check "install: file answers still set up the settings" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \n\ny\n'
tf
check "install: Enter means no" absent "$HOME/installer-ran"
check "install: skipped, settings still set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
cli_home; fake_installer opencode opencode.ai/v2/install
tf opencode
check "named tool: never installs" absent "$HOME/installer-ran"
check "named tool: hints at its installer" says "OpenCode isn't installed on this computer. Its own installer: curl"
cli_home; fake_tool codex; fake_installer opencode opencode.ai/v2/install
tf --yes
check "--yes: never installs" absent "$HOME/installer-ran"
cli_home; fake_installer opencode opencode.ai/v2/install; keys ' \n\ny'
tf
check "install: end of input means no" absent "$HOME/installer-ran"
cli_home; fake_installer opencode opencode.ai/v2/install; keys '1\n\ny\n\n'; TF_PLAIN=1; export TF_PLAIN
tf
check "install: numbered mode, Enter means no" absent "$HOME/installer-ran"
cli_home; fake_installer opencode opencode.ai/v2/install; keys '1\n\ny\ny\n'; TF_PLAIN=1; export TF_PLAIN
tf_pty
check "install: numbered mode, y installs" [ -e "$HOME/installer-ran" ]
unset TF_PLAIN
cli_home; printf '#!/bin/sh\ncase "$*" in *opencode.ai/v2/install*) exit 22 ;; esac\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
keys ' \n\nyy'
tf_pty
check "install: a failed download is not called installed" not_in 'Installed OpenCode' "$HOME/out"
check "install: says the installer stopped" says "installer stopped"
# a base URL on another host is allowed, with a note that the key goes there
cli_home; TENSORFACTORY_BASE_URL=https://example.test/v1 sh "$SCRIPT" status > "$HOME/out" 2>&1 || :
check "other host: says the key is sent there" says 'your API key is sent there'
cli_home; tf status
check "own host: no note" not_in 'is sent there' "$HOME/out"
# more tools than the 12-row window: the last row can still be picked
cli_home; keys 'jjjjjjjjjjjjjj \n\nyn'
tf
check "long list: the last row (Factory Droid) set up" [ -s "$HOME/.factory/settings.json" ]
check "long list: the window scrolled" grep -q 'Factory Droid' "$HOME/tty-out"
cli_home; keys ' jjjjjjjjjj \n\nyn'
tf
check "no method here: says where to look" says 'see agents/'

# say no, or quit: nothing changes
cli_home; fake_tool opencode; keys '\n\nn'
tf
check "wizard: no at the end changes nothing" nothing_left
cli_home; fake_tool opencode; keys 'q'
check "wizard: q stops" fails
check "wizard: q changes nothing" nothing_left

# numbered questions for a terminal without arrow keys
cli_home; fake_tool opencode; keys '\n2\n2\ny\n'; TF_PLAIN=1; export TF_PLAIN
tf
check "plain: set up with the second model" jq_is "$CONF/$OC" .model tensorfactory/deepseek/deepseek-v4.1-flash
unset TF_PLAIN

# browser sign-in: a code, the browser opened on it, the key saved privately
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\n\ny'
tf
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
  keys '\n\n\n\ny'
  tf
  TF_TTY_IN=$HOME/no-terminal
}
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
tf --help
check "usage: --help lists the exit codes" says '^Exit status: 0 .* 1 .* 2 '
check "failure: login with no terminal exits 1" [ "$(code_of login)" = 1 ]

# still waiting, then approved
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY; TF_LOGIN_INTERVAL=1
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-pending.json" "$HOME/api/v1/cli/token"
keys '\n\n\n\ny'
( sleep 2; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token" ) &
tf
wait
check "login: waits until approved" [ "$(cat "$CONF/tensorfactory/api_key")" = "$KEY" ]
TF_LOGIN_INTERVAL=0

# rate limited while polling: back off and keep waiting (a 429 has no file:// form, so a fake curl answers it once)
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
# shellcheck disable=SC2016  # the fake curl's script, expanded when it runs
printf '#!/bin/sh\ncase "$*" in *cli/token*) if [ ! -e "$HOME/limited" ]; then : > "$HOME/limited"; for a; do case $p in -o) printf "{\\"error\\":{\\"code\\":\\"rate_limited\\"}}" > "$a";; esac; p=$a; done; printf 429; exit 0; fi;; esac\nexec /usr/bin/curl "$@"\n' > "$HOME/bin/curl"
chmod +x "$HOME/bin/curl"; keys '\n\n\n\ny'
tf
check "rate limited: was limited once" [ -e "$HOME/limited" ]
check "rate limited: still signs in" [ "$(cat "$CONF/tensorfactory/api_key")" = "$KEY" ]

# denied in the browser: nothing changes
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-denied.json" "$HOME/api/v1/cli/token"
keys '\n\n\n'
check "login denied: the run stops" fails
check "login denied: says so" says 'Deny'
check "login denied: nothing of ours left" nothing_left

# no sign-in route yet: paste a key instead
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
keys '\n\n\ntf_pasted_key\n\ny'
tf
check "no route: falls back to a pasted key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_pasted_key ]
check "no route: tool set up" jq_is "$CONF/$OC" .model tensorfactory/qwen/qwen4-35b-a3b
check "no route: pasted key never printed" not_in tf_pasted_key "$HOME/out" "$HOME/tty-out"

# a sign-in page on another host is never opened: paste a key instead
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
jq '.verification_uri = "https://sign-in.example/cli" | .verification_uri_complete = "https://sign-in.example/cli?code=WXYZ-2345"' \
  "$API/cli-login.json" > "$HOME/api/v1/cli/login"
cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\ntf_pasted_key\n\ny'
tf
check "other host: browser not opened" absent "$HOME/opened"
check "other host: falls back to a pasted key" [ "$(cat "$CONF/tensorfactory/api_key")" = tf_pasted_key ]

# a key swapped in by hand after sign-in is never turned off by uninstall
cli_home; fake_tool opencode; unset TENSORFACTORY_API_KEY
cp "$API/cli-login.json" "$HOME/api/v1/cli/login"; cp "$API/cli-token-ok.json" "$HOME/api/v1/cli/token"
keys '\n\n\n\ny'
tf
printf 'tf_my_own_key' > "$CONF/tensorfactory/api_key"
tf uninstall --yes
check "swapped key: uninstall doesn't try to turn it off" not_in 'Turned off' "$HOME/out"
check "swapped key: uninstall says the signed-in key is still active" says 'key "CLI: testbox" from your browser sign-in is still active'

# login needs a terminal
cli_home
check "login without a terminal fails" fails login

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

# the wordmark: on --help and a first guided setup, on a terminal only. on_pty runs the script with its output on a real
# terminal (PTY_COLS columns, a UTF-8 locale, colour allowed whatever the caller's NO_COLOR says); the screen is in
# $HOME/tty-out and the script's exit status in PTY_RC. PTY_ENV: more settings for that run
ART='▀▀▀  ▀▀▀▀ ▀  ▀'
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
PTY_COLS=64; on_pty --help; PTY_COLS=80
check "wordmark: drawn at 64 columns, its least width" seen "$ART"
PTY_ENV='LC_ALL=C'; on_pty --help
check "wordmark: not outside a UTF-8 locale" not_in '▀' "$HOME/tty-out"
PTY_ENV='TERM=dumb'; on_pty --help
check "wordmark: not on a dumb terminal" not_in '▀' "$HOME/tty-out"
PTY_ENV=''; on_pty status
check "wordmark: status on a terminal exits 0" [ "$PTY_RC" = 0 ]
check "wordmark: not on status" not_in '▀' "$HOME/tty-out"
# the guided setup: the installer script draws it each time; a wrapper (TF_CMD) only before anything is set up
cli_home; fake_tool opencode; keys 'q'
on_pty
check "wordmark: quitting the guided setup exits 1" [ "$PTY_RC" = 1 ]
check "wordmark: the installer's guided setup draws it" seen "$ART"
check "wordmark: no second title under it" not_in 'TensorFactory setup' "$HOME/tty-out"
check "wordmark: quitting says Stopped" seen 'Stopped\.'
PTY_ENV='TF_CMD=tf'; on_pty
check "wordmark: a first setup through tf draws it" seen "$ART"
tf opencode
on_pty
check "wordmark: quitting a later setup exits 1" [ "$PTY_RC" = 1 ]
check "wordmark: a later setup through tf has the plain title" seen 'TensorFactory setup'
check "wordmark: a later setup through tf does not draw it" not_in '▀' "$HOME/tty-out"
PTY_ENV=''; on_pty
check "wordmark: the installer script still draws it later" seen "$ART"
tf uninstall --yes

done_tests
