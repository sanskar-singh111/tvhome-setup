// How much to dim a wallpaper, from how bright it is. Bright pictures get up to 22% black so white text and glass stay
// readable; dark ones get none, so the glass keeps a visible edge against them instead of sinking into black.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Average brightness, 0 (black) to 1 (white): Rec. 709 luma of the sRGB values, from a 48 px wide decode.
Future<double> measureLuminance(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: 48);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  frame.image.dispose();
  codec.dispose();
  if (data == null || data.lengthInBytes == 0) return 0.5;
  final px = data.buffer.asUint8List();
  var sum = 0.0;
  for (var i = 0; i < px.length; i += 4) {
    sum += 0.2126 * px[i] + 0.7152 * px[i + 1] + 0.0722 * px[i + 2];
  }
  return sum / (px.length / 4) / 255;
}

abstract final class WallpaperTone {
  /// At or below this average brightness a wallpaper gets no dim at all.
  static const darkUpTo = 0.30; // Ruska measures 0.05, Dusk Peaks 0.27

  /// At or above this it gets the full dim.
  static const brightFrom = 0.60;
  static const maxDim = 0.22;

  /// Dark enough for no dim, and for the lighter glass tint that keeps panel edges visible.
  static bool isDark(double luminance) => luminance <= darkUpTo;

  /// 0 for dark wallpapers, rising evenly to 0.22 for bright ones.
  static double dimFor(double luminance) => ((luminance - darkUpTo) / (brightFrom - darkUpTo)).clamp(0.0, 1.0) * maxDim;
}

/// Tells everything under it whether the wallpaper behind the window is dark, so Glass can pick its tint.
class WallpaperToneScope extends InheritedWidget {
  const WallpaperToneScope({super.key, required this.dark, required super.child});
  final bool dark;

  static bool darkOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperToneScope>()?.dark ?? false;

  @override
  bool updateShouldNotify(WallpaperToneScope oldWidget) => dark != oldWidget.dark;
}
