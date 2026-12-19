import 'package:material_ui/material_ui.dart';

/// yfdm's visual language: cool mist and deep water, one lagoon accent,
/// and Bricolage Grotesque doing the talking.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.ink,
    required this.inkSoft,
    required this.inkFaint,
    required this.line,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.warn,
  });

  final Color bg;
  final Color surface;
  final Color raised;
  final Color ink;
  final Color inkSoft;
  final Color inkFaint;
  final Color line;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color warn;

  static const light = Palette(
    bg: Color(0xFFE9EDEF),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFF4F6F7),
    ink: Color(0xFF0E1C23),
    inkSoft: Color(0xFF51626B),
    inkFaint: Color(0xFF8C9AA1),
    line: Color(0xFFD3DBDF),
    accent: Color(0xFF0FA897),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFCDEFEA),
    warn: Color(0xFFE5533F),
  );

  static const dark = Palette(
    bg: Color(0xFF08131A),
    surface: Color(0xFF0F1E27),
    raised: Color(0xFF152833),
    ink: Color(0xFFE3EEF1),
    inkSoft: Color(0xFF93A7AF),
    inkFaint: Color(0xFF5D727B),
    line: Color(0xFF1D3441),
    accent: Color(0xFF34D6C4),
    onAccent: Color(0xFF032420),
    accentSoft: Color(0xFF113C3A),
    warn: Color(0xFFFF7A66),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      raised: l(raised, other.raised),
      ink: l(ink, other.ink),
      inkSoft: l(inkSoft, other.inkSoft),
      inkFaint: l(inkFaint, other.inkFaint),
      line: l(line, other.line),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      accentSoft: l(accentSoft, other.accentSoft),
      warn: l(warn, other.warn),
    );
  }
}

const kFont = 'Bricolage';

/// Type scale (ratio ~1.25 from a 15px body). Display type runs narrow and
/// heavy; body type opens up its optical size for small sizes.
class Type {
  static TextStyle _s(
    double size,
    double weight, {
    double width = 100,
    double height = 1.3,
    double tracking = 0,
  }) {
    final opsz = size.clamp(12, 96).toDouble();
    return TextStyle(
      fontFamily: kFont,
      fontSize: size,
      height: height,
      letterSpacing: tracking,
      fontWeight: FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
      fontVariations: [
        FontVariation('wght', weight),
        FontVariation('wdth', width),
        FontVariation('opsz', opsz),
      ],
    );
  }

  static final display = _s(44, 760, width: 78, height: 0.98, tracking: -1.2);
  static final headline = _s(28, 700, width: 82, height: 1.05, tracking: -0.6);
  static final title = _s(19, 640, width: 90, height: 1.2, tracking: -0.2);
  static final body = _s(15, 430, height: 1.4);
  static final bodyStrong = _s(15, 600, height: 1.35);
  static final caption = _s(13, 460, height: 1.35, tracking: 0.05);
  static final small = _s(11.5, 560, height: 1.2, tracking: 0.2);
  static final number = _s(
    17,
    680,
    width: 80,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  static final numberSmall = _s(
    13,
    520,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

extension PaletteX on BuildContext {
  Palette get p => Theme.of(this).extension<Palette>()!;
}

ThemeData buildTheme(Brightness b) {
  final p = b == Brightness.dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme(
    brightness: b,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent,
    onSecondary: p.onAccent,
    error: p.warn,
    onError: Colors.white,
    surface: p.surface,
    onSurface: p.ink,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    fontFamily: kFont,
    splashFactory: InkSparkle.splashFactory,
    extensions: [p],
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.28),
      selectionHandleColor: p.accent,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.ink,
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: Type.caption.copyWith(color: p.bg),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.ink,
      contentTextStyle: Type.bodyStrong.copyWith(color: p.bg),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
    ),
  );
}
