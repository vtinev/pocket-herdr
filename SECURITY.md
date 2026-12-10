# Security

pocket-herdr gives a phone the power to answer coding agents that run commands on
your machines, so its security matters as much as its features.

## How it is built

- **SSH only.** The phone talks to each machine over SSH, with a key made on the phone,
  an imported key, or a password. Keys and passwords live in Android keystore-backed
  storage. There is no relay server and no account.
- **One companion, checked.** The only program the app installs is `pocketd`, into
  `~/.pocket-herdr/bin`, after comparing its SHA-256 with the checksums bundled in the
  app.
- **Nothing approved silently.** No answer is sent by default, on a timeout or from a
  stale screen. Risky commands need a hold; bulk answers show exactly what they allow.
  See [docs/answering.md](docs/answering.md).
- **Quoted remote commands.** Anything that reaches a remote shell is validated or
  quoted, with tests that try injection.
- **Self-updates are verified.** An in-app update is downloaded over HTTPS from the
  GitHub release, checked against the release's `SHA256SUMS`, and installed by Android,
  which refuses any APK not signed with the app's own key.
- **Mods run only when turned on,** per machine, from folders you put there. A mod
  button can never answer an agent.

## Reporting a vulnerability

Please report it privately through
[GitHub private vulnerability reporting](https://github.com/vtinev/pocket-herdr/security/advisories/new)
before posting details anywhere public. Include the app and `pocketd` versions, what
you did, and what happened. Do not put keys, hostnames or other secrets in public
issues.

Only the latest release gets security fixes during 0.x.
