import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Accessible palette normalization and WCAG contrast helpers for dark players
/// and theme surfaces (`UI0`).
class MakawColorUtils {
  MakawColorUtils._();

  static const Color defaultNowPlayingBg = Color(0xFF121629);
  static const Color defaultNowPlayingAccent = Color(0xFF818CF8);
  static const Color _nowPlayingDarkFloor = Color(0xFF0F0F1A);
  static const Color _darkInk = Color(0xFF0B1120);

  /// Standard WCAG 2.1 contrast ratio (`1.0` to `21.0`) between two opaque colors.
  static double contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final bright = math.max(l1, l2);
    final dark = math.min(l1, l2);
    return (bright + 0.05) / (dark + 0.05);
  }

  /// Clamps a raw album-art dominant color into a guaranteed-legible trio:
  /// - [dominantBg]: deep atmospheric dark tint (`L: 0.10..0.22`)
  /// - [accent]: vibrant foreground with >= 4.5:1 contrast on `#0F0F1A` & [dominantBg]
  /// - [onAccent]: crisp icon/text ink with maximum contrast inside [accent] fills
  static ({Color dominantBg, Color accent, Color onAccent}) normalizeNowPlayingPalette(
    Color rawColor,
  ) {
    final hsl = HSLColor.fromColor(rawColor);
    final isNearNeutral = hsl.saturation < 0.12;
    final hue = isNearNeutral ? 239.0 : hsl.hue;

    final dominantBg = hsl
        .withHue(hue)
        .withSaturation(hsl.saturation.clamp(0.25, 0.65))
        .withLightness(hsl.lightness.clamp(0.10, 0.22))
        .toColor();

    var accentHsl = hsl
        .withHue(hue)
        .withSaturation((isNearNeutral ? 0.78 : hsl.saturation).clamp(0.55, 0.85))
        .withLightness(hsl.lightness.clamp(0.60, 0.74));

    var accent = accentHsl.toColor();
    while ((contrastRatio(accent, _nowPlayingDarkFloor) < 4.6 ||
            contrastRatio(accent, dominantBg) < 4.5) &&
        accentHsl.lightness < 0.90) {
      accentHsl = accentHsl.withLightness((accentHsl.lightness + 0.04).clamp(0.0, 0.92));
      accent = accentHsl.toColor();
    }

    final whiteRatio = contrastRatio(Colors.white, accent);
    final darkRatio = contrastRatio(_darkInk, accent);
    final onAccent = whiteRatio >= darkRatio ? Colors.white : _darkInk;

    return (
      dominantBg: dominantBg,
      accent: accent,
      onAccent: onAccent,
    );
  }
}
