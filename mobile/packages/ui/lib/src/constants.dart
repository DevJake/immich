abstract class ImmichSpacing {
  const ImmichSpacing._();

  static const double xs = 4.0;

  static const double sm = 8.0;

  static const double md = 12.0;

  static const double lg = 16.0;

  static const double xl = 24.0;

  static const double xxl = 32.0;

  static const double xxxl = 48.0;
}

abstract class ImmichRadius {
  const ImmichRadius._();

  static const double none = 0.0;

  static const double xs = 4.0;

  static const double sm = 8.0;

  static const double md = 12.0;

  static const double lg = 16.0;

  static const double xl = 20.0;

  static const double xxl = 24.0;

  static const double full = double.infinity;
}

abstract class ImmichIconSize {
  const ImmichIconSize._();

  static const double xs = 16.0;

  static const double sm = 20.0;

  static const double md = 24.0;

  static const double lg = 32.0;

  static const double xl = 40.0;

  static const double xxl = 48.0;
}

abstract class ImmichDuration {
  const ImmichDuration._();

  static const Duration extraFast = Duration(milliseconds: 100);

  static const Duration fast = Duration(milliseconds: 150);

  static const Duration normal = Duration(milliseconds: 200);

  static const Duration moderate = Duration(milliseconds: 300);

  static const Duration slow = Duration(milliseconds: 500);

  static const Duration extraSlow = Duration(milliseconds: 700);
}

abstract class ImmichElevation {
  const ImmichElevation._();

  static const double none = 0.0;

  static const double xs = 1.0;

  static const double sm = 2.0;

  static const double md = 4.0;

  static const double lg = 8.0;

  static const double xl = 12.0;

  static const double xxl = 16.0;
}

abstract class ImmichBorderWidth {
  const ImmichBorderWidth._();

  static const double none = 0.0;

  static const double hairline = 0.5;

  static const double base = 1.0;

  static const double md = 2.0;

  static const double lg = 3.0;

  static const double xl = 4.0;
}

abstract class ImmichTextSize {
  const ImmichTextSize._();

  static const double caption = 10.0;

  static const double label = 12.0;

  static const double body = 14.0;

  static const double bodyLarge = 16.0;

  static const double h6 = 18.0;

  static const double h5 = 20.0;

  static const double h4 = 24.0;

  static const double h3 = 30.0;

  static const double h2 = 36.0;

  static const double h1 = 48.0;

  static const double display = 60.0;
}
