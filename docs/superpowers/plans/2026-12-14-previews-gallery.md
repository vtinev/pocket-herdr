# 3. Web preview and mods anyone can make

D = app/lib/data, U = app/lib/ui, R = pocketd/crates/pocketd/src, K = app/android/app/src/main/kotlin/dev/pocketherdr/pocket_herdr. A and B ship independently. Start each step with its tests. Nothing here reaches a remote shell as a string: every program is run by argv.

## Decisions

Settled with the owner on 2026-12-14.

| Question | Decision |
|---|---|
| Where a preview opens | A Chrome Custom Tab over the app (`url_launcher`, already a dependency). No embedded web view. |
| Picking the port | pocketd lists the listening loopback ports with the program behind each; typing a port stays possible. |
| What "custom widgets" means | Three more home-screen widget layouts now (`stat`, `list`, `meters`) beside `rings`. Widgets built from page blocks are noted in docs/TODO.md for later. |
| Gallery mods | Plan Quotas (bundled today), Disk, Git work, System load. |
| Mods by other people | Three ways: copy the folder (as today), `pocketd mod add <git url>` typed at the machine, and a URL pasted in the app. Plus `pocketd mod new <name>` for a starter. |

The owner chose installing by URL from the phone knowing that it lets the phone make a machine download code it may later run. B4 is built around that: the phone sends a URL and nothing else, installing never runs anything, the person sees the program line before a hold, and the mod arrives switched off.

## Bugs found while planning

| Bug | Fix |
|---|---|
| The Disk example in docs/MODS.md reads `shutil.disk_usage` as `(used, total, free)`; it returns `(total, used, free)`, so the page can show over 100%. | `r3/28`; the new Disk mod and the `mod new` starter use the right order (`r3/14`, `r3/10`). |
| Without a `<queries>` entry for Custom Tabs, Android 11+ reports no in-app browser and every preview would open the browser app. | `r3/05`. |

## A. Web preview in a Chrome tab

Chrome loads the page from a port on the phone's own loopback, which the app forwards over the machine's SSH link. Chrome treats loopback as a secure origin, so service workers and other modern APIs work, and the app needs no cleartext exception.

- [ ] **List the ports.** New R/preview.rs and RPC `preview.ports` in R/serve.rs, read-only: parse `/proc/net/tcp` and `/proc/net/tcp6` for listening sockets, keep those held by a process of pocketd's own user (match the socket inode against `/proc/<pid>/fd` through the injected `Proc`), and return `[{port, address, program, cwd}]` sorted by port, where `address` is `127.0.0.1` or `::1` (a socket bound to every address is reached through `127.0.0.1`). Add what `Proc` needs to pocketd/crates/agents/src/proc.rs. Tests in pocketd/crates/pocketd/tests/preview.rs with `Proc::at` trees: IPv4 and IPv6 listeners, another user's socket left out, a socket with no readable owner left out, a non-listening socket left out.
- [ ] **Tunnel.** Create app/test/preview_tunnel_test.dart with fake SSH channels and loopback sockets. In D/services/link.dart add an optional `PreviewTransport` with `openPreview(int port, PreviewAddress address)` returning a lease `{localPort, close()}`; `PreviewAddress` is an enum of the two loopback addresses, never a string from the screen. In D/services/ssh_link.dart handle open and close in the existing worker: bind `127.0.0.1` on the phone, on the same port number as the remote one when it is free and at least 1024, otherwise a port the system picks; open a fresh `forwardLocal` channel on the final machine's client for each accepted connection; keep a bounded set of connections per lease; close the listener and its channels on error, on close and on link loss; never reopen by itself. Assert port validation (1–65535, decimal), concurrent requests, WebSocket upgrade, failed forwarding, half-close, backpressure and disposal. Verify in app/test/ssh_link_close_test.dart that with a jump host the forward reaches the final machine.
- [ ] **One preview, kept alive while it is used.** New U/chat/preview_controller.dart, one for the app: at most one preview open; opening another closes the first. While a lease is open, `MachinesRepository` (D/repositories/machines_repository.dart) does not arm its background close (`_idle`), and the existing keep-alive service (D/services/notifier.dart, `flutter_foreground_task`) runs with the line "Preview open: <machine>, port <n>" and a Close action. The preview closes on Close, on link loss, and when no connection has passed through the tunnel for 10 minutes (injected clock; 10 is provisional). Tests in app/test/preview_controller_test.dart and app/test/machines_repository_test.dart: the link survives the background while a preview is open and closes 30 s after the preview does; idle close; a second preview closes the first; watching switched off still keeps the service for the preview and stops it afterwards.
- [ ] **Screen.** In U/chat/chat_screen.dart add Preview to the chat menu, opening U/chat/widgets/preview_sheet.dart in the app's one sheet: the machine's name, the ports from `preview.ports` (port, program, folder), a field to type a port, and the last ports used on that machine. Open starts the lease and calls `launchUrl(Uri.parse('http://127.0.0.1:<localPort>/'), mode: LaunchMode.inAppBrowserView)`; when `supportsLaunchMode` says no, it falls back to `LaunchMode.externalApplication`. Back in the app, the chat shows a "Preview open" bar with Open again and Close. A stale or offline machine keeps the menu item, dimmed, with its reason; a pocketd without `preview.ports` offers the typed port only. Tests in app/test/preview_sheet_test.dart: listed and typed ports, an invalid port, a failed open says what happened and keeps the typed port, the bar after return, Close.
- [ ] In app/test/android_manifest_test.dart assert that no cleartext or network-security change was added. Document in README.md what a preview exposes (other apps on the phone can reach the forwarded port while it is open), how it closes, and dev servers that refuse a `127.0.0.1` host with the setting that allows it.
- [ ] Run (cd pocketd && cargo test -p pocketd --test preview) and (cd app && flutter test test/preview_tunnel_test.dart test/preview_controller_test.dart test/preview_sheet_test.dart test/ssh_link_close_test.dart test/machines_repository_test.dart test/android_manifest_test.dart && flutter build apk --debug). On a real phone, against an owned scratch dev server: hot reload over WebSocket works, Back returns to the chat, the tunnel is gone after Close and after the idle time, and a preview of one machine cannot reach another.

## B. Mods anyone can make

A mod stays what docs/MODS.md describes: a folder with a `mod.json` and any program that prints JSON. This release makes one quicker to start, gives its home-screen widget more shapes, adds a gallery and adds installing from git.

### B1. A starter

- [ ] Add `pocketd mod new <name>` in R/main.rs and R/mods.rs: it writes `~/.config/pocket-herdr/mods/<name>/` with a `mod.json` and a `collect.py` that works as written (the Disk example of docs/MODS.md, with every place and one of each common block), then prints the folder and the two commands to try it. It refuses a name `valid_name` rejects and a folder that exists. Tests in pocketd/crates/pocketd/tests/mods.rs with a temporary home: the new mod passes `mod check`; an existing folder is left untouched; a bad name writes nothing.

### B2. Widget layouts

Today a mod's widget is only `rings`: the app paints each ring as a picture (U/widgets/widget_painter.dart) and K/HomeWidgets.kt lays the pictures out.

- [ ] In D/wire/mods.dart make `ModWidget` one of four kinds; unknown types are still skipped. `stat`: `{"type": "stat", "items": [{"label", "value", "tone"?}]}`, up to 3. `list`: `{"type": "list", "items": ["text" or {"text", "tone"?}]}`, up to 5 lines. `meters`: `{"type": "meters", "unit"?, "items": [{"label", "value", "max"?, "tone"?}]}`, up to 4. Decode tests in app/test/wire_fixtures_test.dart: each kind, too many items cut to the limit, a wrong shape skipped.
- [ ] In U/widgets/widget_feed.dart and U/widgets/widget_controller.dart write each kind's data for Android; text is sent as text, and the bars of `meters` are painted by U/widgets/widget_painter.dart like the rings so they follow the theme. In K/HomeWidgets.kt `ModWidget.views` picks a layout by kind: new app/android/app/src/main/res/layout/widget_mod_stat.xml, widget_mod_list.xml and widget_mod_meters.xml beside widget_mod.xml. Text is native text views, so it scales with the phone's font size and is read by TalkBack. An old reading is dimmed with its time, as for rings; a narrow widget shows the first items that fit. Tests in app/test/widget_feed_test.dart for each kind; check on the phone at the smallest and largest widget size and with large text.
- [ ] Document the three layouts in docs/MODS.md. Add to docs/TODO.md: "A mod widget built from the page's blocks: needs a painter for blocks in widget_painter.dart."

### B3. The gallery

- [ ] Add three mods beside pocketd/mods/plan-quotas, each `mod.json` and `collect.py`, Python standard library only, with page, home strip and widget:
  - pocketd/mods/disk: the example of docs/MODS.md; widget `stat`.
  - pocketd/mods/git-work: for each git repository one level under its roots, the branch, uncommitted files and commits not pushed. Roots come from a `config.json` beside the script (`{"roots": ["~/Projects"]}`), by default the ones that exist among `~/Projects`, `~/src`, `~/code`, `~/work` and `~/dev`; at most 30 repositories; `git -C <repo> status --porcelain=v2 --branch` by argv with a 5 s limit each and `GIT_OPTIONAL_LOCKS=0`; it never fetches. Strip: how many repositories hold unpushed or uncommitted work. Widget `list`.
  - pocketd/mods/system-load: load average against the number of cores, memory in use (`MemAvailable`), temperatures from `/sys/class/thermal`, uptime. Strip warns when load per core reaches 1 or memory 90%. Widget `meters`. On a system without `/proc` it prints one text block saying so.
- [ ] Tests in pocketd/crates/pocketd/tests/mods.rs: each bundled mod passes the `mod check` path; git-work runs against a temporary repository made by the test (clean, dirty, ahead of its remote) and reports each; system-load and disk are checked for shape, never for values, because values depend on the machine.
- [ ] Define the catalogue in R/gallery.rs: the four mods embedded with id, version, requirements and digest. Generate the phone's offline copy from the same files with tool/build-gallery.sh into app/assets/gallery.json, register it in app/pubspec.yaml and check drift in tool/check.sh. Plan Quotas is still written by itself as today; the other three are installed only when the person asks.
- [ ] In R/serve.rs dispatch `gallery.status`, `gallery.install` and `gallery.remove` to R/gallery.rs. They take a known id and the digest the phone expects, or explicit absence; no path, argv or script content comes from the phone. Recheck under a machine-local lock, stage privately beside the destination, validate the manifest with R/mods.rs and publish atomically. Keep a recoverable backup for updates. Refuse modified or unmanaged folders. Recover an interrupted update before listing. Removal is confirmed and limited to unmodified managed content. Installing never runs a script. Tests in pocketd/crates/pocketd/tests/mods.rs with a temporary home: fresh install, an unrelated existing folder, symlinks, extra files, unknown id, stale digest, modified script, interruption and rollback.

### B4. Mods from git

One code path in new R/mod_source.rs, used by `pocketd mod add <url>` at the machine and by the phone.

- [ ] **The URL.** Accept only `https://<host>/<path>` where host and path hold letters, digits, `.`, `_`, `~`, `-` and `/`: no user part, query, fragment, spaces or leading `-`. Everything else is refused before any program runs. Tests: `ssh://`, `git://`, `file://`, `ext::sh -c ...`, `--upload-pack=...`, a URL with a space or newline, a host starting with `-`.
- [ ] **Fetch, never run.** Clone by argv into a private staging folder beside the mods folder: `git -c protocol.allow=never -c protocol.https.allow=always -c core.hooksPath=/dev/null -c credential.helper= clone --depth 1 --no-tags --single-branch --no-recurse-submodules --template= -- <url> <staging>`, with `GIT_TERMINAL_PROMPT=0`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null` and a 60 s limit. Then: record the commit, delete `.git`, refuse symlinks, more than 200 files or more than 5 MiB, require a `mod.json` at the top that R/mods.rs accepts and whose `name` is free. Write `.pocket-origin.json` (URL, commit, digest of the files). A missing git says so. Tests against a repository the test makes and serves from a local path through a test-only source hook: limits, symlink, submodule, a hook in the repository that would leave a marker file (no marker appears), name already taken, staging removed after every failure.
- [ ] **Two steps from the phone.** `mods.fetch {url}` stages and returns `{stage, name, title, version, commit, argv, files: [{path, size}]}` and publishes nothing. `mods.install {stage, commit}` publishes that stage atomically when the commit still matches. Stages left behind are removed on the next list. `pocketd mod add <url>` prints the same facts and asks for `y` at the terminal. A mod installed this way is updated by fetching again: the phone shows the old and new commit and the changed files, and a locally changed mod is refused.
- [ ] **Off until switched on.** In U/mods/mods_controller.dart the switch is kept per mod name and digest, so a mod that was on does not run its replacement: after an install or an update the person turns it on again.

### B5. In the app

- [ ] Extend D/wire/mods.dart, D/services/pocketd_client.dart and D/repositories/mods_repository.dart with typed results for the gallery and for fetch and install. In U/mods/mods_settings.dart open new U/mods/gallery_page.dart: the four gallery mods with what each needs, where it will be written and whether the machine's copy was changed; actions on a companion that is too old stay, dimmed, with the reason.
- [ ] On the same page, "Add from a git URL": a field, then the fetched facts (name, version, source, commit, the exact program line it will run when switched on, the files) and a `HoldButton` "Hold to install on <machine>". A failure says what happened and keeps the typed URL. Nothing is installed by a tap, and nothing is installed while the machine is stale.
- [ ] Tests in app/test/mods_repository_test.dart and app/test/mods_test.dart: gallery install, update and remove; fetch then install; a commit that changed between the two is refused; a tap without the hold does nothing; the switch is off after install and after update; widget and home strip subscriptions stop when a mod is switched off.

### B6. Docs and checks

- [ ] In docs/MODS.md add `mod new`, the widget layouts, the gallery, both ways to add from git, and what a shared repository must look like (a `mod.json` at the top). Say plainly that a mod is a program that runs as you on your machine, and that you should read one before switching it on. Update SECURITY.md with the same.
- [ ] Run (cd pocketd && cargo test -p pocketd --test mods) and (cd app && flutter test test/mods_repository_test.dart test/mods_test.dart test/widget_feed_test.dart test/wire_fixtures_test.dart).

Run tool/check.sh per slice. Record phone verification in docs/phone-test.md.
