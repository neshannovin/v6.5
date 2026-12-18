import 'package:flutter/material.dart';

/// Background motif drawn by [AmbientBackground].
enum Motif { galaxy, girih, aurora, grid, waves, seeds }

/// A Sohrabi visual identity: palette + gradients + motif.
class SohrabiTheme {
  const SohrabiTheme({
    required this.id,
    required this.nameFa,
    required this.nameEn,
    required this.brightness,
    required this.background,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.onSurface,
    required this.motif,
  });

  final String id;
  final String nameFa;
  final String nameEn;
  final Brightness brightness;
  final List<Color> background;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color onSurface;
  final Motif motif;

  bool get isDark => brightness == Brightness.dark;

  /// Glass tint used by cards.
  Color get glass => isDark
      ? (motif == Motif.galaxy
          ? const Color(0xE00B1018)
          : Colors.white.withValues(alpha: 0.07))
      : Colors.white.withValues(alpha: 0.55);
  Color get glassBorder => isDark
      ? Colors.white.withValues(alpha: motif == Motif.galaxy ? 0.11 : 0.13)
      : Colors.black.withValues(alpha: 0.08);
  Color get muted => onSurface.withValues(alpha: 0.62);

  /// Orb colour for a given engine state and health (0.0.100).
  Color orbColor(String state, int health) {
    switch (state) {
      case 'connected':
        if (health >= 60) return accent;
        if (health >= 30) return const Color(0xFFFFB84D);
        return const Color(0xFFFF6B6B);
      case 'connecting':
      case 'reconnecting':
        return secondary;
      case 'error':
        return const Color(0xFFFF5470);
      default:
        return primary;
    }
  }

  ThemeData toThemeData() {
    final scheme = ColorScheme.fromSeed(seedColor: primary, brightness: brightness)
        .copyWith(
      primary: primary,
      secondary: secondary,
      tertiary: accent,
      onSurface: onSurface,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Vazirmatn',
      scaffoldBackgroundColor: background.first,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: onSurface, displayColor: onSurface),
      iconTheme: IconThemeData(color: onSurface),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: onSurface,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: glass,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: glassBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: glassBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: primary, width: 1.6),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: primary.withValues(alpha: 0.22),
        elevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: primary.withValues(alpha: 0.22),
      ),
    );
  }
}

const sohrabiThemes = <SohrabiTheme>[
  SohrabiTheme(
    id: 'earth',
    nameFa: 'زمین زنده',
    nameEn: 'Living Earth',
    brightness: Brightness.dark,
    background: [Color(0xFF01040B), Color(0xFF061531), Color(0xFF020611)],
    primary: Color(0xFF7FD8FF),
    secondary: Color(0xFF5AB8FF),
    accent: Color(0xFF3CFFB4),
    onSurface: Color(0xFFEAF6FF),
    motif: Motif.galaxy,
  ),
  SohrabiTheme(
    id: 'galaxy',
    nameFa: 'کهکشان سهرابی',
    nameEn: 'Sohrabi Galaxy',
    brightness: Brightness.dark,
    background: [Color(0xFF020408), Color(0xFF080D14), Color(0xFF03060B)],
    primary: Color(0xFFE6C49B),
    secondary: Color(0xFF99BACD),
    accent: Color(0xFFFFDAB0),
    onSurface: Color(0xFFF3F0E9),
    motif: Motif.galaxy,
  ),
  SohrabiTheme(
    id: 'lapis',
    nameFa: 'لاجورد و طلا',
    nameEn: 'Lapis & Gold',
    brightness: Brightness.dark,
    background: [Color(0xFF060A1C), Color(0xFF0E1A4A), Color(0xFF1B1048)],
    primary: Color(0xFFE8B86D),
    secondary: Color(0xFF4F7CF0),
    accent: Color(0xFF2EC4B6),
    onSurface: Color(0xFFF3EEDF),
    motif: Motif.girih,
  ),
  SohrabiTheme(
    id: 'aurora',
    nameFa: 'شفق قطبی',
    nameEn: 'Aurora',
    brightness: Brightness.dark,
    background: [Color(0xFF01090D), Color(0xFF042A36), Color(0xFF0C1740)],
    primary: Color(0xFF36F1CD),
    secondary: Color(0xFF8B6CFF),
    accent: Color(0xFF4DFFA6),
    onSurface: Color(0xFFE6FFF9),
    motif: Motif.aurora,
  ),
  SohrabiTheme(
    id: 'neon',
    nameFa: 'نئون تهران',
    nameEn: 'Neon Tehran',
    brightness: Brightness.dark,
    background: [Color(0xFF07000F), Color(0xFF1A0033), Color(0xFF030012)],
    primary: Color(0xFFFF2E97),
    secondary: Color(0xFF00E5FF),
    accent: Color(0xFFF9F871),
    onSurface: Color(0xFFFCE9FF),
    motif: Motif.grid,
  ),
  SohrabiTheme(
    id: 'kavir',
    nameFa: 'کویر',
    nameEn: 'Kavir Dunes',
    brightness: Brightness.light,
    background: [Color(0xFFFFF7EA), Color(0xFFF4E0C2), Color(0xFFE8C595)],
    primary: Color(0xFFBF5B24),
    secondary: Color(0xFF2F6F73),
    accent: Color(0xFF2E8B57),
    onSurface: Color(0xFF2A1A10),
    motif: Motif.girih,
  ),
  SohrabiTheme(
    id: 'ocean',
    nameFa: 'شیشه اقیانوس',
    nameEn: 'Ocean Glass',
    brightness: Brightness.dark,
    background: [Color(0xFF021726), Color(0xFF05445E), Color(0xFF0A6E8A)],
    primary: Color(0xFF75E6DA),
    secondary: Color(0xFF189AB4),
    accent: Color(0xFFB8F3FF),
    onSurface: Color(0xFFEAFBFF),
    motif: Motif.waves,
  ),
  SohrabiTheme(
    id: 'anar',
    nameFa: 'انار یلدا',
    nameEn: 'Yalda Pomegranate',
    brightness: Brightness.dark,
    background: [Color(0xFF150306), Color(0xFF3B0913), Color(0xFF22050B)],
    primary: Color(0xFFFF4D6D),
    secondary: Color(0xFFFFB703),
    accent: Color(0xFF7CFFB2),
    onSurface: Color(0xFFFFEEF1),
    motif: Motif.seeds,
  ),
];

SohrabiTheme themeById(String id) =>
    sohrabiThemes.firstWhere((t) => t.id == id, orElse: () => sohrabiThemes.first);
