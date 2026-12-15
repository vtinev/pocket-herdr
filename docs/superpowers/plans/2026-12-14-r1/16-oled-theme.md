# 16. OLED theme

**Scope:** `app/lib/ui/theme/themes.dart`, `app/test/theme_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-reliability.md` §5.

**Prerequisites:** none. Independent of every other plan in this folder.
Proof the starting point is right (prints `ok`):

```sh
grep -q "static const all = \[dark, light, terminal, nord, gruvbox, catppuccin\];" app/lib/ui/theme/themes.dart && ! grep -q "oled" app/lib/ui/theme/themes.dart && echo ok
```

Rules for this plan:

- Never add `// ignore:` or `// ignore_for_file:`. If `flutter analyze` reports something, fix the code.
- If `dart format` changes a file, keep its change; do not undo it.
- Tests never use the clock or sleeps.

## Behaviour

1. A new palette `Themes.oled`: id `oled`, name `OLED`, `light: false`.
2. Its colours are exactly the values in the code block of step 3. Background, surface,
   raised, sheet, selected and line are new; every other colour is copied from `Themes.dark`.
3. Its ANSI list `_ansiOled` is `_ansiDark` with only the first entry (black) changed to
   `0xFF1E1D1B`. Why: `every_theme_reads` requires every theme to have its own ANSI black.
4. `Themes.all` lists it second, right after `dark`.
5. `Themes.byId(null)` and an unknown id still give `dark` (unchanged default).
6. Choosing `oled` survives a restart (it goes through the existing `ThemeController`, no change there).

Expected numbers, computed with the test's own `ratio` formula on these exact colours
(not guesses; already checked):

| Pair | Ratio |
|---|---|
| oled background `000000` → surface `101010` | 1.1036 |
| oled surface `101010` → raised `1E1D1B` | 1.1297 |
| dark background → surface (for comparison) | 1.0802 |
| dark surface → raised (for comparison) | 1.1261 |
| oled muted on background / surface / raised / sheet | 7.05 / 6.39 / 5.66 / 6.57 |
| oled text on raised (lowest) | 14.14 |

The test pins canvas→surface ≥ 1.08, surface→raised ≥ 1.12 and muted ≥ 5.6 on all four.
With the full change applied, the whole `theme_test.dart` (11 tests) passes, including
`settings_sets_the_text_sizes` (7 tiles still fit; its taps still land).

## Steps

- [x] 1. **Failing tests first.** Edit `app/test/theme_test.dart`, three changes.

  (a) In `every_theme_reads`, the pinned id list. Find:

  ```dart
      expect(Themes.all.map((t) => t.id), [
        'dark',
        'light',
  ```

  Replace with:

  ```dart
      expect(Themes.all.map((t) => t.id), [
        'dark',
        'oled',
        'light',
  ```

  (b) Insert this new test immediately BEFORE the line
  `  test('attention_differs_from_accent_in_every_theme', () {`:

  ```dart
    test('oled_is_black_with_distinguishable_surfaces', () {
      double lum(Color c) {
        double ch(double v) => v <= 0.03928
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4) as double;
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
      }

      double ratio(Color a, Color b) {
        final hi = math.max(lum(a), lum(b)), lo = math.min(lum(a), lum(b));
        return (hi + 0.05) / (lo + 0.05);
      }

      final p = Themes.byId('oled');
      expect(p, same(Themes.oled));
      expect(p.name, 'OLED');
      expect(p.light, isFalse);
      expect(p.background, const Color(0xFF000000));
      // Computed: 1.10 and 1.13. Dark has 1.08 and 1.13.
      expect(ratio(p.background, p.surface), greaterThanOrEqualTo(1.08));
      expect(ratio(p.surface, p.raised), greaterThanOrEqualTo(1.12));
      for (final bg in [p.background, p.surface, p.raised, p.sheet]) {
        expect(ratio(p.muted, bg), greaterThanOrEqualTo(5.6));
      }
      // Text and signal colours are the dark theme's.
      expect(p.text, Themes.dark.text);
      expect(p.muted, Themes.dark.muted);
      expect(p.accent, Themes.dark.accent);
      expect(p.attention, Themes.dark.attention);
      // The default is still dark, with its own canvas.
      expect(Themes.byId(null).id, 'dark');
      expect(Themes.byId('nope').id, 'dark');
      expect(Themes.dark.background, const Color(0xFF131312));
    });

  ```

  (c) Insert this new test immediately BEFORE the line
  `  test('font_sizes_survive_restart', () async {` (it copies `choice_survives_restart`):

  ```dart
    test('oled_choice_survives_restart', () async {
      final prefs = MemoryPrefs();
      final c = ThemeController(prefs: prefs);
      await c.load();
      expect(c.palette.id, 'dark');
      await c.select('oled');
      expect(Tk.background, Themes.oled.background);
      final again = ThemeController(prefs: prefs);
      await again.load();
      expect(again.palette.id, 'oled');
    });

  ```

  Check: it must FAIL now, with a compile error naming `oled` (e.g. "Member not found: 'oled'").

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/theme_test.dart) && echo "UNEXPECTED PASS" || echo "failed as expected"
  ```

- [x] 2. **Add the palette.** In `app/lib/ui/theme/themes.dart`, insert this block between the
  closing `);` of `static const dark = Palette(` and the comment line
  `  /// Warm paper and an ink accent: the dark theme's look in daylight.`:

  ```dart
    /// The dark theme on true black for OLED screens: black canvas, the dark
    /// theme's text and colours, surfaces just far enough apart to tell.
    static const oled = Palette(
      id: 'oled',
      name: 'OLED',
      light: false,
      background: Color(0xFF000000),
      surface: Color(0xFF101010),
      raised: Color(0xFF1E1D1B),
      sheet: Color(0xFF0C0C0B),
      text: Color(0xFFEDEBE6),
      textSoft: Color(0xFFC9C5BD),
      muted: Color(0xFF9A958C),
      line: Color(0x29FFFFFF),
      codeBg: Color(0x1AFFFFFF),
      accent: Color(0xFFE6DFD1),
      onAccent: Color(0xFF1A1917),
      accentSoft: Color(0xFFD8CCB6),
      selected: Color(0xFF302E2A),
      attention: Color(0xFFF2B544),
      ok: Color(0xFF6CC08B),
      danger: Color(0xFFEF6B6B),
      ansi: _ansiOled,
    );

  ```

  Check: `grep -c "Color(0xFF000000)" app/lib/ui/theme/themes.dart` prints `1`.

- [x] 3. **Add `_ansiOled`.** In the same file, insert this block immediately BEFORE the line
  `const _ansiLight = [` (so it sits right after the closing `];` of `_ansiDark`). Only the
  first colour differs from `_ansiDark`:

  ```dart
  /// [_ansiDark] with a black matched to the OLED theme's raised surface.
  const _ansiOled = [
    Color(0xFF1E1D1B),
    Color(0xFFEF6B6B),
    Color(0xFF6CC08B),
    Color(0xFFF2B544),
    Color(0xFF6FA8FF),
    Color(0xFFC792EA),
    Color(0xFF5FD4D4),
    Color(0xFFC6CAD1),
    Color(0xFF5C6370),
    Color(0xFFFF8A8A),
    Color(0xFF8DDBA8),
    Color(0xFFFFD27A),
    Color(0xFFA8C9FF),
    Color(0xFFDDB6F2),
    Color(0xFF8AE6E6),
    Color(0xFFEDEBE6),
  ];

  ```

  Check: `grep -c "^const _ansi" app/lib/ui/theme/themes.dart` prints `7`.

- [x] 4. **List it second.** Replace

  ```dart
    static const all = [dark, light, terminal, nord, gruvbox, catppuccin];
  ```

  with

  ```dart
    static const all = [dark, oled, light, terminal, nord, gruvbox, catppuccin];
  ```

  Check: `grep -q "static const all = \[dark, oled, light," app/lib/ui/theme/themes.dart && echo ok`

- [x] 5. **Format and run.** The tests must now pass (11 tests, "All tests passed!").

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/theme/themes.dart test/theme_test.dart && flutter test test/theme_test.dart)
  ```

  If a ratio assertion fails, the colours were typed wrong: compare each hex value with
  step 2 character by character. Do not lower the thresholds.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -q "static const oled = Palette(" app/lib/ui/theme/themes.dart
grep -q "id: 'oled'" app/lib/ui/theme/themes.dart
grep -q "name: 'OLED'" app/lib/ui/theme/themes.dart
grep -q "const _ansiOled = \[" app/lib/ui/theme/themes.dart
grep -q "static const all = \[dark, oled, light, terminal, nord, gruvbox, catppuccin\];" app/lib/ui/theme/themes.dart
grep -q "'oled'," app/test/theme_test.dart
grep -q "oled_is_black_with_distinguishable_surfaces" app/test/theme_test.dart
grep -q "oled_choice_survives_restart" app/test/theme_test.dart
! grep -n "// ignore" app/lib/ui/theme/themes.dart app/test/theme_test.dart
(cd app && dart format --set-exit-if-changed lib/ui/theme/themes.dart test/theme_test.dart)
(cd app && flutter test test/theme_test.dart)
(cd app && flutter analyze lib/ui/theme test/theme_test.dart)
echo "plan 16 done"
```
