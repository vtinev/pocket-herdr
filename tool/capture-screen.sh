#!/usr/bin/env bash
# Capture prompt screens from a REAL agent, driven by hand, into fixtures/<agent>/prompts/<case>/.
#
#   tool/capture-screen.sh <claude|codex|agy> <case> [agent args...]   start it
#   tool/capture-screen.sh type "<text>"      type text (no Enter)
#   tool/capture-screen.sh send <key>...      press tmux keys: Enter Down Up BTab Escape C-c ...
#   tool/capture-screen.sh look               print the screen now
#   tool/capture-screen.sh snap <NN-name>     save screens/<NN-name>.txt (plain) and .ansi (-e)
#   tool/capture-screen.sh stop               end it
#   tool/capture-screen.sh --self-test
#
# The agent runs in a private tmux server (`tmux -L pdd-capture-<pid>`, 200x50; COLS/ROWS
# change it) in a fresh scratch git repo /tmp/pdd-cap-*/proj. Saved screens are scrubbed: the
# scratch path becomes /work/demo, an account line `<email> (<plan>)` becomes
# `demo user (plan)`. `stop` kills only that server and removes the scratch dir; it then
# lists the agent config lines that still name the scratch path (trust entries): remove them.
set -euo pipefail

state="${TMPDIR:-/tmp}/pdd-capture-screen.state"
agent_ok() { [ "$1" = claude ] || [ "$1" = codex ] || [ "$1" = agy ]; }
case_ok() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]]; }

if [ "${1:-}" = "--self-test" ]; then
  for a in claude codex agy; do agent_ok "$a" || { echo "self-test: $a rejected"; exit 1; }; done
  agent_ok gemini && { echo "self-test: unknown agent accepted"; exit 1; }
  case_ok file-write && case_ok 01-first-option || { echo "self-test: good name rejected"; exit 1; }
  for bad in "../x" "Has Space" "-x" "a/b" ""; do
    case_ok "$bad" && { echo "self-test: bad name accepted: $bad"; exit 1; }
  done
  echo "self-test ok"
  exit 0
fi

need_state() {
  [ -f "$state" ] || { echo "nothing started" >&2; exit 2; }
  # shellcheck disable=SC1090
  . "$state"
}
t() { tmux -L "$server" "$@"; }

cmd="${1:?usage: capture-screen.sh <agent> <case> [args...] | type | send | look | snap | stop}"
case "$cmd" in
  type) need_state; t send-keys -t cap -l "${2:?text}" ;;
  send) need_state; shift; t send-keys -t cap "$@" ;;
  look) need_state; t capture-pane -p -t cap | sed -e 's/[[:space:]]*$//' | cat -s ;;
  snap)
    need_state
    name="${2:?snap <NN-name>}"
    case_ok "$name" || { echo "bad name: $name" >&2; exit 2; }
    mkdir -p "$out/screens"
    scrub() {
      sed -e "s#$scratch/proj#/work/demo#g" -e 's#[^ ]*@[^ ]* ([^)]*)#demo user (plan)#g' |
        sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
    }
    t capture-pane -p -t cap | sed -e 's/[[:space:]]*$//' | scrub >"$out/screens/$name.txt"
    t capture-pane -p -e -t cap | scrub >"$out/screens/$name.ansi"
    echo "saved $out/screens/$name.{txt,ansi}"
    ;;
  stop)
    need_state
    tmux -L "$server" kill-server 2>/dev/null || true
    case "$scratch" in /tmp/pdd-cap-*) rm -rf "$scratch" ;; esac
    rm -f "$state"
    grep -n "$scratch" "$HOME/.codex/config.toml" "$HOME/.claude.json" \
      "$HOME/.gemini/antigravity-cli/settings.json" 2>/dev/null &&
      echo "^ config entries naming $scratch: remove them" || true
    ;;
  *)
    agent="$cmd"
    name="${2:?case name}"
    shift 2
    agent_ok "$agent" || { echo "unknown agent: $agent" >&2; exit 2; }
    case_ok "$name" || { echo "bad case name: $name" >&2; exit 2; }
    [ -f "$state" ] && { echo "already started ($state): stop it first" >&2; exit 2; }
    root="$(cd "$(dirname "$0")/.." && pwd)"
    scratch="$(mktemp -d /tmp/pdd-cap-XXXXXX)"
    server="pdd-capture-$$"
    mkdir "$scratch/proj"
    git -C "$scratch/proj" init -q .
    printf 'server=%q\nscratch=%q\nout=%q\n' "$server" "$scratch" "$root/fixtures/$agent/prompts/$name" >"$state"
    t new-session -d -s cap -x "${COLS:-200}" -y "${ROWS:-50}" -c "$scratch/proj" "$agent" "$@"
    echo "started $agent in $scratch/proj on tmux -L $server"
    ;;
esac
