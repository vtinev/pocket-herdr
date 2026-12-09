import 'package:material_ui/material_ui.dart';

/// One theme: its colours, the terminal's 16 ANSI colours, and the few shape choices a
/// theme makes. Attention is kept for what needs the person in every theme.
@immutable
class Palette {
  const Palette({
    required this.id,
    required this.name,
    required this.light,
    required this.background,
    required this.surface,
    required this.raised,
    required this.sheet,
    required this.text,
    required this.textSoft,
    required this.muted,
    required this.line,
    required this.codeBg,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.selected,
    required this.attention,
    required this.ok,
    required this.danger,
    required this.ansi,
    this.mono = false,
    this.radius = 1,
    this.terminal = false,
  });

  final String id;
  final String name;
  final bool light;
  final Color background;
  final Color surface;
  final Color raised;
  final Color sheet;
  final Color text;
  final Color textSoft;
  final Color muted;
  final Color line;
  final Color codeBg;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;

  /// A chosen chip or segment: a choice, not something needing the person.
  final Color selected;
  final Color attention;
  final Color ok;
  final Color danger;
  final List<Color> ansi;

  /// Every font is the mono font.
  final bool mono;

  /// Corner radii are multiplied by this.
  final double radius;

  /// Terminal glyphs (`● ⎿ ›`) instead of plain ones.
  final bool terminal;
}
