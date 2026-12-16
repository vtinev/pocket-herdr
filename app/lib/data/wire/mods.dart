/// A mod on a machine, as pocketd lists it.
class ModInfo {
  const ModInfo({
    required this.name,
    required this.title,
    required this.version,
    required this.places,
    this.icon,
    this.error,
    this.digest,
    this.options = const [],
  });

  factory ModInfo.fromJson(Map<String, Object?> j) => ModInfo(
    name: j['name']! as String,
    title: j['title'] as String? ?? j['name']! as String,
    version: j['version'] as String? ?? '',
    places: [for (final p in j['places'] as List? ?? const []) p as String],
    icon: j['icon'] as String?,
    error: j['error'] as String?,
    digest: j['digest'] as String?,
    options: [
      for (final o in j['options'] as List? ?? const []) ?ModOption.fromJson(o),
    ],
  );

  final String name;
  final String title;
  final String version;
  final List<String> places;
  final String? icon;

  /// Why it cannot run (a broken mod.json); shown, never hidden.
  final String? error;

  /// The digest of its files when it was installed from git; null otherwise. Its switch
  /// is kept per name and digest, so a replaced mod starts switched off.
  final String? digest;

  bool get onHome => places.contains('home_strip');

  /// It offers a home-screen widget.
  bool get hasWidget => places.contains('widget');

  /// It offers a button in the bottom bar that opens its page.
  bool get hasTab => places.contains('tab');

  /// Settings the person sets on the phone; the program gets them in its environment.
  final List<ModOption> options;
}

enum ModOptionType { toggle, choice, text }

/// One setting a mod declares in its mod.json.
class ModOption {
  const ModOption({
    required this.key,
    required this.label,
    required this.type,
    this.choices = const [],
    this.defaultValue = '',
  });

  /// Null for an option of the wrong shape: skipped, as an unknown block is.
  static ModOption? fromJson(Object? v) {
    if (v is! Map) return null;
    final key = v['key'], label = v['label'];
    final type = switch (v['type']) {
      'switch' => ModOptionType.toggle,
      'choice' => ModOptionType.choice,
      'text' => ModOptionType.text,
      _ => null,
    };
    if (key is! String || label is! String || type == null) return null;
    final choices = [
      for (final c in v['choices'] as List? ?? const [])
        if (c is String) c,
    ];
    if (type == ModOptionType.choice && choices.isEmpty) return null;
    return ModOption(
      key: key,
      label: label,
      type: type,
      choices: choices,
      defaultValue: v['default'] is String ? v['default'] as String : '',
    );
  }

  final String key;
  final String label;
  final ModOptionType type;
  final List<String> choices;

  /// What it is until the person changes it: `true`/`false` for a switch.
  final String defaultValue;
}

enum ModTone { muted, ok, warn, bad }

ModTone toneOf(Object? s) => switch (s) {
  'ok' => ModTone.ok,
  'warn' => ModTone.warn,
  'bad' => ModTone.bad,
  _ => ModTone.muted,
};

/// A mod's one line for the home screen.
class ModStrip {
  const ModStrip({required this.text, required this.tone});

  final String text;
  final ModTone tone;
}

/// What a mod printed: blocks for its page and, maybe, a strip.
class ModOutput {
  const ModOutput({required this.blocks, this.strip, this.widget});

  /// `{strip, blocks}` or a bare list of blocks. Anything else has no blocks.
  factory ModOutput.fromJson(Object? v) {
    final map = v is Map ? v.cast<String, Object?>() : null;
    final list = v is List ? v : map?['blocks'];
    final strip = map?['strip'];
    final blocks = [
      if (list is List)
        for (final b in list)
          if (b is Map) b.cast<String, Object?>(),
    ];
    return ModOutput(
      blocks: blocks,
      widget:
          ModWidget.fromJson(map?['widget']) ?? ModWidget.fromBlocks(blocks),
      strip: strip is Map && strip['text'] is String
          ? ModStrip(
              text: strip['text']! as String,
              tone: toneOf(strip['tone']),
            )
          : null,
    );
  }

  final List<Map<String, Object?>> blocks;
  final ModStrip? strip;
  final ModWidget? widget;
}

/// One ring of a `rings` widget: a value out of a max, under a logo.
class ModRing {
  const ModRing({
    required this.label,
    required this.value,
    required this.max,
    this.logo,
    this.tone,
  });

  final String label;
  final double value;
  final double max;

  /// One of the app's logo or icon names; the label's initial otherwise.
  final String? logo;

  /// As given; else from the fill, as meters: warn from 75 %, bad from 90 %.
  final ModTone? tone;

  double get fraction => max <= 0 ? 0 : (value / max).clamp(0.0, 1.0);

  ModTone get shownTone =>
      tone ??
      (fraction >= 0.9
          ? ModTone.bad
          : fraction >= 0.75
          ? ModTone.warn
          : ModTone.ok);
}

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

  /// For a mod that prints no `widget`: one drawn from its page. The kind of the
  /// first meter, stat or list block (cards and rows looked into) decides, and the
  /// blocks of that kind fill it, in page order; null without any.
  static ModWidget? fromBlocks(List<Map<String, Object?>> blocks) {
    final flat = <Map<String, Object?>>[];
    void walk(Object? list) {
      if (list is! List) return;
      for (final b in list) {
        if (b is! Map) continue;
        final m = b.cast<String, Object?>();
        if (m['type'] == 'card' || m['type'] == 'row') {
          walk(m['children']);
        } else {
          flat.add(m);
        }
      }
    }

    walk(blocks);
    for (final b in flat) {
      final of = [
        for (final x in flat)
          if (x['type'] == b['type']) x,
      ];
      final w = switch (b['type']) {
        'meter' => MetersWidget._read(
          of,
          of.first['suffix'] is String ? of.first['suffix']! as String : '',
        ),
        'stat' => StatWidget._read(of),
        'list' => ListWidget._read([
          for (final x in of)
            if (x['items'] case final List l) ...l,
        ]),
        _ => null,
      };
      if (w != null) return w;
    }
    return null;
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
          max: (i['max'] is num ? (i['max'] as num).toDouble() : 100.0),
          logo: i['logo'] is String ? i['logo'] as String : null,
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
          max: (i['max'] is num ? (i['max'] as num).toDouble() : 100.0),
          tone: _toneOrNull(i['tone']),
        ),
      );
      if (out.length == maxItems) break;
    }
    return out.isEmpty ? null : MetersWidget(items: out, unit: unit);
  }
}

/// One mod of the gallery as the app ships it in `assets/gallery.json`.
class GalleryEntry {
  const GalleryEntry({
    required this.id,
    required this.title,
    required this.version,
    required this.about,
    required this.needs,
    required this.digest,
  });

  /// Its folder name on the machine.
  final String id;
  final String title;
  final String version;

  /// One line on what it shows.
  final String about;

  /// The programs the machine needs for it to run, such as `python3`.
  final List<String> needs;
  final String digest;

  /// `{"mods": [...]}`. An entry without a string `id` is skipped.
  static List<GalleryEntry> listFromJson(Object? v) {
    final mods = v is Map ? v['mods'] : null;
    return [
      if (mods is List)
        for (final m in mods)
          if (m is Map && m['id'] is String)
            GalleryEntry(
              id: m['id'] as String,
              title: m['title'] as String? ?? m['id'] as String,
              version: m['version'] as String? ?? '',
              about: m['about'] as String? ?? '',
              needs: [
                for (final r in m['needs'] as List? ?? const [])
                  if (r is String) r,
              ],
              digest: m['digest'] as String? ?? '',
            ),
    ];
  }
}

/// What a machine has of a gallery mod.
enum GalleryState {
  /// Not there.
  absent,

  /// Written by the gallery and unchanged since.
  managed,

  /// Written by the gallery, then changed on the machine: left alone.
  modified,

  /// A folder of that name the gallery did not write: left alone.
  unmanaged,
}

/// One entry of `gallery.status`.
class GalleryStatus {
  const GalleryStatus({
    required this.id,
    required this.version,
    required this.state,
    this.installed,
    this.digest,
  });

  factory GalleryStatus.fromJson(Map<String, Object?> j) => GalleryStatus(
    id: j['id']! as String,
    version: j['version'] as String? ?? '',
    installed: j['installed'] as String?,
    // An unknown state gets no actions.
    state: switch (j['state']) {
      'absent' => GalleryState.absent,
      'managed' => GalleryState.managed,
      'modified' => GalleryState.modified,
      _ => GalleryState.unmanaged,
    },
    digest: j['digest'] as String?,
  );

  final String id;

  /// The version the machine's pocketd offers.
  final String version;

  /// The version on the machine; null when absent.
  final String? installed;
  final GalleryState state;

  /// The digest of the copy on the machine, sent back as `expect`.
  final String? digest;
}

/// One file of a fetched mod.
class ModFile {
  const ModFile(this.path, this.size);

  final String path;
  final int size;
}

/// A fetch that replaces a mod installed from the same URL.
class ModReplaces {
  const ModReplaces({required this.commit, required this.changed});

  /// The commit installed now.
  final String commit;

  /// Files changed, added or removed.
  final List<String> changed;
}

/// What `mods.fetch` staged on the machine. Nothing of it is installed or run yet.
class ModFetch {
  const ModFetch({
    required this.stage,
    required this.name,
    required this.title,
    required this.version,
    required this.commit,
    required this.argv,
    required this.files,
    this.replaces,
  });

  factory ModFetch.fromJson(Map<String, Object?> j) {
    final r = j['replaces'];
    return ModFetch(
      stage: j['stage']! as String,
      name: j['name']! as String,
      title: j['title'] as String? ?? j['name']! as String,
      version: j['version'] as String? ?? '',
      commit: j['commit']! as String,
      argv: [for (final a in j['argv']! as List) a as String],
      files: [
        for (final f in j['files'] as List? ?? const [])
          ModFile(
            (f as Map)['path']! as String,
            (f['size'] as num?)?.toInt() ?? 0,
          ),
      ],
      replaces: r is Map
          ? ModReplaces(
              commit: r['commit'] as String? ?? '',
              changed: [
                for (final c in r['changed'] as List? ?? const [])
                  if (c is String) c,
              ],
            )
          : null,
    );
  }

  /// The stage on the machine, sent back to install it.
  final String stage;
  final String name;
  final String title;
  final String version;
  final String commit;

  /// The program it runs once switched on.
  final List<String> argv;
  final List<ModFile> files;
  final ModReplaces? replaces;

  /// [argv] as one line, as `pocketd mod add` prints it: an empty item or one with
  /// whitespace is quoted.
  String get argvLine => argv
      .map(
        (a) => a.isEmpty || a.contains(RegExp(r'\s'))
            ? '"${a.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"'
            : a,
      )
      .join(' ');
}

enum ModErrorKind { notFound, timeout, exit, badJson, offline, tooOld, other }

class ModException implements Exception {
  const ModException(this.kind, this.message);

  final ModErrorKind kind;
  final String message;

  /// What the person reads, in the mod's own space.
  String get describe => switch (kind) {
    ModErrorKind.timeout => 'It took too long ($message).',
    ModErrorKind.exit => 'It failed: $message',
    ModErrorKind.badJson => "It printed something that isn't a mod's output.",
    ModErrorKind.notFound => "It's gone from the machine.",
    ModErrorKind.offline ||
    ModErrorKind.tooOld ||
    ModErrorKind.other => message,
  };

  @override
  String toString() => describe;
}
