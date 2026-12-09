import 'package:material_ui/material_ui.dart';

import 'palette.dart';

abstract final class Themes {
  static const dark = Palette(
    id: 'dark',
    name: 'Dark',
    light: false,
    background: Color(0xFF121417),
    surface: Color(0xFF1B1E23),
    raised: Color(0xFF242830),
    sheet: Color(0xFF1A1D22),
    text: Color(0xFFECEEF1),
    textSoft: Color(0xFFC6CAD1),
    muted: Color(0xFF9097A3),
    line: Color(0x1FFFFFFF),
    codeBg: Color(0x1AFFFFFF),
    accent: Color(0xFF6FA8FF),
    onAccent: Color(0xFF0B1220),
    accentSoft: Color(0xFFA8C9FF),
    selected: Color(0xFF1D3350),
    attention: Color(0xFFF2B544),
    ok: Color(0xFF6CC08B),
    danger: Color(0xFFEF6B6B),
    ansi: _ansiDark,
  );

  static const light = Palette(
    id: 'light',
    name: 'Light',
    light: true,
    background: Color(0xFFF5F6F8),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFECEEF2),
    sheet: Color(0xFFFFFFFF),
    text: Color(0xFF15181D),
    textSoft: Color(0xFF3A404A),
    muted: Color(0xFF656D7B),
    line: Color(0x1F000000),
    codeBg: Color(0x0F000000),
    accent: Color(0xFF2F6FD6),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFF1F4F9E),
    selected: Color(0xFFDCE8FB),
    // Darker than the dark theme's amber so it reads on white.
    attention: Color(0xFFB07400),
    ok: Color(0xFF2E8B57),
    danger: Color(0xFFC93C3C),
    ansi: _ansiLight,
  );

  /// Amber phosphor on near-black, mono, nearly square. Attention is a hotter orange
  /// than the amber text, so what needs the person still stands out.
  static const terminal = Palette(
    id: 'terminal',
    name: 'Terminal',
    light: false,
    background: Color(0xFF0B0904),
    surface: Color(0xFF13100A),
    raised: Color(0xFF1C170E),
    sheet: Color(0xFF100D07),
    text: Color(0xFFFFC266),
    textSoft: Color(0xFFE3A64E),
    muted: Color(0xFF94733F),
    line: Color(0x33FFB000),
    codeBg: Color(0x1AFFB000),
    accent: Color(0xFFFFD58C),
    onAccent: Color(0xFF0B0904),
    accentSoft: Color(0xFFFFE2B0),
    selected: Color(0xFF3A2C12),
    attention: Color(0xFFFF7440),
    ok: Color(0xFFA6D86E),
    danger: Color(0xFFFF4D4D),
    ansi: _ansiDark,
    mono: true,
    radius: 0.25,
    terminal: true,
  );

  static const all = [dark, light, terminal];

  static Palette byId(String? id) =>
      all.firstWhere((t) => t.id == id, orElse: () => dark);
}

const _ansiDark = [
  Color(0xFF1B1E23),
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
  Color(0xFFECEEF1),
];

const _ansiLight = [
  Color(0xFF15181D),
  Color(0xFFC93C3C),
  Color(0xFF2E8B57),
  Color(0xFFB07400),
  Color(0xFF2F6FD6),
  Color(0xFF8E44AD),
  Color(0xFF168B8B),
  Color(0xFF3A404A),
  Color(0xFF656D7B),
  Color(0xFFE05555),
  Color(0xFF3FA86C),
  Color(0xFFCC8A00),
  Color(0xFF4A86E8),
  Color(0xFFA35BC2),
  Color(0xFF1FA3A3),
  Color(0xFF8A919C),
];
