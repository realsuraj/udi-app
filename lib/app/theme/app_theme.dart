import 'package:flutter/material.dart';

const _navy = Color(0xFF192134);
const _blue = Color(0xFFC91622);
const _lightBlue = Color(0xFFFFE5E0);
const _text = Color(0xFF192134);
const _border = Color(0xFFEADBD5);

ThemeData buildAppTheme() => ThemeData(
  useMaterial3: true,
  fontFamily: 'Roboto',
  scaffoldBackgroundColor: Colors.white,
  colorScheme: ColorScheme.fromSeed(
    seedColor: _blue,
    primary: _blue,
    surface: Colors.white,
  ).copyWith(onSurface: _text),
  snackBarTheme: SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    backgroundColor: const Color(0xFFFFF7F5),
    elevation: 4,
    insetPadding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: _border),
    ),
    contentTextStyle: const TextStyle(
      color: _text,
      fontFamily: 'Roboto',
      fontSize: 14,
      height: 1.4,
    ),
    actionTextColor: _blue,
    showCloseIcon: true,
    closeIconColor: _blue,
  ),
  textTheme: const TextTheme(
    titleLarge: TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w600,
      color: _text,
    ),
    titleMedium: TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      color: _text,
    ),
    bodyLarge: TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      color: _text,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      color: _text,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      color: Color(0xFF64748B),
    ),
    labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
    labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
  ).apply(fontFamily: 'Roboto'),
  appBarTheme: const AppBarTheme(
    backgroundColor: Color(0xFFC91622),
    foregroundColor: Colors.white,
    elevation: 0,
    centerTitle: false,
    titleTextStyle: TextStyle(
      color: Colors.white,
      fontSize: 22,
      fontWeight: FontWeight.w600,
      fontFamily: 'Roboto',
    ),
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 2,
    shadowColor: const Color(0x180B3970),
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: _border),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: _border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: _blue, width: 1.5),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: _blue, width: 1.5),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: _blue,
      foregroundColor: Colors.white,
      shape: const StadiumBorder(),
      textStyle: const TextStyle(
        fontWeight: FontWeight.w500,
        fontSize: 16,
        fontFamily: 'Roboto',
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      foregroundColor: _blue,
      shape: const StadiumBorder(),
      side: const BorderSide(color: _blue),
      textStyle: const TextStyle(fontWeight: FontWeight.w700),
    ),
  ),
  navigationBarTheme: NavigationBarThemeData(
    backgroundColor: Colors.white,
    indicatorColor: _lightBlue,
    labelTextStyle: WidgetStateProperty.resolveWith(
      (states) => TextStyle(
        fontSize: 12,
        fontWeight:
            states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
        color: states.contains(WidgetState.selected) ? _navy : _text,
      ),
    ),
  ),
);
