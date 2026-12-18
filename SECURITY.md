# Security

PocketDevDesk gives a phone the power to answer coding agents that run commands on
your machines, so its security matters as much as its features.

## How it is built

- **SSH only.** The phone talks to each machine over SSH, with a key made on the phone,
  an imported key, or a password. Keys and passwords live in Android keystore-backed
  storage. There is no relay server and no account.
- **One companion, checked.** The only program the app installs is `pocketd`, into
  `~/.pocketdevdesk/bin`, after comparing its SHA-256 with the checksums bundled in the
  app.
- **Nothing approved silently.** No answer is sent by default, on a timeout or from a
  stale screen. Risky commands need a hold; bulk answers show exactly what they allow.
  See [docs/answering.md](docs/answering.md).
- **Quoted remote commands.** Anything that reaches a remote shell is validated or
  quoted, with tests that try injection.
- **Self-updates are verified.** An in-app update is downloaded over HTTPS from the
  GitHub release, checked against the release's `SHA256SUMS`, and installed by Android,
  which refuses any APK not signed with the app's own key.
- **Mods are programs that run as you.** A mod runs only after you switch it on, per
  machine, and a mod button can never answer an agent. Mods come from folders you put
  there, the gallery that ships with pocketd, or a git URL (`pocketd mod add <url>` at the
  machine, or pasted in the app). From git, pocketd accepts only `https://` URLs, runs git by
  argv with hooks, templates, credential helpers and every other transport switched off, runs
  nothing from the repository, and checks the folder (no symlinks or submodules, at most 200
  files and 5 MiB) before installing it. The phone sends only the URL; you see the exact
  program line and the files before a hold installs it. Every install or update arrives
  switched off, so a new version never runs because the old one was on. Read a mod before
  you switch it on.
- **Ovchar runs as you, and only for you.** Its supervisor starts only when you tap
  Start Ovchar. Its socket and state are in a folder only you can open (`0700`), and it
  refuses a folder anyone else can. It starts the agents pocketd knows by argv, never
  through a command string, and stops only the children it started itself, with End's
  hold. A session from an earlier supervisor is shown as lost and never adopted. Terminal
  output stays in memory; the log holds only the supervisor's own errors.
- **AI features are off until you pick a model.**
  - **Your CLI.** Summaries and project questions can run your own CLI (Claude, Codex,
    OpenCode) on the machine, in an empty folder, with its tools switched off. The text
    it reads (an agent's chat, project snippets) can contain anything the agent saw.
  - **No secret files.** Project questions skip files that look like secrets
    (`.env*`, keys, `*.tfvars`, credentials and the like) and lines that look like keys.
  - **On the phone.** A model on the phone sends nothing anywhere. Its engine comes from
    Google's Maven repository and is checked against SHA-256 hashes pinned in the app
    before it is loaded. Listed models come from Hugging Face at pinned revisions.
  - **Your own endpoint.** A custom OpenAI-compatible endpoint gets only the text of
    that one request. Its token stays in keystore-backed storage, and the app warns
    before sending it over plain `http://` to a public address.

## Reporting a vulnerability

Please report it privately through
[GitHub private vulnerability reporting](https://github.com/vtinev/pocketdevdesk/security/advisories/new)
before posting details anywhere public. Include the app and `pocketd` versions, what
you did, and what happened. Do not put keys, hostnames or other secrets in public
issues.

Only the latest release gets security fixes during 0.x.
