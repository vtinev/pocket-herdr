# pocket-herdr Milestone 3 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Themes (dark, light, Terminal), an update check, mods with the bundled Plan Quotas mod, and notifications when an agent needs the person.

**Architecture:** Themes replace the constant colour tokens with a palette chosen at start and on change (the app rebuilds from the root; spacing stays constant). Mods are folders on a machine that pocketd lists and runs by argv (`mods.list`, `mods.run`); the phone renders the JSON view blocks they print, and only for mods the person enabled for that machine. Notifications come from a pure policy class fed by the agents stream, kept alive in the background by an Android foreground service.

**Spec:** `docs/design.md` §7.4 Themes, §7.6 Mods, §7.7 Notifications, §8 release order.

## Global Constraints

- Milestone 1 and 2 constraints hold: commits by the owner only with no trailer; no process kills by name; no clock- or CPU-dependent tests (inject clocks); never mention any other app in the repo; no private content in fixtures.
- A theme sets: `background, surface, raised, sheet, text, textSoft, muted, line, codeBg, accent, accentSoft, attention, ok, danger`, `ansi` (16), `mono` (bool: every font is the mono font), `radius` (scale factor), `symbols` (`plain | terminal`). Built in: `dark` (today's palette, default), `light`, `terminal` (amber phosphor on near-black, mono, radius 0.25, glyphs `● ⎿ ›`).
- Attention amber stays reserved for what needs the person in every theme.
- Mods live at `~/.config/pocket-herdr/mods/<name>/mod.json`: `name, title, icon?, version, collect: {argv, timeout_s?}, places: ["page","home_strip"]`. `argv[0]` starting with `./` resolves inside the mod folder; argv never reaches a shell; cwd is the mod folder; `timeout_s` defaults to 20 and is capped at 60; stdout is capped at 1 MiB; an optional `arg` from a button is appended as the last argv item.
- `mods.run` errors carry `data.kind`: `not_found | timeout | exit | bad_json`, with `message` the first 300 chars of stderr when there is one.
- Blocks: `card {title?, children}`, `row {children}`, `stat {label, value}`, `meter {label, value, max, resets_at?, note?}`, `chart {series: [number]}`, `list {items: [string]}`, `text {text, tone?}`, `markdown {text}`, `badge {text, tone?}`, `button {label, arg? | url?}`, `strip {text, tone?}`. `tone` is `muted | ok | warn | bad`. Unknown blocks are skipped, not fatal.
- Nothing runs until the person enables a mod for that machine (stored on the phone, per machine).
- Plan Quotas: the owner's collector (Apache-2.0, `herdr-setup`) reused as `pocketd/mods/plan-quotas/collect.py`, printing blocks. pocketd writes the bundled mod into the mods folder when it is missing or older.
- Notifications follow §7.7 exactly: at most three per burst then one summary; a flapping agent at most once a minute; agents already needing the person when watching starts are not announced; withdrawn when the agent stops needing the person; tap opens `pocketherdr://agent/<machine>/<terminal>`; no answering from the notification.
- Update check: GitHub `releases/latest` of `vtinev/pocket-herdr`, compared with `appVersion`; at most once a day on start, and on demand in Settings; the APK opens in the browser.

## Review Focus

1. **A mod that hangs, prints garbage or exits non-zero** → its own space says what happened; other mods and the app are untouched. (Task 3 tests `a_hanging_mod_times_out`, `bad_json_is_reported`.)
2. **A mod.json whose argv tries a shell string** (`"argv": ["sh -c 'x'"]`) → it is a program name that does not exist, nothing is interpreted. (Task 3 test `argv_is_never_a_shell_string`.)
3. **An agent flapping between working and blocked** → one notification a minute at most. (Task 5 test `a_flapping_agent_is_announced_once_a_minute`.)
4. **Switching theme while a chat is open** → no crash, the chat keeps its draft. (Task 1 test `theme_switch_keeps_state`.)
5. **No network or GitHub rate limit on update check** → Settings says it could not check; no toast storm. (Task 2 test `a_failed_check_says_so_once`.)

---

### Task 1: Themes
- Files: `app/lib/ui/theme/tokens.dart` (palette + `Tk` getters), `app/lib/ui/theme/themes.dart` (built-ins), `app/lib/ui/theme/theme_controller.dart`, Settings → Appearance, every `const` that used a colour token.
- Test: `test/theme_test.dart`: `terminal_is_mono_and_square`, `choice_survives_restart`, `theme_switch_keeps_state`, `attention_differs_from_accent_in_every_theme`.
- Commit `feat(settings): themes, including Terminal`.

### Task 2: Update check
- Files: `app/lib/data/services/update_check.dart`, Settings row.
- Test: `test/update_test.dart`: `newer_release_is_offered`, `same_or_older_is_quiet`, `checks_at_most_daily`, `a_failed_check_says_so_once`.
- Commit `feat(update): tell the person when a newer release is out`.

### Task 3: Mods in pocketd
- Files: `pocketd/crates/pocketd/src/mods.rs`, serve methods `mods.list`, `mods.run`, CLI `pocketd mod check <dir>`, `pocketd/mods/plan-quotas/{mod.json,collect.py}` embedded with `include_str!`, `docs/MODS.md`.
- Test: `tests/mods.rs`: `lists_mods_with_their_places`, `runs_by_argv_in_its_folder`, `a_hanging_mod_times_out`, `bad_json_is_reported`, `argv_is_never_a_shell_string`, `a_button_arg_is_the_last_argument`, `bundled_plan_quotas_is_written_once`.
- Commit `feat(mods): list and run mods on a machine`.

### Task 4: Mods on the phone
- Files: `app/lib/data/wire/mods.dart`, `app/lib/data/repositories/mods_repository.dart`, `app/lib/ui/mods/{blocks.dart,mod_page.dart,mods_settings.dart}`, home strip.
- Test: `test/mods_test.dart`: `blocks_render_and_unknown_ones_are_skipped`, `a_disabled_mod_never_runs`, `a_mod_error_stays_in_its_space`, `a_button_runs_collect_with_its_arg`.
- Commit `feat(mods): show mods and plan quotas`.

### Task 5: Notifications
- Files: `app/lib/ui/notify/notify_policy.dart` (pure), `app/lib/data/services/notifier.dart` (plugin wrapper), Android foreground service + manifest, Settings → Notifications, deep link handling.
- Test: `test/notify_policy_test.dart`: `announces_a_new_ask`, `already_blocked_is_not_announced`, `three_then_a_summary`, `a_flapping_agent_is_announced_once_a_minute`, `withdrawn_when_answered`, `finished_only_when_asked_for`.
- Commit `feat(notify): notify when an agent needs the person`. Mark battery and Doze behaviour unverified.
