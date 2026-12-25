import 'package:flutter/material.dart';

/// The app-wide palette. White surfaces and ink text; red is reserved for
/// SOS and live danger so it always means the same thing. Every text color
/// here passes WCAG AA on white.
class HomeColors {
  HomeColors._();

  static const appBg = Color(0xFFFFFFFF);
  static const surface = Color(0xFFF3F5F8);
  static const cardBorder = Color(0xFFDFE4EA);
  static const textPrimary = Color(0xFF111C2B);
  static const textSecondary = Color(0xFF55606E);
  static const brandIndigo = Color(0xFF1F3A5F);
  static const statusGreen = Color(0xFF1B7F4B);
  static const caution = Color(0xFF8F5400);
  static const sosCrimson = Color(0xFFC8102E);
  static const sosCrimsonDark = Color(0xFF8E0B20);

  // For screens that have not moved to the new look yet.
  static const brandTeal = brandIndigo;
  static const inactiveNav = textSecondary;
}

/// Uses the phone's own font: nothing to download or decode before the first
/// frame, and Tamil, Hindi and every other script render natively.
class HomeText {
  HomeText._();

  static TextStyle headline({Color color = HomeColors.textPrimary}) =>
      TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: color, height: 1.2, letterSpacing: -0.4);

  static TextStyle title({Color color = HomeColors.textPrimary}) =>
      TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color, height: 1.25, letterSpacing: -0.2);

  static TextStyle rowTitle({Color color = HomeColors.textPrimary}) =>
      TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: color, height: 1.3);

  static TextStyle button({Color? color}) =>
      TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color, height: 1.2);

  static TextStyle body({Color color = HomeColors.textSecondary}) =>
      TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: color, height: 1.4);

  static TextStyle caption({Color color = HomeColors.textSecondary}) =>
      TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: color, height: 1.35);

  static TextStyle section({Color color = HomeColors.textSecondary}) =>
      TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: color, height: 1.3);

  static TextStyle navLabel({required bool active}) => TextStyle(
        fontSize: 12,
        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        color: active ? HomeColors.brandIndigo : HomeColors.textSecondary,
      );

  // For screens that have not moved to the new look yet.
  static TextStyle greeting({Color color = HomeColors.textPrimary}) => headline(color: color);
  static TextStyle cardTitle({Color color = HomeColors.textPrimary}) => rowTitle(color: color);
  static TextStyle eyebrow({Color color = HomeColors.textSecondary}) => section(color: color);
}
