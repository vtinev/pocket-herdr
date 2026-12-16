<div align="center">

<img src="docs/brand/icon-512.png" alt="" width="72" height="72">

# PocketDevDesk

**Supervise the coding agents on your machines from your phone.**<br>
One list of every agent, a native chat for each, and safe answers to their questions in seconds.

[![CI](https://github.com/vtinev/pocketdevdesk/actions/workflows/ci.yml/badge.svg)](https://github.com/vtinev/pocketdevdesk/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/vtinev/pocketdevdesk?include_prereleases)](https://github.com/vtinev/pocketdevdesk/releases)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Android](https://img.shields.io/badge/Android-7%2B-2b3137?logo=android&logoColor=white)

[Get started](#get-started) · [Features](#what-you-can-do) · [Mods](#mods) · [Contributing](#contributing)

</div>

![PocketDevDesk: a chat with a coding agent and the agent list with two answers waiting](docs/images/pocketdevdesk-hero.png)

PocketDevDesk is an Android app for people who let coding agents work on their own machines while they are somewhere else. It works with [herdr-core](https://herdr.dev), which runs the agents in terminals. The app connects over SSH, installs a small companion (`pocketd`) next to herdr-core, and shows you what every agent is doing.

- **Answers come to you.** An agent waiting for a permission or a question sits at the top of the list, with the exact command it wants to run. Tap to answer, or hold for anything risky.
- **Every agent, one chat.** Claude Code, Codex, OpenCode and Antigravity show up as the same clean chat, with diffs, tool calls and a live terminal when you need it. Gemini, omp and pi are in the list and open in their live terminal.
- **Your machines, nothing in between.** The phone talks to your machines over SSH. No account, no cloud relay, no telemetry; the only other request is a daily update check to GitHub.
- **Early release (0.x).** Agents change their screens often; a new agent version can need a fix before the app reads it right.

## A quick tour

<table>
  <tr>
    <td width="50%"><img src="docs/images/pocketdevdesk-themes.png" alt="The agent list in seven themes: Dark, OLED, Light, Terminal, Nord, Gruvbox and Catppuccin"></td>
    <td width="50%"><img src="docs/images/pocketdevdesk-mods.png" alt="A Plan Quotas mod page with usage meters, the Python script that draws it, and the Settings screen"></td>
  </tr>
  <tr>
    <td><strong>Seven themes, one loud colour.</strong> Dark, true-black OLED, Light and Terminal, plus Nord, Gruvbox and Catppuccin. In every theme only what needs you stands out. Chat and terminal text sizes are yours to set.</td>
    <td><strong>Mods.</strong> Add your own pages and home screen lines with any script that prints JSON: plan quotas, disk space, CI status, whatever you watch.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/pocketdevdesk-widgets.png" alt="An Android home screen with a rings widget for plan usage and an agents widget, beside the Plan Quotas page"></td>
    <td width="50%"><img src="docs/images/pocketdevdesk-notes.png" alt="A Markdown note on a machine shown formatted, and the same note being edited with a Save button"></td>
  </tr>
  <tr>
    <td><strong>Home screen widgets.</strong> Every agent with what needs you first, and your plan usage as rings. Resize them, scroll them, refresh with a tap; mods can draw their own.</td>
    <td><strong>Edit notes on your machines.</strong> Markdown and text files open formatted. Edit and save from the phone; if an agent changed the file meanwhile, the app asks first.</td>
  </tr>
</table>

## How it works

```mermaid
flowchart LR
    P["PocketDevDesk<br/>(Android)"] -->|"SSH"| D["pocketd<br/>(installed by the app)"]
    D -->|"hc socket"| H["herdr-core"]
    H --> A["Claude Code, Codex,<br/>Gemini, OpenCode, ..."]
    D -->|"or tmux"| T["tmux panes"]
    T --> A
    D -.->|"reads"| L["agent logs<br/>(for the chat)"]
    D -.->|"runs"| M["your mods"]
```

The app never runs anything on a machine except `pocketd`, which it installs into `~/.pocketdevdesk/bin` after checking its SHA-256. `pocketd` reads the agents' own logs to build the chat and talks to herdr-core, or tmux, for everything else.

## Backends

Each machine serves its agents from herdr-core, from tmux, or from both. Test looks for both and proposes what it found; you confirm it under "Agents from" before Save, and the machine keeps it until you change it.

| Agents from | What the phone gets |
|---|---|
| **herdr-core** | Everything on this page. |
| **tmux** | Every pane of your tmux server as an agent: the list, the chat, the live screen, sending messages and keys, attaching photos and files, switching the model, answering prompts, Stop, End (with a hold), and New agent. |
| **Both** | herdr-core's agents and tmux's panes in one list. An agent herdr-core runs inside a tmux pane is listed once, as herdr-core's. New agents start in herdr-core. |

What tmux cannot do yet:

- Only tmux's default server is read (the one plain `tmux` starts); servers on their own socket (`tmux -L` or `-S`) are not.
- Attached photos and files land in `~/.local/state/pocketdevdesk/files/<pane>/` on the machine.
- An agent's state is read from its screen: a prompt shows as needing you, an agent at work as working (so Stop is offered), a shell as idle, anything else as unknown rather than guessed.
- Each pane is labelled with where it lives, such as `tmux work:1.0` (session, window, pane), so two agents in the same folder are told apart.
- The live screen is redrawn from tmux about four times a second.
- pocketd never attaches, resizes or changes focus. A new agent opens in a window of a session named `pocket`, behind its current window. End closes that pane and nothing else.
- When tmux stops answering, its panes stay listed, dimmed, as the last state seen.

**Back to herdr-core only:** edit the machine, set "Agents from" to herdr-core, Test and Save. pocketd then serves exactly as before (`pocketd serve` without `--backend` is herdr-core only), and nothing on the machine needs undoing.

## What you can do

| Feature | What it does |
|---|---|
| **Needs you first** | Permissions and questions from every agent on every machine, answerable from the list. A risky command needs a hold; "Allow all" shows exactly what it will allow. |
| **Native chat** | Messages, tool calls, diffs and plans, rendered the same for Claude Code, Codex, OpenCode and Antigravity, with Claude Code's subagents as threads. Send messages, attach photos and files, switch the model, use slash commands. |
| **Live terminal** | Open an agent's real terminal when the chat isn't enough, with keys for Esc, Tab, Ctrl, Alt and an arrow pad. Type straight into a plain terminal. |
| **Select and copy** | Long-press to select text in a chat, copy a whole reply, or freeze a terminal's screen to select and copy from it. |
| **Session actions** | Hold a session to pin it, end it, or summarize what it did and what is still going on. A session that finished while you were away says Done. |
| **AI, optional** | Summaries run on your machine with your own Claude, Codex or OpenCode, and use your tokens. Off until you pick a model in Settings; marked ✦ wherever it is used. |
| **Projects** | Agents grouped by project with their git branch and logo. Start a new agent in any folder. |
| **Home screen widgets** | An agents widget (what needs you first, tap a row for its chat) and mod widgets such as Plan Quotas' usage rings. They never poll: the app updates them, and ↻ refreshes. |
| **Files and notes** | Browse any folder, view code and pictures, save files to the phone, and edit `.md` and `.txt` files without ever overwriting an agent's change. |
| **Web preview** | Open a dev server running on a machine in a browser tab on the phone, through the app's SSH connection. Pick a listening port or type one. |
| **Notifications** | A notification when an agent needs you, with the app in the background. Tap it to land on the answer. Alerts when an agent reports an error or its turn ends are there too, off by default. |
| **Share into a chat** | Share text, photos or files from any app into an agent's chat, or start a new agent with them. They wait in the composer: nothing is sent until you tap Send. |
| **Honest state** | Offline says offline, stale says stale, and a cached screen never answers anything. |
| **Updates** | The app updates itself from GitHub releases, checks each download's checksum, and shows what's new. |

## Get started

You need:

- An Android phone (Android 7 or later).
- A Linux machine (or WSL) with `sshd`, running your agents under [herdr-core](https://herdr.dev) or in tmux.

1. **Install the app.** Download `pocketdevdesk-<version>.apk` from the [latest release](https://github.com/vtinev/pocketdevdesk/releases/latest) and open it. It shows as PocketDev under its icon. Later updates install from inside the app (Settings, Updates).
2. **Add a machine.** In Machines, tap Add and fill in the host, user and port. Let the app make a new SSH key and add the line it shows to `~/.ssh/authorized_keys` on the machine, import a key you have, or use a password. A jump host and a herdr-core session name are optional.
3. **Test it.** Test checks SSH, installs `pocketd`, and looks for herdr-core and tmux. Confirm where the agents come from (see [Backends](#backends)) and Save. If anything fails it says what and what to do.
4. **Watch.** Your agents appear on the Agents tab. Turn on notifications in Settings to hear about the ones that need you.

## Mods

A mod is a folder on a machine with a `mod.json` and any program that prints JSON. The app draws meters, stats, charts, lists and buttons from it, and can put a line on the app's home screen or a widget on the phone's. Nothing runs until you turn the mod on for that machine.

```
~/.config/pocketdevdesk/mods/disk/
  mod.json      {"name": "disk", "title": "Disk", "version": "1.0.0",
                 "collect": {"argv": ["python3", "./collect.py"]},
                 "places": ["page", "home_strip"]}
  collect.py    prints {"strip": {...}, "blocks": [...]}
```

**[Write your first mod in five minutes →](docs/MODS.md)**

PocketDevDesk ships four mods, each with a page, a home screen line and a widget. Install them from Settings, Mods:

- [Plan Quotas](pocketd/mods/plan-quotas): how much of your Claude Code, Codex, Copilot, Antigravity and other plans you have used.
- [Git work](pocketd/mods/git-work): for each repository under your project folders, the branch, uncommitted files and commits not pushed. It never fetches.
- [System load](pocketd/mods/system-load): load against the cores, memory in use, temperatures and uptime.
- [Disk](pocketd/mods/disk): how full the root disk is, and home when it is a disk of its own.

## Web preview

In a chat, More → Preview lists the ports that programs of your user listen on, on that machine's loopback (`127.0.0.1` or `::1`), with the program and its folder. Pick one or type a port. The app forwards a port on the phone's own `127.0.0.1` to it over the machine's SSH connection and opens it in a browser tab over the app. Because the page comes from `127.0.0.1`, the browser treats it as a secure origin: service workers and hot reload over WebSocket work, and the app needs no cleartext exception.

What it exposes: while a preview is open, any app on the phone can reach the forwarded port on the phone's `127.0.0.1`, just as you can. Only that one port of that one machine is forwarded, and only one preview is open at a time.

How it closes: Close in the chat's "Preview open" bar or in the notification, opening another preview, the machine's connection dropping, or ten minutes without any connection through it. It never reopens by itself. While it is open, a quiet notification says so and keeps the connection up in the background.

If the dev server answers with a "blocked host" or "invalid host header" page, it checks the `Host` header, which is `127.0.0.1:<port>`: add `127.0.0.1` to its allowed hosts (Vite `server.allowedHosts`, webpack-dev-server `allowedHosts`, Django `ALLOWED_HOSTS`, Rails `config.hosts`). The phone uses the same port number as the machine when it is free and at least 1024; otherwise it picks another, and a page that hard-codes its own port (some hot-reload clients) then needs that port set to match.

## Build from source

| Part | Where | Stack |
|---|---|---|
| App | [`app/`](app) | Flutter (Android) |
| Companion | [`pocketd/`](pocketd) | Rust, static musl builds for x86_64 and aarch64 |
| Bundled mods | [`pocketd/mods/`](pocketd/mods) | anything that prints JSON |

```bash
tool/check.sh            # format, clippy, cargo test, flutter analyze, flutter test
tool/check.sh --quick    # the fast subset
tool/dev-apk.sh          # a signed release APK with freshly built pocketd binaries
tool/previews.sh         # the README images, rendered from the real widgets
tool/launch.sh           # the launch gallery in docs/images/launch
```

You need Flutter (stable), Rust with the `x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl` targets, and the Android SDK.

## Documentation

- [Writing a mod](docs/MODS.md)
- [Design](docs/design.md): goals, architecture and the product principles every change follows
- [Answering safely](docs/answering.md): how prompts are read and answered without surprises
- [Phone test](docs/phone-test.md): the checklist run on a real phone before a release
- [What is left](docs/TODO.md)
- [Changelog](CHANGELOG.md)

## Contributing

Bug reports, agent support, mods and fixes are all welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md); security issues go through [SECURITY.md](SECURITY.md).

## License

[Apache-2.0](LICENSE). Bundled fonts are under the SIL Open Font License (see `app/assets/fonts`).
