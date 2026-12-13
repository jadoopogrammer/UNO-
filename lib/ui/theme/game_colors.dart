import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';

/// Royal Casino Luxe palette.
///
/// Deep burgundy velvet, gold foil and cream — matching Muhammad's
/// approved reference home screen — while the four UNO card colors stay
/// bright and classic so they pop against the table. Existing color
/// names are kept so every call site keeps working; the old emerald
/// felt / sky / purple accents now resolve to burgundy and gold.
class GameColors {
  // Classic UNO card colors (bright, saturated, print-like).
  static const Color red = Color(0xFFED1C24);
  static const Color redDark = Color(0xFFB30E14);
  static const Color redLight = Color(0xFFFF6B5E);
  static const Color blue = Color(0xFF1E88E5);
  static const Color blueDark = Color(0xFF0D47A1);
  static const Color blueLight = Color(0xFF64B5F6);
  static const Color green = Color(0xFF00A651);
  static const Color greenDark = Color(0xFF007A3D);
  static const Color greenLight = Color(0xFF35D07F);
  static const Color yellow = Color(0xFFFFC400);
  static const Color yellowDark = Color(0xFFF59E0B);
  static const Color yellowLight = Color(0xFFFFD54F);
  static const Color wildDark = Color(0xFF232323);

  // Royal Casino Luxe core.
  static const Color burgundy = Color(0xFF7B1E2B);
  static const Color burgundyMid = Color(0xFF571522);
  static const Color burgundyDeep = Color(0xFF2B0D14);
  static const Color burgundyEdge = Color(0xFF18060A);
  static const Color gold = Color(0xFFD9A92F);
  static const Color goldLight = Color(0xFFF2D38A);
  static const Color goldPale = Color(0xFFFFE9A8);
  static const Color goldDark = Color(0xFF9A742A);
  static const Color cream = Color(0xFFFFF3D6);
  static const Color ink = Color(0xFF2B1600);

  // Legacy names, remapped to the royal palette.
  static const Color background = burgundyEdge;
  static const Color felt = burgundy;
  static const Color feltMid = burgundyMid;
  static const Color feltDark = burgundyDeep;
  static const Color feltEdge = burgundyEdge;
  static const Color surfaceDark = Color(0xFF2E0E16);
  static const Color surfaceElevated = Color(0xFF451522);
  static const Color surfaceBorder = Color(0xFF9A742A);
  static const Color accentGold = gold;
  static const Color coral = redLight;
  static const Color purple = burgundy;

  /// Former sky/cyan accent, now pale gold so no neon remains.
  static const Color neonCyan = Color(0xFFE8C96A);
  static const Color sky = neonCyan;

  /// Serif display face for royal headings (platform serif; no font
  /// asset is bundled).
  static const String serif = 'serif';

  static Color getColor(CardColor color) {
    switch (color) {
      case CardColor.red:
        return red;
      case CardColor.blue:
        return blue;
      case CardColor.green:
        return green;
      case CardColor.yellow:
        return yellow;
      case CardColor.wild:
        return wildDark;
    }
  }

  static Color getDarkColor(CardColor color) {
    switch (color) {
      case CardColor.red:
        return redDark;
      case CardColor.blue:
        return blueDark;
      case CardColor.green:
        return greenDark;
      case CardColor.yellow:
        return yellowDark;
      case CardColor.wild:
        return const Color(0xFF000000);
    }
  }

  static List<Color> gradientFor(CardColor color) {
    switch (color) {
      case CardColor.red:
        return const [redLight, red, redDark];
      case CardColor.blue:
        return const [blueLight, blue, blueDark];
      case CardColor.green:
        return const [greenLight, green, greenDark];
      case CardColor.yellow:
        return const [yellowLight, yellow, yellowDark];
      case CardColor.wild:
        return const [Color(0xFF3A3A3A), wildDark, Color(0xFF000000)];
    }
  }

  static Color onColor(CardColor color) {
    return color == CardColor.yellow ? ink : Colors.white;
  }

  static Color getGlow(CardColor color) {
    switch (color) {
      case CardColor.red:
        return red.withValues(alpha: 0.55);
      case CardColor.blue:
        return blue.withValues(alpha: 0.55);
      case CardColor.green:
        return green.withValues(alpha: 0.55);
      case CardColor.yellow:
        return yellow.withValues(alpha: 0.55);
      case CardColor.wild:
        return accentGold.withValues(alpha: 0.55);
    }
  }

  /// Gold plaque gradient (primary buttons, title foil).
  static const LinearGradient goldGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [goldPale, goldLight, gold, Color(0xFFB9821E)],
    stops: [0.0, 0.35, 0.72, 1.0],
  );

  /// Burgundy velvet backdrop for the game table.
  static const RadialGradient tableGradient = RadialGradient(
    center: Alignment(0, -0.15),
    radius: 1.05,
    colors: [Color(0xFF8E2434), burgundyMid, burgundyDeep, burgundyEdge],
    stops: [0.0, 0.45, 0.8, 1.0],
  );

  /// Burgundy velvet backdrop for lobby / waiting rooms.
  static const RadialGradient lobbyGradient = RadialGradient(
    center: Alignment(0.0, -0.35),
    radius: 1.05,
    colors: [Color(0xFF8E2434), burgundyDeep, burgundyEdge],
  );

  static const List<Color> unoRainbow = [red, yellow, green, blue];
}
