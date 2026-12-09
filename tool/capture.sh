#!/usr/bin/env bash
# Capture a fixture from a REAL agent: its session log and every screen it showed.
#
#   tool/capture.sh <claude|codex> <case> "<prompt>"
#   tool/capture.sh --self-test
#
# Starts the agent in a scratch git repo as a labelled hc terminal (pocket-scratch=1),
# sends the prompt, saves `hc read` at every status change, answers a permission
# prompt at the desk (Enter = the default, "Yes"), waits for the turn to end, copies the
# session log, redacts it and writes fixtures/<agent>/<case>/. It ends and removes ONLY
# the terminal it started. Environment:
#   CAPTURE_ARGS    extra arguments for the agent (default: claude --permission-mode default,
#                   codex -a on-request -s read-only)
#   CAPTURE_ANSWER  keys pressed on a permission prompt (default: enter)
set -euo pipefail

agent_ok() { [ "$1" = claude ] || [ "$1" = codex ]; }
case_ok() { [[ "$1" =~ ^[a-z0-9-]+$ ]]; }

if [ "${1:-}" = "--self-test" ]; then
  agent_ok claude && agent_ok codex || { echo "self-test: known agents rejected"; exit 1; }
  agent_ok gemini && { echo "self-test: unknown agent accepted"; exit 1; }
  case_ok bash-permission || { echo "self-test: good case rejected"; exit 1; }
  case_ok "../x" && { echo "self-test: bad case accepted"; exit 1; }
  case_ok "Has Space" && { echo "self-test: bad case accepted"; exit 1; }
  echo "self-test ok"
  exit 0
fi

agent="${1:?usage: capture.sh <claude|codex> <case> \"<prompt>\"}"
name="${2:?case name}"
prompt="${3:?prompt}"
agent_ok "$agent" || { echo "unknown agent: $agent" >&2; exit 2; }
case_ok "$name" || { echo "bad case name: $name" >&2; exit 2; }

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/fixtures/$agent/$name"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pocket-capture-XXXXXX")"
addr=""

cleanup() {
  if [ -n "$addr" ]; then
    hc kill "$addr" >/dev/null 2>&1 || true
    hc rm "$addr" >/dev/null 2>&1 || true
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT

git -C "$scratch" init -q .
echo "# scratch" >"$scratch/README.md"
git -C "$scratch" add . && git -C "$scratch" -c user.name=capture -c user.email=capture@example.com commit -qm init

case "$agent" in
  claude) bin="$HOME/.local/bin/claude"; args="${CAPTURE_ARGS:---permission-mode default}" ;;
  codex) bin="$HOME/.local/bin/codex"; args="${CAPTURE_ARGS:--a on-request -s read-only}" ;;
esac
answer="${CAPTURE_ANSWER:-enter}"

# shellcheck disable=SC2086
addr="$(hc run --bg --json --no-parent --no-notify --name "capture-$name" \
  --label pocket-scratch=1 --cwd "$scratch" "$bin" $args |
  python3 -I -c 'import json,sys; print(json.load(sys.stdin)["address"])')"
echo "started $addr in $scratch"
started_ms="$(python3 -I -c 'import time; print(int(time.time()*1000))')"

mkdir -p "$out/screens"
rm -f "$out"/screens/*.txt

# "<status state>|<turn>|<terminal state>|<msg>" of the terminal.
status_line() {
  hc get "$addr" --json | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
s = d.get("status") or {}
print("%s|%s|%s|%s" % (s.get("state", "none"), d.get("turn", 0), d.get("state", "?"), s.get("msg", "")))'
}

n=0
last=""
sent=0
turn=0
for _ in $(seq 1 600); do
  line="$(status_line)"
  state="${line%%|*}"
  rest="${line#*|}"
  turn="${rest%%|*}"
  rest="${rest#*|}"
  live="${rest%%|*}"
  msg="${rest#*|}"
  [ "$live" = live ] || { echo "the agent exited early (see screens/)" >&2; exit 3; }
  key="$state|$msg"
  if [ "$key" != "$last" ]; then
    last="$key"
    n=$((n + 1))
    file="$out/screens/$(printf '%02d' "$n")-$state.txt"
    hc read "$addr" >"$file"
    echo "screen $n: $state ${msg:+($msg)}"
  fi
  if [ "$state" = blocked ] && [[ "$msg" == *trust* ]]; then
    if [ "$agent" = claude ]; then hc keys "$addr" down enter >/dev/null; else hc keys "$addr" enter >/dev/null; fi
  elif [ "$state" = blocked ]; then
    # shellcheck disable=SC2086
    hc keys "$addr" $answer >/dev/null
  elif [ "$state" = none ] && [ "$agent" = codex ]; then
    # Codex reports no status on its startup prompts; answer them by what the screen says.
    screen="$(hc read "$addr")"
    if [[ "$screen" == *"Update available"* ]]; then hc keys "$addr" 2 >/dev/null
    elif [[ "$screen" == *"Trust and continue"* ]]; then hc keys "$addr" enter >/dev/null
    fi
  elif [ "$state" = idle ] && [ "$sent" = 0 ]; then
    # Right after startup hc refuses until the output settles: retry on the next poll.
    if hc send "$addr" "$prompt" >/dev/null 2>&1; then sent=1; fi
  elif [ "$sent" = 1 ] && { [ "$state" = idle ] || [ "$state" = done ]; } && [ "$turn" -ge 1 ]; then
    break
  fi
  sleep 1
done
[ "$sent" = 1 ] || { echo "the agent never became idle" >&2; exit 3; }
[ "$turn" -ge 1 ] || { echo "the turn never finished" >&2; exit 3; }

# Session log of this run only.
python3 -I - "$agent" "$scratch" "$started_ms" "$out" <<'PY'
import glob, json, os, re, sys

agent, scratch, started_ms, out = sys.argv[1], os.path.realpath(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
home = os.path.expanduser("~")
found = []
if agent == "claude":
    slug = re.sub(r"[^A-Za-z0-9]", "-", scratch)
    found = glob.glob(os.path.join(home, ".claude", "projects", slug, "*.jsonl"))
else:
    for p in glob.glob(os.path.join(home, ".codex", "sessions", "*", "*", "*", "*.jsonl")):
        if os.path.getmtime(p) * 1000 >= started_ms:
            with open(p) as f:
                first = json.loads(f.readline())
            if os.path.realpath(first.get("payload", {}).get("cwd", "")) == scratch:
                found.append(p)
if not found:
    sys.exit("no session log found for this run")
log = max(found, key=os.path.getmtime)

# The fixtures are committed to a public repo, and real logs hold the owner's global
# instructions, skill and MCP listings and account ids. Keep only the record types the
# mappers read, blank instruction text, redact secrets, then refuse to finish if anything
# personal is still there.
ALLOW = {
    "claude": {"user", "assistant", "system"},
    "codex": {"session_meta", "response_item", "event_msg", "turn_context"},
}[agent]
SECRET_KEYS = re.compile(r"(creator_.*id|account_id|user_id|email|secret|api_key|authorization|access_token|refresh_token)", re.I)
slug_scratch = re.sub(r"[^A-Za-z0-9]", "-", scratch)

def scrub_text(s):
    s = s.replace(scratch, "/work").replace(slug_scratch, "-work").replace(home, "/home/user")
    s = s.replace(os.path.basename(home), "user")
    s = re.sub(r"[\w.+-]+@[\w-]+\.[\w.-]+", "REDACTED", s)
    s = re.sub(r"\bsk-[A-Za-z0-9_-]{8,}", "REDACTED", s)
    return s

def scrub(o, key=""):
    if re.search(r"instructions", key, re.I) and isinstance(o, (str, dict, list)):
        return "[omitted]"
    if isinstance(o, dict):
        if o.get("type") == "message" and o.get("role") in ("developer", "system"):
            return {**{k: scrub(v, k) for k, v in o.items() if k != "content"}, "content": [{"type": "input_text", "text": "[omitted]"}]}
        return {k: ("REDACTED" if SECRET_KEYS.search(k) and isinstance(v, str) and v != "" else scrub(v, k)) for k, v in o.items()}
    if isinstance(o, list):
        return [scrub(v, key) for v in o]
    if isinstance(o, str):
        if o.startswith("# AGENTS.md instructions"):
            return "[omitted]"
        return scrub_text(o)
    return o

def git(*a):
    import subprocess
    r = subprocess.run(["git", "config", "--get", *a], capture_output=True, text=True)
    return r.stdout.strip()

forbidden = {w.lower() for w in (os.path.basename(home), git("user.name"), git("user.email")) if len(w) >= 4}
kept = 0
with open(log) as src, open(os.path.join(out, "session.jsonl"), "w") as dst:
    for line in src:
        line = line.strip()
        if not line:
            continue
        rec = json.loads(line)
        if rec.get("type") not in ALLOW:
            continue
        dst.write(json.dumps(scrub(rec), ensure_ascii=False, separators=(",", ":")) + "\n")
        kept += 1
for p in glob.glob(os.path.join(out, "screens", "*.txt")):
    with open(p) as f:
        text = f.read()
    with open(p, "w") as f:
        f.write(scrub_text(text))
for p in glob.glob(os.path.join(out, "**", "*"), recursive=True):
    if os.path.isfile(p):
        body = open(p).read().lower()
        for w in forbidden:
            if w in body:
                sys.exit(f"refusing to keep {p}: it still contains {w!r}; delete fixtures/{agent}/ for this case")
print(f"kept {kept} log records")
PY

version="$("$bin" --version 2>/dev/null | head -1 | tr -d '\n')"
python3 -I - "$agent" "$version" "$started_ms" "$out" <<'PY'
import json, sys, time
agent, version, started, out = sys.argv[1:5]
json.dump(
    {"agent": agent, "cli_version": version, "cwd": "/work", "terminal_created_ms": int(started),
     "captured_at": time.strftime("%Y-%m-%d", time.gmtime())},
    open(out + "/meta.json", "w"), indent=1,
)
PY
echo "captured $agent/$name: $(wc -l <"$out/session.jsonl") log lines, $n screens"
