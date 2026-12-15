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

## Reporting a vulnerability

Please report it privately through
[GitHub private vulnerability reporting](https://github.com/vtinev/pocketdevdesk/security/advisories/new)
before posting details anywhere public. Include the app and `pocketd` versions, what
you did, and what happened. Do not put keys, hostnames or other secrets in public
issues.

Only the latest release gets security fixes during 0.x.
