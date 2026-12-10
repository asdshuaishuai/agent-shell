/// Shared geometry and motion tokens for the app shell.
///
/// Widgets should consume these instead of repeating magic numbers, so the
/// visual rhythm stays consistent as new agent types are added.
abstract final class AppRadii {
  static const double tile = 16;
  static const double icon = 12;
  static const double card = 20;
}

abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
}

abstract final class AppDurations {
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 240);
}
