# Mobile supervision roadmap

Proposed scope at b629bd5. **Status 2026-12-16:** releases 1–4 and the rename shipped (0.11.0–0.13.0); tmux reached parity with herdr-core in 0.14.0. Release 5 is not started. Open device checks are in `docs/TODO.md`. Keep existing herdr-core setups working throughout. Each numbered release can ship independently. Write a focused implementation plan for each later subsystem after the preceding release establishes its interfaces.

## Execution order

Each linked plan names files, tests and acceptance checks. Paths start at the repository root unless abbreviated in the plan. Proposed limits are initial engineering choices to validate. Checkboxes represent future work. Run focused tests from the root using the parenthesized commands, then the full suite. Keep changes separate by slice.

1. **Done.** [Reliability, general polish, host key trust and OLED](2026-12-14-reliability.md) establishes run identity and protects drafts. Its open questions were settled on 2026-12-14.
2. **Done.** [Backend support and tmux](2026-12-14-backends.md): the full first tmux release (see, type, answer, start, end), built read-first and tested against a real tmux. Its open questions were settled on 2026-12-14.
3. **Done.** [Web preview and mods anyone can make](2026-12-14-previews-gallery.md) has two independent releases. Its open questions were settled on 2026-12-14.
4. **Done.** [Outcome notifications and Android sharing](2026-12-14-mobile.md) uses stable destinations. Share receipt handling can start independently.
5. **Next, not started.** [Standalone PTY supervisor](2026-12-14-standalone.md) depends on the backend contract in step 2. Start the lifetime experiment once that contract is stable.

Releases 1 to 3 are decided and get execution plans now, in that order. Releases 4 and 5 and the rename stay outlines until their turn.

The rename is **done**: everything is PocketDevDesk since 0.12.0 (its plans are in git history).

## Release checks

Run tool/check.sh and update docs/phone-test.md for each release. Use captured agent fixtures, deterministic clocks and labelled scratch resources. Record observed results separately from planned tests.
