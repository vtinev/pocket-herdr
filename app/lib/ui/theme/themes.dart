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
    muted: Color(0xFF8E897E),
    line: Color(0x1FFFFFFF),
    codeBg: Color(0x0FFFFFFF),
    accent: Color(0xFFFFB547),
    onAccent: Color(0xFF0C0C0B),
    accentSoft: Color(0xFFFFD08A),
    selected: Color(0xFF2A261C),
    attention: Color(0xFFFF6A3D),
    ok: Color(0xFF9CCF6A),
    danger: Color(0xFFFF5252),
    ansi: _ansiTerminal,
    mono: true,
    radius: 0.25,
    terminal: true,
  );

  /// Nord's arctic palette (nordtheme.com): Polar Night surfaces, Snow Storm
  /// text, Frost for the accent and Aurora yellow for what needs the person.
  static const nord = Palette(
    id: 'nord',
    name: 'Nord',
    light: false,
    background: Color(0xFF2E3440),
    surface: Color(0xFF3B4252),
    raised: Color(0xFF434C5E),
    sheet: Color(0xFF353B49),
    text: Color(0xFFECEFF4),
    textSoft: Color(0xFFD8DEE9),
    muted: Color(0xFFB4BCCB),
    line: Color(0x24ECEFF4),
    codeBg: Color(0x1AECEFF4),
    accent: Color(0xFF88C0D0),
    onAccent: Color(0xFF2E3440),
    accentSoft: Color(0xFF8FBCBB),
    selected: Color(0xFF4C566A),
    attention: Color(0xFFEBCB8B),
    ok: Color(0xFFA3BE8C),
    danger: Color(0xFFE0828A),
    ansi: _ansiNord,
  );

  /// Gruvbox dark (medium): warm retro browns and cream, its blue for the
  /// accent and its yellow for what needs the person.
  static const gruvbox = Palette(
    id: 'gruvbox',
    name: 'Gruvbox',
    light: false,
    background: Color(0xFF282828),
    surface: Color(0xFF32302F),
    raised: Color(0xFF3C3836),
    sheet: Color(0xFF2E2C2B),
    text: Color(0xFFEBDBB2),
    textSoft: Color(0xFFD5C4A1),
    muted: Color(0xFFB0A391),
    line: Color(0x24EBDBB2),
    codeBg: Color(0x1AEBDBB2),
    accent: Color(0xFF83A598),
    onAccent: Color(0xFF282828),
    accentSoft: Color(0xFF8EC07C),
    selected: Color(0xFF504945),
    attention: Color(0xFFFABD2F),
    ok: Color(0xFFB8BB26),
    danger: Color(0xFFFB4934),
    ansi: _ansiGruvbox,
  );

  /// Catppuccin Mocha (catppuccin.com): pastel on a muted indigo base, mauve
  /// for the accent and peach for what needs the person.
  static const catppuccin = Palette(
    id: 'catppuccin',
    name: 'Catppuccin',
    light: false,
    background: Color(0xFF181825),
    surface: Color(0xFF1E1E2E),
    raised: Color(0xFF313244),
    sheet: Color(0xFF1E1E2E),
    text: Color(0xFFCDD6F4),
    textSoft: Color(0xFFBAC2DE),
    muted: Color(0xFFA6ADC8),
    line: Color(0x24CDD6F4),
    codeBg: Color(0x1ACDD6F4),
    accent: Color(0xFFCBA6F7),
    onAccent: Color(0xFF1E1E2E),
    accentSoft: Color(0xFFB4BEFE),
    selected: Color(0xFF45475A),
    attention: Color(0xFFFAB387),
    ok: Color(0xFFA6E3A1),
    danger: Color(0xFFF38BA8),
    ansi: _ansiCatppuccin,
  );

  static const all = [dark, oled, light, terminal, nord, gruvbox, catppuccin];

  static Palette byId(String? id) =>
      all.firstWhere((t) => t.id == id, orElse: () => dark);
}

const _ansiDark = [
  Color(0xFF272522),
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

const _ansiLight = [
  Color(0xFF1C1A17),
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

/// Near-black and warm grey, like the theme; colours stay readable on black.
const _ansiTerminal = [
  Color(0xFF1C1C1A),
  Color(0xFFFF5F5F),
  Color(0xFF9CCF6A),
  Color(0xFFFFB547),
  Color(0xFF7AA6DA),
  Color(0xFFC397D8),
  Color(0xFF70C0B1),
  Color(0xFFBDB8AE),
  Color(0xFF5E5A53),
  Color(0xFFFF8787),
  Color(0xFFB5E08A),
  Color(0xFFFFD08A),
  Color(0xFFA2C4EC),
  Color(0xFFD9B8E8),
  Color(0xFF96D7CB),
  Color(0xFFE4E0D8),
];

/// Nord's own terminal colours.
const _ansiNord = [
  Color(0xFF3B4252),
  Color(0xFFBF616A),
  Color(0xFFA3BE8C),
  Color(0xFFEBCB8B),
  Color(0xFF81A1C1),
  Color(0xFFB48EAD),
  Color(0xFF88C0D0),
  Color(0xFFE5E9F0),
  Color(0xFF4C566A),
  Color(0xFFBF616A),
  Color(0xFFA3BE8C),
  Color(0xFFEBCB8B),
  Color(0xFF81A1C1),
  Color(0xFFB48EAD),
  Color(0xFF8FBCBB),
  Color(0xFFECEFF4),
];

/// Gruvbox dark's own terminal colours.
const _ansiGruvbox = [
  Color(0xFF282828),
  Color(0xFFCC241D),
  Color(0xFF98971A),
  Color(0xFFD79921),
  Color(0xFF458588),
  Color(0xFFB16286),
  Color(0xFF689D6A),
  Color(0xFFA89984),
  Color(0xFF928374),
  Color(0xFFFB4934),
  Color(0xFFB8BB26),
  Color(0xFFFABD2F),
  Color(0xFF83A598),
  Color(0xFFD3869B),
  Color(0xFF8EC07C),
  Color(0xFFEBDBB2),
];

/// Catppuccin Mocha's own terminal colours.
const _ansiCatppuccin = [
  Color(0xFF45475A),
  Color(0xFFF38BA8),
  Color(0xFFA6E3A1),
  Color(0xFFF9E2AF),
  Color(0xFF89B4FA),
  Color(0xFFF5C2E7),
  Color(0xFF94E2D5),
  Color(0xFFBAC2DE),
  Color(0xFF585B70),
  Color(0xFFF38BA8),
  Color(0xFFA6E3A1),
  Color(0xFFF9E2AF),
  Color(0xFF89B4FA),
  Color(0xFFF5C2E7),
  Color(0xFF94E2D5),
  Color(0xFFA6ADC8),
];
