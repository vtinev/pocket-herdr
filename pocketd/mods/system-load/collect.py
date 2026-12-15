#!/usr/bin/env python3
# System load for PocketDevDesk: load against the cores, memory in use, temperatures and
# uptime, from /proc and /sys. Python standard library only. Takes no arguments.
import glob
import json
import os

PROC = os.environ.get("POCKET_PROC_ROOT", "/proc")

if not os.path.isfile(os.path.join(PROC, "loadavg")):
    print(json.dumps([{"type": "text", "tone": "muted",
                       "text": "System load reads /proc, which this machine does not have."}]))
    raise SystemExit(0)


def read(name):
    with open(os.path.join(PROC, name), encoding="utf-8") as fh:
        return fh.read()


cores = os.cpu_count() or 1
load1, load5, load15 = (float(x) for x in read("loadavg").split()[:3])
mem = {}
for line in read("meminfo").splitlines():
    key, _, rest = line.partition(":")
    parts = rest.split()
    if parts:
        mem[key] = int(parts[0])
total = mem.get("MemTotal", 0)
avail = mem.get("MemAvailable", 0)
mem_pct = round(100 * (total - avail) / total) if total else 0
up_s = int(float(read("uptime").split()[0]))
up = f"{up_s // 86400}d {up_s % 86400 // 3600}h" if up_s >= 86400 else f"{up_s // 3600}h {up_s % 3600 // 60}m"

temps = []
for zone in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
    try:
        with open(os.path.join(zone, "type"), encoding="utf-8") as fh:
            kind = fh.read().strip()
        with open(os.path.join(zone, "temp"), encoding="utf-8") as fh:
            celsius = int(fh.read().strip()) / 1000
    except (OSError, ValueError):
        continue
    if 0 < celsius < 150:
        temps.append((kind, round(celsius)))

per_core = load1 / cores
busy = per_core >= 1 or mem_pct >= 90
strip = f"Load {load1:.2f} on {cores} cores · memory {mem_pct}%"

blocks = [
    {"type": "meter", "label": "Load (1 min) per core", "value": round(100 * per_core),
     "max": 100, "note": f"{load1:.2f} · {load5:.2f} · {load15:.2f} on {cores} cores"},
    {"type": "meter", "label": "Memory", "value": mem_pct, "max": 100, "suffix": "used",
     "note": f"{avail // 1024} MiB available of {total // 1024} MiB"},
    {"type": "row", "children": [
        {"type": "stat", "label": "Uptime", "value": up},
        {"type": "stat", "label": "Cores", "value": str(cores)},
    ]},
]
if temps:
    blocks.append({"type": "card", "title": "Temperatures", "logo": "thermometer",
                   "children": [{"type": "list", "items": [f"{k}: {c} °C" for k, c in temps]}]})

meters = [
    {"label": "Load", "value": round(load1, 2), "max": cores},
    {"label": "Memory", "value": mem_pct, "max": 100},
]
if temps:
    meters.append({"label": "Hottest", "value": max(c for _, c in temps), "max": 100})

print(json.dumps({
    "strip": {"text": strip, "tone": "warn" if busy else "ok"},
    "blocks": blocks,
    "widget": {"type": "meters", "items": meters},
}))
