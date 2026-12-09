import 'package:material_ui/material_ui.dart';

/// Colours, radii and spacing: every value in the UI comes from here.
/// Placeholder palette for the first release; the themes work replaces it.
abstract final class Tk {
  static const background = Color(0xFF121417);
  static const surface = Color(0xFF1B1E23);
  static const raised = Color(0xFF242830);
  static const text = Color(0xFFECEEF1);
  static const textSoft = Color(0xFFC6CAD1);
  static const muted = Color(0xFF9097A3);

  /// The chat sheet, one step up from the background it sits in.
  static const sheet = Color(0xFF1A1D22);
  static const line = Color(0x1FFFFFFF);
  static const codeBg = Color(0x1AFFFFFF);
  static const accent = Color(0xFF6FA8FF);
  static const accentSoft = Color(0xFFA8C9FF);
  static const attention = Color(0xFFF2B544);
  static const ok = Color(0xFF6CC08B);
  static const danger = Color(0xFFEF6B6B);

  /// Bundled in assets/fonts (OFL licences next to them): no network, same on every phone.
  static const fontSans = 'Inter';
  static const fontMono = 'JetBrains Mono';

  static const radiusCard = 18.0;
  static const radiusSheet = 28.0;
  static const radiusPill = 999.0;
  static const radiusChip = 12.0;

  static const s4 = 4.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s24 = 24.0;

  /// Below 48 dp is hard to hit with one thumb.
  static const minTouch = 48.0;
}

abstract final class PocketTheme {
  static ThemeData dark() {
    final scheme = const ColorScheme.dark(
      primary: Tk.accent,
      onPrimary: Color(0xFF0B1220),
      surface: Tk.surface,
      onSurface: Tk.text,
      error: Tk.danger,
      secondary: Tk.attention,
      // Selected chips and segments are a choice, not something needing the person:
      // accent, never the attention amber the secondary colour would give them.
      secondaryContainer: Color(0xFF1D3350),
      onSecondaryContainer: Tk.accentSoft,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: Tk.background,
      appBarTheme: const AppBarTheme(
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
          side: const WidgetStatePropertyAll(BorderSide(color: Tk.line)),
          visualDensity: VisualDensity.compact,
          textStyle: const WidgetStatePropertyAll(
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
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Tk.surface,
      ),
      fontFamily: Tk.fontSans,
      textTheme: Typography.whiteMountainView.apply(
        fontFamily: Tk.fontSans,
        bodyColor: Tk.text,
        displayColor: Tk.text,
      ),
    );
  }
}
