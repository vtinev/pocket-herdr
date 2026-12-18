<div align="center">

<img src="docs/brand/icon-512.png" alt="" width="72" height="72">

# PocketDevDesk

**Supervise the coding agents on your machines from your phone.**<br>
See who needs you, review the command and reply from Android.

[![CI](https://github.com/vtinev/pocketdevdesk/actions/workflows/ci.yml/badge.svg)](https://github.com/vtinev/pocketdevdesk/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/vtinev/pocketdevdesk?label=release)](https://github.com/vtinev/pocketdevdesk/releases/latest) [![Pre-release](https://img.shields.io/github/v/release/vtinev/pocketdevdesk?include_prereleases&label=pre-release&color=orange)](https://github.com/vtinev/pocketdevdesk/releases)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Android](https://img.shields.io/badge/Android-7%2B-2b3137?logo=android&logoColor=white)

[Get started](#get-started) · [Features](#what-you-can-do) · [Experimental AI](#experimental-ai) · [Mods](#mods) · [Contributing](#contributing)

</div>

![PocketDevDesk: the Android agent list with a question and a command awaiting approval](docs/images/launch/1-needs-you.png)

PocketDevDesk is a free, open-source Android app for coding agents running in [herdr-core](https://herdr.dev), tmux or both. Connect to your Linux or WSL machines over SSH. No PocketDevDesk account, relay or telemetry.

- **Review a request.** Questions and permissions rise to the top. Read the command before approving it. Risky actions require a hold.
- **Check the work.** Read diffs and tool calls in native chats for Codex, Claude Code, OpenCode and Antigravity. Gemini, omp and pi open in a live terminal. Preview a running dev server in your phone’s browser over SSH.
- **Steer the next step.** Send a screenshot or file, switch models, stop an agent or start another in a project folder.
- **Add a mod.** Track plan usage, disk space or Git activity on your home screen with [mods](#mods).

These are **core features** in the early 0.x releases. Agent screen changes can affect prompt detection. **[Session summaries and project Q&A](#experimental-ai) are experimental** and off by default. You can use all the controls above without enabling them.

## A quick tour

<table>
  <tr>
    <td width="50%"><img src="docs/images/launch/2-chat.png" alt="Session chat beside the Dart patch for a login crash"></td>
    <td width="50%"><img src="docs/images/launch/5-notes-mods.png" alt="Plan Quotas beside sample JSON from a disk usage script"></td>
  </tr>
  <tr>
    <td><strong>Native chat.</strong> Expand a tool call to see a diff or test output. Attach a log or screenshot to your reply.</td>
    <td><strong>Mods.</strong> Pick Plan Quotas, Disk, Git work or System load from the gallery. Turn a script that prints JSON into a page, home screen strip or widget.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/launch/3-widgets.png" alt="Android widgets for plan usage and agents waiting for an answer"></td>
    <td width="50%"><img src="docs/images/launch/7-notes.png" alt="A Markdown note on a machine shown formatted, and the same note being edited with a Save button"></td>
  </tr>
  <tr>
    <td><strong>Home screen widgets.</strong> Every agent with what needs you first, and your plan usage as rings. Resize them, scroll them, refresh with a tap; mods can draw their own.</td>
    <td><strong>Edit notes on your machines.</strong> Markdown and text files open formatted. Edit and save from the phone; if an agent changed the file meanwhile, the app asks first.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/launch/4-private.png" alt="Android connects directly over SSH to Linux or WSL running herdr-core or tmux"></td>
    <td width="50%"><img src="docs/images/launch/8-themes.png" alt="The agent list in seven themes: Dark, OLED, Light, Terminal, Nord, Gruvbox and Catppuccin"></td>
  </tr>
  <tr>
    <td><strong>Direct SSH.</strong> Check a dev server in your phone’s browser through the same connection you use for your agents.</td>
    <td><strong>Seven themes.</strong> Dark, true-black OLED, Light and Terminal, plus Nord, Gruvbox and Catppuccin. In every theme only what needs you stands out. Chat and terminal text sizes are yours to set.</td>
  </tr>
</table>

## Experimental AI

![Experimental session summaries and project questions with a choice of phone, machine or custom endpoint](docs/images/launch/6-ai.png)

Choose a model in **Settings → AI (Experimental)** to enable both features. Hold a session and choose **Summarize** to catch up on its transcript. In **Projects**, ask a read-only question such as “How is this project structured?” and check the sources alongside the answer.

| Where it runs | What to expect |
|---|---|
| On a supported phone | Use Gemini Nano where available, or download an open model such as Gemma or Qwen on compatible arm64 devices. Inference runs locally. Downloads need a network connection and storage. |
| On your machine | Use your Claude, Codex or OpenCode CLI. Its provider settings and token charges apply. |
| At a custom endpoint | The phone sends the request and context to the OpenAI-compatible endpoint you configure. Use a provider you trust with your code. |

**After v0.17.1, in the source tree.** The first open model downloads its engine on demand. Supported models can use the GPU, with CPU fallback. These changes are part of experimental AI.

Context can include session text or a project snapshot with file names, Git history, documentation and code snippets. Check generated answers against the originals. The app also contacts GitHub for updates.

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

The app installs its companion `pocketd` into `~/.pocketdevdesk/bin` after checking its SHA-256. `pocketd` reads the agents' own logs to build the chat and uses herdr-core or tmux to interact with sessions.

## Backends

Each machine serves its agents from herdr-core, from tmux, from both, or from Ovchar (experimental). Test looks for herdr-core and tmux and proposes what it found; you confirm it under "Agents from" before Save, and the machine keeps it until you change it.

| Agents from | What the phone gets |
|---|---|
| **herdr-core** | Sessions managed by herdr-core, including native chat for supported agents and live terminal access. |
| **tmux** | Every pane of your tmux server as an agent: the list, the chat, the live screen, sending messages and keys, attaching photos and files, switching the model, answering prompts, Stop, End (with a hold), and New agent. |
| **Both** | herdr-core's agents and tmux's panes in one list. An agent herdr-core runs inside a tmux pane is listed once, as herdr-core's. New agents start in herdr-core. |
| **Ovchar** (experimental) | Sessions PocketDevDesk keeps itself, with nothing else installed: pocketd's own supervisor runs each agent in a terminal of its own. The phone gets what tmux gives, except templates. |

What tmux cannot do yet:

- Only tmux's default server is read (the one plain `tmux` starts); servers on their own socket (`tmux -L` or `-S`) are not.
- Attached photos and files land in `~/.local/state/pocketdevdesk/files/<pane>/` on the machine.
- An agent's state is read from its screen: a prompt shows as needing you, an agent at work as working (so Stop is offered), a shell as idle, anything else as unknown rather than guessed.
- Each pane is labelled with where it lives, such as `tmux work:1.0` (session, window, pane), so two agents in the same folder are told apart.
- The live screen is redrawn from tmux about four times a second.
- pocketd never attaches, resizes or changes focus. A new agent opens in a window of a session named `pocket`, behind its current window. End closes that pane and nothing else.
- When tmux stops answering, its panes stay listed, dimmed, as the last state seen.

### Ovchar

Ovchar (Bulgarian for "shepherd") is a small supervisor inside `pocketd`. It is new, so the app marks it experimental.

- **Startup.** Nothing starts it but you: on a machine set to Ovchar, New agent offers **Start Ovchar** while it is not running. It runs as you, detached from the SSH login, and keeps its socket, state and log in `~/.local/state/pocketdevdesk/` (or `$XDG_STATE_HOME/pocketdevdesk/`), private to you.
- **Before Start** New agent shows what it runs, where and as whom, such as "Runs claude in /home/you/app on Desk as you". A retried Start after a lost connection returns the session the first one started, never a second one.
- **Limits.** At most 32 sessions (the oldest finished one is forgotten first) and 16 connections at once. Each terminal is 80 by 24, keeps the last 64 KiB of output and 1,000 rows of history, in memory only: nothing it prints is written to disk.
- **SSH logout.** Sessions keep running after you log out, unless logind is set to kill your processes then (`KillUserProcesses=yes`). Test says which, under the machine's "Found" line.
- **Host restart.** Sessions end with the machine. After a restart, or if the supervisor stops, its sessions stay listed as lost, with the reason, and nothing reaches them: a new supervisor never takes over the old processes.
- **Update.** Updating the app installs the new `pocketd` beside the old one. A supervisor that is running stays as it is, with its sessions. If the new `pocketd` cannot talk to it, the app says so, with the supervisor's pid: end its sessions, then `kill <pid>` on the machine and Start Ovchar again.
- **Uninstall.** End its sessions from the phone, `kill` the supervisor's pid (`ps -u "$USER" -o pid,args | grep 'pocketd-.* supervisor'` finds it), then remove `~/.local/state/pocketdevdesk/` and `~/.pocketdevdesk/`.

**Back to herdr-core only:** edit the machine, set "Agents from" to herdr-core, Test and Save. pocketd then serves exactly as before (`pocketd serve` without `--backend` is herdr-core only), and nothing on the machine needs undoing.

## What you can do

| Feature | What it does |
|---|---|
| **Needs you first** | Permissions and questions from every agent on every machine, answerable from the list. A risky command needs a hold; "Allow all" shows exactly what it will allow. |
| **Native chat** | Messages, tool calls, diffs and plans, rendered the same for Claude Code, Codex, OpenCode and Antigravity, with Claude Code's subagents as threads. Send messages, attach photos and files, switch the model, use slash commands. |
| **Live terminal** | Open an agent's real terminal when the chat isn't enough, with keys for Esc, Tab, Ctrl, Alt and an arrow pad. Type straight into a plain terminal. |
| **Select and copy** | Long-press to select text in a chat, copy a whole reply, or freeze a terminal's screen to select and copy from it. |
| **Session actions** | Hold a session to pin it or end it. [Experimental AI](#experimental-ai) adds Summarize. A session that finished while you were away says Done. |
| **Projects** | Agents grouped by project with their git branch and logo. Start a new agent in any folder. |
| **Home screen widgets** | An agents widget (what needs you first, tap a row for its chat) and mod widgets such as Plan Quotas' usage rings. They never poll: the app updates them, and ↻ refreshes. |
| **Files and notes** | Browse any folder, view code and pictures, save files to the phone, and edit `.md` and `.txt` files without ever overwriting an agent's change. |
| **Web preview** | Open a dev server running on a machine in a browser tab on the phone, through the app's SSH connection. Pick a listening port or type one. |
| **Notifications** | A notification when an agent needs you, with the app in the background. Tap it to land on the answer. Alerts when an agent reports an error or its turn ends are there too, off by default. |
| **Share into a chat** | Share text, photos or files from any app into an agent's chat, or start a new agent with them. They wait in the composer: nothing is sent until you tap Send. |
| **Honest state** | Offline says offline, stale says stale, and a cached screen never answers anything. |
| **Updates** | The app updates itself from GitHub releases, checks each download's checksum, and shows what's new. Turn on Pre-releases in Settings to get test builds of the next version first. |

## Get started

You need:

- An Android phone (Android 7 or later).
- A Linux machine (or WSL) with `sshd`, running your agents under [herdr-core](https://herdr.dev) or in tmux.

1. **Install the app.** Download `pocketdevdesk-<version>.apk` from the [latest release](https://github.com/vtinev/pocketdevdesk/releases/latest) and open it. It shows as PocketDev under its icon. Later updates install from inside the app (Settings, Updates).
2. **Add a machine.** In Machines, tap Add and fill in the host, user and port. Let the app make a new SSH key and add the line it shows to `~/.ssh/authorized_keys` on the machine, import a key you have, or use a password. A jump host and a herdr-core session name are optional.
3. **Test it.** Test checks SSH, installs `pocketd`, and looks for herdr-core and tmux. Confirm where the agents come from (see [Backends](#backends)) and Save. If anything fails it says what and what to do.
4. **Watch.** Your agents appear on the Agents tab. Turn on notifications in Settings to hear about the ones that need you.

### WSL on Windows

By default WSL sits behind Windows on an address of its own that changes every time WSL starts, so the phone cannot reach it directly. Set this up once:

1. **Start SSH in WSL:** `sudo apt install openssh-server` if it is missing, then `sudo systemctl enable --now ssh`.
2. **Mirrored networking (Windows 11 22H2 or later).** Open WSL Settings, Networking, and set Networking mode to Mirrored, then run `wsl --shutdown` and open WSL again. WSL now shares the PC's address. Let SSH in, from an administrator PowerShell:

   ```powershell
   New-NetFirewallHyperVRule -Name PocketDevDesk-SSH -DisplayName "PocketDevDesk WSL SSH" -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP -LocalPorts 22 -Action Allow
   ```

   In the app, use the PC's address (`ipconfig` shows it) and port 22. If Windows runs its own SSH server on port 22, give sshd in WSL another port.
3. **Without mirrored networking (Windows 10).** Download [`tool/wsl-ssh.ps1`](tool/wsl-ssh.ps1) and run it from an administrator PowerShell. It forwards port 2222 on the PC into WSL in a way that survives WSL's address changing, allows that port from your local network (`-AllowFrom` narrows it), and checks that sshd answers through it. In the app, use the address it prints and port 2222. `-Remove` undoes it.

Either way WSL has to be running for the phone to connect.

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
tool/launch.sh           # every README and launch image, rendered from the real widgets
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
