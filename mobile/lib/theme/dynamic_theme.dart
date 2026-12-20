import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:immich_mobile/theme/theme_data.dart';
import 'package:immich_mobile/utils/debug_print.dart';

abstract final class DynamicTheme {
  const DynamicTheme._();

  static ImmichTheme? _theme;
  static Future<void> fetchSystemPalette() async {
    try {
      final corePalette = await DynamicColorPlugin.getCorePalette();
      if (corePalette != null) {
        final primaryColor = corePalette.toColorScheme().primary;
        dPrint(() => 'dynamic_color: Core palette detected.');

        _theme = ImmichTheme(
          light: ColorScheme.fromSeed(
            seedColor: primaryColor,
            brightness: Brightness.light,
            dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
          ),
          dark: ColorScheme.fromSeed(
            seedColor: primaryColor,
            brightness: Brightness.dark,
            dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
          ),
        );
      }
    } catch (error) {
      dPrint(() => 'dynamic_color: Failed to obtain core palette: $error');
    }
  }

  static ImmichTheme? get theme => _theme;
  static bool get isAvailable => _theme != null;
}
