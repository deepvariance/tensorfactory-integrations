#!/bin/sh
# Usage: curl -fsSL <url>/install.sh | sh                                   (asks what to set up)
#        curl -fsSL <url>/install.sh | sh -s -- <tool>... [--model <id>] [--yes] [--uninstall]
#        sh install.sh status | doctor | login | uninstall
# Sets up TensorFactory in coding tools, checks the setup, or takes it out again. Tools: see TOOLS below.
# shellcheck disable=SC2016  # the single-quoted strings are jq filters, expanded by jq
set -eu

BASE_URL=${TENSORFACTORY_BASE_URL:-https://api.tensorfactory.ai/v1}
CONF_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
TF_DIR=$CONF_HOME/tensorfactory
KEY_FILE=$TF_DIR/api_key
KEY_INFO=$TF_DIR/key-info
TOOLS="opencode cline kilo zed goose aider pi interpreter codex qwen crush omp hermes openclaw droid"
BEGIN_MARK='>>> tensorfactory (added by install.sh; remove with: install.sh TOOL --uninstall)'
END_MARK='<<< tensorfactory'
UA='TensorFactory-installer/2'   # the User-Agent of every request this script makes
KEYS_URL=https://tensorfactory.ai/settings/keys   # the API keys page, where a key is made or revoked
ME=${TF_CMD:-install.sh}   # how hints name this command (the npm and Python wrappers set tensorfactory)

say() { printf '%s\n' "$*"; }
# Exit codes: 0 done, 1 something failed, 2 a bad option, command, tool name or argument (bad_usage).
die() { printf 'tensorfactory: %s\n' "$*" >&2; exit 1; }
bad_usage() { printf 'tensorfactory: %s\n' "$*" >&2; exit 2; }
have() { command -v "$1" >/dev/null 2>&1; }
sum_of() { if [ -e "$1" ]; then cksum < "$1" | tr -d ' \t'; else echo absent; fi; }
# Colour only on a terminal, and never with NO_COLOR or TERM=dumb. Defined here, before the options are read: --help
# draws the wordmark.
COLOR=''
if [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ] && [ -t 1 ]; then COLOR=1; fi
paint() { if [ -n "$COLOR" ]; then printf '\033[%sm%s\033[0m' "$1" "$2"; else printf '%s' "$2"; fi; }
# The wordmark of assets/banner.png in half blocks, for --help and a first guided setup. Drawn only on a terminal at
# least as wide as it, in a UTF-8 locale (the blocks), never with TERM=dumb. The width is the terminal's own (stty on
# /dev/tty: inside $(...) stdout is a pipe); a width it can't read draws nothing. False when nothing was drawn.
banner() {
  [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] || return 1
  case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ;; *) return 1 ;; esac
  bw=$( (stty size < /dev/tty) 2>/dev/null | cut -d' ' -f2)
  case $bw in ''|*[!0-9]*) return 1 ;; esac
  [ "$bw" -ge 64 ] || return 1
  say "█        $(paint '38;5;141' '·  · ·· ·∙·∙∙:∙:::∙:') █▀▀           █"
  say '█▀▀  █▀▀█ █▀▀█ █▀▀▀ █▀▀█ █▀▀▀ █▄  ▀▀▀█ █▀▀▀ █▀▀  █▀▀█ █▀▀▀ █  █'
  say '█    █▀▀▀ █  █ ▀▀▀█ █  █ █    █   █▀▀█ █    █    █  █ █    █▄▄█'
  say '▀▀▀  ▀▀▀▀ ▀  ▀ ▀▀▀▀ ▀▀▀▀ ▀    ▀   ▀▀▀▀ ▀▀▀▀ ▀▀▀  ▀▀▀▀ ▀    ▄▄▄█'
}

name_of() {
  case $1 in
    opencode) echo OpenCode ;; cline) echo Cline ;; kilo) echo 'Kilo Code' ;; zed) echo Zed ;; goose) echo Goose ;;
    aider) echo Aider ;; pi) echo Pi ;; interpreter) echo 'Open Interpreter' ;; codex) echo 'Codex CLI' ;;
    qwen) echo 'Qwen Code' ;; crush) echo Crush ;; omp) echo 'oh-my-pi' ;;
    hermes) echo 'Hermes Agent' ;; openclaw) echo OpenClaw ;; droid) echo 'Factory Droid' ;; *) echo "$1" ;;
  esac
}

usage() {
  if banner; then say ''; fi
  cat <<EOF
Set up TensorFactory in your coding tools, check it, or take it out again.

  $ME                          ask which tools to set up (needs a terminal)
  $ME <tool>... [--model <id>] set up these tools
  $ME --yes                    set up every tool found on this computer, without asking
  $ME <tool> --uninstall       put that tool's files back the way they were
  $ME uninstall                take TensorFactory out of every tool
  $ME status                   show where TensorFactory is set up
  $ME doctor                   check the setup and offer to repair it
  $ME login                    sign in with your browser and save a new API key

Tools: $TOOLS
The API key comes from TENSORFACTORY_API_KEY, a browser sign-in, or a key you paste. It is kept in $KEY_FILE
(only you can read it).
Exit status: 0 when it worked, 1 when something failed, 2 for a bad option, command or tool name.
EOF
}

# ---------- arguments ----------
TOOL_LIST='' MODE=install MODEL='' YES='' CMD=''
while [ $# -gt 0 ]; do
  case $1 in
    --uninstall) MODE=uninstall ;;
    --model) [ $# -ge 2 ] || bad_usage "--model needs a model id"; MODEL=$2; shift ;;
    --model=*) MODEL=${1#--model=} ;;
    -y|--yes) YES=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) bad_usage "unknown option $1 (try --help)" ;;
    status|doctor|login|uninstall) [ -z "$CMD" ] || bad_usage "one command at a time, please"; CMD=$1 ;;
    *) case " $TOOLS " in *" $1 "*) ;; *) bad_usage "I don't know '$1' yet. Pick one of: $TOOLS" ;; esac
       case " $TOOL_LIST " in *" $1 "*) ;; *) TOOL_LIST="${TOOL_LIST:+$TOOL_LIST }$1" ;; esac ;;
  esac
  shift
done
[ -z "$CMD" ] || [ -z "$TOOL_LIST" ] || [ "$CMD" = uninstall ] || bad_usage "$CMD takes no tool names"

TOOL='' STATE='' MANIFEST=''
state_of() { TOOL=$1; STATE=$TF_DIR/installs/$1; MANIFEST=$STATE/manifest; }
set_up() { [ -s "$TF_DIR/installs/$1/manifest" ]; }
installed_tools() { for t in $TOOLS; do if set_up "$t"; then printf '%s ' "$t"; fi; done; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/tensorfactory.XXXXXX")
# On any exit: put the terminal back, drop temp files, and a key this run saved if no tool ended up set up with it.
# Each tool is set up in a subshell that rolls back only that tool when it stops halfway (run_tool).
cleanup() {
  tty_restore
  rm -rf "$TMP"
  if [ -n "$KEY_CREATED" ] && [ ! -d "$TF_DIR/installs" ]; then drop_key; fi
  rmdir "$TF_DIR" 2>/dev/null || true
}
# The key file is ours only if this script made it (KEY_OWNED marks that); a key the user put there stays.
KEY_CREATED=''
KEY_OWNED=$TF_DIR/.key-made-by-installer
KEEP_KEY=''
# A key with a sign-in record is turned off on TensorFactory (revoke_key). One without (pasted, from
# TENSORFACTORY_API_KEY, or a record lost before this was fixed) still works: an uninstall says so. The cleanup of a key
# this same run saved (KEY_CREATED) stays quiet.
drop_key() {
  [ -z "$KEEP_KEY" ] || return 0
  [ -e "$KEY_OWNED" ] || return 0
  if [ -s "$KEY_INFO" ]; then
    # revoke_key fails when the file no longer holds the signed-in key (swapped by hand): that key stays active
    revoke_key || say "The key \"$(sed -n 's/^key_name=//p' "$KEY_INFO")\" from your browser sign-in is still active on TensorFactory: revoke it on the API keys page ($KEYS_URL) if you no longer need it."
  elif [ -z "$KEY_CREATED" ] && [ -s "$KEY_FILE" ]; then
    say "Deleted the saved key. It is still active on TensorFactory: revoke it on the API keys page ($KEYS_URL) if you no longer need it."
  fi
  rm -f "$KEY_FILE" "$KEY_OWNED" "$KEY_INFO"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
umask 077

# ---------- the terminal ----------
# Questions are read from the terminal, never stdin (under curl | sh, stdin is this script). TF_TTY_IN and TF_TTY_OUT
# let tests drive the menus with a file of key presses.
TTY_IN=${TF_TTY_IN:-/dev/tty}
TTY_OUT=${TF_TTY_OUT:-/dev/tty}
TTY_SAVED='' TTY_OPEN='' KEYS=''
can_ask() { [ -z "$YES" ] && ( true < "$TTY_IN" ) 2>/dev/null && ( true >> "$TTY_OUT" ) 2>/dev/null; }
tty_open() {
  [ -z "$TTY_OPEN" ] || return 0
  exec 3< "$TTY_IN" 4>> "$TTY_OUT"; TTY_OPEN=1
  # Arrow keys need a raw terminal; a file of key presses (tests) reads the same way. Otherwise: numbered questions.
  KEYS=''
  if [ -z "${TF_PLAIN:-}" ]; then
    if [ -t 3 ]; then TTY_SAVED=$(stty -g <&3 2>/dev/null) && KEYS=1 || TTY_SAVED=''; else KEYS=1; fi
  fi
}
raw_on() { if [ -n "$TTY_SAVED" ]; then stty -icanon -echo min 1 time 0 <&3 2>/dev/null || :; printf '\033[?25l' >&4; fi; }
raw_off() { if [ -n "$TTY_SAVED" ]; then stty "$TTY_SAVED" <&3 2>/dev/null || :; printf '\033[?25h' >&4; fi; }
tty_restore() { if [ -n "$TTY_OPEN" ]; then raw_off; if [ -t 3 ]; then stty echo <&3 2>/dev/null || :; fi; fi; }
LIVE=''
tick() { paint 32 '✓'; }
cross() { paint 31 '✗'; }
dim() { paint 2 "$1"; }
bold() { paint 1 "$1"; }
ask_out() { printf '%s' "$*" >&4; }
# shellcheck disable=SC2088  # a literal ~ for display
tilde() { case $1 in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
tildes() { awk -v h="$HOME/" '{ while ((i = index($0, h)) > 0) $0 = substr($0, 1, i - 1) "~/" substr($0, i + length(h)); print }'; }

# key: one key press as up, down, space, enter, quit, all, or the character itself; quit at end of input
key() {
  k=$(dd bs=1 count=1 <&3 2>/dev/null | od -An -tu1 | tr -d ' \n')
  case $k in
    '') echo quit ;;
    10|13) echo enter ;;
    32) echo space ;;
    27) k2=$(dd bs=1 count=2 <&3 2>/dev/null | od -An -tu1 | tr -s ' \n' ' ')
        case $k2 in *65*) echo up ;; *66*) echo down ;; *) echo quit ;; esac ;;
    106) echo down ;; 107) echo up ;; 113|3) echo quit ;; 97) echo all ;;
    *) printf '%b\n' "\\0$(printf '%03o' "$k")" ;;
  esac
}
# ask_line <question> <default>: one line of text from the terminal, the default on an empty answer
ask_line() {
  tty_open; raw_off
  ask_out "$1 [$2]: "
  IFS= read -r ANSWER <&3 || ANSWER=''
  [ -t 3 ] || ask_out "$ANSWER
"
  [ -n "$ANSWER" ] || ANSWER=$2
}
# ask_yes <question>: true on y or Enter
ask_yes() {
  tty_open
  ask_out "$1 [Y/n] "
  if [ -n "$KEYS" ]; then
    raw_on; a=$(key); raw_off
    case $a in enter|y|Y) ask_out "yes
"; return 0 ;; *) ask_out "no
"; return 1 ;; esac
  fi
  IFS= read -r a <&3 || a=n
  case $a in ''|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

# ask_no <question>: true only on y (Enter means no)
ask_no() {
  tty_open
  ask_out "$1 [y/N] "
  # only a person at a real terminal can say yes: a file of answers (or anything not a terminal) means no
  if [ ! -t 3 ]; then ask_out "no (this needs a terminal)
"; return 1; fi
  if [ -n "$KEYS" ]; then
    raw_on; a=$(key); raw_off
    case $a in y|Y) ask_out "yes
"; return 0 ;; *) ask_out "no
"; return 1 ;; esac
  fi
  IFS= read -r a <&3 || a=n
  case $a in y|Y|yes) return 0 ;; *) return 1 ;; esac
}

# ---------- menus ----------
# Items are M_LABEL_<n>, M_NOTE_<n>, M_ON_<n> (ticked), M_LOCK_<n> (shown, can't be ticked), n = 1..M_N.
# menu <multi|single> <title>: sets PICKS to the chosen numbers (multi) or the one number (single); false on quit.
menu_add() { M_N=$((M_N + 1)); eval "M_LABEL_$M_N=\$1 M_NOTE_$M_N=\$2 M_ON_$M_N=\$3 M_LOCK_$M_N=\$4"; }
menu_reset() { M_N=0; }
# shellcheck disable=SC2154  # l, n, on and lock are set by eval
menu_row() {  # $1 n, $2 cursor
  eval "l=\$M_LABEL_$1 n=\$M_NOTE_$1 on=\$M_ON_$1 lock=\$M_LOCK_$1"
  if [ "$1" = "$2" ] && [ -n "$LIVE" ]; then c=$(paint 36 '›'); else c=' '; fi
  if [ -n "$LIVE" ]; then e='\033[2K'; else e=''; fi
  if [ "$M_KIND" = multi ]; then
    if [ -n "$lock" ]; then b='[-]'; elif [ -n "$on" ]; then b=$(paint 32 '[x]'); else b='[ ]'; fi
    printf "$e"'  %s %s %-18s %s\n' "$c" "$b" "$l" "$(dim "$n")"
  else
    printf "$e"'  %s %-34s %s\n' "$c" "$l" "$(dim "$n")"
  fi
}
menu_draw() {  # $1 cursor: show a window of at most 12 rows around it
  M_TOP=1; [ "$M_N" -le 12 ] || { M_TOP=$(($1 - 6)); [ "$M_TOP" -ge 1 ] || M_TOP=1; [ $((M_TOP + 11)) -le "$M_N" ] || M_TOP=$((M_N - 11)); }
  i=$M_TOP; M_SHOWN=0
  while [ "$i" -le "$M_N" ] && [ "$M_SHOWN" -lt 12 ]; do menu_row "$i" "$1" >&4; i=$((i + 1)); M_SHOWN=$((M_SHOWN + 1)); done
}
# shellcheck disable=SC2034  # any is read by an eval
menu() {
  M_KIND=$1; tty_open
  [ -t 4 ] && LIVE=1 || LIVE=''
  if [ "$M_KIND" = multi ]; then hint='up/down to move, space to tick, a for all, enter to go on'; else hint='up/down to move, enter to pick'; fi
  if [ -z "$KEYS" ]; then menu_plain "$2"; return; fi
  ask_out "$(bold "$2")  $(dim "$hint")
"
  cur=1
  while [ "$cur" -lt "$M_N" ] && eval "[ -n \"\$M_LOCK_$cur\" ]"; do cur=$((cur + 1)); done
  raw_on
  menu_draw "$cur"
  while :; do
    a=$(key)
    case $a in
      up) [ "$cur" -le 1 ] || cur=$((cur - 1)) ;;
      down) [ "$cur" -ge "$M_N" ] || cur=$((cur + 1)) ;;
      space) if [ "$M_KIND" = multi ] && eval "[ -z \"\$M_LOCK_$cur\" ]"; then
               if eval "[ -n \"\$M_ON_$cur\" ]"; then eval "M_ON_$cur=''"; else eval "M_ON_$cur=1"; fi; fi ;;
      all) if [ "$M_KIND" = multi ]; then
             any=''; i=1; while [ "$i" -le "$M_N" ]; do eval "[ -n \"\$M_LOCK_$i\" ] || [ -n \"\$M_ON_$i\" ] || any=1"; i=$((i + 1)); done
             i=1; while [ "$i" -le "$M_N" ]; do eval "[ -n \"\$M_LOCK_$i\" ] || M_ON_$i=\$any"; i=$((i + 1)); done; fi ;;
      enter) break ;;
      quit) raw_off; ask_out "Stopped.
"; return 1 ;;
    esac
    if [ -n "$LIVE" ]; then printf '\033[%dA' "$M_SHOWN" >&4; menu_draw "$cur"; fi
  done
  raw_off
  if [ -n "$LIVE" ]; then printf '\033[%dA' "$M_SHOWN" >&4; i=0; while [ "$i" -lt "$M_SHOWN" ]; do printf '\033[2K\n' >&4; i=$((i + 1)); done; printf '\033[%dA' "$M_SHOWN" >&4; fi
  menu_result "$cur"
}
menu_result() {  # $1 cursor: PICKS, and a one-line echo of the answer
  PICKS=''
  if [ "$M_KIND" = single ]; then PICKS=$1; eval "ask_out \"  \$(tick) \$M_LABEL_$1
\""; return 0; fi
  names=''; i=1
  while [ "$i" -le "$M_N" ]; do
    if eval "[ -n \"\$M_ON_$i\" ] && [ -z \"\$M_LOCK_$i\" ]"; then PICKS="$PICKS $i"; eval "names=\"\${names:+\$names, }\$M_LABEL_$i\""; fi
    i=$((i + 1))
  done
  ask_out "  $(tick) ${names:-none}
"
}
# menu_plain <title>: the same question as numbers, for a terminal that can't do arrow keys (or TF_PLAIN=1)
menu_plain() {
  ask_out "$1
"
  i=1; while [ "$i" -le "$M_N" ]; do
    eval "l=\$M_LABEL_$i n=\$M_NOTE_$i on=\$M_ON_$i lock=\$M_LOCK_$i"
    if [ "$M_KIND" = multi ]; then
      if [ -n "$lock" ]; then b='[-]'; elif [ -n "$on" ]; then b='[x]'; else b='[ ]'; fi
      ask_out "$(printf '  %2d) %s %-18s %s' "$i" "$b" "$l" "$n")
"
    else ask_out "$(printf '  %2d) %-34s %s' "$i" "$l" "$n")
"; fi
    i=$((i + 1))
  done
  if [ "$M_KIND" = multi ]; then
    ask_out "Numbers to tick or untick (for example: 1 3), or Enter to go on: "
    IFS= read -r a <&3 || return 1
    for x in $a; do case $x in *[!0-9]*) ;; *) if [ "$x" -ge 1 ] && [ "$x" -le "$M_N" ] && eval "[ -z \"\$M_LOCK_$x\" ]"; then
      if eval "[ -n \"\$M_ON_$x\" ]"; then eval "M_ON_$x=''"; else eval "M_ON_$x=1"; fi; fi ;; esac; done
    menu_result 1
  else
    ask_out "Number (Enter for 1): "
    IFS= read -r a <&3 || return 1
    case $a in ''|*[!0-9]*) a=1 ;; esac
    [ "$a" -ge 1 ] && [ "$a" -le "$M_N" ] || a=1
    menu_result "$a"
  fi
}

# ---------- the key ----------
own_key() {  # call before save_key (which runs in a pipe's subshell): note whether this run makes the key file
  mkdir -p "$TF_DIR"
  [ -e "$KEY_FILE" ] || { KEY_CREATED=1; : > "$KEY_OWNED"; }
}
save_key() { [ ! -e "$KEY_FILE" ] || chmod 600 "$KEY_FILE"; cat > "$KEY_FILE"; chmod 600 "$KEY_FILE"; }  # stdin: the key, readable only by you
key_ok_file() { if [ -L "$KEY_FILE" ] || { [ -e "$KEY_FILE" ] && [ ! -f "$KEY_FILE" ]; }; then die "$KEY_FILE isn't a plain file, so I won't use it."; fi; }
get_key() {
  key_ok_file
  if [ -n "${TENSORFACTORY_API_KEY:-}" ]; then
    # The same key as the saved one (tool_hints tells some tools' users to export the file): keep the file and its
    # sign-in record, so status still names the key and uninstall still turns it off.
    if [ -s "$KEY_FILE" ] && [ "$TENSORFACTORY_API_KEY" = "$(cat "$KEY_FILE")" ]; then chmod 600 "$KEY_FILE"; return; fi
    if [ -s "$KEY_INFO" ] && grep -q '^source=login' "$KEY_INFO"; then
      say "TENSORFACTORY_API_KEY holds another key, so it replaces \"$(sed -n 's/^key_name=//p' "$KEY_INFO")\" from your browser sign-in. That key is still active: revoke it on the API keys page ($KEYS_URL) if you no longer need it."
    fi
    own_key; printf '%s' "$TENSORFACTORY_API_KEY" | save_key; rm -f "$KEY_INFO"; return
  fi
  if [ -s "$KEY_FILE" ]; then chmod 600 "$KEY_FILE"; return; fi
  if [ -n "$YES" ]; then die "no API key. Set TENSORFACTORY_API_KEY, or run me without --yes to sign in with your browser."; fi
  can_ask || die "no API key. Set TENSORFACTORY_API_KEY and run me again."
  menu_reset
  menu_add 'Sign in with your browser' 'makes a new key for this computer' '' ''
  menu_add 'Paste an API key' 'from API keys in the console' '' ''
  menu single 'How do you want to sign in?' || exit 1
  if [ "$PICKS" = 1 ]; then
    if login; then return; fi
    [ "$LOGIN_RC" = 2 ] && exit 1
    ask_out "Browser sign-in isn't available right now, so paste a key instead.
"
  fi
  paste_key
}
paste_key() {
  tty_open; raw_off
  ask_out 'Paste your TensorFactory API key (it stays hidden): '
  stty -echo <&3 2>/dev/null || true
  IFS= read -r k <&3 || k=''
  stty echo <&3 2>/dev/null || true
  ask_out '
'
  [ -n "$k" ] || die "no key given."
  own_key; printf '%s' "$k" | save_key; k=''; rm -f "$KEY_INFO"
}

# ---------- browser sign-in ----------
# The device flow: ask the API for a short code, open the browser on it, and wait while the user signs in and approves.
# The key comes back once, over HTTPS, straight into the key file. The browser does the sign-in: this script never sees a
# password or an email code. LOGIN_RC: 0 signed in, 1 not available (fall back to a pasted key), 2 the user said no.
LOGIN_RC=0
post_json() {  # post_json <path> <body file> <out file>: prints the HTTP status (000 when there is none)
  curl --connect-timeout 10 --max-time 60 -sS -o "$3" -w '%{http_code}' -X POST -A "$UA" -H 'Content-Type: application/json' --data-binary "@$2" \
    "$BASE_URL/$1" 2>/dev/null || echo 000
}
open_browser() {
  if [ -n "${TF_BROWSER:-}" ]; then "$TF_BROWSER" "$1" >/dev/null 2>&1 || :; return; fi
  case $(uname -s) in
    Darwin) have open && open "$1" >/dev/null 2>&1 || : ;;
    *) if { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; } && have xdg-open; then xdg-open "$1" >/dev/null 2>&1 || :; fi ;;
  esac
}
login() {
  LOGIN_RC=1
  have curl && have jq || return 1
  host=$(hostname 2>/dev/null || uname -n); host=${host%%.*}
  machine=$(printf '%s' "$host" | tr -cd 'A-Za-z0-9._ -' | cut -c1-40)
  if can_ask; then
    ask_line 'Name for this computer (shown on the new key)' "${machine:-my-computer}"
    machine=$(printf '%s' "$ANSWER" | tr -cd 'A-Za-z0-9._ -' | cut -c1-40)
  fi
  [ -n "$machine" ] || machine=my-computer
  jq -n --arg m "$machine" '{client: "install.sh", machine: $m}' > "$TMP/login-req.json"
  post_json cli/login "$TMP/login-req.json" "$TMP/login.json" > /dev/null
  jq -e '(.device_code | type) == "string" and (.user_code | type) == "string" and (.verification_uri | type) == "string"' \
    "$TMP/login.json" > /dev/null 2>&1 || return 1
  code=$(jq -r .user_code "$TMP/login.json")
  url=$(jq -r '.verification_uri_complete // .verification_uri' "$TMP/login.json")
  # Open only TensorFactory's own sign-in page, or one on the API's host (a test server)
  origin=$(printf '%s' "$BASE_URL" | sed -n 's|^\(https\{0,1\}://[^/]*\).*|\1|p')
  case $url in https://tensorfactory.ai/*) ;; *) [ -n "$origin" ] && case $url in "$origin"/*) true ;; *) false ;; esac || return 1 ;; esac
  case $url$code in *[!A-Za-z0-9._~:/?\&=%+-]*) return 1 ;; esac
  wait_s=$(jq -r '.interval // 5 | floor' "$TMP/login.json"); wait_s=${TF_LOGIN_INTERVAL:-$wait_s}
  deadline=$(( $(date +%s) + $(jq -r '.expires_in // 600 | floor' "$TMP/login.json") ))
  jq '{device_code}' "$TMP/login.json" > "$TMP/token-req.json"
  say ''
  say "  Your code: $(bold "$code")"
  say "  Opening $url"
  say "  $(dim "If the browser doesn't open, visit that address and enter the code. Waiting for you to approve...")"
  open_browser "$url"
  quiet=''; if [ -n "$TTY_OPEN" ] && [ -t 3 ]; then quiet=1; stty -echo <&3 2>/dev/null || :; fi
  rc=0; login_poll || rc=$?
  if [ -n "$quiet" ]; then stty echo <&3 2>/dev/null || :; fi
  return "$rc"
}
# login_poll: ask every few seconds until the key comes back, the user says no, or the code expires
login_poll() {
  while [ "$(date +%s)" -lt "$deadline" ]; do
    sleep "$wait_s"
    [ "$(date +%s)" -lt "$deadline" ] || break
    http=$(post_json cli/token "$TMP/token-req.json" "$TMP/token.json")
    if [ "$http" = 429 ]; then wait_s=$((wait_s + 5)); continue; fi   # rate_limited: back off, keep waiting
    if jq -e '(.api_key | type) == "string" and (.api_key | length) > 0' "$TMP/token.json" > /dev/null 2>&1; then
      key_ok_file; own_key; jq -j .api_key "$TMP/token.json" | save_key
      jq -r '"source=login", "key_id=\(.key_id // "")", "key_name=\(.key_name // "")"' "$TMP/token.json" > "$KEY_INFO"
      printf 'when=%s\nsum=%s\n' "$(date -u +%Y-%m-%d)" "$(sum_of "$KEY_FILE")" >> "$KEY_INFO"
      rm -f "$TMP/token.json"
      say "  $(tick) Signed in. Saved a new key, \"$(sed -n 's/^key_name=//p' "$KEY_INFO")\", to $(tilde "$KEY_FILE")"
      LOGIN_RC=0; return 0
    fi
    case $(jq -r '.error // empty' "$TMP/token.json" 2>/dev/null) in
      authorization_pending|'') ;;
      slow_down) wait_s=$((wait_s + 5)) ;;
      access_denied) say "  $(cross) You chose Deny in the browser, so no key was made."; LOGIN_RC=2; return 1 ;;
      expired_token) break ;;
      *) return 1 ;;
    esac
  done
  say "  $(cross) The code expired before it was approved. Run me again for a new one."; LOGIN_RC=2; return 1
}
# revoke_key: a key this script got from a browser sign-in is turned off on TensorFactory when it goes
revoke_key() {
  # only the key that sign-in saved: if the file now holds another key, it isn't ours to turn off. Fails (1) then,
  # so drop_key can say the signed-in key is still active
  [ -s "$KEY_INFO" ] && grep -q '^source=login' "$KEY_INFO" && [ -s "$KEY_FILE" ] || return 1
  cp "$KEY_FILE" "$TMP/key-revoke"   # check and send the same bytes
  [ "$(sed -n 's/^sum=//p' "$KEY_INFO")" = "$(sum_of "$TMP/key-revoke")" ] || { rm -f "$TMP/key-revoke"; return 1; }
  n=$(sed -n 's/^key_name=//p' "$KEY_INFO")
  { printf 'Authorization: Bearer '; cat "$TMP/key-revoke"; printf '\n'; } > "$TMP/auth-revoke"; rm -f "$TMP/key-revoke"
  s=$(curl --connect-timeout 10 --max-time 60 -sS -o /dev/null -w '%{http_code}' -X DELETE -A "$UA" -H "@$TMP/auth-revoke" "$BASE_URL/keys/self" 2>/dev/null) || s=000
  rm -f "$TMP/auth-revoke"
  case $s in
    200|204) say "Turned off the key \"$n\" on TensorFactory." ;;
    *) say "The key \"$n\" is still active on TensorFactory: revoke it on the API keys page ($KEYS_URL) if you no longer need it." ;;
  esac
}

# The default model, read from /v1/models, never a fixed list: the most-run chat model that is available, calls tools and
# holds at least 64,000 tokens (what Hermes needs; coding agents fill small contexts fast), else the first such model,
# else the same without the context rule.
# With --model the list is still read, for that model's context and prices; if it can't be, the defaults stand.
CONTEXT='' PRICE_IN='' PRICE_OUT=''
read_models() {
  have curl && have jq || return 1
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  curl --connect-timeout 10 --max-time 60 -fsS -H "@$TMP/auth" -A "$UA" "$BASE_URL/models" > "$TMP/models.json" 2>/dev/null \
    && jq -e 'type == "object"' "$TMP/models.json" > /dev/null 2>&1
}
pick_model() {
  if [ -n "$MODEL" ]; then read_models || return 0
  else
    have curl || die "curl is needed to read the model list (or pass --model <id>)."
    have jq || die "jq is needed to read the model list (or pass --model <id>)."
    read_models || die "couldn't read $BASE_URL/models. Check the key and your connection."
    # Once the list says which models call tools (capabilities.tools, or a flat tools), only those qualify: agents need tools.
    # The context size is context_length, or capabilities.context in older lists.
    # Chat models: kind language or chat in `items`; a plain `data` list has no kind, so a context size marks one.
    MODEL=$(jq -r '
      def tools: (try .capabilities.tools catch null) as $c | if ($c | type) == "boolean" then $c else .tools == true end;
      def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
      def chat: if has("kind") then .kind == "language" or .kind == "chat"
        else .context_length != null or (try (.capabilities.context != null) catch false) end;
      def ready: (.status | if . == null then "available" else . end) == "available";
      def roomy: ((.context_length // (try .capabilities.context catch null)) | numbers) >= 64000;
      [(.items // .data // [])[] | objects | select(chat and ready)] as $all
      | (if any($all[]; flagged) then [$all[] | select(tools)] else $all end) as $tooled
      | ($tooled | map(.id)) as $ok | ([$tooled[] | select(roomy)] | map(.id)) as $big
      | def first_of($ids): [(.most_run // [])[] | select(. as $m | $ids | index($m))] + $ids;
        (first_of($big) + first_of($ok))[0] // empty' "$TMP/models.json")
    [ -n "$MODEL" ] || die "the model list has no chat model I can set up. Pass --model <id>."
  fi
  PRICE_IN=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.input
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  PRICE_OUT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.output
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  CONTEXT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | (.context_length // (try .capabilities.context catch null))
    | numbers | floor | select(. > 0)][0] // empty' "$TMP/models.json" 2>/dev/null) || :
}
# Model ids and the URL go into JSON and YAML as text, so only plain characters are allowed.
safe() { case $2 in ''|*[!A-Za-z0-9._:/@%+=~-]*) die "$1 '$2' has characters I won't write into a settings file.";; esac; }
# The key file's path goes into TOML, YAML, bash and shell-command strings: no quotes, backslashes, $, backticks, # or control characters.
safe_path() { case $1 in *[\'\"\\\$\`#]*|*[![:print:]]*) die "the path $1 has characters I won't write into a settings file.";; esac; }

# ---------- files, backups and the manifest ----------
# manifest lines: <path> <tab> absent|<backup file> <tab> <checksum after install> <tab> kind
# kind: "json <paths>" (the JSON key paths install set), "mark" (marked text blocks) or "own" (a file wholly ours).
# A path entry {"in": <path>, "id": <id>} means one element of the array at <path>: the element whose .id is <id>
# (or whose field named by "key" is <id>).
remember() {  # $1 path, $2 kind: back the file up before the first change
  case $1 in *"	"*|*"
"*) die "$1: I can't track a path with a tab or line break in it." ;; esac
  awk -F '\t' -v p="$1" '$1 == p { f = 1 } END { exit !f }' "$MANIFEST" 2>/dev/null && return
  mkdir -p "$STATE/backup"
  if [ -e "$1" ]; then
    n=$(($(wc -l < "$MANIFEST" 2>/dev/null || echo 0) + 1))
    cp -p "$1" "$STATE/backup/$n"; printf '%s\t%s\t-\t%s\n' "$1" "$STATE/backup/$n" "$2" >> "$MANIFEST"
  else
    printf '%s\tabsent\t-\t%s\n' "$1" "$2" >> "$MANIFEST"
  fi
}
seal() {  # record each file's checksum once every change is in
  : > "$TMP/m"
  while IFS='	' read -r p b _ k; do printf '%s\t%s\t%s\t%s\n' "$p" "$b" "$(sum_of "$p")" "$k" >> "$TMP/m"; done < "$MANIFEST"
  cp "$TMP/m" "$MANIFEST"
}
# put <file>: write stdin to the file in one step (a temp file beside it, then a rename), keeping its mode.
# A symlinked file (a dotfiles repo) is written through the link instead, so the link stays.
put() {
  d=$(dirname "$1"); mkdir -p "$d"
  if [ -L "$1" ]; then cat > "$1"; return; fi
  t=$(mktemp "$d/.tensorfactory.XXXXXX")
  if [ -e "$1" ]; then cp -p "$1" "$t"; fi
  if cat > "$t" && mv -f "$t" "$1"; then return; fi
  rm -f "$t"; die "couldn't write $1"
}

# jq_set <file> <paths> <filter> [jq args...]: apply a jq filter to a JSON file (missing file = {}); refuse anything jq
# can't parse. <paths> is a JSON list of the key paths the filter sets: a later undo puts exactly those back.
jq_set() {
  f=$1; paths=$2; filter=$3; shift 3
  have jq || die "jq is needed for $TOOL's settings. Install jq and run me again."
  if [ -s "$f" ]; then
    jq . "$f" > /dev/null 2>&1 || die "$f has comments or isn't plain JSON, so I won't touch it. Add TensorFactory by hand: see the README."
    src=$f
  else
    echo '{}' > "$TMP/empty.json"; src=$TMP/empty.json
  fi
  remember "$f" "json $paths"
  jq --rawfile key "$KEY_FILE" --arg base "$BASE_URL" --arg model "$MODEL" --arg keyfile "$KEY_FILE" \
     --argjson context "${CONTEXT:-32768}" "$@" \
     '($key | rtrimstr("\n")) as $key | '"$filter" "$src" > "$TMP/out.json"
  put "$f" < "$TMP/out.json"
}

# mark_insert <file> <block file> <after-pattern>: put a marked block after the first line matching the pattern
mark_insert() {
  remember "$1" mark
  awk -v pat="$3" -v blk="$2" -v b="$4" -v e="$5" '
    !done && $0 ~ pat { print; print b; while ((getline l < blk) > 0) print l; print e; done = 1; next } { print }
    END { if (!done) exit 3 }' "$1" > "$TMP/out" || die "couldn't find where to add TensorFactory in $1. Add it by hand: see the README."
  put "$1" < "$TMP/out"
}

# ---------- one function per tool ----------
oc_filter='
  if has("providers") then
    .providers.tensorfactory = {name: "TensorFactory", package: "@opencode/ai/providers/openai-compatible",
      settings: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: {($model): {name: $model}}}
  else
    .provider.tensorfactory = {npm: "@ai-sdk/openai-compatible", name: "TensorFactory",
      options: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: {($model): {name: $model}}}
  end
  | .model = ("tensorfactory/" + $model)'

json_of() {  # the tool's JSON(C) config: an existing .jsonc wins, else .json
  if [ -e "$1.jsonc" ] && [ ! -e "$1.json" ]; then echo "$1.jsonc"; else echo "$1.json"; fi
}

OC_PATHS='[["provider","tensorfactory"],["providers","tensorfactory"],["model"]]'
install_opencode() { jq_set "$(json_of "$CONF_HOME/opencode/opencode")" "$OC_PATHS" "$oc_filter"; }
install_kilo()     { jq_set "$(json_of "$CONF_HOME/kilo/kilo")" "$OC_PATHS" "$oc_filter"; }

CLINE_DIR=${CLINE_DATA_DIR:-${CLINE_DIR:-$HOME/.cline}/data}
install_cline() {
  jq_set "$CLINE_DIR/settings/providers.json" '[["providers","openai-compatible"],["lastUsedProvider"]]' '
    .version //= 1 | .modes //= {} | .providers //= {}
    | .providers["openai-compatible"] = {settings: {provider: "openai-compatible", apiKey: $key, model: $model, baseUrl: $base},
        updatedAt: (now | todate), tokenSource: "manual"}
    | .lastUsedProvider = "openai-compatible"'
  # The VS Code extension reads its own chosen provider first; switch it only where it already keeps one.
  if [ -s "$CLINE_DIR/globalState.json" ]; then
    jq_set "$CLINE_DIR/globalState.json" \
      '[["actModeApiProvider"],["planModeApiProvider"],["openAiBaseUrl"],["actModeOpenAiModelId"],["planModeOpenAiModelId"]]' \
      '.actModeApiProvider = "openai" | .planModeApiProvider = "openai" | .openAiBaseUrl = $base
      | .actModeOpenAiModelId = $model | .planModeOpenAiModelId = $model'
  fi
  if [ -s "$CLINE_DIR/secrets.json" ]; then jq_set "$CLINE_DIR/secrets.json" '[["openAiApiKey"]]' '.openAiApiKey = $key'; fi
}

ZED_FILE=$CONF_HOME/zed/settings.json
install_zed() {
  if [ -e "$ZED_FILE" ] && grep -q '"language_models"' "$ZED_FILE"; then
    die "$ZED_FILE already has a language_models section, so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  {
    printf '  "language_models": { "openai_compatible": { "tensorfactory": {\n'
    printf '    "api_url": "%s",\n' "$BASE_URL"
    printf '    "available_models": [ { "name": "%s", "display_name": "%s (TensorFactory)", "max_tokens": %s,\n' "$MODEL" "$MODEL" "${CONTEXT:-32768}"
    printf '      "capabilities": { "tools": true, "images": false, "parallel_tool_calls": false, "prompt_cache_key": false } } ] } } },\n'
    if ! { [ -e "$ZED_FILE" ] && grep -q '"agent"' "$ZED_FILE"; }; then
      printf '  "agent": { "default_model": { "provider": "tensorfactory", "model": "%s" } },\n' "$MODEL"
    fi
  } > "$TMP/zed"
  if [ ! -s "$ZED_FILE" ]; then
    remember "$ZED_FILE" mark
    { echo '{'; echo "  // $BEGIN_MARK"; cat "$TMP/zed"; echo "  // $END_MARK"; echo '}'; } | put "$ZED_FILE"
  else
    mark_insert "$ZED_FILE" "$TMP/zed" '^[[:space:]]*[{][[:space:]]*$' "  // $BEGIN_MARK" "  // $END_MARK"
  fi
}

GOOSE_DIR=$CONF_HOME/goose
install_goose() {
  f=$GOOSE_DIR/custom_providers/tensorfactory.json
  remember "$f" own
  printf '{\n  "name": "tensorfactory",\n  "engine": "openai",\n  "display_name": "TensorFactory",\n  "api_key_env": "TENSORFACTORY_API_KEY",\n  "base_url": "%s/chat/completions",\n  "models": [{ "name": "%s", "context_limit": %s }],\n  "supports_streaming": true,\n  "requires_auth": true\n}\n' \
    "$BASE_URL" "$MODEL" "${CONTEXT:-32768}" | put "$f"
  c=$GOOSE_DIR/config.yaml
  if [ -e "$c" ] && grep -Eq '^(active_provider|GOOSE_PROVIDER):' "$c"; then
    GOOSE_HINT="Goose already has a default provider; pick TensorFactory with: goose configure"
    return
  fi
  remember "$c" mark
  { cat_nl "$c"; printf '# %s\nGOOSE_PROVIDER: tensorfactory\nGOOSE_MODEL: "%s"\n# %s\n' "$BEGIN_MARK" "$MODEL" "$END_MARK"; } > "$TMP/g"
  put "$c" < "$TMP/g"
}

# oh-my-pi: a provider in ~/.omp/agent/models.yml (its key read from the key file), and the default model in config.yml
# when none is set. Both are YAML, so our lines go in as a marked block; anything unusual is refused, not guessed at.
OMP_DIR=${TF_OMP_DIR:-$HOME/.omp/agent}
yml_of() { if [ -e "$1.yaml" ] && [ ! -e "$1.yml" ]; then echo "$1.yaml"; else echo "$1.yml"; fi; }
# yml_plain <file>: no document markers and no quoted, anchored, tagged or merged top-level keys (a missing file is plain)
yml_plain() { ! { [ -e "$1" ] && grep -Eq '^(---|[.][.][.])([[:space:]]|$)|^["'"'"'&*!?<]|^[^#[:space:]][^:]*:[[:space:]]*[&*!]' "$1"; }; }
# yml_indent <file> <top-level key>: the indent of that key's first child line, or two spaces
yml_indent() {
  i=$(awk -v k="$2:" 'f && /^[[:space:]]+[^[:space:]#]/ { match($0, /^[[:space:]]+/); print substr($0, 1, RLENGTH); exit }
    index($0, k) == 1 { f = 1; next } f && /^[^[:space:]#]/ { exit }' "$1" 2>/dev/null)  || i=''
  printf '%s' "${i:-  }"
}
install_omp() {
  safe_path "$KEY_FILE"
  m=$(yml_of "$OMP_DIR/models")
  by_hand="Add TensorFactory by hand: see agents/oh-my-pi/README.md."
  yml_plain "$m" || die "$m uses YAML I won't edit by line (document markers, anchors, tags or quoted keys). $by_hand"
  if has_key "$m" '^[[:space:]]+tensorfactory:'; then die "$m already has a tensorfactory provider. $by_hand"; fi
  if has_key "$m" '^providers:[[:space:]]*[^[:space:]#]'; then die "$m writes providers on one line, so I won't touch it. $by_hand"; fi
  ind=$(yml_indent "$m" providers)
  case $ind in *"	"*) die "$m is indented with tabs, so I won't touch it. $by_hand" ;; esac
  { printf '%stensorfactory:\n' "$ind"
    printf '%s  baseUrl: %s\n%s  api: openai-completions\n' "$ind" "$BASE_URL" "$ind"
    printf "%s  apiKey: \"!cat '%s'\"\n" "$ind" "$KEY_FILE"
    printf '%s  models:\n%s    - id: %s\n%s      contextWindow: %s\n%s      maxTokens: 8192\n' \
      "$ind" "$ind" "$MODEL" "$ind" "${CONTEXT:-32768}" "$ind"
    printf '%s      compat:\n%s        maxTokensField: max_tokens\n' "$ind" "$ind"; } > "$TMP/omp"
  if has_key "$m" '^providers:'; then
    mark_insert "$m" "$TMP/omp" '^providers:' "$ind# $BEGIN_MARK" "$ind# $END_MARK"
  else
    { echo 'providers:'; cat "$TMP/omp"; } | append_block "$m"
  fi
  c=$(yml_of "$OMP_DIR/config")
  OMP_HINT="oh-my-pi already has a default model; start it with: omp --model tensorfactory/$MODEL"
  ind=$(yml_indent "$c" modelRoles)
  if ! yml_plain "$c" || has_key "$c" '^modelRoles:[[:space:]]*[^[:space:]#]'; then return 0; fi
  case $ind in *"	"*) return 0 ;; esac
  if awk -v k="modelRoles:" -v d="${ind}default:" 'index($0, k) == 1 { f = 1; next } f && /^[^[:space:]#]/ { f = 0 }
      f && index($0, d) == 1 { found = 1 } END { exit !found }' "$c" 2>/dev/null; then return 0; fi
  OMP_HINT=''
  if has_key "$c" '^modelRoles:'; then
    printf '%sdefault: tensorfactory/%s\n' "$ind" "$MODEL" > "$TMP/ompc"
    mark_insert "$c" "$TMP/ompc" '^modelRoles:' "$ind# $BEGIN_MARK" "$ind# $END_MARK"
  else
    printf 'modelRoles:\n  default: tensorfactory/%s\n' "$MODEL" | append_block "$c"
  fi
}

# Hermes Agent: a model block in ~/.hermes/config.yaml and the key in ~/.hermes/.env, where Hermes keeps provider keys.
# Hermes refuses a context under 64,000 tokens at startup, so such a model is refused here first.
HERMES_DIR=${HERMES_HOME:-$HOME/.hermes}
install_hermes() {
  [ "${CONTEXT:-32768}" -ge 64000 ] || die "Hermes needs a model with at least 64,000 tokens of context; $MODEL has ${CONTEXT:-32768}. Pick another with --model <id>."
  c=$HERMES_DIR/config.yaml
  if has_key "$c" '^model:'; then die "$c already has a model block. Pick TensorFactory with: hermes model (values in agents/hermes-agent/README.md)"; fi
  yml_plain "$c" || die "$c uses YAML I won't edit by line. Add TensorFactory by hand: see agents/hermes-agent/README.md."
  printf 'model:\n  default: %s\n  provider: custom\n  base_url: %s\n  key_env: TENSORFACTORY_API_KEY\n  context_length: %s\n' \
    "$MODEL" "$BASE_URL" "${CONTEXT:-32768}" | append_block "$c"
  e=$HERMES_DIR/.env
  if has_key "$e" '^[[:space:]]*(export[[:space:]]+)?TENSORFACTORY_API_KEY='; then   # theirs: leave it, but say if others can read it
    if [ -n "$(find "$e" \( -perm -004 -o -perm -040 \))" ]; then HERMES_HINT="$e holds your key and others can read it: chmod 600 $e"; fi
    return 0
  fi
  { printf 'TENSORFACTORY_API_KEY='; cat "$KEY_FILE"; printf '\n'; } | append_block "$e"
  chmod 600 "$e"
}

# OpenClaw: a provider and the default model in ~/.openclaw/openclaw.json (plain JSON only: a JSON5 file is refused).
OPENCLAW_DIR=${OPENCLAW_STATE_DIR:-$HOME/.openclaw}
install_openclaw() {
  jq_set "$OPENCLAW_DIR/openclaw.json" '[["models","providers","tensorfactory"],["agents","defaults","model","primary"]]' '
    .models.providers.tensorfactory = {baseUrl: $base, apiKey: "${TENSORFACTORY_API_KEY}", api: "openai-completions",
      models: [{id: $model, name: ($model + " (TensorFactory)"), contextWindow: $context, maxTokens: 8192}]}
    | .agents.defaults.model.primary = ("tensorfactory/" + $model)'
}

# Factory Droid: one entry in customModels of ~/.factory/settings.json. Its window leaves room for the answer, and when
# that is under Droid's 250,000-token compaction default (and no limit is set), the limit is lowered to 80% of it.
FACTORY_DIR=$HOME/.factory
install_droid() {
  f=$FACTORY_DIR/settings.json
  [ "${CONTEXT:-32768}" -gt 16384 ] || die "Droid needs a model with more than 16,384 tokens of context; $MODEL has ${CONTEXT:-32768}. Pick another with --model <id>."
  paths=$(jq -nc --arg m "$MODEL" '[{in: ["customModels"], key: "model", id: $m}]')
  limit=$(( ${CONTEXT:-32768} - 8192 ))
  if [ "$limit" -lt 250000 ] && ! { [ -s "$f" ] && jq -e 'has("compactionTokenLimit")' "$f" > /dev/null 2>&1; }; then
    paths=$(printf '%s' "$paths" | jq -c '. + [["compactionTokenLimit"]]')
    compact=$((limit * 4 / 5))
  else compact=''; fi
  jq_set "$f" "$paths" '
    .customModels = ([(.customModels // [])[] | select(.model != $model)]
      + [{model: $model, displayName: ($model + " (TensorFactory)"), baseUrl: $base, apiKey: "${TENSORFACTORY_API_KEY}",
          provider: "generic-chat-completion-api", maxOutputTokens: 8192, maxContextLimit: $limit}])
    | if $compact != "" then .compactionTokenLimit = ($compact | tonumber) else . end' \
    --argjson limit "$limit" --arg compact "$compact"
}

# cat_nl <file>: print the file (if any), ending it with a line break when its last line has none
cat_nl() { if [ -s "$1" ]; then cat "$1"; [ -z "$(tail -c 1 "$1")" ] || echo; fi; }
# append_block <file>: add stdin to the end of the file as a marked block (comment prefix "#")
append_block() {
  remember "$1" mark
  { cat_nl "$1"; echo "# $BEGIN_MARK"; cat; echo "# $END_MARK"; } > "$TMP/blk"
  put "$1" < "$TMP/blk"
}
# has_key <file> <regex>: the file exists and a line matches
has_key() { [ -e "$1" ] && grep -Eq "$2" "$1"; }

# Aider: config keys in ~/.aider.conf.yml, the key in our own env file (Aider loads a config-named env-file last, so the
# user's OPENAI_API_KEY elsewhere is untouched), the context size in ~/.aider.model.metadata.json.
install_aider() {
  c=$HOME/.aider.conf.yml
  if has_key "$c" '^(model|openai-api-base|openai-api-key|env-file|api-key):'; then
    die "$c already sets a model, base URL, key or env-file, so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  safe_path "$TF_DIR"
  e=$TF_DIR/aider.env
  remember "$e" own
  { printf 'OPENAI_API_KEY='; cat "$KEY_FILE"; printf '\n'; } | put "$e"; chmod 600 "$e"
  printf 'model: openai/%s\nopenai-api-base: %s\nenv-file: %s\n' "$MODEL" "$BASE_URL" "$e" | append_block "$c"
  jq_set "$HOME/.aider.model.metadata.json" "[[\"openai/$MODEL\"]]" '
    .["openai/" + $model] = ({max_input_tokens: $context, max_tokens: 8192, max_output_tokens: 8192,
      litellm_provider: "openai", mode: "chat"}
      + (if $pin != "" then {input_cost_per_token: (($pin | tonumber) / 1e6), output_cost_per_token: (($pout | tonumber) / 1e6)} else {} end))' \
    --arg pin "$PRICE_IN" --arg pout "${PRICE_OUT:-0}"
}

# Pi: a provider in <agent-dir>/models.json that runs "cat" on the key file, and the default in settings.json.
PI_DIR=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}
install_pi() {
  safe_path "$KEY_FILE"
  jq_set "$PI_DIR/models.json" '[["providers","tensorfactory"]]' '
    .providers.tensorfactory = {baseUrl: $base, api: "openai-completions", apiKey: ("!cat \u0027" + $keyfile + "\u0027"),
      models: [{id: $model, contextWindow: $context}]}'
  jq_set "$PI_DIR/settings.json" '[["defaultProvider"],["defaultModel"]]' '.defaultProvider = "tensorfactory" | .defaultModel = $model'
}

# Codex-style config.toml (Codex CLI and its fork Open Interpreter): root keys must come before the first table,
# so they go in a block at the top, and the provider tables in a block at the end. The key is read by a command.
# toml_install <file> <root keys we write, as an awk alternation> <wire_api> <extra root lines>
toml_install() {
  c=$1
  if [ -e "$c" ] && awk -v k="^[[:space:]]*($2)[[:space:]]*=" '/^[[:space:]]*\[/ { exit } $0 ~ k { f = 1 } END { exit !f }' "$c"; then
    die "$c already sets one of $(echo "$2" | tr '|' ' '), so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  if has_key "$c" '^[[:space:]]*\[model_providers\.tensorfactory'; then die "$c already has a tensorfactory provider."; fi
  safe_path "$KEY_FILE"
  remember "$c" mark
  {
    echo "# $BEGIN_MARK"; printf 'model_provider = "tensorfactory"\nmodel = "%s"\n%s\n' "$MODEL" "$4"; echo "# $END_MARK"
    cat_nl "$c"
    echo "# $BEGIN_MARK"
    printf '[model_providers.tensorfactory]\nname = "TensorFactory"\nbase_url = "%s"\nwire_api = "%s"\n\n' "$BASE_URL" "$3"
    printf '[model_providers.tensorfactory.auth]\ncommand = "cat"\nargs = ["%s"]\n' "$KEY_FILE"
    echo "# $END_MARK"
  } > "$TMP/toml"
  put "$c" < "$TMP/toml"
}

# Open Interpreter speaks Chat Completions to us. harness = "" keeps its own harness: it guesses one from the
# model id (DeepSeek gets claude-code-bare), and those fail on chat.
install_interpreter() {
  toml_install "${INTERPRETER_HOME:-$HOME/.openinterpreter}/config.toml" 'model|model_provider|profile|harness' chat 'harness = ""'
}

# Codex CLI speaks the Responses API; model_context_window tells it the size of a model it has no metadata for.
install_codex() {
  toml_install "${CODEX_HOME:-$HOME/.codex}/config.toml" 'model|model_provider|profile|model_context_window' responses \
    "model_context_window = ${CONTEXT:-32768}"
}

# Qwen Code: an OpenAI-compatible model in ~/.qwen/settings.json, its key read from TENSORFACTORY_API_KEY.
install_qwen() {
  jq_set "${QWEN_HOME:-$HOME/.qwen}/settings.json" \
    "[{\"in\":[\"modelProviders\",\"openai\"],\"id\":\"$MODEL\"},[\"security\",\"auth\",\"selectedType\"],[\"model\",\"name\"]]" '
    .modelProviders.openai = ([{id: $model, name: ($model + " (TensorFactory)"), envKey: "TENSORFACTORY_API_KEY", baseUrl: $base,
        generationConfig: {contextWindowSize: $context}}] + ((.modelProviders.openai // []) | map(select(.id != $model))))
    | .security.auth.selectedType = "openai" | .model.name = $model'
}

# Crush: the bash config crushrc (the key read with cat each run); a user still on the old crush.json gets JSON instead.
CRUSH_DIR=${CRUSH_GLOBAL_CONFIG:-$CONF_HOME/crush}
install_crush() {
  safe_path "$KEY_FILE"
  if [ -e "$CRUSH_DIR/crush.json" ] && [ ! -e "$CRUSH_DIR/crushrc" ]; then
    jq_set "$CRUSH_DIR/crush.json" '[["providers","tensorfactory"],["models","large"],["models","small"]]' '
      .providers.tensorfactory = {name: "TensorFactory", type: "openai-compat", base_url: $base,
        api_key: ("$(cat \u0027" + $keyfile + "\u0027)"),
        models: [{id: $model, name: $model, context_window: $context, default_max_tokens: 8192}]}
      | .models.large = {provider: "tensorfactory", model: $model} | .models.small = {provider: "tensorfactory", model: $model}'
    return
  fi
  if has_key "$CRUSH_DIR/crushrc" 'provider add tensorfactory'; then die "$CRUSH_DIR/crushrc already adds a tensorfactory provider."; fi
  {
    printf 'provider add tensorfactory --type completions --base-url "%s" --api-key "$(cat %s)"\n' "$BASE_URL" "'$KEY_FILE'"
    printf 'model add tensorfactory/%s --name "%s" --context-window %s --default-max-tokens 8192\n' "$MODEL" "$MODEL" "${CONTEXT:-32768}"
    printf 'model large tensorfactory/%s\nmodel small tensorfactory/%s\n' "$MODEL" "$MODEL"
  } | append_block "$CRUSH_DIR/crushrc"
}

# ---------- uninstall ----------
# Surgical undo when someone changed a file after install: JSON gets our keys back to their old values; marked text loses its block.
undo_json() {  # $1 file, $2 backup or absent, $3 the JSON list of key paths install set
  if [ "$2" = absent ]; then echo '{}' > "$TMP/old.json"; else cp "$2" "$TMP/old.json"; fi
  jq --slurpfile old "$TMP/old.json" --argjson paths "$3" '
    def had($p): $old[0] | any(paths; . == $p);
    def back($p): if had($p) then setpath($p; $old[0] | getpath($p)) else delpaths([$p]) end;
    def prune($p): reduce range(($p | length) - 1; 0; -1) as $i (.;
      if (try getpath($p[:$i]) catch null) == {} and (had($p[:$i]) | not) then delpaths([$p[:$i]]) else . end);
    def drop($p; $k; $id):   # take our element out of the array, put back the one it replaced, keep what the user added
      ([$old[0] | try getpath($p)[] catch empty | select(type == "object" and .[$k] == $id)]) as $was
      | ([try getpath($p)[] catch empty | select((type == "object" and .[$k] == $id) | not)]) as $rest
      | if had($p) or ($rest | length) > 0 then setpath($p; $was + $rest) else delpaths([$p]) end;
    reduce $paths[] as $e (.; if ($e | type) == "object" then drop($e.in; $e.key // "id"; $e.id) | prune($e.in) else back($e) | prune($e) end)
  ' "$1" > "$TMP/out.json" && put "$1" < "$TMP/out.json"
}
undo_mark() {  # remove every marked block; refuse when a begin and end don't pair up
  if awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
      index($0, b) { if (open) bad = 1; open = 1; n++; next }
      index($0, e) { if (!open) bad = 1; open = 0; next }
      !open { print }
      END { if (open || bad || !n) exit 3 }' "$1" > "$TMP/out"; then
    put "$1" < "$TMP/out"
  else
    say "The TensorFactory block in $1 isn't intact, so I left that file alone. Remove it by hand."; return 1
  fi
}

undo_files() {  # put back every file in the manifest; sets $kept to the files that changed since setup
  kept=''
  while IFS='	' read -r p b s k; do
    if [ "$(sum_of "$p")" = "$s" ]; then           # untouched since install: put the original bytes back
      if [ "$b" = absent ]; then rm -f "$p"; else cp -p "$b" "$p"; fi
    elif [ -e "$p" ]; then                        # changed since: take out only what we added, keep the backup
      case $k in
        own) kept="$kept
  $p (you edited it after setup, so it stays; delete it if you don't need it)" ;;
        json*) have jq || die "jq is needed to undo $p"; undo_json "$p" "$b" "${k#json }" ;;
        *) undo_mark "$p" || kept="$kept
  $p (left as it is)" ;;
      esac
      [ "$b" = absent ] || kept="$kept
  $p (your copy from before: $b)"
    fi
  done < "$MANIFEST"
}

uninstall() {
  if [ ! -s "$MANIFEST" ]; then
    say "TensorFactory isn't set up in $TOOL by this script."; rm -rf "$STATE"
  else
    undo_files
    if [ -n "$kept" ]; then
      rm -f "$MANIFEST" "$STATE/info"; say "Took TensorFactory out of $TOOL. These files changed after setup, so I removed only our lines:$kept"
    else
      rm -rf "$STATE"; say "Took TensorFactory out of $TOOL. Every file is back the way it was."
    fi
  fi
  rmdir "$TF_DIR/installs" 2>/dev/null || true
  if [ ! -d "$TF_DIR/installs" ]; then drop_key; rmdir "$TF_DIR" 2>/dev/null || true; fi
}

# ---------- finding the tools ----------
# found <tool>: why we think the tool is on this computer (a command, an app, a VS Code extension or its config), or false
vsc_ext() {  # a VS Code-family extension folder whose name starts with $1
  for d in "$HOME/.vscode/extensions" "$HOME/.vscode-insiders/extensions" "$HOME/.cursor/extensions" \
           "$HOME/.windsurf/extensions" "$HOME/.vscode-oss/extensions" "$HOME/.vscode-server/extensions"; do
    for e in "$d/$1"-*; do if [ -d "$e" ]; then echo "VS Code extension"; return 0; fi; done
  done
  return 1
}
cmd_or_dir() {  # $1 command, $2 folder
  if have "$1"; then echo "$1 command"
  elif [ -d "$2" ]; then case $2 in "$HOME"/*) echo "settings in ~/${2#"$HOME"/}" ;; *) echo "settings in $2" ;; esac
  else return 1; fi
}
found() {
  case $1 in
    opencode) cmd_or_dir opencode "$CONF_HOME/opencode" ;;
    kilo) cmd_or_dir kilo "$CONF_HOME/kilo" || vsc_ext kilocode.kilo-code ;;
    cline) cmd_or_dir cline "${CLINE_DIR%/data}" || vsc_ext saoudrizwan.claude-dev ;;
    zed) cmd_or_dir zed "$CONF_HOME/zed" || { [ -d "${TF_APPS:-/Applications}/Zed.app" ] && echo 'Zed app'; } ;;
    goose) cmd_or_dir goose "$GOOSE_DIR" ;;
    aider) cmd_or_dir aider "$HOME/.aider" ;;
    pi) cmd_or_dir pi "$PI_DIR" ;;
    interpreter) cmd_or_dir interpreter "${INTERPRETER_HOME:-$HOME/.openinterpreter}" ;;
    codex) cmd_or_dir codex "${CODEX_HOME:-$HOME/.codex}" ;;
    qwen) cmd_or_dir qwen "${QWEN_HOME:-$HOME/.qwen}" ;;
    crush) cmd_or_dir crush "$CRUSH_DIR" ;;
    omp) cmd_or_dir omp "$OMP_DIR" ;;
    hermes) cmd_or_dir hermes "$HERMES_DIR" ;;
    openclaw) cmd_or_dir openclaw "$OPENCLAW_DIR" ;;
    droid) cmd_or_dir droid "$FACTORY_DIR" ;;
    *) return 1 ;;
  esac
}
# install_cmd <tool>: the tool's own install command, from its official docs (read 2026-12-08), for what this computer
# has; nothing when it needs something missing. The sources are in docs/installers.md. Only run on a yes, never with --yes.
install_cmd() {
  case $1 in
    opencode) have bash && echo 'curl -fsSL https://opencode.ai/v2/install | bash' ;;
    cline) have npm && echo 'npm i -g cline' ;;
    kilo) have bash && echo 'curl -fsSL https://kilo.ai/cli/install | bash' ;;
    zed) echo 'curl -f https://zed.dev/install.sh | sh' ;;
    goose) have bash && echo 'curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh | bash' ;;
    aider) echo 'curl -LsSf https://aider.chat/install.sh | sh' ;;
    pi) echo 'curl -fsSL https://pi.dev/install.sh | sh' ;;
    interpreter) echo 'curl -fsSL https://www.openinterpreter.com/install | sh' ;;
    codex) echo 'curl -fsSL https://chatgpt.com/codex/install.sh | sh' ;;
    qwen) if have npm; then echo 'npm install -g @qwen-code/qwen-code@latest'
          elif have bash; then echo 'curl -fsSL https://qwen-code-assets.oss-cn-hangzhou.aliyuncs.com/installation/install-qwen-standalone.sh | bash'; fi ;;
    crush) if have brew; then echo 'brew install charmbracelet/tap/crush'; elif have npm; then echo 'npm install -g @charmland/crush'; fi ;;
    omp) echo 'curl -fsSL https://omp.sh/install | sh' ;;
    hermes) have bash && echo 'curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash' ;;
    openclaw) have bash && echo 'curl -fsSL https://openclaw.ai/install.sh | bash' ;;
    droid) echo 'curl -fsSL https://app.factory.ai/cli | sh' ;;
  esac
}
# Another project's installer runs without TENSORFACTORY_API_KEY in its environment.
# run_installer <command>: "curl ... <url> | sh|bash" downloads first, so a failed download fails (sh has no pipefail);
# any other command (npm, brew) runs as written
run_installer() {
  ( unset TENSORFACTORY_API_KEY
    case $1 in
      curl\ *'|'\ sh|curl\ *'|'\ bash)
        u=''; for w in ${1%%|*}; do case $w in https://*) u=$w ;; esac; done
        [ -n "$u" ] || exit 1
        curl --connect-timeout 10 --max-time 300 -fsSL -A "$UA" "$u" -o "$TMP/installer" || exit 1
        exec "${1##*| }" "$TMP/installer" ;;
      *) exec sh -c "$1" ;;
    esac )
}
# offer_install <tool>: show the tool's own installer and run it on a clear yes. Its settings are set up either way.
offer_install() {
  c=$(install_cmd "$1") || c=''
  n=$(name_of "$1")
  if [ -z "$c" ]; then say "  $(dim "$n isn't installed, and I can't install it here: see agents/$1/ for how.")"; return 0; fi
  say "  $n isn't installed. Its own installer runs:"
  say "    $(bold "$c")"
  if ! ask_no "  Install $n now?"; then say "  $(dim "Skipped. Install it later with the command above.")"; return 0; fi
  set +e; run_installer "$c" < /dev/null; rc=$?; set -e
  if [ "$rc" -eq 0 ]; then say "  $(tick) Installed $n"
  else say "  $(cross) $n's installer stopped (exit $rc). Its settings are set up anyway; run the command above to try again."; fi
}

found_not_set_up() { for t in $TOOLS; do if ! set_up "$t" && found "$t" > /dev/null; then printf '%s ' "$t"; fi; done; }

# ---------- one tool ----------
tool_hints() {
  say "TensorFactory is set up in $TOOL with $MODEL."
  case $TOOL in
    opencode|kilo) say "Your key is read from $KEY_FILE." ;;
    cline) say "Reload VS Code (or restart the Cline CLI) to use it." ;;
    pi|interpreter|codex|crush|omp) say "Your key is read from $KEY_FILE each time." ;;
    aider) say "Aider reads the key from $TF_DIR/aider.env, so your own OPENAI_API_KEY stays as it is elsewhere." ;;
    hermes) say "Hermes reads the key from $HERMES_DIR/.env."; [ -z "$HERMES_HINT" ] || say "$HERMES_HINT" ;;
    zed|goose|qwen|openclaw|droid)
      say "$TOOL reads the key from TENSORFACTORY_API_KEY. Add this line to your shell profile, then restart $TOOL:"
      say "  export TENSORFACTORY_API_KEY=\"\$(cat $KEY_FILE)\""
      [ -z "$GOOSE_HINT" ] || say "$GOOSE_HINT" ;;
  esac
  [ -z "$OMP_HINT" ] || say "$OMP_HINT"
  [ "$TOOL" != droid ] || say "Pick it in Droid under Custom Models in /model."
  [ "$TOOL" != omp ] || say "The first time, oh-my-pi sends a few short test requests to learn how the model's thinking switches on and off."
  [ "$TOOL" != crush ] || say "If you once picked a model inside Crush, it may still start with that one: pick TensorFactory in Crush's model list."
  [ -n "${WIZARD:-}" ] || say "Undo: $ME $TOOL --uninstall"
}
# run_tool <tool>: set it up in a subshell. A setup that stops halfway is rolled back, so it leaves every file as it
# found it, and the other tools in this run go on.
# Call it as a plain command (try_tool), never inside if, && or ||: there the shell turns set -e off in the subshell too.
try_tool() { set +e; run_tool "$1"; RC=$?; set -e; return 0; }
run_tool() {
  (
    set -e
    state_of "$1"; KEEP_KEY=1
    if [ -s "$MANIFEST" ]; then say "TensorFactory is already set up in $TOOL. To change it, run with --uninstall first."; exit 0; fi
    INSTALLING=''
    trap 'if [ -n "$INSTALLING" ]; then INSTALLING=""; seal; uninstall > /dev/null 2>&1 || true; fi' EXIT
    trap 'exit 1' INT TERM
    mkdir -p "$STATE"; : > "$MANIFEST"
    GOOSE_HINT='' OMP_HINT='' HERMES_HINT=''
    INSTALLING=1
    "install_$TOOL"
    seal
    INSTALLING=''
    printf 'model=%s\nwhen=%s\n' "$MODEL" "$(date -u +%Y-%m-%d)" > "$STATE/info"
    tool_hints
  )
}

# ---------- models, prices and the test call ----------
# chat_models: one line per chat model, most-run first: id <tab> "$in / $out per 1M tokens, N K context"
chat_models() {
  jq -r '
    def chat: if has("kind") then .kind == "language" or .kind == "chat"
      else .context_length != null or (try (.capabilities.context != null) catch false) end;
    def usd: if . == null then null elif . < 0.01 then "$\(.)" else "$" + ((. * 100 | round) / 100 | tostring
      | if test("\\.[0-9]$") then . + "0" elif test("\\.") then . else . + ".00" end) end;
    def note: ((.price_per_million_tokens_usd // {}) as $p
      | [if $p.input != null then "\($p.input | usd) in / \($p.output | usd) out per 1M tokens" else empty end,
         ((.context_length // (try .capabilities.context catch null)) | numbers | "\((. / 1024) | floor)K context")]
      | join(", "));
    def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
    def tools: (try .capabilities.tools catch null) as $c | if ($c | type) == "boolean" then $c else .tools == true end;
    ([(.items // .data // [])[] | objects | select(chat and (.status | if . == null then "available" else . end) == "available")]) as $all
    | (any($all[]; flagged)) as $flags
    | ([$first] + (.most_run // [])) as $top
    | $all | sort_by(.id as $i | ($top | index($i)) // 1e9)[]
    | "\(.id)\t\(note)\(if $flags and (tools | not) then ", no tool calls" else "" end)"' --arg first "$MODEL" "$TMP/models.json"
}
model_note() { chat_models | awk -F '\t' -v m="$1" '$1 == m { print $2; exit }'; }
# test_call: one 1-token Chat Completions call with the saved key. It proves the key, the address and the model answer;
# it doesn't start the tool itself. Sets CALL_FIX to a plain next step when it fails.
CALL_FIX=''
test_call() {
  if ! have curl || ! have jq; then CALL_FIX='curl and jq are needed for the check.'; return 1; fi
  jq -n --arg m "$MODEL" '{model: $m, max_tokens: 1, messages: [{role: "user", content: "Say OK"}]}' > "$TMP/call.json"
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  s=$(curl --connect-timeout 10 --max-time 60 -sS -o "$TMP/answer.json" -w '%{http_code}' -X POST -A "$UA" -H "@$TMP/auth" -H 'Content-Type: application/json' \
      --data-binary "@$TMP/call.json" "$BASE_URL/chat/completions" 2>/dev/null) || s=000
  rm -f "$TMP/auth"
  if jq -e '(.choices | type) == "array"' "$TMP/answer.json" > /dev/null 2>&1; then return 0; fi
  msg=$(jq -r '(.error.message // .error // .message // empty) | tostring' "$TMP/answer.json" 2>/dev/null | head -c 200) || msg=''
  case $s:$msg in
    401:*|*:*[Ii]nvalid*key*|*:*[Uu]nauthori*) CALL_FIX="The key was refused. Sign in again with: $ME login" ;;
    402:*|*:*[Cc]redit*|*:*[Bb]alance*) CALL_FIX="Your account is out of credit. Add credit on the Billing page of the console." ;;
    404:*|*:*[Mm]odel*) CALL_FIX="The model $MODEL didn't answer. Pick another one: $ME uninstall, then $ME" ;;
    429:*) CALL_FIX="Too many requests just now. Wait a minute and run: $ME doctor" ;;
    000:*) CALL_FIX="Couldn't reach $BASE_URL. Check your connection and run: $ME doctor" ;;
    *) CALL_FIX="TensorFactory answered ${s}${msg:+: $msg}. Run $ME doctor again in a minute." ;;
  esac
  return 1
}

# ---------- status and doctor ----------
key_line() {
  if [ ! -s "$KEY_FILE" ]; then say "  Key:    none saved"; return; fi
  kf=$(tilde "$KEY_FILE")
  if [ -s "$KEY_INFO" ] && grep -q '^source=login' "$KEY_INFO"; then
    say "  Key:    $kf (\"$(sed -n 's/^key_name=//p' "$KEY_INFO")\", from a browser sign-in on $(sed -n 's/^when=//p' "$KEY_INFO"))"
  else say "  Key:    $kf"; fi
}
status() {
  say "$(bold 'TensorFactory')  $BASE_URL"
  key_line
  say "  Tools:"
  for t in $TOOLS; do
    n=$(name_of "$t")
    if set_up "$t"; then
      m=$(sed -n 's/^model=//p' "$TF_DIR/installs/$t/info" 2>/dev/null); w=$(sed -n 's/^when=//p' "$TF_DIR/installs/$t/info" 2>/dev/null)
      say "    $(tick) $(printf '%-17s' "$n") set up${m:+ with $m}${w:+ on $w}"
    elif why=$(found "$t"); then say "    $(paint 33 '·') $(printf '%-17s' "$n") found ($why), not set up"
    else say "    $(dim "- $(printf '%-17s' "$n") not found")"; fi
  done
  [ -n "$(installed_tools)" ] || say "Set it up with: $ME"
}
doctor() {
  problems=0 fixes=''
  say "$(bold 'Checking TensorFactory')"
  if [ -e "$KEY_FILE" ]; then
    key_ok_file
    if [ -z "$(find "$KEY_FILE" -perm 0600)" ]; then chmod 600 "$KEY_FILE"; say "  $(tick) Key file: made it readable only by you"
    else say "  $(tick) Key file: $(tilde "$KEY_FILE"), readable only by you"; fi
  else
    say "  $(cross) No key saved. Fix: $ME login"; problems=$((problems + 1))
  fi
  if [ -s "$KEY_FILE" ] && read_models; then say "  $(tick) $BASE_URL answers"
  elif [ -s "$KEY_FILE" ]; then say "  $(cross) Couldn't read $BASE_URL/models. Check your connection."; problems=$((problems + 1)); fi
  models_ok=''; [ -s "$TMP/models.json" ] && models_ok=1
  for t in $(installed_tools); do
    state_of "$t"; n=$(name_of "$t"); bad='' changed=''
    m=$(sed -n 's/^model=//p' "$STATE/info" 2>/dev/null)
    while IFS='	' read -r p _ s _; do
      if [ ! -e "$p" ]; then bad="$p is gone"; break; fi
      [ "$(sum_of "$p")" = "$s" ] || changed="${changed:+$changed, }$p"
    done < "$MANIFEST"
    if [ -z "$bad" ] && [ -n "$m" ] && [ -n "$models_ok" ] && ! chat_models | cut -f1 | grep -Fqx "$m"; then
      bad="its model $m is no longer listed"
    fi
    if [ -n "$bad" ]; then say "  $(cross) $n: $bad"; problems=$((problems + 1)); fixes="$fixes $t"
    else say "  $(tick) $n${m:+: $m}"; [ -z "$changed" ] || say "    $(dim "edited since setup: $changed")"; fi
  done
  [ -n "$(installed_tools)" ] || say "  $(dim "No tool is set up yet. Set one up with: $ME")"
  if [ -s "$KEY_FILE" ] && [ -n "$models_ok" ] && [ -n "$(installed_tools)" ]; then
    first=$(installed_tools | cut -d' ' -f1)
    MODEL=$(sed -n 's/^model=//p' "$TF_DIR/installs/$first/info" 2>/dev/null)
    if [ -n "$MODEL" ]; then
      if test_call; then say "  $(tick) A 1-token test call to $MODEL answered with your key"
      else say "  $(cross) Test call: $CALL_FIX"; problems=$((problems + 1)); fi
    fi
  fi
  for t in $fixes; do
    if [ -n "$YES" ] || { can_ask && ask_yes "Set $(name_of "$t") up again with the default model?"; }; then
      state_of "$t"; KEEP_KEY=1; uninstall > /dev/null; KEEP_KEY=''; MODEL=''; pick_model
      try_tool "$t" > /dev/null
      if [ "$RC" -eq 0 ]; then say "  $(tick) $(name_of "$t") set up again with $MODEL"; problems=$((problems - 1))
      else say "  $(cross) $(name_of "$t"): setting it up again failed. Run: $ME $t"; fi
    fi
  done
  if [ "$problems" -eq 0 ]; then say "All good."; return 0; fi
  say "$problems thing(s) need attention."; return 1
}

# ---------- the guided setup ----------
wizard() {
  WIZARD=1
  # the wordmark at a first setup (no key, no tool set up yet), and each time this runs as the installer script itself
  # (no wrapper's TF_CMD: curl | sh). Otherwise, or where it can't be drawn, one plain title
  if { [ -z "${TF_CMD:-}" ] || { [ ! -d "$TF_DIR/installs" ] && [ ! -s "$KEY_FILE" ]; }; } && banner; then :
  else say "$(bold 'TensorFactory setup')"; fi
  say ''
  # found tools first and ticked, then the ones already set up, then the rest
  ORDER=''
  for t in $TOOLS; do if ! set_up "$t" && found "$t" > /dev/null; then ORDER="$ORDER $t"; fi; done
  for t in $TOOLS; do if set_up "$t"; then ORDER="$ORDER $t"; fi; done
  for t in $TOOLS; do case "$ORDER " in *" $t "*) ;; *) ORDER="$ORDER $t" ;; esac; done
  menu_reset
  for t in $ORDER; do
    if set_up "$t"; then menu_add "$(name_of "$t")" 'already set up' '' 1
    elif why=$(found "$t"); then menu_add "$(name_of "$t")" "$why" 1 ''
    else menu_add "$(name_of "$t")" 'not installed' '' ''; fi
  done
  menu multi 'Which tools should use TensorFactory?' || exit 1
  CHOSEN=''
  for i in $PICKS; do CHOSEN="$CHOSEN $(echo "$ORDER" | cut -d' ' -f"$((i + 1))")"; done
  if [ -z "$CHOSEN" ]; then say "Nothing picked."; return 0; fi
  say ''
  get_key
  if [ -n "$MODEL" ]; then safe "the model id" "$MODEL"; fi
  pick_model
  say ''
  menu_reset
  menu_add "Use $MODEL" "$(model_note "$MODEL")" '' ''
  menu_add 'Pick another model' '' '' ''
  menu single 'Which model should they start with?' || exit 1
  if [ "$PICKS" = 2 ]; then
    menu_reset
    chat_models > "$TMP/chat"
    while IFS='	' read -r id note; do menu_add "$id" "$note" '' ''; done < "$TMP/chat"
    menu single 'Models' || exit 1
    MODEL=$(sed -n "${PICKS}p" "$TMP/chat" | cut -f1)
    pick_model
  fi
  safe "the model id" "$MODEL"
  names=''; for t in $CHOSEN; do names="${names:+$names, }$(name_of "$t")"; done
  say ''
  ask_yes "Set up $names with $MODEL?" || { say "Stopped."; return 0; }
  say ''
  for t in $CHOSEN; do if ! found "$t" > /dev/null; then offer_install "$t"; fi; done
  ok_n=0 fail_n=0
  for t in $CHOSEN; do
    try_tool "$t" > "$TMP/log" 2>&1
    if [ "$RC" -eq 0 ]; then
      ok_n=$((ok_n + 1)); say "$(tick) $(bold "$(name_of "$t")")"; sed 1d "$TMP/log" | tildes | sed 's/^/    /'
    else
      fail_n=$((fail_n + 1)); say "$(cross) $(bold "$(name_of "$t")"): $(sed 's/^tensorfactory: //' "$TMP/log" | tail -1)"
      say "    $(dim 'Nothing was changed in it.')"
    fi
  done
  say ''
  if [ "$ok_n" -gt 0 ]; then
    if test_call; then say "$(tick) A 1-token test call to $MODEL answered with your key."
    else say "$(cross) The test call failed. $CALL_FIX"; fi
  fi
  say ''
  say "$(dim "Status: $ME status    Check: $ME doctor    Undo: $ME uninstall")"
  [ "$fail_n" -eq 0 ]
}

# ---------- main ----------
# TENSORFACTORY_BASE_URL may point anywhere (a deliberate override): say so when the key would go to another host
case $BASE_URL in
  https://tensorfactory.ai/*|https://api.tensorfactory.ai/*|file://*) ;;
  *) printf 'tensorfactory: note: TENSORFACTORY_BASE_URL is %s, so your API key is sent there.\n' "$BASE_URL" >&2 ;;
esac
case $CMD in
  status) status; exit 0 ;;
  doctor) doctor; exit $? ;;
  login)
    YES=''; can_ask || die "login needs a terminal. Set TENSORFACTORY_API_KEY instead."
    key_ok_file
    if [ -s "$KEY_FILE" ] && ! ask_yes "Replace the saved key with a new one from your browser?"; then say "Kept the saved key."; exit 0; fi
    mkdir -p "$TMP/old"
    for f in "$KEY_FILE" "$KEY_INFO" "$KEY_OWNED"; do if [ -e "$f" ]; then cp -p "$f" "$TMP/old/"; fi; done
    was_login=''; if [ -s "$KEY_INFO" ] && grep -q '^source=login' "$KEY_INFO"; then was_login=$(sed -n 's/^key_name=//p' "$KEY_INFO"); fi
    rm -f "$KEY_FILE" "$KEY_INFO" "$KEY_OWNED"
    if login; then
      KEY_CREATED=''   # a key you asked for stays, even with no tool set up yet
      [ -z "$was_login" ] || say "Your old key \"$was_login\" is still active: revoke it on the API keys page ($KEYS_URL) if you no longer need it."
      exit 0
    fi
    rm -f "$KEY_FILE" "$KEY_INFO" "$KEY_OWNED"; KEY_CREATED=''
    for f in "$TMP"/old/* "$TMP"/old/.[!.]*; do if [ -e "$f" ]; then cp -p "$f" "$TF_DIR/"; fi; done
    [ "$LOGIN_RC" = 2 ] || say "Browser sign-in isn't available right now. Set TENSORFACTORY_API_KEY, or run $ME and paste a key."
    exit 1 ;;
  uninstall) MODE=uninstall ;;
esac

if [ "$MODE" = uninstall ]; then
  if [ -z "$TOOL_LIST" ]; then
    TOOL_LIST=$(installed_tools)
    [ -n "$TOOL_LIST" ] || { say "TensorFactory isn't set up in any tool by this script. Nothing to do."; exit 0; }
    names=''; for t in $TOOL_LIST; do names="${names:+$names, }$(name_of "$t")"; done
    if [ -z "$YES" ]; then
      can_ask || die "this takes TensorFactory out of $names. Add --yes to go ahead."
      ask_yes "Take TensorFactory out of $names?" || { say "Kept everything."; exit 0; }
    fi
  fi
  for t in $TOOL_LIST; do state_of "$t"; uninstall; done
  exit 0
fi

if [ -z "$TOOL_LIST" ]; then
  if [ -n "$YES" ]; then
    TOOL_LIST=$(found_not_set_up)
    [ -n "$TOOL_LIST" ] || die "I found no tool here that isn't set up already. Name one: $ME <tool>"
    say "Found: $TOOL_LIST"
  elif can_ask; then
    safe "the URL" "$BASE_URL"; wizard; exit $?
  else usage; exit 2; fi
fi

safe "the URL" "$BASE_URL"
[ -z "$MODEL" ] || safe "the model id" "$MODEL"
get_key
pick_model
safe "the model id" "$MODEL"
fails=0
for t in $TOOL_LIST; do
  here=''; if found "$t" > /dev/null; then here=1; fi   # before setup: setup makes the config folder
  try_tool "$t"; [ "$RC" -eq 0 ] || fails=$((fails + 1))
  if [ "$RC" -eq 0 ] && [ -z "$here" ] && c=$(install_cmd "$t"); then
    say "$(name_of "$t") isn't installed on this computer. Its own installer: $c"
  fi
done
[ "$fails" -eq 0 ] || exit 1
