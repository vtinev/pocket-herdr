# A2. The "reports an error" switch

Files: `app/lib/ui/notify/notify_controller.dart`, `app/lib/ui/settings/settings_screen.dart`,
`app/test/notify_controller_test.dart`, settings test if one covers `notify-finished`
(`grep -rn notify-finished app/test`). Needs A1.

## Change

1. Controller: `static const _failuresKey = 'notify.failures';`, `bool failures = false;`,
   read in `load()` like `finished`, `Future<void> setFailures(bool on)` mirroring
   `setFinished`. Every place that builds `NotifyPolicy(...)` passes both flags — add a
   private `NotifyPolicy _newPolicy() => NotifyPolicy(finished: finished, failures: failures);`
   and use it in `load`, `setEnabled`, `setFinished`, `setFailures`.
2. Settings: a `SwitchListTile` right after the `notify-finished` one, `key: Key('notify-failures')`,
   title `Notify me when an agent reports an error`, `value: n.failures`,
   `onChanged: n.enabled ? n.setFailures : null` (same pattern as finished). If the finished
   tile has a subtitle, give this one `It says only that it happened; open the chat for what.`
3. Rename the finished tile's text only if it says "finished": make it
   `Notify me when an agent's turn ends` (match A1's wording).

## Tests (first)

In `notify_controller_test.dart`, following its existing fakes:
- `failures_switch_is_off_by_default_and_persists` (load → false; setFailures(true) writes
  `notify.failures = 1`; a fresh controller's load reads true).
- `failures_on_announces_an_error_in_background` (enabled, background, working → error:
  the fake notifier got one `show` titled `… reported an error`).
- `turning_finished_on_keeps_failures` (setFailures(true) then setFinished(true): an error
  is still announced).
- `permission_refused_leaves_everything_off` (existing behaviour, assert failures switch
  does not enable notifications by itself).
- `background_disable_stops_announcing` (setEnabled(false) then error → no show).
Settings widget test: the switch is disabled while notifications are off and calls
`setFailures` when on.

Run: `cd app && ~/development/flutter/bin/flutter test test/notify_controller_test.dart test/notify_policy_test.dart`
and the settings test file.
