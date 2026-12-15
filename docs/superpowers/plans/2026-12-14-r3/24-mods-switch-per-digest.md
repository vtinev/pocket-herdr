# 24. A mod's switch is kept per name and digest: a replaced mod starts off

**Scope:** `app/lib/data/wire/mods.dart`, `app/lib/ui/mods/mods_controller.dart`,
`app/lib/ui/mods/mods_settings.dart`, `app/test/support/mods_fakes.dart`, `app/test/mods_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B4, last bullet ("Off until switched
on"), and the release plan's B5 test "widget and home strip subscriptions stop when a mod is
switched off".

**Prerequisites:** none for the app code and its tests (they use fakes). The value comes from
pocketd plan 22 (`mods.list` gives `"digest"` for a mod installed from git, `null` otherwise).
Proof the starting point is as expected (must print `ok`):

```sh
grep -q "bool isEnabled(String machineId, String name) =>" app/lib/ui/mods/mods_controller.dart && ! grep -q "digest" app/lib/data/wire/mods.dart && echo ok
```

If plan 25 or another plan already added other things to `mods.dart`, that is fine; only the
`ModInfo` edits below matter here.

## Behaviour (rules)

1. `ModInfo` gets `final String? digest`, read from `j['digest'] as String?`.
2. The controller keeps, per machine, a set of entries: a mod without a digest is kept as its
   `name` (as today, so switches already on stay on); a mod with a digest as `'$name#$digest'`.
3. `isEnabled(machineId, name, {String? digest})` is true only when the entry for that name AND
   that digest is kept. So a mod that was on, then replaced on the machine (another digest), is
   off; nothing of it runs from `refreshStrips`.
4. `setEnabled(machineId, name, on, {String? digest})` FIRST removes every entry of that name
   (`name` and any `name#...`), THEN adds `_entry(name, digest)` when `on`. Switching off still
   drops the mod's strips and widgets at once (unchanged code).
5. `refreshStrips` runs a mod only when `on.contains(_entry(m.name, m.digest))`.
6. Settings passes `digest: m.digest` to both `isEnabled` and `setEnabled`.
7. Existing callers that pass no digest (home widgets, tests, previews) keep working unchanged.

## Steps

- [x] 1. **Add the failing tests.** In `app/test/support/mods_fakes.dart`, give `modInfo` a
  `digest` parameter: change

```dart
  String? icon,
}) => ModInfo(
```

  to

```dart
  String? icon,
  String? digest,
}) => ModInfo(
```

  and

```dart
  icon: icon,
);
```

  to

```dart
  icon: icon,
  digest: digest,
);
```

  At the end of `main()` in `app/test/mods_test.dart` (before its last closing `}`), add these
  three tests (they copy the style of `a_disabled_mod_never_runs` above them):

```dart
  test('a_replaced_mod_starts_off', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('disk', digest: 'd1')]
      ..outputs['disk'] = quotas;
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'disk', true, digest: 'd1');
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(
      c.isEnabled('m1', 'disk'),
      isFalse,
      reason: 'the name alone is not it',
    );
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));

    // The machine now has another version of it: nothing of it runs.
    mods.mods['m1'] = [modInfo('disk', digest: 'd2')];
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));
    expect(c.strips, isEmpty);
    expect(c.isEnabled('m1', 'disk', digest: 'd2'), isFalse);

    // Turned on again, only the new one is kept, also after a restart.
    await c.setEnabled('m1', 'disk', true, digest: 'd2');
    final again = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await again.load();
    expect(again.isEnabled('m1', 'disk', digest: 'd2'), isTrue);
    expect(again.isEnabled('m1', 'disk', digest: 'd1'), isFalse);
  });

  test('switching_a_mod_off_stops_its_strip_and_widget_at_once', () async {
    final mods = FakeMods()
      ..mods['m1'] = [
        modInfo('plan-quotas', places: const ['page', 'home_strip', 'widget']),
      ]
      ..outputs['plan-quotas'] = {
        ...quotas,
        'widget': {
          'type': 'rings',
          'items': [
            {'label': 'Claude', 'value': 42, 'max': 100},
          ],
        },
      };
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips(force: true);
    expect(c.strips, hasLength(1));
    expect(c.widgets, hasLength(1));
    await c.setEnabled('m1', 'plan-quotas', false);
    expect(c.strips, isEmpty);
    expect(c.widgets, isEmpty);
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1), reason: 'nothing runs once it is off');
  });

  testWidgets('the_settings_switch_is_kept_per_digest', (tester) async {
    final mods = FakeMods()..mods['m1'] = [modInfo('disk', digest: 'd1')];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    await tester.tap(find.byKey(const Key('mod-m1-disk')));
    await tester.pumpAndSettle();
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(c.isEnabled('m1', 'disk'), isFalse);
  });
```

  Check (must FAIL: `No named parameter with the name 'digest'`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart 2>&1 | grep -q "digest" && echo "fails as expected")
```

- [x] 2. **`ModInfo.digest`.** In `app/lib/data/wire/mods.dart`, in `class ModInfo`:
  change

```dart
    this.icon,
    this.error,
  });
```

  to

```dart
    this.icon,
    this.error,
    this.digest,
  });
```

  change

```dart
    error: j['error'] as String?,
  );
```

  to

```dart
    error: j['error'] as String?,
    digest: j['digest'] as String?,
  );
```

  and directly after the field `final String? error;` add:

```dart

  /// The digest of its files when it was installed from git; null otherwise. Its switch
  /// is kept per name and digest, so a replaced mod starts switched off.
  final String? digest;
```

- [x] 3. **The controller.** In `app/lib/ui/mods/mods_controller.dart` replace

```dart
  bool isEnabled(String machineId, String name) =>
      _enabled[machineId]?.contains(name) ?? false;

  Future<void> setEnabled(String machineId, String name, bool on) async {
    final set = _enabled.putIfAbsent(machineId, () => {});
    on ? set.add(name) : set.remove(name);
```

  with

```dart
  /// What is kept for a mod that is on: its name, or `name#digest` when it has a digest,
  /// so a mod replaced by another version (another digest) is off until turned on again.
  static String _entry(String name, String? digest) =>
      digest == null ? name : '$name#$digest';

  bool isEnabled(String machineId, String name, {String? digest}) =>
      _enabled[machineId]?.contains(_entry(name, digest)) ?? false;

  Future<void> setEnabled(
    String machineId,
    String name,
    bool on, {
    String? digest,
  }) async {
    final set = _enabled.putIfAbsent(machineId, () => {});
    // Any version that was on before is forgotten: at most this one stays on.
    set.removeWhere((e) => e == name || e.startsWith('$name#'));
    if (on) set.add(_entry(name, digest));
```

  (the rest of `setEnabled`, from `if (!on) {`, stays as it is). In `refreshStrips` replace

```dart
          if (!on.contains(m.name) || m.error != null) continue;
```

  with

```dart
          if (!on.contains(_entry(m.name, m.digest)) || m.error != null) {
            continue;
          }
```

- [x] 4. **Settings.** In `app/lib/ui/mods/mods_settings.dart`, in `_tile`, replace

```dart
    final on = c.isEnabled(widget.id, m.name);
```

  with

```dart
    final on = c.isEnabled(widget.id, m.name, digest: m.digest);
```

  and replace

```dart
        onChanged: broken ? null : (v) => c.setEnabled(widget.id, m.name, v),
```

  with

```dart
        onChanged: broken
            ? null
            : (v) => c.setEnabled(widget.id, m.name, v, digest: m.digest),
```

  Check (all pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart test/widget_feed_test.dart)
```

- [x] 5. **Format and analyze.** Run
  `(cd app && dart format lib/data/wire/mods.dart lib/ui/mods/mods_controller.dart test/mods_test.dart test/support/mods_fakes.dart)`.
  Do NOT run `dart format` on `mods_settings.dart`: it reflows an `Icon(` call this plan does
  not own; the two edits above are already formatted. Then `(cd app && flutter analyze)` must say
  `No issues found!`. Never add `// ignore:` comments.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
cd app
flutter test test/mods_test.dart test/widget_feed_test.dart test/mods_repository_test.dart
flutter analyze
dart format --output=none --set-exit-if-changed lib/data/wire/mods.dart lib/ui/mods/mods_controller.dart test/mods_test.dart test/support/mods_fakes.dart
grep -q "final String? digest;" lib/data/wire/mods.dart
grep -q "static String _entry(String name, String? digest)" lib/ui/mods/mods_controller.dart
grep -q "digest: m.digest" lib/ui/mods/mods_settings.dart
grep -q "a_replaced_mod_starts_off" test/mods_test.dart
grep -q "switching_a_mod_off_stops_its_strip_and_widget_at_once" test/mods_test.dart
echo "plan 24 ok"
```
