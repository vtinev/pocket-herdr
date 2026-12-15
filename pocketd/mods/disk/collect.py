#!/usr/bin/env python3
# Disk for PocketDevDesk: how full the root disk is, and home when it is a disk of its
# own. Python standard library only. Takes no arguments (a button may pass "refresh").
import json
import os
import shutil


def tone(pct):
    return "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"


def gib(n):
    return f"{n / 2**30:.1f} GiB"


places = [("Root", "/")]
home = os.path.expanduser("~")
try:
    if os.stat(home).st_dev != os.stat("/").st_dev:
        places.append(("Home", home))
except OSError:
    pass

blocks, items, worst = [], [], 0
for label, path in places:
    total, used, free = shutil.disk_usage(path)
    pct = round(100 * used / total) if total else 0
    worst = max(worst, pct)
    blocks.append({"type": "meter", "label": f"{label} ({path})", "value": pct,
                   "max": 100, "suffix": "used"})
    blocks.append({"type": "row", "children": [
        {"type": "stat", "label": "Free", "value": gib(free)},
        {"type": "stat", "label": "Size", "value": gib(total)},
    ]})
    items.append({"label": label, "value": f"{pct}%", "tone": tone(pct)})
    if label == "Root":
        items.append({"label": "Free", "value": gib(free)})
blocks.append({"type": "button", "label": "Refresh", "arg": "refresh"})

print(json.dumps({
    "strip": {"text": f"Disk {worst}% used", "tone": tone(worst)},
    "blocks": blocks,
    "widget": {"type": "stat", "items": items[:3]},
}))
