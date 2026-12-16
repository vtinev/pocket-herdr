# Real Terminal View Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The phone's terminal view looks like the person's own terminal: the same colours, prompt icons, cursor and layout at the terminal's real width, for a plain shell and for an agent's screen alike.

**Architecture:**
- **pocketd:** opens a viewer-only framed `terminal.attach` at the terminal's own size, and forwards the raw output bytes to the phone as batched `screen.data` notifications while the view is open. After each burst it reads the plain screen once and sends `screen.hash`, so guarded keys keep working.
- **Phone:** feeds the bytes into a real VT emulator (`xterm` 4.0.0, pure Dart) at the terminal's `cols × rows`. It draws with JetBrains Mono plus a bundled Symbols Nerd Font fallback, scaled to fit the width, with sideways scroll below a minimum size.
- **Unchanged:** keys and lines still go through the existing guarded `agent.keys` / `agent.send`.

**Tech Stack:** Rust (pocketd `hc` and `pocketd` crates), Flutter/Dart, `xterm: 4.0.0` (pub.dev; resolves with this app, checked with `flutter pub add xterm --dry-run`), Symbols Nerd Font Mono (MIT).

**Spec:** Phone test of 2026-12-10, finding "Plain terminal look". The owner's words: "ideally it should look exactly like the user's terminal regardless of their choice." Screenshot evidence: the powerline prompt's icons are drawn as CJK glyphs, there are no colours, and lines are re-wrapped to the phone's width.

## Global Constraints

- Viewing never changes the terminal: never resize it, never take "active viewer", and never write a byte through the viewing attach. This is the reason `raw.rs:28–31` attaches at the terminal's own size.
- Probe herdr-core only against labelled scratch terminals, removed afterwards by their own id; no mutating method with empty params (CLAUDE.md).
- Principle 8: the stream exists only while a terminal view is on screen and the app is in the foreground. Leaving the view, backgrounding the app or losing the link closes the attach.
- Network and decoding stay off the UI isolate. Base64 decoding of `screen.data` happens where the link's JSON decoding already happens. The emulator `write` runs on the UI isolate, batched to at most one write per frame.
- Principle 4: while not streaming (offline, stale, reconnecting) the view says so ("Offline — showing the last screen"), dims, and keys are off. That is today's rule (`terminal_pane.dart` `why`).
- One terminal view in the app (principle 6). `ScreenView`/`screen_text.dart` are replaced, not kept beside it, once Task 5 passes.
- Fonts are bundled in `app/assets/fonts/` with their licence files, as Inter and JetBrains Mono already are.
- Measure scrolling and frame time on the real phone in a profile build. Desktop numbers are marked desktop-only.
- Conventional Commits, no trailers.

## Review Focus

- The desk resizes the terminal while the phone is viewing. Expect the phone's emulator to resize to the new `cols × rows` and redraw, never a resize sent back. Pin it with a test feeding a resize event (Task 2's event name, from the probe).
- A full-screen program (vim, less, htop, Claude's TUI) using the alternate screen. Expect it drawn correctly, and the normal screen with its scrollback back after it exits.
- Heavy output (`yes | head -c 50M`, a build log). Expect pocketd to batch and cap, dropping to "Too fast to show — showing the latest screen" plus a fresh full redraw, rather than queueing without limit. The phone stays responsive.
- A wide terminal (200+ columns) on a narrow phone. Expect it scaled to a minimum readable size (7 pt logical), then sideways scroll, never re-wrapped.
- The link drops and comes back. Expect a new attach and a clean full redraw, not old bytes replayed on top.

---

### Task 1: Probe the viewing attach (scratch only)

**Files:**
- Create: `fixtures/hc/attach/NOTES.md`, plus captured frame dumps `fixtures/hc/attach/*.bin`
- Create: `pocketd/crates/hc/examples/attach_probe.rs` (dev-only example, not shipped)

- [x] Start a labelled scratch terminal: `hc run --bg --label purpose=attach-probe zsh` in `~/ph-test/c`, and note its id.
- [x] The example connects framed (as `raw.rs::type_bytes` does), runs `terminal.get` for the size, then attaches with those `cols`/`rows` and `resumed: true`, sends nothing, and dumps every frame (channel, kind, length, bytes) for 10 s while you type in the terminal at the desk.
      Answer in `NOTES.md`:
      1. Does the attach send a full-screen redraw first? If not, which param asks for one?
      2. Which frame or notification reports a resize when the desk resizes?
      3. Does a silent viewer change the desk's size or active state (watch `hc get` before, during and after)?
      4. Does `resumed: false` behave differently?
      5. Are there any other frame kinds besides DATA (0) and CLOSE (2)?
- [x] Run once more on a scratch Claude terminal to capture its TUI bytes as a fixture (used by Task 3's tests).
- [x] Remove the scratch terminals by id (`hc kill <id>`, `hc rm <id>`).
- [x] If 3 is "yes" (viewing disturbs the desk) and no param avoids it: stop and report. This plan's approach depends on it.
- [x] Commit: `test(fixtures): capture hc viewing attach frames`.

### Task 2: pocketd streams the screen

**Files:**
- Create: `pocketd/crates/hc/src/view.rs`, exported from `hc/src/lib.rs`
- Modify: `pocketd/crates/pocketd/src/serve.rs` (new methods next to `screen.read` at 495)
- Test: `pocketd/crates/hc/tests/view.rs` (a fake framed server over a `UnixListener` in a temp dir), `pocketd/crates/pocketd/tests/screen_stream.rs`

**Interfaces:**
- `hc::view::View::open(socket: &Path, terminal: &str) -> Result<View, HcError>`: the viewer attach from Task 1's findings. It can never write DATA.
- `View::next(&mut self) -> Option<ViewEvent>`, where `enum ViewEvent { Data(Vec<u8>), Resize { cols: u16, rows: u16 }, Closed }`.
- RPC `screen.subscribe {terminal} → {sub, cols, rows}`, and `screen.unsubscribe {sub}`.
- Notifications:
  - `screen.data {sub, seq: u64, b64}`: batched every ≤33 ms, at most 64 KiB per notification.
  - `screen.resize {sub, cols, rows}`.
  - `screen.hash {sub, seq, hash}`: sent after 150 ms with no data. `hash` is `screen_hash` of a fresh `terminal.read` (same function as today), and `seq` is the last data seq it covers.
  - `screen.reset {sub, reason}`: when output exceeds 2 MiB/s for 1 s. Bytes are dropped, the view is re-attached, and a full redraw follows.
  - `screen.closed {sub, reason}`.
- One stream per terminal per link. A second subscribe for the same terminal returns the same `sub`.

- [x] **Step 1: Write the failing tests:**
  - `view_never_writes`: the fake server asserts it receives no DATA frame on the attach channel.
  - `data_is_batched_in_order`: 1,000 one-byte frames arrive as ≤N notifications whose decoded bytes are in order. Use an injected clock, no sleeps.
  - `hash_follows_quiet`: after the last data and 150 ms of quiet (fake clock), one `screen.hash` arrives with the seq of the last data.
  - `flood_resets`: 3 MiB in 1 s (fake clock) gives `screen.reset`, then data resumes from a new attach.
  - `unsubscribe_closes_attach`: the fake server sees CLOSE.
  - `resize_is_forwarded`: the fake sends a resize (format from Task 1). Expect `screen.resize` with the same numbers.
- [x] **Step 2:** Run `cd pocketd && cargo test -p hc --test view && cargo test -p pocketd --test screen_stream`. Expect FAIL.
- [x] **Step 3:** Implement. The stream task is owned by the subscription and dropped (attach closed) on unsubscribe or link loss.
- [x] **Step 4:** Run `cargo test` and `cargo clippy`. Expect PASS, no warnings.
- [x] **Step 5:** Commit: `feat(pocketd): stream a terminal's screen while it is viewed`.

### Task 3: The emulator view on the phone

**Files:**
- Modify: `app/pubspec.yaml`: `xterm: 4.0.0` (pinned), and the font family `Symbols Nerd Font Mono` → `assets/fonts/SymbolsNerdFontMono-Regular.ttf`, with `assets/fonts/LICENSE-NerdFontsSymbols.txt`
- Create: `app/lib/ui/chat/widgets/live_terminal.dart`
- Modify: `app/lib/data/services/pocketd_client.dart` (subscribe and the notification streams)
- Test: `app/test/live_terminal_test.dart`, `app/test/pocketd_client_test.dart`

**Interfaces:**
- `PocketdClient.screen(String terminal) → Stream<ScreenUpdate>`, which subscribes on listen and unsubscribes on cancel. `sealed class ScreenUpdate`:
  - `ScreenStart(cols, rows)`;
  - `ScreenBytes(seq, Uint8List)`, decoded off the UI isolate like other link JSON;
  - `ScreenResized(cols, rows)`;
  - `ScreenHash(seq, hash)`;
  - `ScreenReset(reason)`;
  - `ScreenClosed(reason)`.
- `LiveTerminal({required Stream<ScreenUpdate> updates, required bool paused, String? note, ValueChanged<String?> onHash})`. It owns an `xterm` `Terminal(maxLines: 2000)` and resizes it on start and on resize, never sending a resize back (`onResize` unset). It calls `onHash(hash)` only once all bytes up to `hash.seq` have been written. It calls `onHash(null)` on reset, closed or paused.
- Rendering: `TerminalView`, read-only (`readOnly: true`, no keyboard; input stays in the key row and composer).
  - `TerminalStyle(fontFamily: 'JetBrains Mono', fontFamilyFallback: ['Symbols Nerd Font Mono'])`.
  - Font size = the largest at which `cols` columns fit the width, floored at 7. Below that, a horizontal `SingleChildScrollView`, pinned to the cursor's column on new output.
  - Theme: 16 colours from the app's palette ANSI 16 (`docs/design.md` § colours). 256-colour and truecolor are drawn exactly as sent.
- Bytes are written at most once per frame (coalesced in a `SchedulerBinding` post-frame callback).

- [x] **Step 1: Write the failing tests:**
  - `promptFixtureRendersIconsAndColours`: feed Task 1's zsh capture. Expect the buffer cell at the prompt's icon to hold the private-use code point (U+E0B0 or as captured), and its foreground to be the captured colour, not the default.
  - `claudeFixtureRendersAtTerminalWidth`: the buffer is `cols` wide, and no line is wrapped at the phone's width.
  - `resizeChangesBufferNotRemote`: after a `ScreenResized(100, 30)`, the buffer is 100×30, and the fake client recorded no resize call.
  - `hashOnlyAfterItsBytes`: `ScreenHash(seq: 5)` arrives before bytes 4–5 are applied. Expect `onHash` only after they are.
  - `resetDropsHash`: a reset calls `onHash(null)`.
  - `pausedDimsAndSaysOffline`: shows the offline wording from Global Constraints.
- [x] **Step 2:** Run `flutter test test/live_terminal_test.dart`. Expect FAIL.
- [x] **Step 3:** Implement, adding the font file (download the latest Nerd Fonts `NerdFontsSymbolsOnly` release; verify the SHA-256 against the release's checksum file; note the version in the licence file).
- [x] **Step 4:** Run `FLUTTER=~/development/flutter/bin/flutter tool/check.sh`. Expect green.
- [x] **Step 5:** Commit: `feat(terminal): draw the real terminal with its colours and icons`.

### Task 4: TerminalPane uses the live view

**Files:**
- Modify: `app/lib/ui/chat/widgets/terminal_pane.dart` (`read` is replaced by `updates`, and `_hash` comes from `onHash`)
- Modify: the callers of `TerminalPane` (`agent_screen_page.dart` and the plain-terminal route; find them with `grep -rn "TerminalPane(" app/lib`)
- Delete: `app/lib/ui/chat/widgets/screen_view.dart`, `screen_text.dart` and their tests, once nothing references them
- Test: `app/test/agent_screen_test.dart`

**Interfaces:**
- Consumes: `LiveTerminal` and `PocketdClient.screen` (Task 3).
- `TerminalPane`'s `fresh` = a hash has arrived since the last reset, pause or resume. Today's guard rules are unchanged: Enter is off until fresh; `ScreenChanged` → "The screen changed — look again".
- After a key press, there's no explicit refresh: the stream shows the result.

- [x] **Step 1:** Update the `agent_screen_test.dart` tests to drive a fake `Stream<ScreenUpdate>` instead of `read`, and add `enterWaitsForHash`. Expect FAIL.
- [x] **Step 2:** Implement. Remove the 2 s polling (`ScreenView.every`): the stream replaces it.
- [x] **Step 3:** Run `tool/check.sh`. Expect green, with nothing left that imports `screen_view.dart` or `screen_text.dart`.
- [x] **Step 4:** Commit: `refactor(terminal): one live terminal view for shells and agents`.

### Task 5: Verify on the real phone

- [ ] Profile build, real phone. Open a zsh terminal with the owner's powerline prompt. Expect icons, colours, the cursor and the layout to match the desk. Screenshot the phone and the desk side by side into the results log. *(Phone check, open: docs/TODO.md §1.)*
- [x] `vim`, `less` and `htop`. Expect them correct; then exit and expect the shell's screen back.
- [ ] Resize at the desk. Expect the phone to follow; `hc get` shows the desk's size never changed because of the phone. *(Phone check, open: docs/TODO.md §1.)*
- [ ] `yes | head -c 50M`. Expect the phone to stay responsive, with a reset notice and then the latest screen. Record frame times from DevTools (profile build). *(Phone check, open: docs/TODO.md §1.)*
- [ ] Lock the phone, then unlock. Expect the attach closed while locked (check `hc get` viewers or pocketd log), and a clean redraw on return. *(Phone check, open: docs/TODO.md §1.)*
- [ ] Airplane mode. Expect it dimmed, "Offline — showing the last screen", keys off. *(Phone check, open: docs/TODO.md §1.)*
- [ ] Record all results in the phone-test results log. *(Phone check, open: docs/TODO.md §1.)*
