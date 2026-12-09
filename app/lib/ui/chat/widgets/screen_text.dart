/// A terminal screen made readable on a phone: no blank edges, no trailing padding,
/// one blank line at most between text (a 120-row terminal is mostly empty rows),
/// and full-width rules cut to the text they frame, so a 200-column screen does not
/// shrink to nothing because of one line of `─`.
List<String> tidyScreen(String text) {
  final lines = <String>[];
  for (final l in text.split('\n').map((l) => l.trimRight())) {
    if (l.isEmpty && lines.isNotEmpty && lines.last.isEmpty) continue;
    lines.add(l);
  }
  while (lines.isNotEmpty && lines.first.isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  bool isRule(String l) => l.isNotEmpty && _rule.hasMatch(l);
  final widest = lines
      .where((l) => !isRule(l))
      .fold(0, (w, l) => l.length > w ? l.length : w);
  if (widest == 0) return lines;
  return [
    for (final l in lines)
      isRule(l) && l.length > widest ? l.substring(0, widest) : l,
  ];
}

/// Text blocks between rules; a rule is `null`, drawn as a divider so it never wraps.
List<String?> screenBlocks(List<String> lines) {
  final out = <String?>[];
  final block = <String>[];
  void flush() {
    if (block.isNotEmpty) out.add(block.join('\n'));
    block.clear();
  }

  for (final l in lines) {
    if (l.isNotEmpty && _rule.hasMatch(l) && l.contains(RegExp('[─━═╌┄]'))) {
      flush();
      out.add(null);
    } else {
      block.add(l);
    }
  }
  flush();
  return out;
}

final _rule = RegExp(r'^[─━═╌┄\-\s]+$');

/// Smallest legible mono size, and the size used when everything fits.
const screenFontMin = 9.0;
const screenFontMax = 12.0;

/// The mono size at which [columns] fit in [width]; past the minimum, lines wrap.
double fitFontSize({required double width, required int columns}) {
  if (columns <= 0) return screenFontMax;
  return (width / (columns * 0.6)).clamp(screenFontMin, screenFontMax);
}
