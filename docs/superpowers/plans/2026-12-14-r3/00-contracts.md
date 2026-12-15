# Release 3: names shared between plans

Decided plan: `../2026-12-14-previews-gallery.md`. Release 3 does not depend on release 1 code.
Every plan in this folder uses these names exactly.

## Web preview

| What | Exact form |
|---|---|
| RPC | `preview.ports`, no params → `{"ports": [{"port": 5173, "address": "127.0.0.1", "program": "node", "cwd": "/home/u/app"}]}` sorted by port; `address` is `127.0.0.1` or `::1` |
| pocketd module | `pocketd/crates/pocketd/src/preview.rs`, `pub fn listening(proc: &Proc) -> Vec<Listener>` |
| Dart model | `app/lib/data/wire/preview.dart`: `class PreviewPort { final int port; final PreviewAddress address; final String? program; final String? cwd; }`, `enum PreviewAddress { v4, v6 }` |
| Client | `Future<List<PreviewPort>> PocketdClient.previewPorts()`; a pocketd without the method (METHOD_NOT_FOUND -32601) gives `[]` and `PreviewPorts.unsupported` is not needed |
| Transport | `app/lib/data/services/link.dart`: `abstract interface class PreviewTransport { Future<PreviewLease> openPreview(int port, PreviewAddress address); }`, `class PreviewLease { final int localPort; Future<void> close(); Stream<void> get activity; }` |
| Controller | `app/lib/ui/chat/preview_controller.dart`, one per app: `PreviewController` with `open(...)`, `close()`, `PreviewSession? current` |
| Idle close | 10 minutes with no connection through the tunnel, injected clock |

## Mods

| What | Exact form |
|---|---|
| Starter | `pocketd mod new <name>` |
| Widget kinds | `rings` (exists), `stat` (≤3 items `{label, value, tone?}`), `list` (≤5 items, string or `{text, tone?}`), `meters` (≤4 items `{label, value, max?, tone?}`, optional `unit`) |
| Dart widget model | `app/lib/data/wire/mods.dart`: `sealed class ModWidget` with `RingsWidget`, `StatWidget`, `ListWidget`, `MetersWidget` |
| Android layouts | `widget_mod_stat.xml`, `widget_mod_list.xml`, `widget_mod_meters.xml` beside `widget_mod.xml` |
| Gallery mods | folders `pocketd/mods/plan-quotas`, `disk`, `git-work`, `system-load` |
| Catalogue | `pocketd/crates/pocketd/src/gallery.rs`; phone copy `app/assets/gallery.json` made by `tool/build-gallery.sh` |
| Gallery RPCs | `gallery.status` → `{"mods": [{"id", "version", "installed": "<version>"|null, "state": "absent"|"managed"|"modified"|"unmanaged", "digest"}]}`; `gallery.install {"id", "expect": "<digest>"|null}`; `gallery.remove {"id", "expect": "<digest>"}` |
| Git source | `pocketd/crates/pocketd/src/mod_source.rs`; CLI `pocketd mod add <url>`; RPCs `mods.fetch {"url"}` → `{"stage", "name", "title", "version", "commit", "argv": [...], "files": [{"path", "size"}]}` and `mods.install {"stage", "commit"}`; an update adds `"replaces": {"commit", "changed": [...]}` to the `mods.fetch` result |
| Origin file | `.pocket-origin.json` in the mod folder: `{"url", "commit", "digest"}` |
| Error code | `MODS_ERROR` (-32061, exists) with a message that says what failed |

## Rules every plan repeats

- Tests never use the clock or fixed sleeps; inject clocks, poll for conditions, await events.
- Nothing reaches a shell as a string: argv only.
- Flutter is not on PATH: every `sh` block calling `flutter` starts with `export PATH="$HOME/development/flutter/bin:$PATH"`.
- Do not commit. Do not touch files outside the plan's scope line.
