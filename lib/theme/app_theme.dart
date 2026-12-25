import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'home_theme.dart';

/// Screens appear at once. A page animation is only a delay in an app
/// someone may open while in danger. iOS keeps its native transition because
/// the swipe-back gesture depends on it.
class _InstantPageTransitions extends PageTransitionsBuilder {
  const _InstantPageTransitions();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child;
}

const _radius = BorderRadius.all(Radius.circular(12));

OutlineInputBorder _inputBorder(Color color, [double width = 1]) =>
    OutlineInputBorder(borderRadius: _radius, borderSide: BorderSide(color: color, width: width));

ThemeData buildAppTheme() {
  final base = ThemeData.light(useMaterial3: true);
  const shape = RoundedRectangleBorder(borderRadius: _radius);
  const buttonSize = Size(64, 52);

  return base.copyWith(
    scaffoldBackgroundColor: HomeColors.appBg,
    // Pressed state is a flat highlight that shows on touch-down, with no
    // ripple shader to compile or animate.
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x141F3A5F),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _InstantPageTransitions(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    colorScheme: base.colorScheme.copyWith(
      surface: HomeColors.appBg,
      onSurface: HomeColors.textPrimary,
      primary: HomeColors.brandIndigo,
      secondary: HomeColors.brandIndigo,
      error: HomeColors.sosCrimson,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: HomeColors.textPrimary,
      displayColor: HomeColors.textPrimary,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: HomeColors.appBg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 20,
      titleTextStyle: HomeText.title(),
      iconTheme: const IconThemeData(color: HomeColors.textPrimary),
      systemOverlayStyle: SystemUiOverlayStyle.dark,
    ),
    dividerTheme: const DividerThemeData(color: HomeColors.cardBorder, thickness: 1, space: 1),
    dialogTheme: const DialogThemeData(
      backgroundColor: HomeColors.appBg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: HomeColors.brandIndigo,
        foregroundColor: Colors.white,
        minimumSize: buttonSize,
        textStyle: HomeText.button(),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: HomeColors.textPrimary,
        side: const BorderSide(color: HomeColors.cardBorder),
        minimumSize: buttonSize,
        textStyle: HomeText.button(),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: HomeColors.brandIndigo,
        minimumSize: const Size(48, 48),
        textStyle: HomeText.button(),
        shape: shape,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: _inputBorder(HomeColors.cardBorder),
      enabledBorder: _inputBorder(HomeColors.cardBorder),
      focusedBorder: _inputBorder(HomeColors.brandIndigo, 2),
      labelStyle: HomeText.body(),
      hintStyle: HomeText.body(),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: HomeColors.textPrimary,
      contentTextStyle: HomeText.body(color: Colors.white),
      actionTextColor: Colors.white,
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
  );
}
