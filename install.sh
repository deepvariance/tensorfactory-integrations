#!/bin/sh
# Usage: curl -fsSL <url>/install.sh | sh                                   (opens the menu)
#        curl -fsSL <url>/install.sh | sh -s -- <tool>... [--model <id>] [--yes] [--uninstall]
#        sh install.sh setup | status | models | speedtest | doctor | login | uninstall | remove | feedback
# Sets up TensorFactory in coding tools, checks the setup and the service, times a model, or takes it all out again.
# Tools: see TOOLS below.
# shellcheck disable=SC2016  # the single-quoted strings are jq filters, expanded by jq
set -eu

BASE_URL=${TENSORFACTORY_BASE_URL:-https://api.tensorfactory.ai/v1}
CONF_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
TF_DIR=$CONF_HOME/tensorfactory
KEY_FILE=$TF_DIR/api_key
KEY_INFO=$TF_DIR/key-info
TOOLS="opencode cline kilo zed goose aider pi interpreter codex qwen crush omp hermes openclaw droid claude"
# These hold one model for a custom provider, so setup asks which. The others get every chat model that calls tools in
# their own model list (Hermes reads ours live), and the user picks there.
ONE_MODEL="cline aider interpreter codex"
# The assistants `mcp` connects to our MCP server. Each has a record in installs/mcp-<name>, beside the tools'
MCP_APPS="claude codex cursor vscode"
MCP_URL=https://tensorfactory.ai/mcp
BEGIN_MARK='' END_MARK=''   # around our lines in a text file (state_of)
UA='TensorFactory-installer/2'   # the User-Agent of every request this script makes
KEYS_URL=https://tensorfactory.ai/settings/keys   # the API keys page, where a key is made or revoked
SANDBOX_URL=https://tensorfactory.ai/settings/sandbox-configuration
TAB=$(printf '\t')
ME=${TF_CMD:-install.sh}   # how hints name this command (the npm and Python wrappers set tensorfactory)
# The npm and Python wrappers set TF_WRAPPER (npm or pypi) and TF_VERSION: feedback names the version, remove says how
# to remove the command itself. TF_BIN, with TF_NODE or TF_PYTHON, starts that same copy again. Never python -m from the
# user's current folder: Python looks there first, and a file in it could take the package's name.
ISSUES_URL=https://github.com/deepvariance/tensorfactory-integrations/issues/new
SUPPORT_EMAIL=support@tensorfactory.ai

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
# The wordmark of assets/banner.png in half blocks, for --help, the menu and the guided setup. Drawn only on a terminal at
# least as wide as it, in a UTF-8 locale (the blocks), never with TERM=dumb. The width is the terminal's own (stty on
# /dev/tty: inside $(...) stdout is a pipe); a width it can't read draws nothing. False when nothing was drawn.
banner() {
  [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] || return 1
  case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ;; *) return 1 ;; esac
  bw=$( (stty size < /dev/tty) 2>/dev/null | cut -d' ' -f2)
  case $bw in ''|*[!0-9]*) return 1 ;; esac
  [ "$bw" -ge 61 ] || return 1
  say "█                            █▀▀$(paint '38;5;141' '⢟⢕⢕⢕⠝⢅⠕⠅⠁⠄')█"
  say '█▀▀ █▀▀█ █▀▀█ █▀▀▀ █▀▀█ █▀▀▀ █▄ ▀▀▀█ █▀▀▀ █▀▀ █▀▀█ █▀▀▀ █  █'
  say '█   █▀▀▀ █  █ ▀▀▀█ █  █ █    █  █▀▀█ █    █   █  █ █    █▄▄█'
  say '▀▀▀ ▀▀▀▀ ▀  ▀ ▀▀▀▀ ▀▀▀▀ ▀    ▀  ▀▀▀▀ ▀▀▀▀ ▀▀▀ ▀▀▀▀ ▀    ▄▄▄█'
}

name_of() {
  case $1 in
    opencode) echo OpenCode ;; cline) echo Cline ;; kilo) echo 'Kilo Code' ;; zed) echo Zed ;; goose) echo Goose ;;
    aider) echo Aider ;; pi) echo Pi ;; interpreter) echo 'Open Interpreter' ;; codex) echo 'Codex CLI' ;;
    qwen) echo 'Qwen Code' ;; crush) echo Crush ;; omp) echo 'oh-my-pi' ;;
    hermes) echo 'Hermes Agent' ;; openclaw) echo OpenClaw ;; droid) echo 'Factory Droid' ;;
    claude) echo 'Claude Code' ;; cursor) echo Cursor ;; vscode) echo 'VS Code' ;;
    mcp-*) echo "$(name_of "${1#mcp-}")'s MCP servers" ;; *) echo "$1" ;;
  esac
}

usage() {
  if banner; then say ''; fi
  cat <<EOF
Set up TensorFactory in your coding tools, check the service, time a model, or take it all out again.

  $ME                          open the menu (needs a terminal)
  $ME setup                    pick the tools to set up
  $ME setup <tool>...          set up these tools (--model <id>: the model to start with)
  $ME setup --yes              set up every tool found on this computer, without asking
  $ME uninstall <tool>...      put these tools' files back the way they were
  $ME uninstall                take TensorFactory out of every tool
  $ME mcp <assistant>...       connect an assistant to our MCP server (claude, codex, cursor, vscode; --uninstall undoes it)
  $ME remove                   remove everything this command put on this computer, the saved key too
  $ME status                   show where TensorFactory is set up
  $ME models                   the service and each model: up or not, prices, speed (type to search)
  $ME speedtest [--model <id>] time a model: how soon its first token comes, and tokens per second
  $ME doctor                   check the setup and offer to repair it
  $ME login                    sign in with your browser and save a new API key
  $ME feedback                 report a problem or send an idea
  $ME update                   look for a new version and install it

Tools: $TOOLS
The API key comes from TENSORFACTORY_API_KEY, a browser sign-in, or a key you paste. It is kept in $KEY_FILE
(only you can read it).
mcp always connects to $MCP_URL, whatever TENSORFACTORY_BASE_URL says.
Exit status: 0 when it worked, 1 when something failed, 2 for a bad option, command or tool name.
EOF
}

# ---------- arguments ----------
COMMANDS='setup status models speedtest doctor login uninstall remove feedback update mcp'
# known <list> <word>: one whole name of the list. A quoted "uninstall remove" is no name, though the list holds both.
known() {
  case $2 in ''|*[!a-z]*) return 1 ;; esac
  case " $1 " in *" $2 "*) ;; *) return 1 ;; esac
}
# closest <word>: the command or tool spelled most like it (one letter off, two in a longer word), or nothing
closest() {
  # shellcheck disable=SC2086  # the lists split into their words
  printf '%s\n' $COMMANDS ${TF_WRAPPER:+sandbox} $TOOLS | awk -v w="$1" '
    function least(a, b) { return a < b ? a : b }
    BEGIN { m = length(w); best = 99; for (j = 0; j <= m; j++) d[0, j] = j }
    { n = length($1)
      for (i = 1; i <= n; i++) { d[i, 0] = i; for (j = 1; j <= m; j++)
        d[i, j] = least(least(d[i - 1, j], d[i, j - 1]) + 1, d[i - 1, j - 1] + (substr($1, i, 1) != substr(w, j, 1))) }
      if (d[n, m] < best) { best = d[n, m]; name = $1 } }
    END { if (best <= (m > 4 ? 2 : 1)) print name }'
}
unknown_command() {
  label='Did you mean'
  case $1 in
    auth|signin|sign-in) label='Sign in' near=login ;;
    install|add) near=setup ;;
    upgrade) near=update ;;
    *) near=$(closest "$1"); if known "$TOOLS" "$near"; then near="setup $near"; fi ;;
  esac
  [ -n "$near" ] || { label='See them all' near=--help; }
  bad_usage "$1 is not a command.

  $label   $ME $near"
}
TOOL_LIST='' MCP_LIST='' MODE=install MODEL='' YES='' CMD=''
while [ $# -gt 0 ]; do
  case $1 in
    --uninstall) MODE=uninstall ;;
    --model) [ $# -ge 2 ] || bad_usage "--model needs a model id"; MODEL=$2; shift ;;
    --model=*) MODEL=${1#--model=} ;;
    -y|--yes) YES=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) bad_usage "unknown option $1 (try --help)" ;;
    *) if [ "$CMD" = mcp ]; then
         a=$1; [ "$a" != claude-code ] || a=claude
         known "$MCP_APPS" "$a" || bad_usage "I don't know the assistant '$1'. Pick one of: $MCP_APPS"
         known "$MCP_LIST" "$a" || MCP_LIST="${MCP_LIST:+$MCP_LIST }$a"
       elif known "$COMMANDS" "$1"; then
         [ -z "$CMD" ] || bad_usage "one command at a time, please"
         CMD=$1
       elif known "$TOOLS" "$1"; then
         known "$TOOL_LIST" "$1" || TOOL_LIST="${TOOL_LIST:+$TOOL_LIST }$1"
       else
         case $CMD:$TOOL_LIST in
           :) unknown_command "$1" ;;
           setup:*|uninstall:*|:*) bad_usage "I don't know the tool '$1'. Pick one of: $TOOLS" ;;
           *) bad_usage "$CMD takes no other words (got '$1')" ;;
         esac
       fi ;;
  esac
  shift
done
case $CMD in ''|setup|uninstall) ;; *) [ -z "$TOOL_LIST" ] || bad_usage "$CMD takes no tool names" ;; esac
[ "$MODE:$CMD" != uninstall:setup ] || bad_usage "setup and --uninstall don't go together. To take it out: $ME uninstall <tool>"
ASKED=$MODEL   # the --model given, if any

TOOL='' STATE='' MANIFEST=''
state_of() {
  TOOL=$1; STATE=$TF_DIR/installs/$1; MANIFEST=$STATE/manifest
  # Codex's config can hold a setup's block and the MCP server's: neither mark may be part of the other's
  case $1 in
    mcp-*) BEGIN_MARK='>>> mcp: tensorfactory (added by install.sh; remove with: install.sh mcp --uninstall)' END_MARK='<<< mcp: tensorfactory' ;;
    *) BEGIN_MARK='>>> tensorfactory (added by install.sh; remove with: install.sh TOOL --uninstall)' END_MARK='<<< tensorfactory' ;;
  esac
}
set_up() { [ -s "$TF_DIR/installs/$1/manifest" ]; }
setup_model() { sed -n 's/^model=//p' "$TF_DIR/installs/$1/info" 2>/dev/null || :; }
one_model() { case " $ONE_MODEL " in *" $1 "*) ;; *) return 1 ;; esac; }
installed_tools() { for t in $TOOLS; do if set_up "$t"; then printf '%s ' "$t"; fi; done; }

# Older uninstallers kept backup/ alone after removing an edited setup. An empty manifest isn't that state.
record_ok() {
  state_of "$1"
  if [ ! -s "$MANIFEST" ]; then
    [ ! -e "$MANIFEST" ] && [ ! -e "$STATE/info" ] && [ ! -e "$STATE/dirs" ]
    return
  fi
  recorded=$(sed -n 's/^manifest=//p' "$STATE/info" 2>/dev/null || :)
  if [ -n "$recorded" ]; then [ "$recorded" = "$(sum_of "$MANIFEST")" ]; return; fi
  # Older setups have no manifest checksum. Reject a cut-off final line or a row missing a field.
  [ -z "$(tail -c 1 "$MANIFEST")" ] && awk -F '\t' 'NF != 4 || !$1 || !$2 || !$3 || !$4 { exit 1 }' "$MANIFEST"
}
record_fix() {
  say "$(name_of "$TOOL"): missing or incomplete setup manifest. Restore $MANIFEST from the same setup before retrying. Keep the backups in $STATE/backup."
}
# Run before choosing tools or writing a shared key, not in the rollback of an in-progress setup.
require_records() {
  one_at_a_time
  for tool in $TOOLS; do record_ok "$tool" || die "$(record_fix)"; done
}

# began <pid>: when that process started, in one word, to tell it from a later one with its number. Nothing when it is
# gone or the system doesn't say
began() {
  if [ -r "/proc/$1/stat" ]; then sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -d ' ' -f 20
  else LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | tr -d ' '; fi
}
# take <file> <words>: makes that file with those words, unless it is there, so only one run can. The shell does it alone
# (noclobber): the mkdir of Ubuntu 26.04 says yes to both of two that start at once.
take() { (set -C; printf '%s\n' "$2" > "$1") 2>/dev/null; }
# one_at_a_time: before anything is read that this run will change. A second run would read what the first has half
# written, so it waits, 10 s at most. $LOCK has the name of the run that made it, "<pid>.<when it began>". When that run is
# dead (killed, or the computer went off), the next one makes $LOCK.<that name> with its own name, and so on from there:
# only one can come after a dead run, and no run takes away what another made.
LOCK=$TF_DIR.lock LOCKED='' BEFORE=''   # BEFORE: the names of the dead runs that this one came after
# last_run <name>: goes from the run of that name to the last one that came after. $who: its name, $ids: all on the way
last_run() {
  who=$1 ids=${1:-none} hops=0
  while [ -e "$LOCK.${who:-none}" ] && [ "$hops" -lt 99 ]; do
    who=$(cat "$LOCK.${who:-none}" 2>/dev/null) || who=''
    ids="$ids ${who:-none}" hops=$((hops + 1))
  done
}
# gone <name>: that run is dead: its process has ended, or its number is this run's (in a container every run can be
# number 1) or another process's by now, or it was cut off before it wrote its name and nobody did in 10 s. A file that was
# not there a second ago ($was) may only be about to get its name.
gone() {
  if [ -z "$1" ]; then [ "$tries" -ge 10 ] && [ "$ids" = "$was" ]; return; fi
  owner=${1%%.*} since=${1#*.}
  [ "$owner" != "$$" ] || return 0
  now=$(began "$owner")
  if [ -z "$now" ]; then if kill -0 "$owner" 2>/dev/null; then return 1; fi; return 0; fi
  [ -n "$since" ] && [ "$now" != "$since" ]
}
one_at_a_time() {
  [ -z "$LOCKED" ] || return 0
  mkdir -p "$CONF_HOME"
  if [ -L "$LOCK" ] || { [ -e "$LOCK" ] && [ ! -f "$LOCK" ]; }; then die "$LOCK isn't a plain file, so I can't use it. Delete it or move it away, then run me again."; fi
  mine=$$.$(began "$$") tries=0 was=''
  until take "$LOCK" "$mine"; do
    [ -w "$CONF_HOME" ] || die "Couldn't write to $CONF_HOME. Check its permissions."
    first=$(cat "$LOCK" 2>/dev/null) || first=''
    last_run "$first"
    if gone "$who" && take "$LOCK.${who:-none}" "$mine"; then
      # a run that ends takes $LOCK away first: what was read above only counts while it is still there
      if [ -e "$LOCK" ] && [ "$(cat "$LOCK" 2>/dev/null)" = "$first" ]; then LOCKED=1 BEFORE=$ids; return 0; fi
      rm -f "$LOCK.${who:-none}"
    fi
    [ "$tries" -lt 10 ] || die "Another TensorFactory setup is running. Wait until it is done, then run me again. If none is, delete $LOCK"
    [ "$tries" -gt 0 ] || say "Another TensorFactory setup is running. Waiting for it."
    tries=$((tries + 1)) was=$ids; sleep 1
  done
  LOCKED=1
}
# $LOCK first, then the files of the dead runs before this one
unlock() {
  [ -n "$LOCKED" ] || return 0
  rm -f "$LOCK"
  for id in $BEFORE; do rm -f "$LOCK.$id"; done
}

# Only after confirmation, before this particular folder is reused or deleted. Leave other tools' copies in place.
archive_old_backup() {
  old_state=$TF_DIR/installs/$1
  [ -d "$old_state/backup" ] && [ ! -e "$old_state/manifest" ] && [ ! -e "$old_state/info" ] && [ ! -e "$old_state/dirs" ] || return 0
  destination=$(mktemp -d "$CONF_HOME/tensorfactory-backup.XXXXXX")
  mv "$old_state/backup" "$destination/$1" || die "Couldn't save $old_state/backup. Nothing was removed from $old_state."
  say "Kept the earlier $(name_of "$1") backup in $destination/$1"
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/tensorfactory.XXXXXX")
# On any exit: put the terminal back, drop temp files, and a key this run saved if no tool ended up set up with it.
# Each tool is set up in a subshell that rolls back only that tool when it stops halfway (run_tool).
cleanup() {
  tty_restore
  # Revoking a key made during a cancelled sign-in still needs the private temp directory.
  if [ -n "$KEY_CREATED" ] && [ ! -d "$TF_DIR/installs" ]; then drop_key; fi
  rm -rf "$TMP"
  rmdir "$TF_DIR" 2>/dev/null || true
  unlock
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
# drop_typed: before a question of `login`, forgets what was typed ahead of it: a terminal types a paste line by line,
# and the next line would say yes to a new key, or name this computer
drop_typed() {
  [ "$CMD" = login ] || return 0
  tty_open
  [ -t 3 ] && typed=$(stty -g <&3 2>/dev/null) || return 0
  stty -icanon -echo min 0 time 0 <&3 2>/dev/null || :
  while [ -n "$(read_byte)" ]; do :; done
  stty "$typed" <&3 2>/dev/null || :
}
LIVE=''
tick() { paint 32 '✓'; }
cross() { paint 31 '✗'; }
dim() { paint 2 "$1"; }
bold() { paint 1 "$1"; }
ask_out() { printf '%s' "$*" >&4; }
# shellcheck disable=SC2088  # a literal ~ for display
tilde() { case $1 in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
tildes() { awk -v h="$HOME/" '{ while ((i = index($0, h)) > 0) $0 = substr($0, 1, i - 1) "~/" substr($0, i + length(h)); print }'; }

# read_byte: the code of one byte from the terminal (27 for Esc), nothing at the end of input or when a wait runs out
read_byte() { dd bs=1 count=1 <&3 2>/dev/null | od -An -tu1 | tr -d ' \n'; }
# read_escape_key: the key an Esc began: up, down, pgup, pgdn, quit (Esc alone) or none (any other key). A sequence
# that starts Esc [ is read up to its final byte, so Delete, Home or Ctrl+arrow leave nothing unread. On a terminal,
# Esc alone is told from the start of a sequence by a 0.3 s wait.
read_escape_key() {
  if [ -n "$TTY_SAVED" ]; then stty min 0 time 3 <&3 2>/dev/null || :; fi
  seq=''; b=$(read_byte)
  case $b in
    91) n=0
        while [ "$n" -lt 16 ]; do
          c=$(read_byte); [ -n "$c" ] || break
          seq="$seq $c"; n=$((n + 1)); [ "$c" -lt 64 ] || break
        done ;;
    79) seq=" $(read_byte)" ;;
  esac
  if [ -n "$TTY_SAVED" ]; then stty min 1 time 0 <&3 2>/dev/null || :; fi
  case $b:$seq in
    :) echo quit ;;
    '91: 65'|'79: 65') echo up ;; '91: 66'|'79: 66') echo down ;;
    '91: 53 126') echo pgup ;; '91: 54 126') echo pgdn ;;
    *) echo none ;;
  esac
}
# key: one key press as up, down, space, enter, quit, all, none, or the character itself; quit at end of input
key() {
  k=$(read_byte)
  case $k in
    '') echo quit ;;
    10|13) echo enter ;;
    32) echo space ;;
    27) read_escape_key ;;
    106) echo down ;; 107) echo up ;; 113|3) echo quit ;; 97) echo all ;;
    *) printf '%b\n' "\\0$(printf '%03o' "$k")" ;;
  esac
}
# read_search_key: one key press in a search list, where letters are typed text: up, down, pgup, pgdn, enter, back,
# quit (Esc or end of input), the character itself, or none.
read_search_key() {
  k=$(read_byte)
  case $k in
    '') echo quit ;;
    10|13) echo enter ;;
    127|8) echo back ;;
    9) echo down ;;
    27) read_escape_key ;;
    92) echo none ;;   # a backslash would reach awk -v as an escape
    *) if [ "$k" -ge 32 ] && [ "$k" -le 126 ]; then printf '%b\n' "\\0$(printf '%03o' "$k")"; else echo none; fi ;;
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

# ---------- the search list ----------
# The rows are menu_add's M_LABEL_<n> and M_NOTE_<n>. show_search_list <title> <pick|browse> shows them under a search
# line: typing narrows the list to the rows holding every typed word (any case), up/down and page up/down move, Esc
# stops. pick: Enter picks the row, PICKS is its number. browse: Enter shows the row (show_model_page <n>, which may set
# S_ACT and return 0 to leave the list), then the list again. Without arrow keys (TF_PLAIN, or a terminal that can't do
# them) it asks for words, then a number. False on Esc or the end of input.
S_SHOWN=0 S_ACT='' S_COLS=0
write_search_text() {
  i=1
  while [ "$i" -le "$M_N" ]; do eval "printf '%s %s\n' \"\$M_LABEL_$i\" \"\$M_NOTE_$i\""; i=$((i + 1)); done \
    | tr '[:upper:]' '[:lower:]' > "$TMP/hay"
}
find_search_hits() {  # S_HITS: the row numbers that hold every word of Q, S_COUNT: how many
  S_HITS=$(awk -v q="$Q" 'BEGIN { n = split(tolower(q), w, " ") }
    { for (i = 1; i <= n; i++) if (!index($0, w[i])) next; printf "%d ", NR }' "$TMP/hay")
  S_COUNT=$(printf '%s' "$S_HITS" | wc -w | tr -d ' ')
}
draw_search_row() {  # $1 row number, $2 1 for the cursor's row: one line, cut to the terminal's width
  eval "l=\$M_LABEL_$1 nt=\$M_NOTE_$1"
  if [ -n "$2" ]; then c=$(paint 36 '›'); else c=' '; fi
  if [ "$S_COLS" -gt 50 ]; then nt=$(printf '%s' "$nt" | cut -c1-$((S_COLS - 46))); fi
  printf "$e"'  %s %-40s %s\n' "$c" "$l" "$(dim "$nt")"
}
draw_search_list() {  # $1 the cursor, a place in S_HITS: the search line, up to 12 rows around the cursor, a count
  e=''; [ -z "$LIVE" ] || e='\033[2K'
  printf "$e"'  %s %s%s\n' "$(paint 36 'Search:')" "$Q" "$(dim '_')" >&4
  top=1
  if [ "$S_COUNT" -gt 12 ]; then top=$(($1 - 6)); [ "$top" -ge 1 ] || top=1; [ $((top + 11)) -le "$S_COUNT" ] || top=$((S_COUNT - 11)); fi
  j=0 rows=0
  for n in $S_HITS; do
    j=$((j + 1)); [ "$j" -ge "$top" ] || continue; [ "$rows" -lt 12 ] || break
    if [ "$j" = "$1" ]; then draw_search_row "$n" 1 >&4; else draw_search_row "$n" '' >&4; fi
    rows=$((rows + 1))
  done
  if [ "$S_COUNT" -eq 0 ]; then printf "$e"'  %s\n' "$(dim 'Nothing matches. Backspace widens the search.')" >&4; rows=1; fi
  printf "$e"'  %s\n' "$(dim "$S_COUNT of $M_N")" >&4
  S_SHOWN=$((rows + 2))
}
clear_search_list() {  # take the drawn list off the screen (a file just keeps it)
  if [ -n "$LIVE" ] && [ "$S_SHOWN" -gt 0 ]; then
    printf '\033[%dA' "$S_SHOWN" >&4; i=0; while [ "$i" -lt "$S_SHOWN" ]; do printf '\033[2K\n' >&4; i=$((i + 1)); done
    printf '\033[%dA' "$S_SHOWN" >&4
  fi
  S_SHOWN=0
}
show_search_list() {
  S_KIND=$2 S_ACT='' Q='' PICKS=''; tty_open
  [ -t 4 ] && LIVE=1 || LIVE=''
  S_COLS=$( (stty size <&3) 2>/dev/null | cut -d' ' -f2); case $S_COLS in ''|*[!0-9]*) S_COLS=0 ;; esac
  write_search_text; find_search_hits
  if [ -z "$KEYS" ]; then show_plain_search "$1"; return; fi
  if [ "$S_KIND" = pick ]; then hint='type to search, up/down to move, enter to pick, esc to stop'
  else hint='type to search, up/down to move, enter to see one, esc to leave'; fi
  ask_out "$(bold "$1")  $(dim "$hint")
"
  cur=1; raw_on; draw_search_list "$cur"
  while :; do
    a=$(read_search_key)
    case $a in
      up) [ "$cur" -le 1 ] || cur=$((cur - 1)) ;;
      down) [ "$cur" -ge "$S_COUNT" ] || cur=$((cur + 1)) ;;
      pgup) cur=$((cur - 10)); [ "$cur" -ge 1 ] || cur=1 ;;
      pgdn) cur=$((cur + 10)); [ "$cur" -le "$S_COUNT" ] || cur=$S_COUNT; [ "$cur" -ge 1 ] || cur=1 ;;
      back) Q=${Q%?}; find_search_hits; cur=1 ;;
      none) continue ;;
      quit) clear_search_list; raw_off; [ "$S_KIND" = browse ] || ask_out "Stopped.
"; return 1 ;;
      enter) if [ "$S_COUNT" -gt 0 ]; then
               PICKS=$(printf '%s' "$S_HITS" | cut -d' ' -f"$cur")
               [ "$S_KIND" = pick ] && break
               clear_search_list; raw_off
               if show_model_page "$PICKS"; then return 0; fi
               raw_on
             fi ;;
      *) Q="$Q$a"; find_search_hits; cur=1 ;;
    esac
    clear_search_list; draw_search_list "$cur"
  done
  clear_search_list; raw_off
  eval "ask_out \"  \$(tick) \$M_LABEL_$PICKS
\""
}
show_plain_search() {  # $1 title: words to search for, the matching rows numbered, then a number (pick)
  while :; do
    ask_out "$1: words to search for, or Enter for all: "
    IFS= read -r Q <&3 || return 1
    [ -t 3 ] || ask_out "$Q
"
    find_search_hits
    [ "$S_COUNT" -eq 0 ] || break
    ask_out "Nothing matches.
"
  done
  j=0
  for n in $S_HITS; do j=$((j + 1)); eval "ask_out \"\$(printf '  %2d) %-40s %s' \"\$j\" \"\$M_LABEL_$n\" \"\$M_NOTE_$n\")
\""; done
  [ "$S_KIND" = pick ] || return 0
  ask_out "Number (Enter for 1): "
  IFS= read -r a <&3 || return 1
  case $a in ''|*[!0-9]*) a=1 ;; esac
  [ "$a" -ge 1 ] && [ "$a" -le "$S_COUNT" ] || a=1
  PICKS=$(printf '%s' "$S_HITS" | cut -d' ' -f"$a")
  eval "ask_out \"  \$(tick) \$M_LABEL_$PICKS
\""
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
    drop_typed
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
  say "  $(dim "Enter the code there. If the browser doesn't open, visit that address. Waiting for you to approve...")"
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

# The default model, read from /v1/models, never a fixed list. The list comes with the popular models first, so it is the
# first chat model there that is available, calls tools and holds at least 64,000 tokens (what Hermes needs; coding
# agents fill small contexts fast), else the first such model without the context rule.
# With --model the list is still read, for that model's context and prices; if it can't be, the defaults stand.
CONTEXT='' PRICE_IN='' PRICE_OUT=''
read_models() {
  have curl && have jq || return 1
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  curl --connect-timeout 10 --max-time 60 -fsS -H "@$TMP/auth" -A "$UA" "$BASE_URL/models" > "$TMP/models.json" 2>/dev/null \
    && jq -e 'type == "object"' "$TMP/models.json" > /dev/null 2>&1
}
# list_all: the models a tool's own list gets, in $TMP/all.json (one object a line) and $TMP/all.tsv (id, name, context):
# the start model first, then every chat model that is available and calls tools, in the list's order (popular first). A
# name loses any character that could end a string in a settings file. A size the list doesn't give counts as 32,768, and
# "sized" is then not true.
list_all() {
  if have jq; then
    jq -c --arg m "$MODEL" '
      def tools: (try .capabilities.tools catch null) as $c | if ($c | type) == "boolean" then $c else .tools == true end;
      def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
      def chat: if has("kind") then .kind == "language" or .kind == "chat"
        else .context_length != null or (try (.capabilities.context != null) catch false) end;
      def ready: (.status | if . == null then "available" else . end) == "available";
      [(.items // .data // [])[] | objects | select((.id | type) == "string" and (.id | test("^[A-Za-z0-9._:/@%+=~-]+$")))] as $rows
      | [$rows[] | select(chat and ready)] as $chat
      | (if any($chat[]; flagged) then [$chat[] | select(tools)] else $chat end) as $ok
      | ([$rows[] | select(.id == $m)][:1] + [$ok[] | select(.id != $m)])[]
      | ([.context_length, (try .capabilities.context catch null) | numbers | floor | select(. > 0)][0]) as $size
      | {id, name: ((.name // .id) | tostring | gsub("[^A-Za-z0-9 ._:+()/-]"; "")), context: ($size // 32768), sized: ($size != null)}
    ' "$TMP/models.json" > "$TMP/all.json" 2>/dev/null || : > "$TMP/all.json"
    # the model isn't on the list, or there is no list (--model offline): that one alone still goes in first
    if [ "$(sed -n 1p "$TMP/all.json" | jq -r .id 2>/dev/null)" != "$MODEL" ]; then
      { jq -nc --arg m "$MODEL" '{id: $m, name: $m, context: 32768}'; cat "$TMP/all.json"; } > "$TMP/all2" && mv "$TMP/all2" "$TMP/all.json"
    fi
    jq -r '[.id, .name, .context] | @tsv' "$TMP/all.json" > "$TMP/all.tsv"
  else printf '%s\t%s\t32768\n' "$MODEL" "$MODEL" > "$TMP/all.tsv"; fi
}
count_all() { awk -F '\t' -v least="${1:-0}" '$3 >= least { n++ } END { print n + 0 }' "$TMP/all.tsv"; }   # $1: smallest context
pick_model() {
  if [ -n "$MODEL" ]; then
    read_models || { list_all; return 0; }
    # a mistyped id would be written into the settings, and every call would then fail
    jq -e --arg m "$MODEL" 'any((.items // .data // [])[] | objects; .id == $m)' "$TMP/models.json" > /dev/null 2>&1 \
      || die "I don't know the model '$MODEL'. See the models with: $ME models"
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
      | ([$tooled[] | select(.security_restricted != true)] | map(.id)) as $ok
      | ([$tooled[] | select(roomy and .security_restricted != true)] | map(.id)) as $big
      | ($big + $ok)[0] // empty' "$TMP/models.json")
    [ -n "$MODEL" ] || die "the model list has no chat model I can set up. Pass --model <id>."
  fi
  PRICE_IN=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.input
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  PRICE_OUT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.output
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  CONTEXT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | (.context_length // (try .capabilities.context catch null))
    | numbers | floor | select(. > 0)][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  list_all
}
# Model ids and the URL go into JSON and YAML as text, so only plain characters are allowed.
safe() { case $2 in ''|*[!A-Za-z0-9._:/@%+=~-]*) die "$1 '$2' has characters I won't write into a settings file.";; esac; }
# The key file's path goes into TOML, YAML, bash and shell-command strings: no quotes, backslashes, $, backticks, # or control characters.
safe_path() { case $1 in *[\'\"\\\$\`#]*|*[![:print:]]*) die "the path $1 has characters I won't write into a settings file.";; esac; }

# ---------- files, backups and the manifest ----------
# manifest lines: <path> <tab> absent|<backup file> <tab> <checksum after install> <tab> kind
# kind: "json <paths>" (the JSON key paths install set), "mark [checksum]" (marked text blocks) or "own" (a file wholly ours).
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
  while IFS='	' read -r p b _ k; do
    if [ "$k" = mark ] && [ -f "$p" ]; then k="mark $(block_sum "$p")"; fi
    printf '%s\t%s\t%s\t%s\n' "$p" "$b" "$(sum_of "$p")" "$k" >> "$TMP/m"
  done < "$MANIFEST"
  cp "$TMP/m" "$MANIFEST"
}
# put <file>: write stdin to the file in one step (a temp file beside it, then a rename), keeping its mode.
# A symlinked file (a dotfiles repo) is written through the link instead, so the link stays.
put() {
  d=$(dirname "$1"); note_new_folders "$d"; mkdir -p "$d"
  if [ -L "$1" ]; then cat > "$1"; return; fi
  t=$(mktemp "$d/.tensorfactory.XXXXXX")
  if [ -e "$1" ]; then cp -p "$1" "$t"; fi
  if cat > "$t" && mv -f "$t" "$1"; then return; fi
  rm -f "$t"; die "couldn't write $1"
}

# note_new_folders <folder>: during a setup, note in $STATE/dirs each folder about to be made on the way to it.
# Uninstall removes them again once they are empty: a folder left behind would look like the tool's own (found).
note_new_folders() {
  [ -n "${INSTALLING:-}" ] && [ -n "$STATE" ] || return 0
  nd=$1
  while [ ! -d "$nd" ]; do printf '%s\n' "$nd" >> "$STATE/dirs"; nd=$(dirname "$nd"); done
}
remove_made_folders() {  # remove the folders setup made, deepest first, each only once it is empty again
  [ -s "$STATE/dirs" ] || return 0
  awk '{ print length($0) "\t" $0 }' "$STATE/dirs" | sort -rn | cut -f2- | while IFS= read -r d; do rmdir "$d" 2>/dev/null || :; done
}

# jq_set <file> <paths> <filter> [jq args...]: apply a jq filter to a JSON file (missing file = {}); refuse anything jq
# can't parse. <paths> is a JSON list of the key paths the filter sets: a later undo puts exactly those back.
jq_set() {
  f=$1; paths=$2; filter=$3; shift 3
  have jq || die "jq is needed for $TOOL's settings. Install jq and run me again."
  if has_key "$f" '[^[:space:]]'; then
    jq . "$f" > /dev/null 2>&1 || die "$f has comments or isn't plain JSON, so I won't touch it. Add TensorFactory by hand: see the README."
    src=$f
  else
    echo '{}' > "$TMP/empty.json"; src=$TMP/empty.json
  fi
  remember "$f" "json $(printf '%s' "$paths" | jq -c .)"   # one line: the manifest holds one file a line
  jq --rawfile key "$KEY_FILE" --arg base "$BASE_URL" --arg model "$MODEL" --arg keyfile "$KEY_FILE" \
     --argjson context "${CONTEXT:-32768}" --slurpfile all "$TMP/all.json" "$@" \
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
# limit: without it OpenCode takes any model for 200,000 tokens in and 32,000 out, and shortens a chat only near that. The
# answer's share fits in the 15% (16,000 at least) that it keeps free of the context. A size we don't know is left out: a
# guess of 32,768 would shorten a big model's chat far too early
oc_filter='
  ($all | map({(.id): ({name: .name} + if .sized then
      {limit: {context: .context, output: ([32000, ([8192, (.context * 0.15 | floor)] | max)] | min)}} else {} end)}) | add) as $models
  | if has("providers") then
    .providers.tensorfactory = {name: "TensorFactory", package: "@opencode/ai/providers/openai-compatible",
      settings: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: $models}
  else
    .provider.tensorfactory = {npm: "@ai-sdk/openai-compatible", name: "TensorFactory",
      options: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: $models}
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
    printf '    "available_models": ['; comma=''
    while IFS='	' read -r id name window; do
      printf '%s\n      { "name": "%s", "display_name": "%s (TensorFactory)", "max_tokens": %s,\n' "$comma" "$id" "$name" "$window"
      printf '        "capabilities": { "tools": true, "images": false, "parallel_tool_calls": false, "prompt_cache_key": false } }'
      comma=','
    done < "$TMP/all.tsv"
    printf ' ] } } },\n'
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
  models=''
  while IFS='	' read -r id _ window; do
    models="${models:+$models,
    }{ \"name\": \"$id\", \"context_limit\": $window }"
  done < "$TMP/all.tsv"
  printf '{\n  "name": "tensorfactory",\n  "engine": "openai",\n  "display_name": "TensorFactory",\n  "api_key_env": "TENSORFACTORY_API_KEY",\n  "base_url": "%s/chat/completions",\n  "models": [%s],\n  "supports_streaming": true,\n  "requires_auth": true\n}\n' \
    "$BASE_URL" "$models" | put "$f"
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
    printf '%s  models:\n' "$ind"
    while IFS='	' read -r id name window; do
      printf '%s    - id: %s\n%s      name: "%s"\n%s      contextWindow: %s\n%s      maxTokens: 8192\n' \
        "$ind" "$id" "$ind" "$name" "$ind" "$window" "$ind"
      printf '%s      compat:\n%s        maxTokensField: max_tokens\n' "$ind" "$ind"
    done < "$TMP/all.tsv"; } > "$TMP/omp"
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
      models: [$all[] | {id, name: (.name + " (TensorFactory)"), contextWindow: .context, maxTokens: 8192}]}
    | .agents.defaults.model.primary = ("tensorfactory/" + $model)'
}

# Factory Droid: one entry a model in customModels of ~/.factory/settings.json, for models with more than 16,384 tokens of
# context. A window leaves room for the answer, and a model whose window is under Droid's 250,000-token compaction
# default gets a limit of its own at 80% of it, unless the user set one.
FACTORY_DIR=$HOME/.factory
install_droid() {
  f=$FACTORY_DIR/settings.json
  [ "${CONTEXT:-32768}" -gt 16384 ] || die "Droid needs a model with more than 16,384 tokens of context; $MODEL has ${CONTEXT:-32768}. Pick another with --model <id>."
  have jq || die "jq is needed for droid's settings. Install jq and run me again."
  limits='{}'
  if ! { [ -s "$f" ] && jq -e 'has("compactionTokenLimit")' "$f" > /dev/null 2>&1; }; then
    set='{}'; if [ -s "$f" ]; then set=$(jq -c '.compactionTokenLimitPerModel // {}' "$f" 2>/dev/null) || set='{}'; fi
    limits=$(jq -sc --argjson set "$set" '[.[] | select(.context > 16384 and .context - 8192 < 250000)
      | select(.id as $i | $set | has($i) | not) | {(.id): ((.context - 8192) * 4 / 5 | floor)}] | add // {}' "$TMP/all.json")
  fi
  paths=$(jq -sc --argjson limits "$limits" '[.[] | select(.context > 16384) | {in: ["customModels"], key: "model", id}]
    + [$limits | keys[] | ["compactionTokenLimitPerModel", .]]' "$TMP/all.json")
  COUNT=$(count_all 16385)
  jq_set "$f" "$paths" '
    [$all[] | select(.context > 16384)] as $fit | ($fit | map(.id)) as $ids
    | .customModels = ([(.customModels // [])[] | select(.model as $m | $ids | index([$m]) | not)]
      + [$fit[] | {model: .id, displayName: (.name + " (TensorFactory)"), baseUrl: $base, apiKey: "${TENSORFACTORY_API_KEY}",
          provider: "generic-chat-completion-api", maxOutputTokens: 8192, maxContextLimit: (.context - 8192)}])
    | if $limits != {} then .compactionTokenLimitPerModel = ((.compactionTokenLimitPerModel // {}) + $limits) else . end' \
    --argjson limits "$limits"
}

# Claude Code: the user's settings.json sends it to our Messages API. It reads the key with cat (apiKeyHelper), its /model
# list holds our models instead of Claude's, whose ids answer 404 here, and each alias it calls by itself (opus, haiku for
# background work, the auto-mode check) is the start model. The empty variables beat ones the shell exports or the file
# had: another key ranks above the helper and must not be sent to us, nor may a header with a gateway's secret, a cloud
# provider's switch would win over the URL, and ANTHROPIC_MODEL over the start model. A gateway the user had before comes
# back on uninstall.
# Claude Code doesn't know these models' windows: [1m] after an id says 1M tokens, and one number says it for all the
# others, so that is the smallest of them. Under 64,000 tokens its own instructions leave no room, so such models stay out.
CLAUDE_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
install_claude() {
  f=$CLAUDE_DIR/settings.json
  [ "${CONTEXT:-32768}" -ge 64000 ] || die "Claude Code needs a model with at least 64,000 tokens of context; $MODEL has ${CONTEXT:-32768}. Pick another with --model <id>."
  safe_path "$KEY_FILE"
  COUNT=$(count_all 64000)
  jq_set "$f" '[["apiKeyHelper"],["model"],["modelPicker"],["env","ANTHROPIC_BASE_URL"],["env","ANTHROPIC_API_KEY"],
      ["env","ANTHROPIC_AUTH_TOKEN"],["env","ANTHROPIC_CUSTOM_HEADERS"],["env","ANTHROPIC_MODEL"],
      ["env","CLAUDE_CODE_USE_BEDROCK"],["env","CLAUDE_CODE_USE_VERTEX"],["env","CLAUDE_CODE_USE_FOUNDRY"],
      ["env","CLAUDE_CODE_USE_ANTHROPIC_AWS"],["env","CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD"],["env","CLAUDE_CODE_USE_MANTLE"],
      ["env","ANTHROPIC_DEFAULT_OPUS_MODEL"],["env","ANTHROPIC_DEFAULT_SONNET_MODEL"],
      ["env","ANTHROPIC_DEFAULT_HAIKU_MODEL"],["env","ANTHROPIC_DEFAULT_FABLE_MODEL"],["env","CLAUDE_CODE_AUTO_MODE_MODEL"],
      ["env","CLAUDE_CODE_MAX_CONTEXT_TOKENS"]]' '
    def called: if .context >= 1000000 then .id + "[1m]" else .id end;
    [$all[] | select(.context >= 64000)] as $fit | ($fit[0] | called) as $start
    | .apiKeyHelper = ("cat \u0027" + $keyfile + "\u0027") | .model = $start
    | .modelPicker = {replaceBuiltInOptions: true, options: [$fit[] | {model: called, label: .name, description: .id}]}
    | .env = ((.env // {}) + {ANTHROPIC_BASE_URL: ($base | sub("/v1/?$"; "")), ANTHROPIC_API_KEY: "", ANTHROPIC_AUTH_TOKEN: "",
        ANTHROPIC_CUSTOM_HEADERS: "", ANTHROPIC_MODEL: "",
        CLAUDE_CODE_USE_BEDROCK: "", CLAUDE_CODE_USE_VERTEX: "", CLAUDE_CODE_USE_FOUNDRY: "",
        CLAUDE_CODE_USE_ANTHROPIC_AWS: "", CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD: "", CLAUDE_CODE_USE_MANTLE: "",
        ANTHROPIC_DEFAULT_OPUS_MODEL: $start, ANTHROPIC_DEFAULT_SONNET_MODEL: $start, ANTHROPIC_DEFAULT_HAIKU_MODEL: $start,
        ANTHROPIC_DEFAULT_FABLE_MODEL: $start, CLAUDE_CODE_AUTO_MODE_MODEL: $start,
        CLAUDE_CODE_MAX_CONTEXT_TOKENS: ([$fit[].context | select(. < 1000000)] | min // 1000000 | tostring)})'
}

# cat_nl <file>: print the file (if any), ending it with a line break when its last line has none
cat_nl() { if [ -s "$1" ]; then cat "$1"; [ -z "$(tail -c 1 "$1")" ] || echo; fi; }
# no_bom <file>: print it without the byte order mark some Windows editors save
no_bom() { LC_ALL=C sed "1s/^$(printf '\357\273\277')//" "$1"; }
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
      models: [$all[] | {id, name, contextWindow: .context}]}'
  jq_set "$PI_DIR/settings.json" '[["defaultProvider"],["defaultModel"]]' '.defaultProvider = "tensorfactory" | .defaultModel = $model'
}

# toml_names <file> <table>: the file defines <table>.tensorfactory in one of TOML's ways, or the whole table on one line
# (`mcp_servers = { ... }`), which nothing can be added to. Codex doesn't start when we define it a second time.
toml_names() {
  [ -e "$1" ] && no_bom "$1" | awk -v t="$2" '
    { gsub(/["\047]tensorfactory\.[^"\047]*["\047]/, "other"); gsub(/[[:space:]"\047]/, "") }   # "tensorfactory.x" is another name
    /^\[/ { sub(/#.*/, ""); at = $0; if (index($0, "[" t ".tensorfactory]") == 1 || index($0, "[" t ".tensorfactory.") == 1) f = 1 }
    at == "" && (index($0, t "=") == 1 || index($0, t ".tensorfactory=") == 1 || index($0, t ".tensorfactory.") == 1) { f = 1 }
    at == "[" t "]" && (index($0, "tensorfactory=") == 1 || index($0, "tensorfactory.") == 1) { f = 1 }
    END { exit !f }'
}
# Codex-style config.toml (Codex CLI and its fork Open Interpreter): root keys must come before the first table,
# so they go in a block at the top, and the provider tables in a block at the end. The key is read by a command.
# toml_install <file> <root keys we write, as an awk alternation> <wire_api> <extra root lines>
toml_install() {
  c=$1
  # Our block goes in front, and a byte order mark in the middle of the file is an error
  : > "$TMP/theirs"; if [ -e "$c" ]; then no_bom "$c" > "$TMP/theirs"; fi
  if awk -v k="^[[:space:]]*($2)[[:space:]]*=" '/^[[:space:]]*\[/ { exit } $0 ~ k { f = 1 } END { exit !f }' "$TMP/theirs"; then
    die "$c already sets one of $(echo "$2" | tr '|' ' '), so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  if toml_names "$c" model_providers; then
    die "$c already has a tensorfactory provider, or all its providers on one line, so I won't touch it."; fi
  safe_path "$KEY_FILE"
  remember "$c" mark
  {
    echo "# $BEGIN_MARK"; printf 'model_provider = "tensorfactory"\nmodel = "%s"\n%s\n' "$MODEL" "$4"; echo "# $END_MARK"
    cat_nl "$TMP/theirs"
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

# Qwen Code: OpenAI-compatible models in ~/.qwen/settings.json, their key read from TENSORFACTORY_API_KEY.
install_qwen() {
  have jq || die "jq is needed for qwen's settings. Install jq and run me again."
  jq_set "${QWEN_HOME:-$HOME/.qwen}/settings.json" \
    "$(jq -sc '[["model","name"],["security","auth","selectedType"]] + [.[] | {in: ["modelProviders","openai"], id}]' "$TMP/all.json")" '
    ($all | map(.id)) as $ids
    | .modelProviders.openai = ([$all[] | {id, name: (.name + " (TensorFactory)"), envKey: "TENSORFACTORY_API_KEY", baseUrl: $base,
        generationConfig: {contextWindowSize: .context}}]
      + ((.modelProviders.openai // []) | map(select(.id as $i | $ids | index([$i]) | not))))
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
        models: [$all[] | {id, name, context_window: .context, default_max_tokens: 8192}]}
      | .models.large = {provider: "tensorfactory", model: $model} | .models.small = {provider: "tensorfactory", model: $model}'
    return
  fi
  if has_key "$CRUSH_DIR/crushrc" 'provider add tensorfactory'; then die "$CRUSH_DIR/crushrc already adds a tensorfactory provider."; fi
  {
    printf 'provider add tensorfactory --type completions --base-url "%s" --api-key "$(cat %s)"\n' "$BASE_URL" "'$KEY_FILE'"
    while IFS='	' read -r id name window; do
      printf 'model add tensorfactory/%s --name "%s" --context-window %s --default-max-tokens 8192\n' "$id" "$name" "$window"
    done < "$TMP/all.tsv"
    printf 'model large tensorfactory/%s\nmodel small tensorfactory/%s\n' "$MODEL" "$MODEL"
  } | append_block "$CRUSH_DIR/crushrc"
}

# ---------- uninstall ----------
# Surgical undo when someone changed a file after install: JSON gets our keys back to their old values; marked text loses its block.
undo_json() {  # $1 file, $2 backup or absent, $3 the JSON list of key paths install set
  old_file=$2; [ "$old_file" != absent ] || old_file=/dev/null
  case $TOOL in mcp-*) entry=$(mcp_entry) ;; *) entry=null ;; esac
  jq --slurpfile old "$old_file" --argjson paths "$3" --arg tool "$TOOL" --argjson entry "$entry" '
    # Decide against the current document, not one with half of a provider/model pair already restored.
    . as $current |
    def switched($p):
      if $tool == "claude" then ($current.apiKeyHelper // "" | tostring | contains("/tensorfactory/api_key") | not)
      elif $tool | startswith("mcp-") then (try ($current | getpath($p)) catch null) as $now | $now != null and $now != $entry
      elif $p == ["model"] or $p == ["agents","defaults","model","primary"] then
        (($current | getpath($p)) // "" | tostring | startswith("tensorfactory/") | not)
      elif $tool == "pi" and ($p == ["defaultProvider"] or $p == ["defaultModel"]) then $current.defaultProvider != "tensorfactory"
      elif $tool == "crush" and $p[0] == "models" then ($current | getpath($p)).provider != "tensorfactory"
      elif $tool == "qwen" then
        ([$current.modelProviders.openai[]? | select(.envKey == "TENSORFACTORY_API_KEY") | .id] | index([$current.model.name]) | not)
          or ($p != ["model","name"] and $current.security.auth.selectedType != "openai")
      elif $p == ["lastUsedProvider"] then $current.lastUsedProvider != "openai-compatible"
      elif $p == ["actModeApiProvider"] then $current.actModeApiProvider != "openai"
      elif $p == ["planModeApiProvider"] then $current.planModeApiProvider != "openai"
      else false end;
    def had($p): $old[0] | any(paths; . == $p);
    def back($p): if had($p) then setpath($p; $old[0] | getpath($p)) else delpaths([$p]) end;
    def prune($p): reduce range(($p | length) - 1; 0; -1) as $i (.;
      if (try getpath($p[:$i]) catch null) == {} and (had($p[:$i]) | not) then delpaths([$p[:$i]]) else . end);
    def drop($p; $k; $id):   # take our element out of the array, put back the one it replaced, keep what the user added
      ([$old[0] | try getpath($p)[] catch empty | select(type == "object" and .[$k] == $id)]) as $was
      | ([try getpath($p)[] catch empty | select((type == "object" and .[$k] == $id) | not)]) as $rest
      | if had($p) or ($rest | length) > 0 then setpath($p; $was + $rest) else delpaths([$p]) end;
    reduce $paths[] as $e (.;
      if ($e | type) == "object" then drop($e.in; $e.key // "id"; $e.id) | prune($e.in)
      elif switched($e) then . else back($e) | prune($e) end)
  ' "$1"
}
# Print only the marked lines (for their checksum) or only the rest (for undo). Reject unpaired markers.
marked_lines() {
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" -v inside="$2" '
      index($0, b) { if (open) bad = 1; open = 1; n++; next }
      index($0, e) { if (!open) bad = 1; open = 0; next }
      (open + 0) == inside { print }
      END { if (open || bad || !n) exit 3 }' "$1"
}
block_sum() { marked_lines "$1" 1 | cksum | tr -d ' \t'; }
# toml_unsure: stdin has lines toml_rest can read wrong: a text or list of several lines, our model or table spelled
# another way. Then the file stays as it is.
toml_unsure() {
  s='[[:space:]]' q="[\"']" t='(model_providers|mcp_servers)'
  grep -qE "\"\"\"|'''|=$s*\\[(.*,)?$s*(#.*)?\$|^$s+model$s*=|^$s*${q}model$q$s*=|^$s*\\[($s+$t|$q$t|$t($s|\\.$s|\\.${q}tensorfactory$q|\\.tensorfactory$s))"
}
# Codex and its fork Open Interpreter write into our blocks (a folder the user trusts, a pick in /model, an MCP server) and
# take our marks out with a table beside them, as `codex mcp remove` does. toml_rest prints the file without our marks, keys
# and tables, and with all the rest, wherever it is; with $whole set it looks for ours in the whole file. The model is
# ours only while our provider is there: one the user switched to stays, with its model. The MCP server is ours only with
# our address and our key variable. The file is read twice, as the order of the lines is free.
# toml_where <file> <its lines outside our marks> comes first: it sets t and own for toml_rest, and whole when a pair of
# marks is gone or a table of ours is outside them (Codex saves a tool the user always allows in one).
toml_where() {
  t=model_providers want=2 sp='[[:space:]]*' quo="[\"']?"
  case $TOOL in   # own: the root key toml_install adds for this tool besides the provider and the model
    mcp-*) t=mcp_servers want=1 own='' ;;
    interpreter) own='^harness[[:space:]]*=[[:space:]]*""' ;;
    *) own='^model_context_window[[:space:]]*=' ;;
  esac
  if [ "$(grep -cF "$BEGIN_MARK" "$1")" != "$want" ] ||
    grep -qE "^$sp\\[$sp$quo$t$quo$sp\\.$sp(tensorfactory|\"tensorfactory\"|'tensorfactory')${sp}[].]" "$2"; then whole=1; fi
}
toml_rest() {
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" -v t="$t" -v all="$whole" -v own="$own" -v url="$MCP_URL" '
      BEGIN { name = "^[[:space:]]*\\[" t "\\.tensorfactory[].]" }
      function out() { print; n++; cut = 0; loose = /^[[:space:]]*(#|$)/ }
      NR > 1 && FNR == 1 { again = 1; table = named = 0 }
      index($0, b) { open = cut = 1; next }
      index($0, e) { open = 0; cut = 1; next }
      { head = /^[[:space:]]*\[/ }
      head { table = 1; named = $0 ~ name }
      !again {
        if (!table && /^model_provider[[:space:]]*=[[:space:]]*["\047]tensorfactory["\047]/) used = 1
        if (named && $0 ~ "^[[:space:]]*url[[:space:]]*=[[:space:]]*[\"\047]" url "[\"\047]") address = 1
        if (named && /^[[:space:]]*bearer_token_env_var[[:space:]]*=[[:space:]]*["\047]TENSORFACTORY_API_KEY["\047]/) key = 1
        next
      }
      !all && !open { out(); next }
      table && named && (t != "mcp_servers" || (address && key)) { if (/^[[:space:]]*#/) out(); else cut = 1; next }
      table { if (head && cut && n && !loose) print ""; out(); next }
      t == "mcp_servers" { out(); next }
      /^(model_provider|model)[[:space:]]*=/ { if (used) cut = 1; else out(); next }
      ($0 ~ own && (!all || used)) || ($0 == "" && (!all || !n)) { cut = 1; next }
      { out() }' "$1" "$1"
}

# Prepare edits before touching any file. A damaged block must leave the whole tool and its manifest retriable.
prepare_undo() {
  row=0
  while IFS='	' read -r p b s k; do
    row=$((row + 1)); staged=$TMP/undo-$TOOL-$row
    # A failed repair can roll back a new manifest for this same tool and row in the same invocation.
    rm -f "$staged" "$staged.cut"
    [ "$b" = absent ] || [ -f "$b" ] || die "Missing backup for $p. Restore $b and try again."
    [ -e "$p" ] && [ "$(sum_of "$p")" != "$s" ] || continue
    if [ "$b" != absent ] && cmp -s "$p" "$b"; then continue; fi
    case $k in
      own) : > "$staged" ;;
      json*) have jq || die "jq is needed to undo $p"
        if ! undo_json "$p" "$b" "${k#json }" > "$staged" || [ ! -s "$staged" ]; then die "Couldn't read $p. Fix its JSON and try again."; fi ;;
      mark*) whole='' intact=1; marked_lines "$p" 0 > "$staged" || whole=1
             case $TOOL in codex|interpreter|mcp-codex) toml_where "$p" "$staged" ;; esac
             if [ -n "$whole" ] || [ "$k" != "mark $(block_sum "$p")" ]; then
               case $TOOL in
                 codex|interpreter|mcp-codex) toml_rest "$p" > "$staged"
                   # When the rest still names our provider, we didn't find all of ours
                   if if [ -z "$whole" ]; then marked_lines "$p" 1; else cat "$p"; fi | toml_unsure; then intact=''
                   elif [ "$TOOL" != mcp-codex ] &&
                     grep -qE "^[^#]*model_provider[\"']?[[:space:]]*=[[:space:]]*[\"']tensorfactory[\"']" "$staged"; then intact=''
                   else : > "$staged.cut"; fi
                   # Nothing left of a file that setup made: no staged copy, so undo_files deletes it
                   if [ "$b" = absent ] && [ ! -s "$staged" ]; then rm -f "$staged"; fi ;;
                 *) if [ -n "$whole" ] || [ "$k" != mark ]; then intact=''; fi ;;
               esac
             fi
             if [ -z "$intact" ]; then
               say "The TensorFactory block in $p isn't intact. I left ${TOOL#mcp-} alone. Move your edits outside the block, restore its original lines and markers, then try again."
               return 1
             fi ;;
    esac
  done < "$MANIFEST"
}

undo_files() {
  kept='' copies='' archive='' row=0
  while IFS='	' read -r p b _ k; do
    row=$((row + 1)); staged=$TMP/undo-$TOOL-$row
    if [ -f "$staged.cut" ]; then
      # Somebody wrote into our block: what goes with our lines can be theirs, so the file is kept as it is now
      [ -n "$archive" ] || archive=$(mktemp -d "$CONF_HOME/tensorfactory-backup.XXXXXX")
      cp -p "$p" "$archive/"
      copies="$copies
  $p (as it was just now: $archive/${p##*/})"
    fi
    if [ ! -f "$staged" ]; then
      # Untouched or missing: restore original bytes before doctor can make a new backup.
      if [ "$b" = absent ]; then rm -f "$p"; else mkdir -p "$(dirname "$p")"; cp -p "$b" "$p"; fi
    else
      if [ "$k" = own ]; then
        case ${1:-}:$p in remove:"$TF_DIR"/*)
          [ -n "$archive" ] || archive=$(mktemp -d "$CONF_HOME/tensorfactory-backup.XXXXXX")
          mv "$p" "$archive/"; p=$archive/${p##*/} ;;
        esac
        kept="$kept
  $p (you edited it after setup, so it stays; delete it if you don't need it)"
      else put "$p" < "$staged"; fi
      # A repair sets the tool up again right away, and that backs up the file with their edits. The older copy can hold
      # a token, so it isn't left lying around.
      if [ "$b" != absent ] && [ "${1:-}" != repair ]; then
        # Outside TF_DIR: remove and later setups must not erase the copy we tell the user about.
        [ -n "$archive" ] || archive=$(mktemp -d "$CONF_HOME/tensorfactory-backup.XXXXXX")
        kept="$kept
  $p (your copy from before: $archive/$TOOL/${b##*/})"
      fi
    fi
  done < "$MANIFEST"
  kept=$copies$kept
  if [ -n "$archive" ] && [ "${1:-}" != repair ] && [ -d "$STATE/backup" ]; then mv "$STATE/backup" "$archive/$TOOL"; fi
}

uninstall() {
  case $TOOL in mcp-*) from=$(name_of "$TOOL") ;; *) from=$TOOL ;; esac
  if [ ! -s "$MANIFEST" ]; then
    archive_old_backup "$TOOL"
    say "TensorFactory isn't set up in $from by this script."; rm -rf "$STATE"
  else
    if [ $# -eq 0 ] && ! prepare_undo; then return 1; fi
    [ "$TOOL" != mcp-claude ] || mcp_claude_out
    if mcp_named "$TMP/undo-$TOOL-1"; then say "The server named tensorfactory in $(name_of "${TOOL#mcp-}") isn't ours any more, so it stays."; fi
    undo_files "$@"
    remove_made_folders
    rm -rf "$STATE"
    if [ -n "$kept" ]; then
      say "Took TensorFactory out of $from. These files changed after setup, so I removed only our lines:$kept"
    else
      say "Took TensorFactory out of $from. Every file is back the way it was."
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
  elif holds_tool_files "$2"; then case $2 in "$HOME"/*) echo "settings in ~/${2#"$HOME"/}" ;; *) echo "settings in $2" ;; esac
  else return 1; fi
}
# holds_tool_files <folder>: true when it holds a file this script didn't write. An empty folder, or one with nothing
# but a setup's own files, is left over (by an uninstalled tool, or an earlier setup) and is no sign the tool is here.
holds_tool_files() {
  [ -d "$1" ] || return 1
  if ls "$TF_DIR"/installs/*/manifest > /dev/null 2>&1; then cut -f1 "$TF_DIR"/installs/*/manifest > "$TMP/ours"
  else : > "$TMP/ours"; fi
  find "$1" \( -type f -o -type l \) 2>/dev/null | grep -Fvx -f "$TMP/ours" | grep -q .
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
    claude) cmd_or_dir claude "$CLAUDE_DIR" ;;
    *) return 1 ;;
  esac
}
# install_cmd <tool>: the tool's own install command, from its official docs, for what this computer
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
    claude) have bash && echo 'curl -fsSL https://claude.ai/install.sh | bash' ;;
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
  if [ -n "$COUNT" ]; then say "TensorFactory is set up in $TOOL with $COUNT models. It starts with $MODEL."
  else say "TensorFactory is set up in $TOOL with $MODEL."; fi
  case $TOOL in
    opencode|kilo) say "Your key is read from $KEY_FILE." ;;
    cline) say "Reload VS Code (or restart the Cline CLI) to use it." ;;
    pi|interpreter|codex|crush|omp) say "Your key is read from $KEY_FILE each time." ;;
    claude)
      say "Claude Code now uses TensorFactory and your credit, not your Claude plan or Anthropic key. Pick a model with /model."
      say "Your key is read from $KEY_FILE each time." ;;
    aider) say "Aider reads the key from $TF_DIR/aider.env, so your own OPENAI_API_KEY stays as it is elsewhere." ;;
    hermes) say "Switch to any other model with /model custom:<id>. $ME models lists the ids."
      say "Hermes reads the key from $HERMES_DIR/.env."; [ -z "$HERMES_HINT" ] || say "$HERMES_HINT" ;;
    zed|goose|qwen|openclaw|droid)
      say "$TOOL reads the key from TENSORFACTORY_API_KEY. Add this line to your shell profile, then restart $TOOL:"
      say "  export TENSORFACTORY_API_KEY=\"\$(cat $KEY_FILE)\""
      [ -z "$GOOSE_HINT" ] || say "$GOOSE_HINT" ;;
  esac
  [ -z "$OMP_HINT" ] || say "$OMP_HINT"
  [ "$TOOL" != droid ] || say "Pick one in Droid under Custom Models in /model."
  [ "$TOOL" != omp ] || say "The first time, oh-my-pi sends a few short test requests to learn how the model's thinking switches on and off."
  [ "$TOOL" != crush ] || say "If you once picked a model inside Crush, it may still start with that one: pick TensorFactory in Crush's model list."
  [ -n "${WIZARD:-}" ] || say "Undo: $ME uninstall $TOOL"
}
# picked_model: the start model the tool's own settings name now, when it is one of ours: a pick with /model is saved there
picked_model() {
  case $TOOL in
    claude) f=$CLAUDE_DIR/settings.json; e='.model' ;;
    opencode|kilo) f=$(json_of "$CONF_HOME/$TOOL/$TOOL"); e='.model | ours' ;;
    openclaw) f=$OPENCLAW_DIR/openclaw.json; e='.agents.defaults.model.primary | ours' ;;
    pi) f=$PI_DIR/settings.json; e='select(.defaultProvider == "tensorfactory") | .defaultModel' ;;
    qwen) f=${QWEN_HOME:-$HOME/.qwen}/settings.json; e='.model.name' ;;
    crush) f=$CRUSH_DIR/crush.json; e='.models.large | select(.provider == "tensorfactory") | .model' ;;
    *) return 0 ;;
  esac
  id=$(jq -r 'def ours: strings | select(startswith("tensorfactory/")) | sub("^tensorfactory/"; "");
    '"$e"' | strings | sub("\\[1m\\]$"; "")' "$f" 2>/dev/null) || return 0
  if [ -n "$id" ] && listed "$id"; then printf '%s\n' "$id"; fi
}
listed() { chat_models | cut -f1 | grep -Fqx "$1"; }
# keep_setup: a copy of every file of the tool's setup and of its records, in WAS, before it comes out to go in again
keep_setup() {
  copy=$TMP/was-$TOOL; rm -rf "$copy"; mkdir -p "$copy/files"; cp -pR "$STATE" "$copy/state"
  row=0
  while IFS='	' read -r p _; do
    row=$((row + 1)); if [ -e "$p" ]; then cp -p "$p" "$copy/files/$row"; fi
  done < "$MANIFEST"
  WAS=$copy
}
# take_back: the end of a setup that failed. What it wrote goes, and the setup from before comes back as it was.
take_back() {
  if [ -n "$INSTALLING" ]; then INSTALLING=''; seal; uninstall > /dev/null 2>&1 || true; fi
  [ -n "$WAS" ] || return 0
  row=0
  while IFS='	' read -r p _; do
    row=$((row + 1))
    if [ -e "$WAS/files/$row" ]; then mkdir -p "$(dirname "$p")"; cp -p "$WAS/files/$row" "$p"; else rm -f "$p"; fi
  done < "$WAS/state/manifest"
  rm -rf "$STATE"; mkdir -p "$TF_DIR/installs"; cp -pR "$WAS/state" "$STATE"
  [ -z "$made" ] || rm -rf "$made"   # the file is back, so its copy isn't needed
  say "Your setup from before is unchanged."
}
# run_tool <tool>: set it up in a subshell. A setup that stops halfway is rolled back, so it leaves every file as it
# found it, and the other tools in this run go on.
# Call it as a plain command (try_tool), never inside if, && or ||: there the shell turns set -e off in the subshell too.
try_tool() { set +e; run_tool "$1"; RC=$?; set -e; return 0; }
run_tool() {
  (
    set -e
    state_of "$1"; KEEP_KEY=1 INSTALLING='' WAS='' copies='' made=''
    trap take_back EXIT
    trap 'exit 1' INT TERM
    # Set up before: ours comes out and goes in again, so the same command brings models added since, or another --model.
    # Without one it keeps the model picked in the tool, else the one of the last setup, while that is still listed.
    if [ -s "$MANIFEST" ]; then
      had=$(picked_model); [ -n "$had" ] || had=$(setup_model "$TOOL")
      prepare_undo || exit 1
      keep_setup
      uninstall repair > /dev/null; made=$archive
      # shellcheck disable=SC2030,SC2031  # on purpose: the model is this tool's alone, not the next one's
      if [ -z "$ASKED" ] && [ -n "$had" ] && [ "$had" != "$MODEL" ] && listed "$had"; then MODEL=$had; pick_model; fi
    fi
    mkdir -p "$STATE"; : > "$MANIFEST"
    GOOSE_HINT='' OMP_HINT='' HERMES_HINT='' COUNT=''
    if ! one_model "$TOOL" && [ "$TOOL" != hermes ]; then COUNT=$(count_all); fi   # how many models its own list gets
    INSTALLING=1
    "install_$TOOL"
    [ "$COUNT" != 1 ] || COUNT=''
    seal
    printf 'model=%s\nwhen=%s\nmanifest=%s\nmodels=%s\n' "$MODEL" "$(date -u +%Y-%m-%d)" "$(sum_of "$MANIFEST")" "$COUNT" > "$STATE/info"
    INSTALLING='' WAS=''
    # On the error output: doctor throws the other away
    [ -z "$copies" ] || say "Our lines in $TOOL's settings were changed after setup. I put them in again and kept a copy:$copies" >&2
    tool_hints
  )
}

# ---------- models, prices and the test call ----------
# A price as the console shows it: cents for a dollar or more, the exact figure below a cent. A context size: 1M, 256K.
JQ_USD='def usd: if . == null then null elif . < 0.01 then "$\(.)" else "$" + ((. * 100 | round) / 100 | tostring
  | if test("\\.[0-9]$") then . + "0" elif test("\\.") then . else . + ".00" end) end;
  def size: if . >= 1000000 then "\((. / 1048576 * 10 | round) / 10)M" else "\((. / 1024) | round)K" end;'
# chat_models: one line per chat model, $MODEL first, then in the list's order (popular first):
# id <tab> "$in / $out per 1M tokens, 256K context"
# shellcheck disable=SC2031  # run_tool's own MODEL is meant to stay in its subshell
chat_models() {
  jq -r "$JQ_USD"'
    def chat: if has("kind") then .kind == "language" or .kind == "chat"
      else .context_length != null or (try (.capabilities.context != null) catch false) end;
    def note: ((.price_per_million_tokens_usd // {}) as $p
      | [if $p.input != null then "\($p.input | usd) in / \($p.output | usd) out per 1M tokens" else empty end,
         ((.context_length // (try .capabilities.context catch null)) | numbers | "\(size) context")]
      | join(", "));
    def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
    def tools: (try .capabilities.tools catch null) as $c | if ($c | type) == "boolean" then $c else .tools == true end;
    ([(.items // .data // [])[] | objects | select(chat and (.status | if . == null then "available" else . end) == "available")]) as $all
    | (any($all[]; flagged)) as $flags
    | ([$all[] | select(.id == $first)] + [$all[] | select(.id != $first)])[]
    | "\(.id)\t\(note)\(if $flags and (tools | not) then ", no tool calls" else "" end)"' --arg first "$MODEL" "$TMP/models.json"
}
# pick_model_from_list <title> <word for the first row>: the chat models in a search list, the one pick_model chose
# (MODEL) first; sets MODEL, its prices and context. False when stopped.
pick_model_from_list() {
  chat_models > "$TMP/chat"
  menu_reset; first=1
  while IFS='	' read -r id note; do
    if [ -n "$first" ]; then note="$2, $note"; first=''; fi
    menu_add "$id" "$note" '' ''
  done < "$TMP/chat"
  show_search_list "$1" pick || return 1
  MODEL=$(sed -n "${PICKS}p" "$TMP/chat" | cut -f1)
  pick_model
}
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
    if ! record_ok "$t"; then say "    $(cross) $(record_fix)"
    elif set_up "$t"; then
      m=$(setup_model "$t")
      if [ -z "$m" ]; then say "    $(cross) $n: setup record incomplete. Run: $ME doctor"; continue; fi
      w=$(sed -n 's/^when=//p' "$TF_DIR/installs/$t/info" 2>/dev/null || :)
      many=$(sed -n 's/^models=//p' "$TF_DIR/installs/$t/info" 2>/dev/null || :)
      if [ -n "$many" ]; then say "    $(tick) $(printf '%-17s' "$n") set up with $many models${w:+ on $w}, starts with $m"
      else say "    $(tick) $(printf '%-17s' "$n") set up with $m${w:+ on $w}"; fi
    elif why=$(found "$t"); then say "    $(paint 33 '·') $(printf '%-17s' "$n") found ($why), not set up"
    else say "    $(dim "- $(printf '%-17s' "$n") not found")"; fi
  done
  for a in $(mcp_connected); do
    say "    $(tick) $(name_of "mcp-$a"): connected on $(sed -n 's/^when=//p' "$TF_DIR/installs/mcp-$a/info")"
  done
  [ -n "$(installed_tools)" ] || say "Set it up with: $ME"
}
doctor() {
  require_records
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
    m=$(setup_model "$t")
    [ -n "$m" ] || bad="setup record incomplete. Run: $ME doctor --yes"
    while IFS='	' read -r p _ s _; do
      if [ ! -e "$p" ]; then bad="$p is gone"; break; fi
      [ "$(sum_of "$p")" = "$s" ] || changed="${changed:+$changed, }$p"
    done < "$MANIFEST"
    if [ -z "$bad" ] && [ -n "$m" ] && [ -n "$models_ok" ] && ! listed "$m"; then
      bad="its model $m is no longer listed"
    fi
    if [ -n "$bad" ]; then say "  $(cross) $n: $bad"; problems=$((problems + 1)); fixes="$fixes $t"
    else say "  $(tick) $n${m:+: $m}"; [ -z "$changed" ] || say "    $(dim "edited since setup: $changed")"; fi
  done
  [ -n "$(installed_tools)" ] || say "  $(dim "No tool is set up yet. Set one up with: $ME")"
  if [ -s "$KEY_FILE" ] && [ -n "$models_ok" ] && [ -n "$(installed_tools)" ]; then
    first=$(installed_tools | cut -d' ' -f1)
    MODEL=$(setup_model "$first")
    if [ -n "$MODEL" ]; then
      if test_call; then say "  $(tick) A 1-token test call to $MODEL answered with your key"
      else say "  $(cross) Test call: $CALL_FIX"; problems=$((problems + 1)); fi
    fi
  fi
  for t in $fixes; do
    if [ -n "$YES" ] || { can_ask && ask_yes "Set $(name_of "$t") up again?"; }; then
      state_of "$t"; prepare_undo || continue
      MODEL=''; pick_model
      try_tool "$t" > /dev/null
      if [ "$RC" -eq 0 ]; then say "  $(tick) $(name_of "$t") set up again with $(setup_model "$t")"; problems=$((problems - 1))
      else say "  $(cross) $(name_of "$t"): setting it up again failed. Run: $ME setup $t"; fi
    fi
  done
  if [ "$problems" -eq 0 ]; then say "All good."; return 0; fi
  say "$problems thing(s) need attention."; return 1
}

# ---------- the guided setup ----------
# draw_title <plain title>: the wordmark, or the plain title where it can't be drawn
draw_title() {
  banner || say "$(bold "$1")"
  say ''
}
wizard() {
  require_records
  WIZARD=1
  # the menu already drew its title; `setup` on its own draws one
  if [ -z "${MENU:-}" ]; then draw_title 'TensorFactory setup'; fi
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
  tag='suggested'
  if [ -n "$MODEL" ]; then safe "the model id" "$MODEL"; tag='your --model'; fi
  pick_model
  # only a tool that holds one model needs the question; the others get them all
  names='' ones=''
  for t in $CHOSEN; do
    names="${names:+$names, }$(name_of "$t")"
    if one_model "$t"; then ones="${ones:+$ones, }$(name_of "$t")"; fi
  done
  if [ -n "$ones" ]; then
    say ''
    pick_model_from_list "$ones: which model?" "$tag" || exit 1
  fi
  safe "the model id" "$MODEL"
  say ''
  if [ "$ones" = "$names" ] || [ "$(count_all)" = 1 ]; then with="with $MODEL"
  elif [ -n "$ones" ]; then with="with $MODEL, and every model in the rest"
  else with="with all $(count_all) models"; fi
  ask_yes "Set up $names $with?" || { say "Stopped."; return 0; }
  say ''
  for t in $CHOSEN; do if ! found "$t" > /dev/null; then offer_install "$t"; fi; done
  ok_n=0 fail_n=0
  for t in $CHOSEN; do
    archive_old_backup "$t"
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

# ---------- the service and the models ----------
# What a model is, its price, context and recent record, for the models list and a model's page
JQ_MODEL="$JQ_USD"'
  def kindname: {language: "chat", chat: "chat", image: "image", video: "video", speech: "speech to text",
    tts: "text to speech", embedding: "embeddings", music: "music", decision: "decisions"}[.kind // ""] // (.kind // "model");
  def price: (.price_per_million_tokens_usd // {}) as $p
    | if $p.input != null and ($p.output // 0) > 0 then "\($p.input | usd) in / \($p.output | usd) out per 1M tokens"
      elif $p.input != null then "\($p.input | usd) per 1M tokens"
      elif (.price_per_image_usd | type) == "number" then "\(.price_per_image_usd | usd) per image"
      else empty end;
  def ctx: .context_length | numbers | select(. > 0) | "\(size) context";
  def stat: .stats | objects | select(.p95_s != null) | "p95 \(.p95_s) s, \(.success_pct)% worked";
  def soon: (.status // "available") != "available";
  def models: [(.items // .data // [])[] | objects];'
# check_service: is the API up? GET /models needs no key. SERVICE_MS: how long it took; the list is in $TMP/models.json
SERVICE_MS='' SERVICE_ERR=''
check_service() {
  have curl || die "curl is needed to reach TensorFactory."
  have jq || die "jq is needed to read the model list."
  r=$(curl --connect-timeout 10 --max-time 60 -fsS -o "$TMP/models.json" -w '%{time_total}' -A "$UA" "$BASE_URL/models" 2> "$TMP/curl-err") || r=''
  if [ -n "$r" ] && jq -e '(.items // .data) | type == "array" and
      all(.[]; type == "object" and (.id | type == "string" and test("\\S")))' "$TMP/models.json" > /dev/null 2>&1; then
    SERVICE_MS=$(awk -v s="$r" 'BEGIN { printf "%d", s * 1000 + 0.5 }'); return 0
  fi
  SERVICE_ERR=$(sed 's/^curl: ([0-9]*) //' "$TMP/curl-err" | head -1); return 1
}
# list_model_rows: id <tab> a line about it, for every model on the list: the ones you can call first, each group in the
# list's order (popular first)
list_model_rows() {
  jq -r "$JQ_MODEL"'models | ([.[] | select(soon | not)] + [.[] | select(soon)])[]
    | "\(.id)\t" + (if soon then "coming soon" else ([kindname, price, ctx, stat] | join(", ")) end)' "$TMP/models.json"
}
# show_models: the service's state, then every model. On a terminal the list can be searched, and Enter shows a model
# (show_model_page); elsewhere it is printed whole.
show_models() {
  if ! check_service; then
    say "$(cross) TensorFactory's API isn't answering at $BASE_URL/models${SERVICE_ERR:+: $SERVICE_ERR}"
    say "$(dim "Try again in a minute. If it lasts, tell us: $ME feedback")"; return 1
  fi
  up=$(jq "$JQ_MODEL"'[models[] | select(soon | not)] | length' "$TMP/models.json")
  soon=$(jq "$JQ_MODEL"'[models[] | select(soon)] | length' "$TMP/models.json")
  s=''; [ "$soon" = 0 ] || s=", $soon coming soon"
  say "$(tick) TensorFactory's API is up: it answered in $SERVICE_MS ms. $up models you can call$s."
  list_model_rows > "$TMP/rows"
  if [ -t 1 ] && can_ask; then tty_open; fi
  if [ -z "$TTY_OPEN" ] || [ -z "$KEYS" ]; then awk -F '\t' '{ printf "  %-40s %s\n", $1, $2 }' "$TMP/rows"; return 0; fi
  menu_reset
  while IFS='	' read -r id note; do menu_add "$id" "$note" '' ''; done < "$TMP/rows"
  say ''
  show_search_list 'Models' browse || return 0
  if [ "$S_ACT" = speed ]; then
    MODEL=$(sed -n "${PICKS}p" "$TMP/rows" | cut -f1); say ''; run_speedtest; return $?
  fi
}
# show_model_page <row>: one model's page under the models list. t times a chat model (S_ACT=speed: the list closes),
# any other key goes back to the list.
show_model_page() {
  id=$(sed -n "${1}p" "$TMP/rows" | cut -f1)
  jq -r --arg id "$id" "$JQ_MODEL"'models[] | select(.id == $id)
    | "  \(.id)\(if soon then "  (coming soon)" else "" end)",
      "    What:     \(kindname)\((try .capabilities.inputs catch null) | arrays | select(length > 0) | ", takes \(join(" and "))")\(
        if (try .capabilities.tools catch null) == true then ", calls tools" else "" end)",
      (price | "    Price:    \(.)"),
      (.context_length | numbers | select(. > 0) | "    Context:  \(size) tokens"),
      (.stats | objects | select(.p95_s != null)
        | "    Recently: \(.success_pct)% worked, p95 \(.p95_s) s")' \
    "$TMP/models.json" > "$TMP/page"
  chat=''; if listed "$id"; then chat=1; fi
  sed 's/^/ /' "$TMP/page" >&4
  if [ -n "$chat" ]; then ask_out "$(dim '    t to time it, any other key to go back')"
  else ask_out "$(dim '    any key to go back')"; fi
  raw_on; a=$(read_search_key); raw_off
  lines=$(($(wc -l < "$TMP/page")))
  if [ -n "$LIVE" ]; then
    printf '\r\033[2K' >&4; i=0; while [ "$i" -lt "$lines" ]; do printf '\033[1A\033[2K' >&4; i=$((i + 1)); done
  else ask_out '
'; fi
  case $a in t|T) if [ -n "$chat" ]; then S_ACT=speed; return 0; fi ;; esac
  return 1
}

# ---------- the speed test ----------
# time_one_reply: one streamed reply of up to 128 tokens, timed by curl's trace as it arrives. RUN_TTFT: seconds from
# sending the request to the first text or thinking; RUN_TPS: the tokens after the first over the time they took (empty
# when they all came in one piece); RUN_TOKENS and RUN_PROMPT: the usage; RUN_ERR says why it failed. The trace holds
# the request's headers, the key among them: it only goes through the pipe to awk, which never prints a header.
SPEED_PROMPT='Count from 1 to 200, separated by spaces.'
SPEED_AWK='
  function secs(t,  a) { split(t, a, ":"); return a[1] * 3600 + a[2] * 60 + a[3] }
  function flush() {
    if (kind == "data") {
      # A field can span receive buffers. Keep its unfinished prefix, never time the same match twice.
      buf = tail buf
      while (match(buf, /"(content|reasoning|reasoning_content)"[[:space:]]*:[[:space:]]*"[^"]/)) {
        if (first == "") first = bts
        last = bts; buf = substr(buf, RSTART + RLENGTH)
      }
      tail = length(buf) > 64 ? substr(buf, length(buf) - 63) : buf
    }
    buf = ""
  }
  /^status=[0-9][0-9][0-9]$/ { st = substr($0, 8); next }
  /^complete$/ { complete = 1; next }
  /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\.[0-9]+ / {
    flush(); ts = secs($1); if (base != "" && ts < base) ts += 86400
    if (base == "") base = ts
    kind = ""
    if (index($0, "=> Send data") && t0 == "") t0 = ts
    else if (index($0, "<= Recv data")) kind = "data"
    bts = ts; next
  }
  /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f]: / { if (kind != "") buf = buf substr($0, 7); next }
  END {
    flush(); if (t0 == "") t0 = base
    printf "%s|%d|%s|%s\n", st, complete, (first == "" ? "" : sprintf("%.2f", first - t0)),
      (first == "" ? "" : sprintf("%.3f", last - first))
  }'
# Parse the actual response, not the trace: curl reassembles split events and removes HTTP chunk framing.
stream_usage() {
  jq -Rner '
    [inputs | select(test("^\\s*data:")) | sub("^\\s*data:\\s*"; "") | sub("\\s+$"; "")] |
    select(.[-1] == "[DONE]") | .[:-1] | map(fromjson) |
    select(all(.[]; .error == null and all(.choices[]?; .finish_reason != "error"))) |
    select(any(.[] | .choices[]?.delta | (.content, .reasoning, .reasoning_content) | strings; length > 0)) |
    [.[] | .usage | objects][-1] | [.completion_tokens, .prompt_tokens] |
    select(all(.[]; type == "number" and . > 0 and . == floor)) | join(" ")
  ' "$TMP/stream" 2>/dev/null
}
time_one_reply() {
  RUN_ERR='' RUN_TTFT='' RUN_TPS='' RUN_TOKENS=0 RUN_PROMPT=0
  jq -n --arg m "$MODEL" --arg p "$SPEED_PROMPT" '{model: $m, max_tokens: 128, stream: true,
    stream_options: {include_usage: true}, messages: [{role: "user", content: $p}]}' > "$TMP/speed.json"
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  # POSIX pipelines return only awk's status. Mark success from curl itself, not from seeing a first token.
  : > "$TMP/stream"
  r=$({ curl --connect-timeout 10 --max-time 300 -sS -N -o "$TMP/stream" --trace-time --trace-ascii - \
      -w '\nstatus=%{http_code}\n' -X POST -A "$UA" -H "@$TMP/auth" -H 'Content-Type: application/json' \
      --data-binary "@$TMP/speed.json" "$BASE_URL/chat/completions" 2>/dev/null && printf '\ncomplete\n'; } | awk "$SPEED_AWK") || r=''
  rm -f "$TMP/auth"
  IFS='|' read -r st complete RUN_TTFT gen <<EOF
$r
EOF
  if [ -n "$st" ] && [ "$st" != 000 ] && [ "$st" != 200 ]; then RUN_ERR="TensorFactory answered $st"; return 1; fi
  if [ "$complete" != 1 ]; then RUN_ERR="the transfer failed"; return 1; fi
  if [ -z "$RUN_TTFT" ]; then RUN_ERR="no reply came back"; return 1; fi
  counts=$(stream_usage) || { RUN_ERR="incomplete or invalid stream (expected token usage and [DONE])"; return 1; }
  RUN_TOKENS=${counts% *} RUN_PROMPT=${counts#* }
  RUN_TPS=$(awk -v g="$gen" -v t="$RUN_TOKENS" 'BEGIN { if (g > 0 && t > 1) printf "%.0f", (t - 1) / g }')
}
pick_middle() { sort -n | awk '{ a[NR] = $1 } END { if (NR) print a[int((NR + 1) / 2)] }'; }   # stdin: numbers; the middle one
# run_speedtest: three timed replies from one model (--model, or picked from the list), their middle values and their cost
run_speedtest() {
  have curl || die "curl is needed for the speed test."
  have jq || die "jq is needed for the speed test."
  get_key
  if [ -n "$MODEL" ]; then
    safe "the model id" "$MODEL"
    read_models || die "couldn't read $BASE_URL/models. Check the key and your connection."
    listed "$MODEL" || die "$MODEL isn't a chat model you can call now. See the models with: $ME models"
    pick_model
  else
    can_ask || die "name the model: $ME speedtest --model <id> (see them with: $ME models)"
    pick_model
    pick_model_from_list 'Which model should I time?' 'suggested' || exit 1
    say ''
  fi
  say "Timing $(bold "$MODEL"): 3 streamed replies of up to 128 tokens each."
  : > "$TMP/runs"; i=1 used_in=0 used_out=0
  while [ "$i" -le 3 ]; do
    if time_one_reply; then
      say "  run $i: first token in $RUN_TTFT s, ${RUN_TPS:-?} tokens per second ($RUN_TOKENS tokens)"
      printf '%s %s\n' "$RUN_TTFT" "${RUN_TPS:--}" >> "$TMP/runs"
      used_in=$((used_in + RUN_PROMPT)) used_out=$((used_out + RUN_TOKENS))
    else
      say "  $(cross) run $i: $RUN_ERR"
      case $RUN_ERR in *answered\ 4*) break ;; esac   # a refused key, model or credit won't change on the next try
    fi
    i=$((i + 1))
  done
  [ -s "$TMP/runs" ] || { say "$(cross) No run finished, so there is nothing to show."; return 1; }
  n=$(wc -l < "$TMP/runs" | tr -d ' ')
  ttft=$(cut -d' ' -f1 "$TMP/runs" | pick_middle)
  tps=$(cut -d' ' -f2 "$TMP/runs" | grep -v '^-$' | pick_middle) || tps=''
  if [ "$n" -gt 1 ]; then of=" (the middle of $n runs)"; else of=''; fi
  say "$(tick) $MODEL: first token in $ttft s, ${tps:-?} tokens per second$of."
  [ "$n" -eq 3 ] || say "  Only the $n completed run(s) are counted."
  if [ -n "$PRICE_IN" ] && [ -n "$PRICE_OUT" ]; then
    cost=$(awk -v a="$used_in" -v b="$used_out" -v i="$PRICE_IN" -v o="$PRICE_OUT" 'BEGIN { printf "%.6f", (a * i + b * o) / 1000000 }')
    say "  $(dim "It used $used_in input and $used_out output tokens: about \$$cost.")"
  fi
}

# ---------- feedback ----------
# send_feedback: a problem or an idea, written here, then opened filled in as a GitHub issue or an email for you to read and
# send. Nothing is sent from here, and the key never goes in.
encode_url() { jq -rn --arg s "$1" '$s | @uri'; }
send_feedback() {
  have jq || die "jq is needed to fill in the feedback. Or write to $SUPPORT_EMAIL"
  can_ask || die "feedback needs a terminal. Or open an issue at $ISSUES_URL, or write to $SUPPORT_EMAIL"
  menu_reset
  menu_add 'Something does not work' '' '' ''
  menu_add 'An idea or a request' '' '' ''
  menu_add 'Something else' '' '' ''
  menu single 'What would you like to tell us?' || exit 1
  case $PICKS in 1) kind='Problem' ;; 2) kind='Idea' ;; *) kind='Feedback' ;; esac
  tty_open; raw_off
  ask_out 'Your message, on one line (Enter on its own to stop): '
  IFS= read -r msg <&3 || msg=''
  [ -t 3 ] || ask_out "$msg
"
  [ -n "$msg" ] || { say "Nothing written, so nothing to send."; return 0; }
  tools=$(for t in $(installed_tools); do printf '%s, ' "$(name_of "$t")"; done); tools=${tools%, }
  about="tensorfactory ${TF_VERSION:-(install.sh)} on $(uname -sr 2>/dev/null || echo unknown), set up in: ${tools:-no tool}"
  subject="$kind: $(printf '%s' "$msg" | cut -c1-70)"
  body="$msg

---
$about"
  menu_reset
  menu_add 'Open a GitHub issue' 'in your browser, filled in: you press Submit' '' ''
  menu_add "Email $SUPPORT_EMAIL" 'in your mail app, filled in: you press Send' '' ''
  menu_add 'Show it here' 'to copy and send it yourself' '' ''
  menu single 'How should it go?' || exit 1
  case $PICKS in
    1) url="$ISSUES_URL?title=$(encode_url "$subject")&body=$(encode_url "$body")"; open_browser "$url"
       say "Opened a filled-in GitHub issue. Nothing is sent until you press Submit there."
       say "$(dim "If no browser opened, go to: $url")" ;;
    2) open_browser "mailto:$SUPPORT_EMAIL?subject=$(encode_url "$subject")&body=$(encode_url "$body")"
       say "Opened an email to $SUPPORT_EMAIL. Nothing is sent until you press Send."
       say "$(dim "If no mail app opened, write to $SUPPORT_EMAIL with this:")"; say "$subject"; say "$body" ;;
    *) say "Send this to $SUPPORT_EMAIL or open an issue at $ISSUES_URL:"; say ''; say "$subject"; say "$body" ;;
  esac
}

# ---------- taking it out ----------
# take_out_tools: pick which of the set-up tools to take TensorFactory out of
take_out_tools() {
  require_records
  list=$(installed_tools)
  [ -n "$list" ] || { say "TensorFactory isn't set up in any tool yet, so there is nothing to take out."; return 0; }
  menu_reset
  for t in $list; do m=$(setup_model "$t"); menu_add "$(name_of "$t")" "set up${m:+ with $m}" '' ''; done
  menu multi 'Take TensorFactory out of which tools?' || exit 1
  [ -n "$PICKS" ] || { say "Nothing picked, so nothing changed."; return 0; }
  # shellcheck disable=SC2086  # the list splits into its words
  for i in $PICKS; do t=$(echo $list | cut -d' ' -f"$i"); state_of "$t"; uninstall; done
}
# remove_everything: every tool set up here, the saved key (a key from a browser sign-in is turned off too) and every
# record of this script's; then what is left for you to do: a profile line that reads the key, the command itself
remove_everything() {
  require_records
  list=$(installed_tools)$(for a in $(mcp_connected); do printf 'mcp-%s ' "$a"; done)
  if [ -z "$list" ] && [ ! -e "$KEY_FILE" ] && [ ! -d "$TF_DIR" ]; then say "Nothing of TensorFactory's is on this computer."
  else
    say "$(bold 'Remove TensorFactory completely.') This takes away:"
    for t in $list; do say "  - TensorFactory in $(name_of "$t"): its files go back the way they were"; done
    if [ -s "$KEY_INFO" ] && grep -q '^source=login' "$KEY_INFO"; then
      say "  - the saved API key \"$(sed -n 's/^key_name=//p' "$KEY_INFO")\", which is also turned off on TensorFactory"
    elif [ -e "$KEY_FILE" ]; then say "  - the saved API key in $(tilde "$KEY_FILE") (it stays active on TensorFactory)"; fi
    say "  - everything else in $(tilde "$TF_DIR")"
    if [ -z "$YES" ]; then
      can_ask || die "this removes everything above. Add --yes to go ahead."
      ask_no "Remove all of it?" || { say "Kept everything."; return 0; }
    fi
    for t in $list; do state_of "$t"; prepare_undo || return 1; done
    for t in $TOOLS; do archive_old_backup "$t"; done
    KEEP_KEY=1 left=''
    # Codex's setup and its MCP server share a file: the second one starts from what the first one left
    for t in $list; do state_of "$t"; prepare_undo || return 1; uninstall remove; left=$left$archive; done
    KEEP_KEY=''
    if [ -e "$KEY_FILE" ] || [ -e "$KEY_INFO" ]; then mkdir -p "$TF_DIR"; : > "$KEY_OWNED"; drop_key; fi   # yours too, here
    rm -rf "$TF_DIR"
    say "$(tick) Removed TensorFactory from this computer."
    [ -z "$left" ] || say "The copies named above stay. Delete them when you don't need them."
  fi
  for f in "$HOME/.zshrc" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile" "$HOME/.config/fish/config.fish"; do
    if [ -f "$f" ] && grep -q 'tensorfactory/api_key' "$f"; then
      say "$(tilde "$f") still reads the key (export TENSORFACTORY_API_KEY=...): delete that line."; fi
  done
  case ${TF_WRAPPER:-} in
    npm) say "$(dim 'To remove this command too: npm uninstall -g tensorfactory (nothing to do if you ran it with npx)')" ;;
    pypi) say "$(dim 'To remove this command too: uv tool uninstall tensorfactory, pipx uninstall tensorfactory or pip uninstall tensorfactory (nothing to do if you ran it with uvx)')" ;;
  esac
}

# ---------- the MCP server ----------
# `mcp` gives an assistant our tools. Its own model stays: changing that is what setup does. Claude Code gets the server
# from its own command, because the file it is in holds much that Claude Code changes while it runs. The others get one
# entry in their settings, with the backup and the undo every tool has.
mcp_connected() { for a in $MCP_APPS; do if set_up "mcp-$a"; then echo "$a"; fi; done; }
mcp_file() {
  case $1 in
    cursor) echo "$HOME/.cursor/mcp.json" ;;
    vscode) if [ "$(uname)" = Darwin ]; then echo "$HOME/Library/Application Support/Code/User/mcp.json"
            else echo "$CONF_HOME/Code/User/mcp.json"; fi ;;
  esac
}
mcp_found() {
  case $1 in
    claude) have claude ;;
    codex) have codex || [ -d "${CODEX_HOME:-$HOME/.codex}" ] ;;
    cursor) have cursor || [ -d "${TF_APPS:-/Applications}/Cursor.app" ] || [ -d "$HOME/.cursor" ] ;;
    vscode) have code || [ -d "${TF_APPS:-/Applications}/Visual Studio Code.app" ] || [ -d "$(dirname "$(mcp_file vscode)")" ] ;;
  esac
}
# mcp_named <file>: the file of the assistant in $TOOL has a server with our name
mcp_named() {
  case $TOOL in
    mcp-codex) toml_names "$1" mcp_servers ;;
    mcp-cursor) jq -e '.mcpServers.TensorFactory' "$1" ;;
    mcp-vscode) jq -e '.servers.tensorfactory' "$1" ;;
    *) return 1 ;;
  esac > /dev/null 2>&1
}
# mcp_entry: what we add for Cursor or VS Code, which fill in the variable
mcp_entry() {
  # shellcheck disable=SC2016  # ${env:...} is for the assistant, $url for jq
  jq -cn --arg url "$MCP_URL" --arg tool "$TOOL" '(if $tool == "mcp-vscode" then {type: "http"} else {} end)
    + {url: $url, headers: {Authorization: "Bearer ${env:TENSORFACTORY_API_KEY}"}}'
}
claude_mcp() { claude mcp "$@" > "$TMP/mcp" 2>&1 < /dev/null; }   # what it says is in $TMP/mcp
# claude_entry: what we add to Claude Code. It runs headersHelper when it connects, so the key stays in our file and the
# shell needs no variable.
claude_entry() {
  jq -cn --arg url "$MCP_URL" --arg file "$KEY_FILE" '{type: "http", url: $url,
    headersHelper: ("printf \u0027{\"Authorization\":\"Bearer %s\"}\u0027 \"$(cat \u0027" + $file + "\u0027)\"")}'
}
# Takes our server out of Claude Code. One of that name with another address, or another way to sign in, is the user's,
# made after ours: it stays.
mcp_claude_out() {
  f=${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json
  if [ -e "$f" ] && ! jq -e --argjson ours "$(claude_entry)" 'def what: [.url, .headersHelper, .headers];
      .mcpServers.tensorfactory | . == null or what == ($ours | what)' "$f" > /dev/null 2>&1; then
    say "The server named tensorfactory in Claude Code isn't ours any more, so it stays."; return 0; fi
  if claude_mcp remove -s user tensorfactory; then return 0; fi
  if ! have claude; then say "Claude Code isn't on this computer any more, so its settings still name our server."
  # It also refuses when there is no such server, and then nothing is left to do
  elif jq -e '.mcpServers.tensorfactory' "$f" > /dev/null 2>&1; then
    die "Claude Code didn't take our server out: $(tail -1 "$TMP/mcp"). Its record and the key stay, so you can try again."
  fi
}
# mcp_in <assistant>: connect it, in a subshell that takes everything back when it stops halfway, as run_tool does
mcp_in() {
  (
    set -e
    state_of "mcp-$1"; KEEP_KEY=1 INSTALLING='' WAS='' copies='' made=''
    trap take_back EXIT
    trap 'exit 1' INT TERM
    [ "$1" != claude ] || have claude || die "Claude Code isn't on this computer (no claude command). Install it first."
    if [ -s "$MANIFEST" ]; then
      prepare_undo || exit 1
      [ "$1" = claude ] || keep_setup   # Claude Code's entry isn't in a file we could put back
      uninstall repair > /dev/null; made=$archive
    fi
    mkdir -p "$STATE"; : > "$MANIFEST"
    INSTALLING=1
    echo '[]' > "$TMP/all.json"   # jq_set also hands a tool the models
    case $1 in codex) c=${CODEX_HOME:-$HOME/.codex}/config.toml ;; *) c=$(mcp_file "$1") ;; esac
    if mcp_named "$c"; then
      die "$c already has a server named tensorfactory$([ "$1" != codex ] || echo ', or all its servers on one line'), so I won't touch it."; fi
    # shellcheck disable=SC2016  # $entry is for jq
    case $1 in
      claude)
        have jq || die "jq is needed to connect Claude Code. Install jq and run me again."
        safe_path "$KEY_FILE"
        # Ours from before is out by now, so a server of that name is the user's: Claude Code refuses to add a second one.
        # The record comes after, or taking back a failed start would remove theirs.
        claude_mcp add-json -s user tensorfactory "$(claude_entry)" || die "claude mcp add-json failed: $(tail -1 "$TMP/mcp")"
        remember "$STATE/connected" own; echo claude > "$STATE/connected" ;;
      codex)
        printf '[mcp_servers.tensorfactory]\nurl = "%s"\nbearer_token_env_var = "TENSORFACTORY_API_KEY"\n' "$MCP_URL" | append_block "$c" ;;
      cursor) jq_set "$c" '[["mcpServers","TensorFactory"]]' '.mcpServers.TensorFactory = $entry' --argjson entry "$(mcp_entry)" ;;
      vscode) jq_set "$c" '[["servers","tensorfactory"]]' '.servers.tensorfactory = $entry' --argjson entry "$(mcp_entry)" ;;
    esac
    seal
    printf 'when=%s\nmanifest=%s\n' "$(date -u +%Y-%m-%d)" "$(sum_of "$MANIFEST")" > "$STATE/info"
    INSTALLING='' WAS=''
    case $1 in
      claude) next='To check it: claude mcp list' ;; codex) next='To check it, start codex and type /mcp' ;;
      cursor) next='Restart Cursor to use it' ;; vscode) next='To check it, run "MCP: List Servers" in VS Code' ;;
    esac
    # Only Codex has a file we cut in; it saves what the user picks for our server beside our lines
    [ -z "$copies" ] || say "Codex's settings were changed since you connected it. Yours stay. Anything set for our server itself, such as a tool you always allow, is only in the copy:$copies" >&2
    say "$(name_of "$1") is connected to TensorFactory. $next"
    say "Undo: $ME mcp --uninstall $1"
  )
}
run_mcp() {
  one_at_a_time
  for a in $MCP_APPS; do record_ok "mcp-$a" || die "$(record_fix)"; done
  if [ "$MODE" = uninstall ]; then
    MCP_LIST=${MCP_LIST:-$(mcp_connected)}
    [ -n "$MCP_LIST" ] || { say "No assistant is connected by this script. Nothing to do."; return 0; }
    for a in $MCP_LIST; do state_of "mcp-$a"; uninstall; done
    return 0
  fi
  if [ -z "$MCP_LIST" ]; then
    can_ask || die "mcp needs a terminal. Name the assistant instead: $ME mcp claude, codex, cursor or vscode."
    menu_reset
    for a in $MCP_APPS; do
      if set_up "mcp-$a"; then menu_add "$(name_of "$a")" 'already connected' '' ''
      elif mcp_found "$a"; then menu_add "$(name_of "$a")" 'found on this computer' 1 ''
      else menu_add "$(name_of "$a")" 'not found' '' ''; fi
    done
    menu multi 'Which assistants should get the TensorFactory tools?' || exit 1
    for i in $PICKS; do MCP_LIST="${MCP_LIST:+$MCP_LIST }$(echo "$MCP_APPS" | cut -d' ' -f"$i")"; done
    [ -n "$MCP_LIST" ] || { say "Nothing picked."; return 0; }
  fi
  get_key
  fails=0 shell_key=''
  for a in $MCP_LIST; do
    set +e; mcp_in "$a"; RC=$?; set -e
    if [ "$RC" -ne 0 ]; then fails=$((fails + 1)); elif [ "$a" != claude ]; then shell_key="${shell_key:+$shell_key, }$(name_of "$a")"; fi
  done
  if [ -n "$shell_key" ]; then
    say "$shell_key: the key comes from TENSORFACTORY_API_KEY. Add this line to your shell profile, then quit and start again:"
    say "  export TENSORFACTORY_API_KEY=\"\$(cat $KEY_FILE)\""
  fi
  [ "$fails" -eq 0 ]
}

# ---------- updates ----------
# newer <version> <version>: the first is a later version than the second
newer() {
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0)
    exit 1 }'
}
# update_way: sets HOW, the command that updates the copy that runs now, told by where it sits; or RERUN, for a copy
# npx or uvx fetched for one run. Neither when it can't be told: a second copy is never installed beside the first.
update_way() {
  HOW='' RERUN=''
  here=$(cd "$(dirname "$0")" && pwd -P)
  case $TF_WRAPPER:$here in
    npm:*/_npx/*) RERUN='npx tensorfactory@latest' ;;
    npm:*)
      if have npm && [ "$here" = "$(cd "$(npm root -g 2>/dev/null)/tensorfactory" 2>/dev/null && pwd -P)" ]; then
        HOW='npm install -g tensorfactory@latest'
      fi ;;
    pypi:*/uv/tools/*) HOW='uv tool install tensorfactory@latest' ;;
    pypi:*/pipx/venvs/*) HOW='pipx upgrade tensorfactory' ;;
    pypi:*/archive-v0/*|pypi:*/uv/cache/*) RERUN='uvx tensorfactory@latest' ;;
    pypi:*/site-packages/*|pypi:*/dist-packages/*) HOW="$TF_PYTHON -m pip install --upgrade tensorfactory" ;;
  esac
}
# check_updates: asks the registry this command came from for its newest version, and installs it on a yes. No key is sent.
check_updates() {
  case ${TF_WRAPPER:-} in
    npm) url=https://registry.npmjs.org/tensorfactory/latest ;;
    pypi) url=https://pypi.org/pypi/tensorfactory/json ;;
    *) say "This script doesn't update itself. Get the newest from https://tensorfactory.ai/docs/guides/cli/"; return 0 ;;
  esac
  { have curl && have jq; } || die "curl and jq are needed to look for updates."
  latest=$(curl --connect-timeout 10 --max-time 30 -fsS -A "$UA" "$url" 2>/dev/null | jq -r '.version // .info.version' 2>/dev/null) || latest=''
  case $latest in ''|*[!0-9.]*) die "Couldn't look for updates. Check your connection." ;; esac
  if ! newer "$latest" "$TF_VERSION"; then say "You have the newest version, $TF_VERSION."; return 0; fi
  say "Version $latest is out. You have $TF_VERSION."
  update_way
  if [ -n "$RERUN" ]; then say "Get it with: $RERUN"; return 0; fi
  if [ -z "$HOW" ]; then say "Update it with the tool you installed it with."; return 0; fi
  if [ -z "$YES" ] && ! { can_ask && ask_yes "Update now?"; }; then say "Update with: $HOW"; return 0; fi
  case $HOW in
    *' -m pip '*) (cd "$TMP" && "$TF_PYTHON" -m pip install --upgrade tensorfactory) ;;
    *) $HOW ;;
  esac > "$TMP/update" 2>&1 || :
  # the package itself says what it is now: an installer can finish and still have kept the old one
  if [ "$TF_WRAPPER" = npm ]; then now=$(jq -r .version "$here/package.json" 2>/dev/null) || now=''
  else now=$("$TF_PYTHON" "$TF_BIN" --version 2>/dev/null) || now=''; fi
  if [ "${now#tensorfactory }" = "$latest" ]; then say "$(tick) Updated to $latest."; return 0; fi
  tail -5 "$TMP/update"; say "$(cross) Couldn't update. Run: $HOW"; return 1
}

# ---------- sandboxes ----------
# The menu's way to tf sandbox (lib/sandbox.js, sandbox.py), for the npm and Python commands only: this script has no
# sandbox commands of its own. sandbox_cmd runs the same copy that opened the menu.
sandbox_cmd() {
  case $TF_WRAPPER in
    npm) "$TF_NODE" "$TF_BIN" sandbox "$@" ;;
    pypi) "$TF_PYTHON" "$TF_BIN" sandbox "$@" ;;
  esac
}
# read_sandbox <command>: its JSON answer in $TMP/sandbox.json, or the command's own words for what is wrong
read_sandbox() {
  have jq || die "jq is needed for the sandboxes in this menu. Without it: $ME sandbox --help"
  if sandbox_cmd "$1" --json > "$TMP/sandbox.json"; then return 0; fi
  jq -r '.error.message' "$TMP/sandbox.json" >&2
  return 1
}
# start_sandbox: starts the size whose price it said, also when the default is changed on the page meanwhile
start_sandbox() {
  read_sandbox settings || return 1
  size=$(jq -r '.size | strings' "$TMP/sandbox.json"); usd=$(jq -r '.price_per_hour_usd | numbers' "$TMP/sandbox.json")
  [ -n "$size" ] && [ -n "$usd" ] || die "TensorFactory didn't say what a sandbox costs, so nothing was started."
  say "A new sandbox of size $size costs $(bold "\$$usd an hour") while it runs, and nothing while it is stopped."
  say "Model calls are charged as usual. Choose its size and what it opens at"
  say "$SANDBOX_URL"
  ask_yes 'Start it?' || { say 'Nothing started.'; return 0; }
  sandbox_cmd run --size "$size"
}
# my_sandboxes: pick one of the account's sandboxes, then what to do with it. The commands get its id: a name can hold spaces
my_sandboxes() {
  read_sandbox list || return 1
  # - for no price: read takes two tabs in a row as one
  jq -r '.sandboxes[] | [.id, .status, (.price_per_hour_usd | if type == "number" then ", $\(.) an hour" else "-" end), .name // .id] | @tsv' \
    "$TMP/sandbox.json" > "$TMP/sandboxes.tsv"
  [ -s "$TMP/sandboxes.tsv" ] || { say 'You have no sandboxes.'; return 0; }
  menu_reset
  while IFS="$TAB" read -r id state cost name; do
    name=$(printf '%.34s' "$name")   # a row that wraps would break the menu's redraw
    case $state in
      running) menu_add "$name" "running${cost#-}" '' '' ;;
      stopped) menu_add "$name" 'stopped, costs nothing' '' '' ;;
      *) menu_add "$name" "$state" '' '' ;;
    esac
  done < "$TMP/sandboxes.tsv"
  menu single 'Which sandbox?' || exit 1
  sed -n "${PICKS}p" "$TMP/sandboxes.tsv" > "$TMP/sandbox.tsv"
  IFS="$TAB" read -r id state cost name < "$TMP/sandbox.tsv"
  menu_reset; acts=''
  case $state in
    running) menu_add 'Open it' 'OpenCode in your terminal' '' ''; menu_add 'Stop it' 'it costs nothing while stopped' '' ''; acts='open stop ' ;;
    stopped) menu_add 'Open it' "starts it again${cost#-}" '' ''; acts='open ' ;;
  esac
  menu_add 'Delete it' 'its files are deleted too' '' ''; acts=${acts}delete
  menu single "$name" || exit 1
  say ''
  case $(echo "$acts" | cut -d' ' -f"$PICKS") in
    open) sandbox_cmd run --in "$id" ;;
    stop) say "Stopping $name. This can take a minute."
          sandbox_cmd stop "$id" || return 1
          say 'Its files stay until it is deleted, which can be 7 days after it was made.' ;;
    delete) ask_no "Delete $name and its files?" || { say 'Kept it.'; return 0; }
            sandbox_cmd rm "$id" ;;
  esac
}

# ---------- the menu ----------
# show_main_menu: what to do, when the command runs on a terminal with nothing else asked
show_main_menu() {
  MENU=1
  draw_title 'TensorFactory'
  n=$(installed_tools | wc -w | tr -d ' ')
  if [ "$n" -gt 0 ]; then setup_note="set up in $n now"; else setup_note='pick your coding tools'; fi
  menu_reset
  menu_add 'Set up TensorFactory in my tools' "$setup_note" '' ''
  acts='wizard'
  if [ -n "${TF_WRAPPER:-}" ]; then
    menu_add 'Start a sandbox' 'for a coding agent, billed while it runs' '' ''
    menu_add 'My sandboxes' 'open, stop or delete one' '' ''
    acts="$acts start_sandbox my_sandboxes"
  fi
  menu_add 'Service and model status' 'what is up, prices and speed' '' ''
  menu_add 'Speed test a model' 'first token and tokens per second' '' ''
  menu_add 'Check and repair my setup' '' '' ''
  menu_add 'Take TensorFactory out of some tools' '' '' ''
  menu_add 'Remove TensorFactory completely' 'every tool, the saved key and our records' '' ''
  menu_add 'Send feedback' 'a problem or an idea' '' ''
  [ -z "${TF_WRAPPER:-}" ] || menu_add 'Check for updates' "you have $TF_VERSION" '' ''
  acts="$acts show_models run_speedtest doctor take_out_tools remove_everything send_feedback check_updates"
  menu single 'What would you like to do?' || exit 1
  say ''
  "$(echo "$acts" | cut -d' ' -f"$PICKS")"
}

# ---------- main ----------
# TENSORFACTORY_BASE_URL may point anywhere (a deliberate override): say so when the key would go to another host. Over
# http anyone on the way could read it, so that is for this computer only
case $BASE_URL in
  https://tensorfactory.ai/*|https://api.tensorfactory.ai/*|file://*) ;;
  *@*) die "TENSORFACTORY_BASE_URL must be a plain address without credentials." ;;
  https://*|http://localhost[:/]*|http://127.0.0.1[:/]*|'http://[::1]'[:/]*)
    printf 'tensorfactory: note: TENSORFACTORY_BASE_URL is %s, so your API key is sent there.\n' "$BASE_URL" >&2 ;;
  *) die "Use HTTPS for TENSORFACTORY_BASE_URL (HTTP only for localhost)." ;;
esac
case $CMD in
  status) status; exit 0 ;;
  doctor) doctor; exit $? ;;
  models) show_models; exit $? ;;
  speedtest) run_speedtest; exit $? ;;
  remove) remove_everything; exit $? ;;
  feedback) send_feedback; exit $? ;;
  update) check_updates; exit $? ;;
  mcp) run_mcp; exit $? ;;
  setup)
    if [ -z "$YES$TOOL_LIST" ]; then
      can_ask || die "setup needs a terminal. Name the tools instead ($ME setup <tool>...), or add --yes to set up the ones found here."
      safe "the URL" "$BASE_URL"; wizard; exit $?
    fi ;;
  login)
    YES=''; can_ask || die "login needs a terminal. Set TENSORFACTORY_API_KEY instead."
    one_at_a_time
    key_ok_file; drop_typed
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

# Direct setup and uninstall, including --yes discovery. The menu checks only its mutating choices.
if [ -n "$TOOL_LIST$YES" ] || [ "$MODE" = uninstall ]; then require_records; fi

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
    [ -n "$TOOL_LIST" ] || die "I found no tool here that isn't set up already. Name one: $ME setup <tool>"
    say "Found: $TOOL_LIST"
  elif can_ask; then
    safe "the URL" "$BASE_URL"; show_main_menu; exit $?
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
  archive_old_backup "$t"
  try_tool "$t"; [ "$RC" -eq 0 ] || fails=$((fails + 1))
  if [ "$RC" -eq 0 ] && [ -z "$here" ] && c=$(install_cmd "$t"); then
    say "$(name_of "$t") isn't installed on this computer. Its own installer: $c"
  fi
done
[ "$fails" -eq 0 ] || exit 1
