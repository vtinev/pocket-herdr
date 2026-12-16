# A1. Error and turn-ended alerts in the policy

Files: `app/lib/ui/notify/notify_policy.dart`, `app/test/notify_policy_test.dart`.
Read both whole first. Helpers for tests are in `app/test/support/home_fakes.dart`
(`onMachine`, `agent(…, phase:, runId:?)`); add a `runId`/`stale` parameter there only if missing.

## Change

1. `NotifyPolicy({this.finished = false, this.failures = false, …})`. New field
   `final bool failures;` — "Also announce an agent that reports an error."
2. Keep the per-key memory, but remember the run and staleness too:
   `Map<String, ({Phase phase, String? run, bool stale})>? _phases`.
   Key stays `machine/terminal` (it is also the notification id).
3. For each agent `a` under key `k`, with `prev = before[k]`:
   - **Replaced at the same address** (`prev != null && prev.run != a.agent.runId` and both
     non-null): treat as new — no announcement for this update. If an alert is shown for
     `k` (`_shown.contains(k)`), cancel it (its link names the old run).
   - **Asks**: unchanged from today (needsYou rules, flapGap, cancel on leaving needsYou).
   - **Outcome baseline**: if `a.stale || prev.stale`, skip the outcome rules below.
   - **Error** (`failures` on): `prev.phase != Phase.error && phase == Phase.error` and the
     previous phase was `working` or `needsYou` or `idle`/`done`/`unknown` (i.e. any non-error
     phase) → candidate
     `Show(k, title: '${title} reported an error', body: machineName, link: agentLink(a))`.
     Never put `a.agent.activity` or any error text in the alert. Respect `flapGap` per key
     like asks do (`_announced`).
   - **Leaving error**: `prev.phase == Phase.error && phase != Phase.error` and `_shown`
     has `k` → `Cancel(k)`, unless the new phase is `needsYou` (the ask's Show replaces it).
   - **Finished** (`finished` on): today's rule (working → idle or done), but the title is
     `'${title}: turn ended'`.
4. A waiting question wins: when one update has both, only the ask is a candidate (it
   already is, as the rules are `if / else if`; keep the ask branch first).
5. Burst summary: count summarised asks and outcomes separately. Title stays
   `"N more agent(s) need(s) you"` when every summarised item is an ask, otherwise
   `"N more agent updates"` (`"1 more agent update"` for one). Body unchanged.
6. Foreground: unchanged (cancel all, nothing announced).

## Tests (write first; inject times, no clock)

Add, keeping every existing test passing (update the one that expects "finished" in a
title to "turn ended"):

- `initial_error_or_idle_is_not_announced` (first update is the baseline).
- `working_to_error_announces_when_failures_on` and `…_silent_when_failures_off`.
- `error_alert_has_no_error_text` (agent with `activity: 'Traceback: secret'` → body is only
  the machine name).
- `working_to_done_and_to_idle_say_turn_ended` (finished on).
- `repeated_error_is_announced_once` (error → error).
- `recovery_then_error_again_announces_again_after_flap_gap` (error → working → error at
  t0+2min announces; at t0+10s does not).
- `leaving_error_withdraws_its_alert`.
- `stale_reconnect_does_not_announce_outcomes` (working → stale → idle fresh: nothing).
- `foreground_announces_nothing_and_clears` with an error alert shown.
- `replacement_at_same_address_withdraws_and_starts_fresh` (run r1 working, then run r2
  error at the same terminal: Cancel for a shown alert, no Show).
- `ask_wins_over_outcome` (working → needsYou with failures and finished on: one Show,
  the ask).
- `burst_summary_says_updates_when_mixed`.

Run: `cd app && ~/development/flutter/bin/flutter test test/notify_policy_test.dart`.
