/// A mod on a machine, as pocketd lists it.
class ModInfo {
  const ModInfo({
    required this.name,
    required this.title,
    required this.version,
    required this.places,
    this.icon,
    this.error,
  });

  factory ModInfo.fromJson(Map<String, Object?> j) => ModInfo(
    name: j['name']! as String,
    title: j['title'] as String? ?? j['name']! as String,
    version: j['version'] as String? ?? '',
    places: [for (final p in j['places'] as List? ?? const []) p as String],
    icon: j['icon'] as String?,
    error: j['error'] as String?,
  );

  final String name;
  final String title;
  final String version;
  final List<String> places;
  final String? icon;

  /// Why it cannot run (a broken mod.json); shown, never hidden.
  final String? error;

  bool get onHome => places.contains('home_strip');

  /// It offers a home-screen widget.
  bool get hasWidget => places.contains('widget');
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
    return ModOutput(
      blocks: [
        if (list is List)
          for (final b in list)
            if (b is Map) b.cast<String, Object?>(),
      ],
      widget: ModWidget.fromJson(map?['widget']),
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

/// What a mod's home-screen widget shows. Only `rings` so far; others are skipped.
class ModWidget {
  const ModWidget({required this.rings, this.unit = ''});

  /// Most important first: a narrow pill shows the first few, a wide one more.
  final List<ModRing> rings;

  /// What the percentages are, under each: `used`, `left`. None when empty.
  final String unit;

  static const maxRings = 6;

  static ModWidget? fromJson(Object? v) {
    if (v is! Map || v['type'] != 'rings' || v['items'] is! List) return null;
    final rings = <ModRing>[];
    for (final i in v['items'] as List) {
      if (i is! Map || i['label'] is! String || i['value'] is! num) continue;
      rings.add(
        ModRing(
          label: i['label'] as String,
          value: (i['value'] as num).toDouble(),
          max: (i['max'] as num?)?.toDouble() ?? 100,
          logo: i['logo'] as String?,
          tone: i['tone'] == null ? null : toneOf(i['tone']),
        ),
      );
      if (rings.length == maxRings) break;
    }
    return rings.isEmpty
        ? null
        : ModWidget(
            rings: rings,
            unit: v['unit'] is String ? v['unit'] as String : '',
          );
  }
}

enum ModErrorKind { notFound, timeout, exit, badJson, offline, other }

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
    ModErrorKind.offline || ModErrorKind.other => message,
  };

  @override
  String toString() => describe;
}
