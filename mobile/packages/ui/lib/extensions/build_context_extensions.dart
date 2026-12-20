import 'package:flutter/material.dart';

extension ContextHelper on BuildContext {
  EdgeInsets get padding => MediaQuery.paddingOf(this);

  EdgeInsets get viewInsets => MediaQuery.viewInsetsOf(this);

  double get width => MediaQuery.sizeOf(this).width;

  double get height => MediaQuery.sizeOf(this).height;

  Size get sizeData => MediaQuery.sizeOf(this);

  bool get isMobile => width < 550;

  double get devicePixelRatio => MediaQuery.devicePixelRatioOf(this);

  Orientation get orientation => MediaQuery.orientationOf(this);

  Brightness get platformBrightness => MediaQuery.platformBrightnessOf(this);

  ThemeData get themeData => Theme.of(this);

  bool get isDarkTheme => themeData.brightness == Brightness.dark;

  Color get primaryColor => themeData.colorScheme.primary;
  Color get logoYellow => const Color.fromARGB(255, 255, 184, 0);
  Color get logoRed => const Color.fromARGB(255, 230, 65, 30);
  Color get logoPink => const Color.fromARGB(255, 222, 127, 179);
  Color get logoGreen => const Color.fromARGB(255, 49, 164, 82);

  Color get scaffoldBackgroundColor => colorScheme.surface;

  TextTheme get textTheme => themeData.textTheme;

  ColorScheme get colorScheme => themeData.colorScheme;

  NavigatorState get navigator => Navigator.of(this);

  ScaffoldMessengerState get scaffoldMessenger => ScaffoldMessenger.of(this);

  void pop<T>([T? result]) => Navigator.of(this).pop(result);

  FocusScopeNode get focusScope => FocusScope.of(this);

  void showSnackBar(SnackBar snackBar) => ScaffoldMessenger.of(this).showSnackBar(snackBar);
}
