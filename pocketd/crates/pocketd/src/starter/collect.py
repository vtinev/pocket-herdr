#!/usr/bin/env python3
# A starter mod for PocketDevDesk, made by `pocketd mod new`: it shows how full the root
# disk is. Make it yours. It prints one JSON document and exits; every block it can
# print is listed in docs/MODS.md of the PocketDevDesk repository.
import json
import shutil
import sys

total, used, free = shutil.disk_usage("/")
pct = round(100 * used / total) if total else 0
tone = "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"
# A button's "arg" arrives as the last argument.
pressed = sys.argv[1] if len(sys.argv) > 1 else None

print(json.dumps({
    # One line on the home screen ("home_strip" in places).
    "strip": {"text": f"Disk {pct}% used", "tone": tone},
    # The home-screen widget ("widget" in places): stat, list, meters or rings.
    "widget": {"type": "stat", "items": [
        {"label": "Used", "value": f"{pct}%", "tone": tone},
        {"label": "Free", "value": f"{free // 2**30} GiB"},
    ]},
    # The mod's own page ("page" in places).
    "blocks": [
        {"type": "card", "title": "Root disk", "logo": "disk", "children": [
            {"type": "meter", "label": "Used", "value": pct, "max": 100, "suffix": "used"},
            {"type": "row", "children": [
                {"type": "stat", "label": "Free", "value": f"{free // 2**30} GiB"},
                {"type": "stat", "label": "Size", "value": f"{total // 2**30} GiB"},
            ]},
        ]},
        {"type": "badge", "text": "Starter", "tone": "ok"},
        {"type": "text", "tone": "muted",
         "text": "Refreshed." if pressed else "Edit collect.py to make this yours."},
        {"type": "list", "items": ["mod.json says where it shows", "collect.py prints this"]},
        {"type": "markdown", "text": "Every block is in **docs/MODS.md**."},
        {"type": "chart", "series": [3, 5, 2, 8, 6]},
        {"type": "button", "label": "Refresh", "arg": "refresh"},
    ],
}))
