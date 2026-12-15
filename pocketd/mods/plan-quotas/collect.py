#!/usr/bin/env python3
# Plan Quotas for PocketDevDesk: reads each installed agent's plan limits and usage on this
# machine and prints view blocks. Apache-2.0. Takes no arguments.
import os, sys, json, glob, time, re, shutil, sqlite3, subprocess, tempfile, urllib.request, urllib.error
from datetime import datetime
from concurrent.futures import ThreadPoolExecutor
import socket

# IPv4 first: some resolvers (WSL's among them) take 10 s or more to give up on an
# AAAA lookup, and a plain lookup waits for both. Any family if IPv4 finds nothing.
_lookup = socket.getaddrinfo
def _v4_first(host, port, family=0, *a, **kw):
    if family == 0:
        try: return _lookup(host, port, socket.AF_INET, *a, **kw)
        except socket.gaierror: pass
    return _lookup(host, port, family, *a, **kw)
socket.getaddrinfo = _v4_first

# Every agent worth a card: key, name, commands that mean it is installed.
AGENTS = [
    {"key": key, "name": name, "bins": bins}
    for key, name, bins in [
        ("claude", "Claude Code", ["claude"]),
        ("codex", "Codex", ["codex"]),
        ("pi", "Pi", ["pi"]),
        ("pig", "PiG", ["pig"]),
        ("opencode", "OpenCode", ["opencode"]),
        ("cursor", "Cursor", ["cursor-agent"]),
        ("copilot", "Copilot", ["copilot"]),
        ("amp", "Amp", ["amp"]),
        ("grok", "Grok", ["grok"]),
        ("dsh-tui", "DeepSeek Harness", ["dsh-tui"]),
        ("goose", "goose", ["goose"]),
        ("antigravity", "Antigravity", ["agy"]),
        ("kimi", "Kimi", ["kimi"]),
        ("kiro", "Kiro", ["kiro-cli"]),
        ("hermes", "Hermes", ["hermes"]),
        ("mastracode", "Mastra Code", ["mastracode"]),
        ("qoder", "Qoder", ["qodercli"]),
        ("muse", "Muse", ["muse"]),
        ("crush", "Crush", ["crush"]),
        ("command-code", "Command Code", ["command-code", "cmd-code"]),
        ("prime-agent", "Prime", ["prime-agent"]),
        ("gemini", "Gemini", ["gemini"]),
        ("ollama", "Ollama", ["ollama"]),
        ("omp", "oh-my-pi", ["omp"]),
    ]
]

home = os.path.expanduser("~")
now = time.time()
os.environ["PATH"] = os.pathsep.join([os.environ.get("PATH", "")] + [os.path.join(home, *p.split("/")) for p in (".local/bin", "bin", ".kimi-code/bin", ".opencode/bin", ".bun/bin", ".npm-global/bin", ".cargo/bin", "go/bin", ".amp/bin", ".grok/bin")])
providers = []

def at(*p):
    return os.path.join(home, *p)

def load(*p):
    with open(at(*p), encoding="utf-8") as fh:
        return json.load(fh)

def parse_iso(s):
    if not s: return None
    if isinstance(s, (int, float)): return s if s > 0 else None
    try:
        s = re.sub("([.][0-9]{6})[0-9]+", lambda m: m.group(1), str(s).replace("Z", "+00:00"))
        t = datetime.fromisoformat(s).timestamp()
        return t if t > 0 else None
    except Exception:
        return None

# minutes: how long the window is, when known. The forecast needs it.
def win(label, used, resets=None, minutes=None):
    used = min(100.0, max(0.0, float(used)))
    return {"label": label, "used": round(used, 1), "remaining": round(100.0 - used, 1), "resets_at": parse_iso(resets), "minutes": minutes or None}

def mins_label(m):
    if not m: return "Limit"
    if m == 10080: return "7-Day Window"
    if 40320 <= m <= 44640: return "Monthly"
    if m % 1440 == 0: return f"{int(m / 1440)}-Day Window"
    return f"{int(m / 60)}-Hour Window" if m % 60 == 0 else f"{int(m)}-Minute Window"

class SameHost(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a):
        return None  # never carry a token to another address

web = urllib.request.build_opener(SameHost)

def get(url, headers):
    req = urllib.request.Request(url, headers={"User-Agent": "pocketdevdesk-plan-quotas/1.0", "Accept": "application/json", **headers})
    with web.open(req, timeout=8) as r:
        return json.loads(r.read().decode("utf-8"))

def run(args, timeout, **kw):
    r = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout, **kw)
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else ""

# Each reader returns the parts of a card it knows, or None when it has nothing.
# Anthropic refuses this request when it comes too often (error 429). So it is asked at most
# every 5 minutes, and 15 minutes after a refusal; meanwhile the last answer is shown.
def claude():
    if not os.path.exists(at(".claude", ".credentials.json")): return None
    oauth = load(".claude", ".credentials.json").get("claudeAiOauth") or {}
    if not oauth.get("accessToken"): return None
    cache = at(".cache", "pocketdevdesk", "plan-quotas", "claude.json")
    try:
        with open(cache, encoding="utf-8") as fh: saved = json.load(fh)
    except Exception:
        saved = {}
    old = saved.get("data")
    def from_saved():
        if not old: raise RuntimeError("Anthropic is limiting usage requests. Trying again in a few minutes.")
        age = int((now - saved.get("at", now)) / 60)
        return old, f"From {age}m ago: Anthropic is limiting usage requests" if age >= 10 else None
    if now < saved.get("wait_until", 0): data, note = from_saved()
    else:
        try:
            data, note = get("https://api.anthropic.com/api/oauth/usage", {"Authorization": "Bearer " + oauth["accessToken"], "anthropic-beta": "oauth-2025-04-20"}), None
            saved = {"at": now, "data": data, "wait_until": now + 300}
        except urllib.error.HTTPError as e:
            if e.code != 429: raise
            saved["wait_until"] = now + 900
            data = None
        try:
            os.makedirs(os.path.dirname(cache), exist_ok=True)
            with open(cache + ".tmp", "w", encoding="utf-8") as fh: json.dump(saved, fh)
            os.replace(cache + ".tmp", cache)
        except Exception:
            pass
        if data is None: data, note = from_saved()
    sub = oauth.get("subscriptionType") or oauth.get("rateLimitTier")
    ws = []
    for key, label, mins in [("five_hour", "5-Hour Window", 300), ("seven_day", "7-Day Window", 10080), ("seven_day_sonnet", "7-Day Sonnet", 10080), ("seven_day_opus", "7-Day Opus", 10080)]:
        w = data.get(key)
        if isinstance(w, dict) and w.get("utilization") is not None:
            ws.append(win(label, w["utilization"], w.get("resets_at"), mins))
    return {"plan": str(sub).replace("_", " ").title() if sub else None, "windows": ws, "note": note}

def codex_live():
    tok = load(".codex", "auth.json").get("tokens") or {}
    d = get("https://chatgpt.com/backend-api/wham/usage", {"Authorization": "Bearer " + tok["access_token"], "ChatGPT-Account-Id": tok.get("account_id") or ""})
    rl = d.get("rate_limit") or {}
    ws = [win(mins_label((w.get("limit_window_seconds") or 0) / 60), w["used_percent"], w.get("reset_at"), (w.get("limit_window_seconds") or 0) / 60) for w in (rl.get("primary_window"), rl.get("secondary_window")) if w and w.get("used_percent") is not None]
    return {"plan": str(d.get("plan_type") or "").title() or None, "windows": ws} if ws else None

def codex():
    try:
        live = codex_live()
        if live: return live
    except Exception:
        pass
    files = sorted(glob.glob(at(".codex", "sessions", "*", "*", "*", "*.jsonl")), key=os.path.getmtime, reverse=True)
    for f in files[:25]:
        with open(f, encoding="utf-8", errors="ignore") as fh:
            lines = fh.readlines()
        for line in reversed(lines):
            if "rate_limits" not in line: continue
            try:
                rl = (json.loads(line).get("payload") or {}).get("rate_limits") or {}
            except Exception:
                continue
            ws = []
            for w in (rl.get("primary"), rl.get("secondary")):
                if w and w.get("used_percent") is not None:
                    over = w.get("resets_at") and now > w["resets_at"]
                    ws.append(win(mins_label(w.get("window_minutes")), 0 if over else w["used_percent"], w.get("resets_at"), w.get("window_minutes")))
            if ws:
                age = int((now - os.path.getmtime(f)) / 60)
                return {"plan": str(rl.get("plan_type") or "").title() or None, "windows": ws, "note": f"From the latest Codex chat ({age}m ago)" if age < 120 else f"From the latest Codex chat ({int(age / 60)}h ago)"}
    return None

def antigravity():
    if not shutil.which("agy"): return None
    # agy takes a few seconds, so its answer is kept for five minutes.
    cache = at(".cache", "pocketdevdesk", "plan-quotas", "antigravity.json")
    data = None
    try:
        if now - os.path.getmtime(cache) < 300:
            with open(cache, encoding="utf-8") as fh: data = json.load(fh)
    except Exception:
        pass
    if data is None:
        with tempfile.TemporaryDirectory() as tmp:
            # These stand-ins stop a signed-out agy from opening the browser by itself.
            for name in ("xdg-open", "open"):
                with open(os.path.join(tmp, name), "w") as fh: fh.write("#!/bin/sh" + chr(10) + "exit 1" + chr(10))
                os.chmod(os.path.join(tmp, name), 0o700)
            env = dict(os.environ, PATH=tmp + os.pathsep + os.environ["PATH"], BROWSER=os.path.join(tmp, "xdg-open"), AGY_CLI_DISABLE_AUTO_UPDATE="true")
            data = json.loads(run(["agy", "-p", "/usage", "--output-format", "json"], 20, cwd=tmp, env=env) or "{}")
        if data.get("status") == "SUCCESS":
            os.makedirs(os.path.dirname(cache), exist_ok=True)
            with open(cache, "w", encoding="utf-8") as fh: json.dump({"status": "SUCCESS", "command": data.get("command")}, fh)
    ws = []
    for g in (((data.get("command") or {}).get("data") or {}).get("groups") or []):
        for b in g.get("buckets") or []:
            if b.get("remaining_fraction") is not None:
                kind = {"weekly": "7-Day", "5h": "5-Hour"}.get(b.get("window"), b.get("window") or "")
                name = re.sub("(?i) models$", "", g.get("name") or "")
                ws.append(win(f"{name} {kind}".strip(), 100 - 100 * float(b["remaining_fraction"]), b.get("reset_time"), {"weekly": 10080, "5h": 300}.get(b.get("window"))))
    return {"windows": ws} if ws else None

def copilot():
    token = os.environ.get("COPILOT_GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not token and shutil.which("gh"): token = run(["gh", "auth", "token", "--hostname", "github.com"], 6).strip()
    if not token: return None
    d = get("https://api.github.com/copilot_internal/user", {"Authorization": "token " + token, "X-Github-Api-Version": "2025-04-01"})
    ws = []
    for key, label in [("premium_interactions", "Premium requests"), ("chat", "Chat"), ("completions", "Completions")]:
        q = (d.get("quota_snapshots") or {}).get(key)
        if q and not q.get("unlimited") and q.get("entitlement") and q.get("percent_remaining") is not None:
            ws.append(win(label, 100 - float(q["percent_remaining"]), d.get("quota_reset_date_utc") or d.get("quota_reset_date")))
    return {"plan": str(d.get("copilot_plan") or "").replace("_", " ").title() or None, "windows": ws, "note": None if ws else "This plan has no limits to show"}

def kimi():
    key = os.environ.get("KIMI_CODE_API_KEY")
    if not key:
        for f in glob.glob(at(".kimi-code", "credentials", "*.json")):
            try:
                with open(f, encoding="utf-8") as fh: c = json.load(fh)
            except Exception:
                continue
            if c.get("access_token") and (c.get("expires_at") or 0) > now + 60: key = c["access_token"]
    if not key: return None
    d = get("https://api.kimi.com/coding/v1/usages", {"Authorization": "Bearer " + key})
    ws = []
    for x in d.get("limits") or []:
        w, q = x.get("window") or {}, x.get("detail") or {}
        if float(q.get("limit") or 0) > 0:
            m = float(w.get("duration") or 0) * {"TIME_UNIT_HOUR": 60, "TIME_UNIT_DAY": 1440}.get(w.get("timeUnit"), 1)
            ws.append(win(mins_label(m), 100 * float(q.get("used") or 0) / float(q["limit"]), q.get("resetTime"), m))
    q = d.get("usage") or {}
    if float(q.get("limit") or 0) > 0: ws.append(win("7-Day Window", 100 * float(q.get("used") or 0) / float(q["limit"]), q.get("resetTime"), 10080))
    return {"windows": ws} if ws else None

def amp():
    if not shutil.which("amp"): return None
    text = run(["amp", "usage"], 15)
    ws, plan = [], re.search("Amp ([A-Za-z]+) Tier:", text)
    for pat, label in [("agent usage [$]([0-9.]+) of [$]([0-9.]+) remaining", "Agent, monthly"), ("orb usage ([0-9.]+)h of ([0-9.]+)h", "Orb, monthly"), ("Amp Free:[* ]*[$]([0-9.]+)/[$]([0-9.]+) remaining", "Amp Free")]:
        m = re.search(pat, text)
        if m and float(m.group(2)) > 0: ws.append(win(label, 100 - 100 * float(m.group(1)) / float(m.group(2))))
    m = re.search("Amp Free:[* ]*([0-9.]+)% remaining", text)
    if m: ws.append(win("Amp Free, daily", 100 - float(m.group(1))))
    m = re.search("Individual credits: ([$][0-9.,]+) remaining", text)
    st = [{"label": "Credits left", "value": m.group(1)}] if m else []
    return {"plan": plan.group(1) if plan else None, "windows": ws, "stats": st} if ws or st else None

def grok():
    if not os.path.exists(at(".grok", "auth.json")): return None
    auth = load(".grok", "auth.json")
    for scope in sorted((k for k in auth if k.startswith(("https://auth.x.ai::", "https://accounts.x.ai/"))), reverse=True):
        e = auth[scope]
        token = (e.get("key") or e.get("access_token")) if isinstance(e, dict) else None
        if not token or (parse_iso(e.get("expires_at")) or now + 1) <= now: continue
        c = get("https://cli-chat-proxy.grok.com/v1/billing?format=credits", {"Authorization": "Bearer " + token, "x-xai-token-auth": "xai-grok-cli"}).get("config") or {}
        used = c.get("creditUsagePercent")
        cap = float((c.get("onDemandCap") or {}).get("val") or 0)
        if used is None and cap > 0: used = 100 * float((c.get("onDemandUsed") or {}).get("val") or 0) / cap
        if used is not None: return {"windows": [win("Credits", used, (c.get("currentPeriod") or {}).get("end") or c.get("billingPeriodEnd"))]}
    return None

def opencode():
    db = os.path.join(os.environ.get("XDG_DATA_HOME") or at(".local", "share"), "opencode", "opencode.db")
    if not os.path.exists(db): return None
    day = week = 0
    cost = 0.0
    con = sqlite3.connect("file:" + db.replace("?", "%3f").replace("#", "%23") + "?mode=ro", uri=True, timeout=2)
    try:
        rows = con.execute("select data from message where time_created >= ?", (int((now - 7 * 86400) * 1000),)).fetchall()
    finally:
        con.close()
    for (raw,) in rows:
        try:
            m = json.loads(raw)
        except Exception:
            continue
        t = m.get("tokens") or {}
        n = int(t.get("input") or 0) + int(t.get("output") or 0) + int(t.get("reasoning") or 0)
        week += n
        cost += float(m.get("cost") or 0)
        if ((m.get("time") or {}).get("created") or 0) / 1000 >= now - 86400: day += n
    return {"stats": [{"label": "24h Tokens", "value": f"{day:,}"}, {"label": "7d Tokens", "value": f"{week:,}"}, {"label": "7d Cost", "value": f"{chr(36)}{cost:.2f}"}], "note": "Counted on this machine. OpenCode limits depend on the provider you use in it."}

# CodexBar (github.com/steipete/CodexBar), if you have it, fills in the rest.
def codexbar():
    if not shutil.which("codexbar"): return {}
    found = {}
    r = subprocess.run(["codexbar", "usage", "--format", "json"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=25)
    data = json.loads(r.stdout.decode("utf-8", "replace") or "[]")
    for e in data if isinstance(data, list) else [data]:
        u = e.get("usage") or {}
        labels = e.get("rateWindowLabels") or {}
        ws = []
        for k in ("primary", "secondary", "tertiary"):
            w = u.get(k)
            if isinstance(w, dict) and w.get("usedPercent") is not None:
                lab = labels.get(k) if isinstance(labels, dict) else None
                ws.append(win(lab if isinstance(lab, str) else mins_label(w.get("windowMinutes")), w["usedPercent"], w.get("resetsAt"), w.get("windowMinutes")))
        left = (e.get("credits") or {}).get("remaining")
        st = [{"label": "Credits left", "value": f"{float(left):,.2f}"}] if left is not None else []
        if e.get("provider") and (ws or st):
            found[e["provider"]] = {"plan": str(u.get("loginMethod") or "").title() or None, "windows": ws, "stats": st if not ws else [], "note": "From CodexBar"}
    return found

READERS = {"claude": claude, "codex": codex, "antigravity": antigravity, "copilot": copilot, "kimi": kimi, "amp": amp, "grok": grok, "opencode": opencode}
HOMES = {"claude": ".claude", "codex": ".codex", "copilot": ".copilot", "kimi": ".kimi-code", "grok": ".grok", "gemini": ".gemini/oauth_creds.json"}

def read(key):
    try:
        return READERS[key](), None
    except urllib.error.HTTPError as e:
        if e.code == 429: return None, "The agent's server is limiting usage requests. Trying again in a few minutes."
        return None, f"Could not read usage (error {e.code}). Open the agent once to sign in again."
    except RuntimeError as e:
        return None, str(e)
    except Exception as e:
        return None, f"Could not read usage ({type(e).__name__})"

def here(key, bins):
    return any(shutil.which(b) for b in bins) or (key in HOMES and os.path.exists(at(*HOMES[key].split("/"))))

installed = [p for p in AGENTS if here(p["key"], p["bins"])]

def bar_safe():
    try:
        return codexbar()
    except Exception:
        return {}

with ThreadPoolExecutor(max_workers=10) as ex:
    bar_job = ex.submit(bar_safe)
    jobs = {p["key"]: ex.submit(read, p["key"]) for p in installed if p["key"] in READERS}
    bar = bar_job.result()
    got = {k: j.result() for k, j in jobs.items()}

ALIAS = {"factory": "droid", "commandcode": "command-code"}
bar = {ALIAS.get(k, k): v for k, v in bar.items()}
for p in installed:
    info, err = got.get(p["key"], (None, None))
    other = bar.pop(p["key"], None)
    if other and not (info or {}).get("windows"): info, err = other, None
    card = {"key": p["key"], "name": p["name"], "plan": None, "windows": [], "stats": [], "note": None, "error": err}
    card.update({k: v for k, v in (info or {}).items() if v})
    if not info and not err: card["note"] = "Not signed in, or no usage found yet" if p["key"] in READERS else "No usage available from this agent"
    providers.append(card)
for key, info in bar.items():
    providers.append({"key": key, "name": key.replace("-", " ").title(), "plan": None, "windows": [], "stats": [], "note": None, "error": None, **{k: v for k, v in info.items() if v}})

# Cards with limits first, then counts, then the rest.
providers.sort(key=lambda c: 0 if c["windows"] else 1 if c["stats"] else 2)

def dur(sec):
    d, h, m = int(sec // 86400), int(sec % 86400 // 3600), int(sec % 3600 // 60)
    return f"{d}d {h}h" if d > 0 else f"{h}h {m}m" if h > 0 else f"{max(1, m)}m"

# Where a limit is heading if the pace of this window so far holds. None when the window's
# length or reset is unknown, or in the first tenth of a window, when it would be a guess.
def forecast(w):
    if not w.get("minutes") or not w.get("resets_at"): return None
    length = w["minutes"] * 60
    start = w["resets_at"] - length
    gone = now - start
    if gone <= 0 or gone >= length: return None
    pace = gone / length
    if w["used"] >= 100: return "Used up until it resets"
    if pace < 0.1 or w["used"] < 1: return None
    heading = w["used"] / pace
    if heading < 100: return f"Heading for {round(heading)}% by reset"
    return f"Runs out in {dur(start + gone * 100 / w['used'] - now)} at this pace"

def tone_for(used):
    return "bad" if used >= 90 else "warn" if used >= 75 else "ok"

# The phone's logos; others show the name's initial.
LOGOS = {"claude": "claude", "codex": "openai", "gemini": "gemini", "opencode": "opencode", "antigravity": "antigravity", "copilot": "copilot"}

blocks, tightest = [], None
for c in providers:
    kids = []
    if c["plan"]: kids.append({"type": "badge", "text": c["plan"]})
    for w in c["windows"]:
        meter = {"type": "meter", "label": w["label"], "value": w["used"], "max": 100, "suffix": "used"}
        if w["resets_at"]: meter["resets_at"] = w["resets_at"]
        note = forecast(w)
        if note: meter["note"] = note
        kids.append(meter)
        if tightest is None or w["used"] > tightest[1]:
            tightest = (f"{c['name']} {re.sub(' Window$', '', w['label'])}", w["used"])
    for s in c["stats"]:
        kids.append({"type": "stat", "label": s["label"], "value": s["value"]})
    if c["note"]: kids.append({"type": "text", "text": c["note"], "tone": "muted"})
    if c["error"]: kids.append({"type": "text", "text": c["error"], "tone": "bad"})
    card = {"type": "card", "title": c["name"], "children": kids}
    if c["key"] in LOGOS: card["logo"] = LOGOS[c["key"]]
    blocks.append(card)

# Where each agent writes as it is used: the newest file there is when it was last used.
USED = {
    "claude": ["~/.claude/projects/*/*.jsonl"],
    "codex": ["~/.codex/sessions/*/*/*/*.jsonl"],
    "gemini": ["~/.gemini/tmp/*/chats/*.json", "~/.gemini/tmp/*/logs.json"],
    "antigravity": ["~/.gemini/antigravity-cli/conversations/*", "~/.gemini/antigravity-cli/*.db"],
    "opencode": ["~/.local/share/opencode/opencode.db*"],
    "copilot": ["~/.copilot/session-state/*", "~/.copilot/logs/*"],
    "kimi": ["~/.kimi-code/sessions/*/*"],
    "grok": ["~/.grok/sessions/*"],
}

def last_used(key):
    newest = 0.0
    for pattern in USED.get(key, []) + ([f"~/{HOMES[key]}"] if key in HOMES else []):
        for f in glob.glob(os.path.expanduser(pattern)):
            try:
                newest = max(newest, os.path.getmtime(f))
            except OSError:
                pass
    return newest

# The home-screen widget: the most recently used agents that have limits, newest first
# (a narrow widget shows the first few), each a ring filled to its tightest window.
recent = sorted((c for c in providers if c["windows"]), key=lambda c: last_used(c["key"]), reverse=True)[:6]
widget = {"type": "rings", "unit": "used", "items": [
    {"label": c["name"], "value": round(max(w["used"] for w in c["windows"]), 1), "max": 100,
     **({"logo": LOGOS[c["key"]]} if c["key"] in LOGOS else {})}
    for c in recent
]}

if tightest:
    strip = {"type": "strip", "text": f"{tightest[0]} {round(tightest[1])}% used", "tone": tone_for(tightest[1])}
else:
    strip = {"type": "strip", "text": "No plan limits found", "tone": "muted"}
if not blocks:
    blocks.append({"type": "text", "text": "No supported agent found on this machine", "tone": "muted"})
out = {"strip": strip, "blocks": blocks}
if widget["items"]: out["widget"] = widget
print(json.dumps(out))
