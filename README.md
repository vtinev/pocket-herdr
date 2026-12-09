# pocket-herdr

An Android app for supervising coding agents running under
[herdr-core](https://herdr.dev) on your machines. One home list of every agent,
a native chat for each, and safe answers to prompts from the phone.

- `app/` Flutter app (`dev.pocketherdr.app`).
- `pocketd/` Rust companion, installed on each machine over SSH by the app.
- `docs/design.md` the design.

Build: `tool/check.sh`. Licence: Apache-2.0.
