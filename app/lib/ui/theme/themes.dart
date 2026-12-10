import 'package:material_ui/material_ui.dart';

import 'palette.dart';

abstract final class Themes {
  /// The default, from the brand mark: warm graphite and an ivory accent, so the
  /// amber of something needing the person is the only colour on the screen.
  static const dark = Palette(
    id: 'dark',
    name: 'Dark',
    light: false,
    background: Color(0xFF131312),
    surface: Color(0xFF1C1B19),
    raised: Color(0xFF272522),
    sheet: Color(0xFF1A1917),
    text: Color(0xFFEDEBE6),
    textSoft: Color(0xFFC9C5BD),
    muted: Color(0xFF9A958C),
    line: Color(0x1FFFFFFF),
    codeBg: Color(0x1AFFFFFF),
    accent: Color(0xFFE6DFD1),
    onAccent: Color(0xFF1A1917),
    accentSoft: Color(0xFFD8CCB6),
    selected: Color(0xFF36332E),
    attention: Color(0xFFF2B544),
    ok: Color(0xFF6CC08B),
    danger: Color(0xFFEF6B6B),
    ansi: _ansiDark,
  );

  /// Warm paper and an ink accent: the dark theme's look in daylight.
  static const light = Palette(
    id: 'light',
    name: 'Light',
    light: true,
    background: Color(0xFFF6F3EE),
    surface: Color(0xFFFFFDF9),
    raised: Color(0xFFEEE9E1),
    sheet: Color(0xFFFFFDF9),
    text: Color(0xFF1C1A17),
    textSoft: Color(0xFF3F3A33),
    muted: Color(0xFF6E675D),
    line: Color(0x1F000000),
    codeBg: Color(0x0F000000),
    accent: Color(0xFF2B2824),
    onAccent: Color(0xFFFFFDF9),
    accentSoft: Color(0xFF4A443C),
    selected: Color(0xFFE8E1D5),
    // Darker than the dark theme's amber so it reads on paper.
    attention: Color(0xFFB07400),
    ok: Color(0xFF2E8B57),
    danger: Color(0xFFC93C3C),
    ansi: _ansiLight,
  );

  /// A neutral terminal: near-black surfaces, warm-grey text, mono and nearly
  /// square. Amber is only the accent, and the hotter orange attention stays the
  /// loudest colour. Amber text and amber lines everywhere made the screen read
  /// as one colour and hid what matters; the contrast floor is pinned in
  /// `theme_test.dart`.
  static const terminal = Palette(
    id: 'terminal',
    name: 'Terminal',
    light: false,
    background: Color(0xFF0C0C0B),
    surface: Color(0xFF141413),
    raised: Color(0xFF1C1C1A),
    sheet: Color(0xFF111110),
    text: Color(0xFFE4E0D8),
    textSoft: Color(0xFFBDB8AE),
    muted: Color(0xFF7F7A70),
    line: Color(0x1FFFFFFF),
    codeBg: Color(0x0FFFFFFF),
    accent: Color(0xFFFFB547),
    onAccent: Color(0xFF0C0C0B),
    accentSoft: Color(0xFFFFD08A),
    selected: Color(0xFF2A261C),
    attention: Color(0xFFFF6A3D),
    ok: Color(0xFF9CCF6A),
    danger: Color(0xFFFF5252),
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
