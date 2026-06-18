import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  // Brand Colors - Obsidian Dark Mode
  static const Color darkBg = Color(0xFF0B0D17);       // Deep space obsidian background
  static const Color darkCard = Color(0xFF131722);     // Sleek obsidian card fill
  static const Color accentCyan = Color(0xFF00F2FE);   // Cyber neon cyan
  static const Color accentTeal = Color(0xFF4FACFE);   // Electric teal
  
  // Brand Colors - Harmony Light Mode
  static const Color lightBg = Color(0xFFF8FAFC);      // Cool slate light background
  static const Color lightCard = Color(0xFFFFFFFF);    // Clean white card fill
  static const Color lightBorder = Color(0xFFE2E8F0);  // Soft border line
  
  // Financial Indicators
  static const Color receivableColor = Color(0xFF00E676); // Emerald neon green
  static const Color payableColor = Color(0xFFFF5252);    // Coral pink/red
  static const Color interestColor = Color(0xFFFFC107);   // Golden Amber
  static const Color closedColor = Color(0xFF78909C);     // Blue-grey
  static const Color overdueColor = Color(0xFFFF5722);    // Deep orange

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFF94A3B8);  // Cool slate secondary
  static const Color dividerColor = Color(0xFF1E293B);

  // Gradient definitions
  static const LinearGradient premiumGradient = LinearGradient(
    colors: [Color(0xFF00F2FE), Color(0xFF4FACFE)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient greenGradient = LinearGradient(
    colors: [Color(0xFF00B09B), Color(0xFF96C93D)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient redGradient = LinearGradient(
    colors: [Color(0xFFED213A), Color(0xFF93291E)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient amberGradient = LinearGradient(
    colors: [Color(0xFFF12711), Color(0xFFF5AF19)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Premium HSL Monogram color generator helper to make avatars look beautiful
  static List<Color> getAvatarGradient(String name) {
    final int hash = name.hashCode;
    final int h1 = (hash.abs() % 360);
    final int h2 = (h1 + 60) % 360;
    
    // Saturation 65%, Lightness 45% for rich neon/vibrant visual feel
    return [
      HSLColor.fromAHSL(1.0, h1.toDouble(), 0.65, 0.45).toColor(),
      HSLColor.fromAHSL(1.0, h2.toDouble(), 0.65, 0.45).toColor(),
    ];
  }

  // Neon glow shadows
  static List<BoxShadow> getGlowShadow(Color color, {double opacity = 0.15}) {
    return [
      BoxShadow(
        color: color.withOpacity(opacity),
        blurRadius: 16,
        spreadRadius: 2,
      ),
      BoxShadow(
        color: color.withOpacity(opacity * 0.5),
        blurRadius: 6,
        spreadRadius: 0,
      )
    ];
  }

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: darkBg,
      primaryColor: accentTeal,
      colorScheme: const ColorScheme.dark(
        primary: accentTeal,
        secondary: accentCyan,
        background: darkBg,
        surface: darkCard,
        error: payableColor,
      ),
      dividerColor: dividerColor,
      textTheme: GoogleFonts.outfitTextTheme(
        ThemeData.dark().textTheme.copyWith(
          displayLarge: const TextStyle(color: textPrimary, fontSize: 32, fontWeight: FontWeight.bold),
          titleLarge: const TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w600),
          bodyLarge: const TextStyle(color: textPrimary, fontSize: 16),
          bodyMedium: const TextStyle(color: textSecondary, fontSize: 14),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: darkBg,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
        iconTheme: IconThemeData(color: textPrimary),
      ),
      cardTheme: CardThemeData(
        color: darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF1E293B), width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: Colors.black,
          backgroundColor: accentCyan,
          textStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 15),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF131722),
        labelStyle: const TextStyle(color: textSecondary),
        hintStyle: const TextStyle(color: textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF1E293B), width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF1E293B), width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accentCyan, width: 1.5),
        ),
      ),
    );
  }
}
