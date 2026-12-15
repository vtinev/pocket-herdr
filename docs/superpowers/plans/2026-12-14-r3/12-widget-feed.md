# 12: Write stat, list and meters widgets for Android

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B2, second checkbox, the app half (Android's half is plan 13). Names from `00-contracts.md` (Widget kinds; Dart widget model).

**Scope:** `app/lib/ui/widgets/widget_feed.dart`, `app/lib/ui/widgets/widget_controller.dart`, `app/lib/ui/widgets/widget_painter.dart`, `app/test/widget_feed_test.dart`, `app/test/widget_painter_test.dart`. Do not touch anything else. Do not commit.

## Prerequisites

Plan 11 (the sealed `ModWidget`). Proof (prints `ok`):

```sh
grep -q 'final class MetersWidget extends ModWidget' app/lib/data/wire/mods.dart && echo ok
```

## What the app writes for Android

Every mod widget write (`HomeWidgets.write('mod:<machine>/<name>', data)`) now has a `kind`. The keys `link`, `title`, `asOf`, `writtenAt` and the theme colours (`bg`, `card`, `text`, `muted`, `attention`) are as today.

| kind | extra keys |
|---|---|
| `rings` | `rings`: picture paths, as today |
| `stat` | `items`: `[{"label", "value", "color"}]` |
| `list` | `items`: `[{"text", "color"}]` |
| `meters` | `items`: `[{"label", "value", "color", "bar"}]`; `value` is the percentage as text, then the unit (`"13%"`, `"42% used"`); `bar` is the path of the bar picture |

`color` is an ARGB int: `Tk.attention` for tone `bad`, `Tk.muted` for `muted`, `Tk.text` otherwise. A meter's colour is `Tk.attention` when its `shownTone` is `bad` (90 % and over, or given), else `Tk.text`. These are the rings' colours: white, the attention colour only near the limit.

## Rules

1. Text is sent as text (Android shows it in native text views, so it follows the font size and TalkBack reads it). Only the meters' bars are pictures.
2. `stat` and `list` are written at once, with no picture.
3. `rings` behave exactly as today (pictures first, written once every ring is drawn), plus `'kind': 'rings'`.
4. `meters`: one bar picture per item, painted by `paintMeterBar` in widget_painter.dart (so it follows the theme), named `b<hash of fraction and shown tone, and the theme>`. The widget is written only once every bar is drawn (as rings). Bar names go into `used` and `_modShown[key]`, so `_prune` keeps them while shown.
5. `mod_list` lists every mod with a widget, whatever its kind.
6. `modWidgetData` keeps its old call shape for rings (`rings:` only); `kind` defaults to `'rings'`. For rings the map has `rings` and no `items`; for the others `items` and no `rings`.

## Steps

- [x] 1. Add the tests to `app/test/widget_feed_test.dart`.

  a. After the line `import 'package:pocket_herdr/ui/mods/mods_controller.dart';` add:

```dart
import 'package:pocket_herdr/ui/theme/tokens.dart';
```

  b. Find the line `  test('modLink_round_trips', () {` and insert this group right BEFORE it (the block already ends with one blank line):

```dart
  group('mod widget kinds', () {
    test('a_stat_widget_sends_its_figures_as_text_with_their_colour', () {
      final w =
          ModWidget.fromJson({
                'type': 'stat',
                'items': [
                  {'label': 'Root', 'value': '26%', 'tone': 'bad'},
                  {'label': 'Free', 'value': 693},
                  {'label': 'Note', 'value': 'x', 'tone': 'muted'},
                ],
              })!
              as StatWidget;
      expect(statItems(w), [
        {'label': 'Root', 'value': '26%', 'color': Tk.attention.toARGB32()},
        {'label': 'Free', 'value': '693', 'color': Tk.text.toARGB32()},
        {'label': 'Note', 'value': 'x', 'color': Tk.muted.toARGB32()},
      ]);
      final d = modWidgetData(
        kind: 'stat',
        items: statItems(w),
        link: 'pocketherdr://mod/m1/disk',
        title: 'Disk',
        at: _now,
      );
      expect(d['kind'], 'stat');
      expect(d['items'], hasLength(3));
      expect(d.containsKey('rings'), isFalse);
      expect(d['asOf'], 'as of 14:02');
      expect(d['bg'], isA<int>());
    });

    test('a_list_widget_sends_its_lines', () {
      final w =
          ModWidget.fromJson({
                'type': 'list',
                'items': [
                  'plain',
                  {'text': 'dirty: 2 uncommitted', 'tone': 'warn'},
                ],
              })!
              as ListWidget;
      expect(listItems(w), [
        {'text': 'plain', 'color': Tk.text.toARGB32()},
        {'text': 'dirty: 2 uncommitted', 'color': Tk.text.toARGB32()},
      ]);
    });

    test('a_meters_widget_sends_percent_and_unit_as_text_beside_its_bars', () {
      final w =
          ModWidget.fromJson({
                'type': 'meters',
                'unit': 'used',
                'items': [
                  {'label': 'Load', 'value': 3, 'max': 24},
                  {'label': 'Memory', 'value': 95},
                ],
              })!
              as MetersWidget;
      expect(meterItems(w, ['/b/1.png', '/b/2.png']), [
        {
          'label': 'Load',
          'value': '13% used',
          'color': Tk.text.toARGB32(),
          'bar': '/b/1.png',
        },
        {
          'label': 'Memory',
          'value': '95% used',
          'color': Tk.attention.toARGB32(),
          'bar': '/b/2.png',
        },
      ]);
    });

    test('rings_keep_their_pictures_and_say_their_kind', () {
      final d = modWidgetData(
        rings: ['/r/1.png'],
        link: 'pocketherdr://mod/m1/quota',
        title: 'Plan Quotas',
        at: _now,
      );
      expect(d['kind'], 'rings');
      expect(d['rings'], ['/r/1.png']);
      expect(d.containsKey('items'), isFalse);
    });
  });

```

  c. In `group('HomeWidgetsController', ...)`, after the last test `a_mod_widget_is_drawn_ring_by_ring_and_offered_once_read` (whose last lines are `      );\n    });`), insert these two tests, before the `  });` that closes the group:

```dart
    test(
      'stat_and_list_widgets_are_written_at_once_without_pictures',
      () async {
        backend.mods['m1'] = [
          modInfo('disk', places: ['page', 'widget']),
          modInfo('git', places: ['page', 'widget']),
        ];
        backend.outputs['disk'] = {
          'blocks': <Object?>[],
          'widget': {
            'type': 'stat',
            'items': [
              {'label': 'Root', 'value': '26%'},
            ],
          },
        };
        backend.outputs['git'] = {
          'blocks': <Object?>[],
          'widget': {
            'type': 'list',
            'items': ['dirty: 2 uncommitted'],
          },
        };
        start(_Stream());
        await mods.load();
        await mods.setEnabled('m1', 'disk', true);
        await mods.setEnabled('m1', 'git', true);
        await mods.refreshStrips();
        await pumpEventQueue();
        final disk = out.writes.lastWhere((w) => w.$1 == 'mod:m1/disk').$2;
        expect(disk['kind'], 'stat');
        expect((disk['items']! as List).single, containsPair('value', '26%'));
        expect(disk['link'], 'pocketherdr://mod/m1/disk');
        final git = out.writes.lastWhere((w) => w.$1 == 'mod:m1/git').$2;
        expect(git['kind'], 'list');
        expect(
          (git['items']! as List).single,
          containsPair('text', 'dirty: 2 uncommitted'),
        );
        expect(out.saved, isEmpty, reason: 'text needs no picture');
        final list = out.writes.lastWhere((w) => w.$1 == 'mod_list').$2;
        expect(list['mods'], hasLength(2));
      },
    );

    test('a_meters_widget_is_written_once_its_bars_are_drawn', () async {
      backend.mods['m1'] = [
        modInfo('load', places: ['page', 'widget']),
      ];
      backend.outputs['load'] = {
        'blocks': <Object?>[],
        'widget': {
          'type': 'meters',
          'items': [
            {'label': 'Load', 'value': 3, 'max': 24},
            {'label': 'Memory', 'value': 40},
          ],
        },
      };
      final bars = <ModRing>[];
      final gate = Completer<void>();
      HomeWidgetsController(
        out: out,
        source: _Stream(),
        links: links.stream,
        live: () => live,
        mods: mods,
        theme: theme,
        clock: () => now,
        paintIcon: (p, k) async => Uint8List(1),
        paintBar: (m) async {
          bars.add(m);
          await gate.future;
          return Uint8List(1);
        },
      ).start();
      await mods.load();
      await mods.setEnabled('m1', 'load', true);
      await mods.refreshStrips();
      await pumpEventQueue();
      expect(bars.map((b) => b.label), ['Load', 'Memory']);
      expect(
        out.writes.where((w) => w.$1 == 'mod:m1/load'),
        isEmpty,
        reason: 'not before every bar is drawn',
      );
      gate.complete();
      await pumpEventQueue();
      final w = out.writes.lastWhere((w) => w.$1 == 'mod:m1/load').$2;
      expect(w['kind'], 'meters');
      final items = (w['items']! as List).cast<Map<String, Object?>>();
      expect(items.map((i) => i['value']), ['13%', '40%']);
      expect(
        items.map((i) => i['bar']),
        everyElement(startsWith('/files/widgets/b')),
      );
    });
```

  d. In `app/test/widget_painter_test.dart`, find:

```dart
      final icon = (rowIconSize * widgetScale).round();
```

and insert right BEFORE it:

```dart
      final bar = (
        (meterBarWidth * widgetScale).round(),
        (meterBarHeight * widgetScale).round(),
      );
      for (final m in const [
        ModRing(label: 'Empty', value: 0, max: 100),
        ModRing(label: 'Full', value: 300, max: 100),
        ModRing(label: 'Bad', value: 10, max: 100, tone: ModTone.bad),
      ]) {
        expect(await _size(await paintMeterBar(m)), bar);
      }
```

Run them; they must FAIL to compile (`statItems`, `paintMeterBar`, `paintBar` do not exist yet):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/widget_feed_test.dart test/widget_painter_test.dart) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [x] 2. `app/lib/ui/widgets/widget_feed.dart`.

  a. After `import '../../data/wire/agent.dart';` add `import '../../data/wire/mods.dart';`.

  b. Find:

```dart
/// The mod widget: one picture per ring (Android shows as many as its width holds,
/// on a pill of the theme's colour), the time they were read, and the mod it opens.
Map<String, Object?> modWidgetData({
  required List<String> rings,
  required String link,
  required String title,
  required DateTime at,
}) => {
  'rings': rings,
  'link': link,
```

Replace with:

```dart
/// A mod widget for Android, by [kind]: `rings` sends one picture per ring (Android
/// shows as many as its width holds, on a pill of the theme's colour); `stat`, `list`
/// and `meters` send [items] as text (see [statItems], [listItems], [meterItems]). With
/// them the time they were read and the mod it opens.
Map<String, Object?> modWidgetData({
  String kind = 'rings',
  List<String> rings = const [],
  List<Map<String, Object?>> items = const [],
  required String link,
  required String title,
  required DateTime at,
}) => {
  'kind': kind,
  if (kind == 'rings') 'rings': rings else 'items': items,
  'link': link,
```

  c. Find the line `/// `pocketherdr://mod/<machine>/<name>`, from a widget tap.` (the doc comment of `parseModLink`) and insert right BEFORE it:

```dart
/// A mod widget's text colour: as on the rings, white unless `bad`; `muted` stays muted.
int widgetToneColor(ModTone? tone) => switch (tone) {
  ModTone.bad => Tk.attention,
  ModTone.muted => Tk.muted,
  _ => Tk.text,
}.toARGB32();

/// A `stat` widget's figures: text, so Android scales them with the font size.
List<Map<String, Object?>> statItems(StatWidget w) => [
  for (final i in w.items)
    {'label': i.label, 'value': i.value, 'color': widgetToneColor(i.tone)},
];

/// A `list` widget's lines.
List<Map<String, Object?>> listItems(ListWidget w) => [
  for (final i in w.items) {'text': i.text, 'color': widgetToneColor(i.tone)},
];

/// A `meters` widget's rows: the label, the percentage (and unit) as text, and [bars],
/// the bar pictures in the same order.
List<Map<String, Object?>> meterItems(MetersWidget w, List<String> bars) => [
  for (final (n, m) in w.items.indexed)
    {
      'label': m.label,
      'value': [
        '${(m.fraction * 100).round()}%',
        if (w.unit.isNotEmpty) w.unit,
      ].join(' '),
      'color': widgetToneColor(m.shownTone == ModTone.bad ? ModTone.bad : null),
      'bar': bars[n],
    },
];
```

- [x] 3. `app/lib/ui/widgets/widget_painter.dart`: append at the END of the file (after `paintRing`):

```dart
/// Size of one meter bar picture in dp; Android stretches it across the widget.
const meterBarWidth = 240.0;
const meterBarHeight = 6.0;

/// One bar of a `meters` widget: a track and the fill, white like the rings (the
/// attention colour when [m] is `bad`).
Future<Uint8List> paintMeterBar(ModRing m) =>
    _png(meterBarWidth, meterBarHeight, (c) {
      const radius = Radius.circular(meterBarHeight / 2);
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, meterBarWidth, meterBarHeight),
          radius,
        ),
        Paint()..color = Tk.muted.withValues(alpha: 0.22),
      );
      if (m.fraction > 0) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, meterBarWidth * m.fraction, meterBarHeight),
            radius,
          ),
          Paint()..color = m.shownTone == ModTone.bad ? Tk.attention : Tk.text,
        );
      }
    });
```

- [x] 4. `app/lib/ui/widgets/widget_controller.dart`.

  a. In the constructor, find `    this.paintPill = paintRing,` and add after it:

```dart
    this.paintBar = paintMeterBar,
```

  b. Find the field `  final Future<Uint8List> Function(ModRing, {String unit}) paintPill;` and add after it:

```dart
  final Future<Uint8List> Function(ModRing) paintBar;
```

  c. In `_pushMods`, replace the whole loop: from the line `    for (final w in mods.widgets) {` down to (not including) the line `    _modImages = used;`. Today that loop starts with `final widget = w.widget;` and `if (widget is! RingsWidget) continue;` (from plan 11). Put this in its place:

```dart
    for (final w in mods.widgets) {
      final key = 'mod:${w.machineId}/${w.mod.name}';
      list.add({'key': key, 'title': w.mod.title, 'machine': w.machineName});
      final link = modLink(w.machineId, w.mod.name);
      final widget = w.widget;
      switch (widget) {
        case StatWidget():
          _modShown[key] = {};
          _write(
            key,
            modWidgetData(
              kind: 'stat',
              items: statItems(widget),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
        case ListWidget():
          _modShown[key] = {};
          _write(
            key,
            modWidgetData(
              kind: 'list',
              items: listItems(widget),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
        case RingsWidget():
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
          _modShown[key] = names;
          _write(
            key,
            modWidgetData(rings: paths, link: link, title: w.mod.title, at: at),
          );
        case MetersWidget():
          final paths = <String>[];
          final names = <String>{};
          for (final m in widget.items) {
            final name =
                'b${_hash('${jsonEncode([m.fraction, m.shownTone.name])}|${_themeKey()}')}';
            used.add(name);
            names.add(name);
            final p = _image(name, () => paintBar(m), _pushMods);
            if (p != null) paths.add(p);
          }
          // Written once every bar is drawn, as for rings.
          if (paths.length < widget.items.length) continue;
          _modShown[key] = names;
          _write(
            key,
            modWidgetData(
              kind: 'meters',
              items: meterItems(widget, paths),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
      }
    }
```

Note: `continue` inside a `case` continues the `for` loop (Dart has no fall-through), exactly as the old `if (...) continue;` did.

- [x] 5. Run the tests; all must pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/widget_feed_test.dart test/widget_painter_test.dart test/wire_fixtures_test.dart)
```

Expected: `All tests passed!`. Never change a test to make it pass; compare your code with the blocks above.

- [x] 6. Format and analyze:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format lib/ui/widgets/ test/widget_feed_test.dart test/widget_painter_test.dart && flutter analyze)
```

`dart format` should say `0 changed`; if it changes a file, that is fine, keep its result. `flutter analyze` must say `No issues found!`. An unused-import warning means a step was skipped. Never add `// ignore:` or `// ignore_for_file:`.

## Tests and the rule each covers

| Test | Rules |
|---|---|
| `a_stat_widget_sends_its_figures_as_text_with_their_colour` (bad → attention, none → text, muted → muted; `693` as text; `kind`, no `rings` key) | 1, 6 |
| `a_list_widget_sends_its_lines` (`warn` stays white, like rings) | 1 |
| `a_meters_widget_sends_percent_and_unit_as_text_beside_its_bars` (3 of 24 → `13% used`; 95 → attention; bars in order) | 1, 4 |
| `rings_keep_their_pictures_and_say_their_kind` | 3, 6 |
| `stat_and_list_widgets_are_written_at_once_without_pictures` (no `saveImage`; `mod_list` has both) | 2, 5 |
| `a_meters_widget_is_written_once_its_bars_are_drawn` (gate: nothing written while bars are drawing; then `13%`, `40%` and `/files/widgets/b…` paths) | 4 |
| the three existing controller tests, unchanged | 3 |
| `the_pictures_come_out_at_their_size_for_every_kind_of_logo` (widget_painter_test.dart: a bar is 720 × 18 px) | 4 |

Run against a copy of the app with exactly these blocks: all pass, `flutter analyze` clean.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/widget_feed_test.dart test/widget_painter_test.dart test/wire_fixtures_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/widgets/ test/widget_feed_test.dart test/widget_painter_test.dart)
(cd app && flutter analyze)
grep -q "'kind': kind," app/lib/ui/widgets/widget_feed.dart
grep -q 'List<Map<String, Object?>> meterItems(MetersWidget w, List<String> bars)' app/lib/ui/widgets/widget_feed.dart
grep -q 'Future<Uint8List> paintMeterBar(ModRing m)' app/lib/ui/widgets/widget_painter.dart
grep -q 'case MetersWidget():' app/lib/ui/widgets/widget_controller.dart
! grep -q 'widget is! RingsWidget' app/lib/ui/widgets/widget_controller.dart
echo 'plan 12 ok'
```
