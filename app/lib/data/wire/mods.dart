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
  const ModOutput({required this.blocks, this.strip});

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
