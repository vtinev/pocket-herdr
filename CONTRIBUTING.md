# Contributing to PocketDevDesk

Thanks for helping. Bug reports, support for new agent versions, mods, docs and fixes
are all welcome.

## Ways to help

- **Report a bug.** Open an issue with the app and `pocketd` versions (Settings → About
  and Machines), the agent and its version, what you did and what you saw. A screenshot
  helps; blur hostnames and paths you'd rather keep private.
- **An agent changed its screen.** Agents update often. Capture the new prompt with
  `tool/capture.sh`, or a prompt screen driven by hand with `tool/capture-screen.sh`
  (see [fixtures/](fixtures)), and open an issue or a pull request with
  it. Fixtures come from real agents, never written by hand.
- **Write a mod.** See [docs/MODS.md](docs/MODS.md). Small, dependency-free mods that
  many people would use can be bundled under `pocketd/mods/`.
- **Pick up something listed** in [docs/TODO.md](docs/TODO.md) or an issue labelled
  `good first issue`.

## Set up

You need Flutter (stable), Rust with the musl targets, the Android SDK and JDK 17. To
try a change end to end you also need a Linux, macOS or WSL machine running
[herdr-core](https://herdr.dev) or tmux, with a coding agent in it.

```bash
git clone https://github.com/vtinev/pocketdevdesk && cd pocketdevdesk
rustup target add x86_64-unknown-linux-musl aarch64-unknown-linux-musl
tool/check.sh --quick     # fast checks while you work
tool/check.sh             # everything CI runs: fmt, clippy, cargo test, analyze, flutter test
```

The app is in `app/` (Flutter), the companion in `pocketd/` (Rust). For a phone build,
`flutter build apk --debug` in `app/` is enough to try a change; release builds need
the signing secrets and are made by CI.

## Before you write code

Read the product principles in [AGENTS.md](AGENTS.md) and the parts of
[docs/design.md](docs/design.md) your change touches. If you change how prompts are
read or answered, read [docs/answering.md](docs/answering.md) first; for the
protocol between the phone and `pocketd`, [docs/wire.md](docs/wire.md). The short version:

- What needs the person is the only loud thing on any screen.
- Nothing is ever approved silently, by default or on a timeout.
- Offline says offline and stale says stale; a cached screen never answers anything.
- Every timer, poll and subscription stops when nobody looks.

## Rules that keep the project healthy

- **Tests first** for behaviour changes, and tests never depend on the clock, the CPU or
  another test: no fixed sleeps, inject clocks, await events.
- **Anything that reaches a remote shell** is validated or quoted, with an injection
  test. Prefer argument lists over strings.
- **Network, crypto and decoding** run off the UI isolate.
- **Never test against a live herdr-core with mutating calls and empty parameters**: an
  empty `terminal.run` really starts something. Use labelled scratch terminals and
  remove them afterwards.
- **Measure performance on a real phone** and say when a number comes from a desktop.

## Commits and pull requests

Commits follow [Conventional Commits](https://www.conventionalcommits.org): `type(scope):
summary`, imperative, lower case, no full stop, about 70 characters. Types: `feat`
(someone notices something new), `fix`, `perf`, `refactor`, `test`, `docs`, `build`,
`ci`, `chore`. They drive the changelog and the version through release-please, so pick
the type carefully.

Fork the repository, work on a branch, and open a pull request against `main`. Nothing
reaches `main` any other way: the branch is protected, so every change goes through a
pull request whose `pocketd`, `app` and `version` checks pass and whose review threads
are resolved. History stays linear, so pull requests are squashed or rebased, never
merged with a merge commit. GitHub runs the checks for a first-time contributor once a
maintainer approves the run.

A pull request should:

1. Do one thing, with a title in the same format.
2. Pass `tool/check.sh`.
3. Say what changed for the person using the app and how you checked it, on a phone if
   it touches the UI.

Bigger changes (a new agent, a new screen, anything in `ask/` or the send path) are
easier to land after a short issue that agrees on the approach first.

## Releases

release-please keeps a release pull request open on `main`. Each time it changes, CI
builds that commit exactly like a release and publishes it as the GitHub pre-release
`v<version>-pre.<run>` (titled "🧪 Pre-release <version> (build <run>)"): the signed APK, the
`pocketd` binaries and `SHA256SUMS`. The app offers it as an update to people who turn on
Settings › Pre-releases; a pre-release build starts with that on. Merging the pull request
tags the version, CI builds and publishes the release, deletes its pre-release, and the app
offers the update to everyone on the next daily check.

## Code of conduct

Be kind. See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
