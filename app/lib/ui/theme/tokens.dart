import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'themes.dart';

/// Colours, radii and spacing: every value in the UI comes from here. Colours, fonts
/// and radii come from the chosen theme ([use]); spacing is the same in every theme.
abstract final class Tk {
  static Palette _p = Themes.dark;

  static Palette get palette => _p;

  static void use(Palette p) => _p = p;

  /// Chat text size, times the phone's own (Settings).
  static double chatScale = 1;

  /// Terminal font size in points; null fits the terminal's width (Settings).
  static double? terminalFont;

  static Color get background => _p.background;
  static Color get surface => _p.surface;
  static Color get raised => _p.raised;
  static Color get text => _p.text;
  static Color get textSoft => _p.textSoft;
  static Color get muted => _p.muted;

  /// The chat sheet, one step up from the background it sits in.
  static Color get sheet => _p.sheet;
  static Color get line => _p.line;
  static Color get codeBg => _p.codeBg;
  static Color get accent => _p.accent;
  static Color get accentSoft => _p.accentSoft;
  static Color get attention => _p.attention;
  static Color get ok => _p.ok;
  static Color get danger => _p.danger;

  /// Terminal glyphs (`● ⎿ ›`) instead of plain ones.
  static bool get terminal => _p.terminal;

  /// Bundled in assets/fonts (OFL licences next to them): no network, same on every phone.
  static const fontMono = 'JetBrains Mono';
  static String get fontSans => _p.mono ? fontMono : 'Inter';

  static double get radiusCard => 18.0 * _p.radius;
  static double get radiusSheet => 28.0 * _p.radius;

  /// Fully round, except in a square-ish theme (Terminal).
  static double get radiusPill => _p.radius < 1 ? 6 : 999;
  static double get radiusChip => 12.0 * _p.radius;

  static const s4 = 4.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s24 = 24.0;

  /// Below 48 dp is hard to hit with one thumb.
  static const minTouch = 48.0;
}

abstract final class PocketTheme {
  /// The theme for the palette in use ([Tk.use]).
  static ThemeData current() {
    final p = Tk.palette;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: p.accent,
          brightness: p.light ? Brightness.light : Brightness.dark,
        ).copyWith(
          primary: p.accent,
          onPrimary: p.onAccent,
          surface: p.surface,
          onSurface: p.text,
          onSurfaceVariant: p.muted,
          outline: p.line,
          outlineVariant: p.line,
          error: p.danger,
          secondary: p.attention,
          // Selected chips and segments are a choice, not something needing the person:
          // accent, never the attention amber the secondary colour would give them.
          secondaryContainer: p.selected,
          onSecondaryContainer: p.accentSoft,
        );
    // Square-ish themes (Terminal) square off what Material makes a stadium.
    final OutlinedBorder? shape = p.radius < 1
        ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))
        : null;
    final buttonShape = shape == null ? null : WidgetStatePropertyAll(shape);
    return ThemeData(
      useMaterial3: true,
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      chipTheme: ChipThemeData(shape: shape),
      colorScheme: scheme,
      scaffoldBackgroundColor: Tk.background,
      appBarTheme: AppBarTheme(
        backgroundColor: Tk.background,
        foregroundColor: Tk.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 52,
        titleTextStyle: TextStyle(
          fontFamily: Tk.fontSans,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: Tk.text,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: WidgetStatePropertyAll(BorderSide(color: Tk.line)),
          visualDensity: VisualDensity.compact,
          shape: buttonShape,
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: Tk.fontSans,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (st) => st.contains(WidgetState.selected)
                ? Tk.raised
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (st) => st.contains(WidgetState.selected) ? Tk.text : Tk.muted,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 1,
        highlightElevation: 2,
        backgroundColor: p.selected,
        foregroundColor: p.accentSoft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16 * p.radius),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        indicatorShape: shape,
        backgroundColor: Tk.surface,
      ),
      fontFamily: Tk.fontSans,
      textTheme:
          (p.light
                  ? Typography.blackMountainView
                  : Typography.whiteMountainView)
              .apply(
                fontFamily: Tk.fontSans,
                bodyColor: Tk.text,
                displayColor: Tk.text,
              ),
    );
  }
}
