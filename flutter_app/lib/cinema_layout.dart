import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class CinemaLayout {
  static const desktopBreakpoint = 980.0;
  static const gridSpacing = 12.0;
  static const posterAspectRatio = 2 / 3;
  static const cardCaptionHeight = 76.0;
  static const _targetCardWidth = 190.0;

  static double gutter(double viewportWidth) => switch (viewportWidth) {
    < 600 => 16,
    < desktopBreakpoint => 20,
    < 1440 => 24,
    _ => 32,
  };

  /// [width] is the measured grid width, after the sidebar and gutters.
  static int columns(double width) => math.max(
    width >= 280 ? 2 : 1,
    ((width + gridSpacing) / (_targetCardWidth + gridSpacing)).round(),
  );

  static double cardWidth(double width) {
    final count = columns(width);
    return math.max(0, (width - (count - 1) * gridSpacing) / count);
  }

  static SliverGridDelegate grid(double width, {double textScale = 1}) =>
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns(width),
        crossAxisSpacing: gridSpacing,
        mainAxisSpacing: 16,
        mainAxisExtent:
            cardWidth(width) / posterAspectRatio + captionHeight(textScale),
      );

  static double captionHeight(double textScale) =>
      cardCaptionHeight + math.max(0, textScale - 1) * 48;
}
