# 11: Mod widget kinds in the Dart model

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B2, first checkbox (the model and its decode tests). Names from `00-contracts.md` (Widget kinds; Dart widget model: `sealed class ModWidget` with `RingsWidget`, `StatWidget`, `ListWidget`, `MetersWidget`).

**Scope:** `app/lib/data/wire/mods.dart`, `app/test/wire_fixtures_test.dart`, `app/lib/ui/widgets/widget_controller.dart` (one small edit so it still compiles), `app/test/widget_feed_test.dart` (one small edit so it still compiles). Do not touch anything else. Do not commit.

## Prerequisites

None. Proof that this plan has not run yet (prints `not yet`):

```sh
grep -q 'sealed class ModWidget' app/lib/data/wire/mods.dart && echo 'already done' || echo 'not yet'
```

## What changes

Today `ModWidget` is one class that only reads `rings`. After this plan it is a sealed class with four kinds. `rings` reads exactly as before (same fields, same limit of 6, same skipping), under the new name `RingsWidget`. Plan 12 draws the new kinds; until then the controller skips them (they are written nowhere).

## API (all in `app/lib/data/wire/mods.dart`)

```dart
sealed class ModWidget { static ModWidget? fromJson(Object? v); }
final class RingsWidget extends ModWidget { List<ModRing> rings; String unit; static const maxRings = 6; }
class ModStat { String label; String value; ModTone? tone; }
final class StatWidget extends ModWidget { List<ModStat> items; static const maxItems = 3; }
class ModLine { String text; ModTone? tone; }
final class ListWidget extends ModWidget { List<ModLine> items; static const maxItems = 5; }
final class MetersWidget extends ModWidget { List<ModRing> items; String unit; static const maxItems = 4; }
```

A meter reuses `ModRing` (label, value, max default 100, tone; `fraction`, `shownTone`), with no logo.

## Rules

1. `ModWidget.fromJson(v)` returns null unless `v` is a map whose `items` is a list. Then it picks by `type`: `rings`, `stat`, `list`, `meters`; any other type is null (skipped, as today).
2. Items of the wrong shape are skipped one by one; items past the limit are dropped (rings 6, stat 3, list 5, meters 4). A kind left with no item is null.
3. `stat` item: `label` must be a string; `value` a string or a number. A number becomes text: a whole number without `.0` (`693.0` → `693`), others as Dart prints them (`1.5` → `1.5`).
4. `list` item: a string, or a map with a string `text`. Anything else is skipped.
5. `meters` item: `label` a string, `value` a number; `max` defaults to 100. `unit` (string, optional) is read for the whole widget, as for rings.
6. `tone` is read with the existing `toneOf` when present; absent stays null.

## Steps

- [ ] 1. Add the decode tests. In `app/test/wire_fixtures_test.dart`, after the line `import 'package:pocket_herdr/data/wire/cursor.dart';` add:

```dart
import 'package:pocket_herdr/data/wire/mods.dart';
```

Then, at the end of the file, find the last two lines of `main`:

```dart
    expect(a.key == b.key, isFalse);
  });
}
```

and insert this group between `  });` and the final `}`:

```dart
  group('mod widgets', () {
    ModWidget? read(Map<String, Object?> widget) =>
        ModOutput.fromJson({'blocks': <Object?>[], 'widget': widget}).widget;

    test('rings_are_read_as_before', () {
      final w = read({
        'type': 'rings',
        'unit': 'used',
        'items': [
          {'label': 'Claude', 'logo': 'claude', 'value': 42},
        ],
      });
      expect(w, isA<RingsWidget>());
      final rings = w! as RingsWidget;
      expect(rings.unit, 'used');
      expect(rings.rings.single.max, 100);
      expect(rings.rings.single.logo, 'claude');
    });

    test('stat_takes_text_or_numbers_and_at_most_three', () {
      final w = read({
        'type': 'stat',
        'items': [
          {'label': 'Root', 'value': '26%', 'tone': 'warn'},
          {'label': 'Free', 'value': 693.0},
          {'label': 'no value'},
          {'value': 'no label'},
          {'label': 'Load', 'value': 1.5},
          {'label': 'Fourth', 'value': 'cut'},
        ],
      });
      final stat = w! as StatWidget;
      expect(stat.items.map((i) => i.label), ['Root', 'Free', 'Load']);
      expect(stat.items.map((i) => i.value), ['26%', '693', '1.5']);
      expect(stat.items[0].tone, ModTone.warn);
      expect(stat.items[1].tone, isNull);
    });

    test('list_takes_strings_or_text_objects_and_at_most_five', () {
      final w = read({
        'type': 'list',
        'items': [
          'plain',
          {'text': 'toned', 'tone': 'bad'},
          42,
          {'tone': 'ok'},
          'three',
          'four',
          'five',
          'six',
        ],
      });
      final list = w! as ListWidget;
      expect(list.items.map((i) => i.text), [
        'plain',
        'toned',
        'three',
        'four',
        'five',
      ]);
      expect(list.items[0].tone, isNull);
      expect(list.items[1].tone, ModTone.bad);
    });

    test('meters_take_numbers_a_unit_and_at_most_four', () {
      final w = read({
        'type': 'meters',
        'unit': 'used',
        'items': [
          {'label': 'Load', 'value': 3, 'max': 24},
          {'label': 'Memory', 'value': 95},
          {'label': 'text value', 'value': '9'},
          {'label': 'Disk', 'value': 10, 'tone': 'bad'},
          {'label': 'Swap', 'value': 1},
          {'label': 'Fifth', 'value': 1},
        ],
      });
      final meters = w! as MetersWidget;
      expect(meters.unit, 'used');
      expect(meters.items.map((i) => i.label), [
        'Load',
        'Memory',
        'Disk',
        'Swap',
      ]);
      expect(meters.items[0].fraction, 0.125);
      expect(meters.items[1].shownTone, ModTone.bad);
      expect(meters.items[2].shownTone, ModTone.bad, reason: 'its own tone');
      expect(meters.items[3].shownTone, ModTone.ok);
    });

    test('a_wrong_shape_or_an_unknown_kind_is_skipped', () {
      for (final bad in <Object?>[
        null,
        'stat',
        {'type': 'stat'},
        {'type': 'stat', 'items': 'x'},
        {'type': 'stat', 'items': <Object?>[]},
        {
          'type': 'list',
          'items': [1, 2],
        },
        {
          'type': 'meters',
          'items': [
            {'label': 'x'},
          ],
        },
        {
          'type': 'spark',
          'items': ['a'],
        },
      ]) {
        expect(
          ModOutput.fromJson({'widget': bad}).widget,
          isNull,
          reason: '$bad',
        );
      }
    });
  });
```

Run it; it must FAIL to compile (`RingsWidget` and friends do not exist yet):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [ ] 2. In `app/lib/data/wire/mods.dart`, replace the whole of the old class. It starts at the line

```dart
/// What a mod's home-screen widget shows. Only `rings` so far; others are skipped.
class ModWidget {
```

and ends at the `}` that closes the class, right before the blank line and `enum ModErrorKind { notFound, timeout, exit, badJson, offline, other }`. Replace those lines (doc comment included) with exactly this (keep one blank line before `enum ModErrorKind`):

```dart
/// What a mod's home-screen widget shows: one of four kinds. Unknown kinds, and a
/// kind with no usable item, are skipped (null).
sealed class ModWidget {
  const ModWidget();

  static ModWidget? fromJson(Object? v) {
    if (v is! Map || v['items'] is! List) return null;
    final items = v['items'] as List;
    final unit = v['unit'] is String ? v['unit'] as String : '';
    return switch (v['type']) {
      'rings' => RingsWidget._read(items, unit),
      'stat' => StatWidget._read(items),
      'list' => ListWidget._read(items),
      'meters' => MetersWidget._read(items, unit),
      _ => null,
    };
  }
}

ModTone? _toneOrNull(Object? s) => s == null ? null : toneOf(s);

/// `rings`: one ring per item, painted as a picture.
final class RingsWidget extends ModWidget {
  const RingsWidget({required this.rings, this.unit = ''});

  /// Most important first: a narrow pill shows the first few, a wide one more.
  final List<ModRing> rings;

  /// What the percentages are, under each: `used`, `left`. None when empty.
  final String unit;

  static const maxRings = 6;

  static RingsWidget? _read(List<Object?> items, String unit) {
    final rings = <ModRing>[];
    for (final i in items) {
      if (i is! Map || i['label'] is! String || i['value'] is! num) continue;
      rings.add(
        ModRing(
          label: i['label'] as String,
          value: (i['value'] as num).toDouble(),
          max: (i['max'] as num?)?.toDouble() ?? 100,
          logo: i['logo'] as String?,
          tone: _toneOrNull(i['tone']),
        ),
      );
      if (rings.length == maxRings) break;
    }
    return rings.isEmpty ? null : RingsWidget(rings: rings, unit: unit);
  }
}

/// One figure of a `stat` widget: a small label over a value, as text.
class ModStat {
  const ModStat({required this.label, required this.value, this.tone});

  final String label;
  final String value;
  final ModTone? tone;
}

/// `stat`: up to three figures side by side.
final class StatWidget extends ModWidget {
  const StatWidget({required this.items});

  final List<ModStat> items;

  static const maxItems = 3;

  static StatWidget? _read(List<Object?> items) {
    final out = <ModStat>[];
    for (final i in items) {
      if (i is! Map || i['label'] is! String) continue;
      final v = i['value'];
      if (v is! String && v is! num) continue;
      out.add(
        ModStat(
          label: i['label'] as String,
          value: v is num ? _number(v) : v as String,
          tone: _toneOrNull(i['tone']),
        ),
      );
      if (out.length == maxItems) break;
    }
    return out.isEmpty ? null : StatWidget(items: out);
  }
}

/// `42.0` reads `42`; other numbers as Dart prints them.
String _number(num n) =>
    n is double && n == n.roundToDouble() && n.isFinite ? '${n.toInt()}' : '$n';

/// One line of a `list` widget.
class ModLine {
  const ModLine({required this.text, this.tone});

  final String text;
  final ModTone? tone;
}

/// `list`: up to five lines of text.
final class ListWidget extends ModWidget {
  const ListWidget({required this.items});

  final List<ModLine> items;

  static const maxItems = 5;

  static ListWidget? _read(List<Object?> items) {
    final out = <ModLine>[];
    for (final i in items) {
      if (i is String) {
        out.add(ModLine(text: i));
      } else if (i is Map && i['text'] is String) {
        out.add(
          ModLine(text: i['text'] as String, tone: _toneOrNull(i['tone'])),
        );
      } else {
        continue;
      }
      if (out.length == maxItems) break;
    }
    return out.isEmpty ? null : ListWidget(items: out);
  }
}

/// `meters`: up to four bars, each a value out of a max, with its label.
final class MetersWidget extends ModWidget {
  const MetersWidget({required this.items, this.unit = ''});

  /// A meter reads like a ring: value, max (default 100), tone.
  final List<ModRing> items;

  /// Said after each percentage: `used`, `left`. None when empty.
  final String unit;

  static const maxItems = 4;

  static MetersWidget? _read(List<Object?> items, String unit) {
    final out = <ModRing>[];
    for (final i in items) {
      if (i is! Map || i['label'] is! String || i['value'] is! num) continue;
      out.add(
        ModRing(
          label: i['label'] as String,
          value: (i['value'] as num).toDouble(),
          max: (i['max'] as num?)?.toDouble() ?? 100,
          tone: _toneOrNull(i['tone']),
        ),
      );
      if (out.length == maxItems) break;
    }
    return out.isEmpty ? null : MetersWidget(items: out, unit: unit);
  }
}
```

`ModRing`, `ModTone` and `toneOf` above it stay as they are.

- [ ] 3. Keep the controller compiling. In `app/lib/ui/widgets/widget_controller.dart`, method `_pushMods`, find:

```dart
    for (final w in mods.widgets) {
      final key = 'mod:${w.machineId}/${w.mod.name}';
      list.add({'key': key, 'title': w.mod.title, 'machine': w.machineName});
      final paths = <String>[];
      final names = <String>{};
      for (final r in w.widget.rings) {
        final name =
            'r${_hash('${jsonEncode([r.label, r.logo, r.fraction, r.shownTone.name, w.widget.unit])}|${_themeKey()}')}';
        used.add(name);
        names.add(name);
        final p = _image(
          name,
          () => paintPill(r, unit: w.widget.unit),
          _pushMods,
        );
        if (p != null) paths.add(p);
      }
      if (paths.length < w.widget.rings.length) continue;
```

Replace it with:

```dart
    for (final w in mods.widgets) {
      final widget = w.widget;
      if (widget is! RingsWidget) continue;
      final key = 'mod:${w.machineId}/${w.mod.name}';
      list.add({'key': key, 'title': w.mod.title, 'machine': w.machineName});
      final paths = <String>[];
      final names = <String>{};
      for (final r in widget.rings) {
        final name =
            'r${_hash('${jsonEncode([r.label, r.logo, r.fraction, r.shownTone.name, widget.unit])}|${_themeKey()}')}';
        used.add(name);
        names.add(name);
        final p = _image(
          name,
          () => paintPill(r, unit: widget.unit),
          _pushMods,
        );
        if (p != null) paths.add(p);
      }
      if (paths.length < widget.rings.length) continue;
```

(Only the first two lines are new and `w.widget.` became `widget.`; plan 12 replaces this loop.)

- [ ] 4. Keep the old rings test compiling. In `app/test/widget_feed_test.dart`, test `a_mod_widget_is_read_with_its_unit_and_at_most_six_rings`, find:

```dart
    final rings = o.widget!.rings;
    expect(rings, hasLength(ModWidget.maxRings));
    expect(rings.take(3).map((r) => r.label), ['Claude', 'Codex', 'Gemini']);
    expect(o.widget!.unit, 'used');
```

Replace with:

```dart
    final widget = o.widget! as RingsWidget;
    final rings = widget.rings;
    expect(rings, hasLength(RingsWidget.maxRings));
    expect(rings.take(3).map((r) => r.label), ['Claude', 'Codex', 'Gemini']);
    expect(widget.unit, 'used');
```

The rest of that test (tones, `'spark'` is null) stays: rings behave as before.

- [ ] 5. Run the tests; all must pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart test/widget_feed_test.dart test/widget_painter_test.dart)
```

Expected: `All tests passed!`. If a decode test fails, compare `mods.dart` with the block of step 2; never change the tests.

- [ ] 6. Format and analyze:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format lib/data/wire/mods.dart lib/ui/widgets/widget_controller.dart test/wire_fixtures_test.dart test/widget_feed_test.dart && flutter analyze)
```

`dart format` must report `0 changed` (all four files are format-clean with these blocks). `flutter analyze` must say `No issues found!`. Fix any issue in the code you changed. Never add `// ignore:` or `// ignore_for_file:`.

## Tests and the rule each covers

| Test (`app/test/wire_fixtures_test.dart`, group `mod widgets`) | Rules |
|---|---|
| `rings_are_read_as_before` | 1, 5 (max 100, unit, logo) |
| `stat_takes_text_or_numbers_and_at_most_three` (`693.0` → `693`, `1.5` → `1.5`, a missing value or label skipped, the 4th cut) | 2, 3, 6 |
| `list_takes_strings_or_text_objects_and_at_most_five` (a number and a map without `text` skipped, the 6th cut) | 2, 4, 6 |
| `meters_take_numbers_a_unit_and_at_most_four` (3 of 24 is 0.125; 95 is `bad`; a string value skipped; the 5th cut) | 2, 5, 6 |
| `a_wrong_shape_or_an_unknown_kind_is_skipped` (null, a string, no items, items not a list, empty items, only bad items, unknown type) | 1, 2 |
| `a_mod_widget_is_read_with_its_unit_and_at_most_six_rings` (existing, in widget_feed_test.dart) | rings unchanged |

Run against a copy of the app with exactly these blocks: all three files pass, `dart format` 0 changed, `flutter analyze` clean.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart test/widget_feed_test.dart test/widget_painter_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/mods.dart lib/ui/widgets/widget_controller.dart test/wire_fixtures_test.dart test/widget_feed_test.dart)
(cd app && flutter analyze)
grep -q 'sealed class ModWidget' app/lib/data/wire/mods.dart
grep -q 'final class RingsWidget extends ModWidget' app/lib/data/wire/mods.dart
grep -q 'final class StatWidget extends ModWidget' app/lib/data/wire/mods.dart
grep -q 'final class ListWidget extends ModWidget' app/lib/data/wire/mods.dart
grep -q 'final class MetersWidget extends ModWidget' app/lib/data/wire/mods.dart
echo 'plan 11 ok'
```
