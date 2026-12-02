// The glow colour the launcher takes from an app's picture (AppAdapter.vividColor): the picture drawn at 12 x 12, the
// most saturated pixel that isn't too dark, its saturation lifted a touch and its brightness to at least half. A
// picture with no real colour (a white logo) gives its average, lifted to at least 55 % brightness. A theme's
// app_colors wins over it.
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Color;

import 'package:flutter/painting.dart' show HSVColor;

abstract final class AppColour {
  /// The launcher's size for sampling, and its colour for an app with nothing to sample.
  static const sampleSide = 12;
  static const none = Color(0xFF444444);

  /// The launcher's pick from [rgba]: straight (not premultiplied) RGBA bytes, [sampleSide] squared pixels or any
  /// other count. A fully see-through pixel counts as black, as Bitmap.getPixels gives it.
  static Color vivid(Uint8List rgba) {
    final n = rgba.length ~/ 4;
    if (n == 0) return none;
    var best = none;
    var bestScore = -1.0;
    var r = 0, g = 0, b = 0;
    for (var i = 0; i < n; i++) {
      final a = rgba[i * 4 + 3];
      final pr = a == 0 ? 0 : rgba[i * 4], pg = a == 0 ? 0 : rgba[i * 4 + 1], pb = a == 0 ? 0 : rgba[i * 4 + 2];
      r += pr;
      g += pg;
      b += pb;
      final max = pr > pg ? (pr > pb ? pr : pb) : (pg > pb ? pg : pb);
      final min = pr < pg ? (pr < pb ? pr : pb) : (pg < pb ? pg : pb);
      final sat = max == 0 ? 0.0 : (max - min) / max;
      final val = max / 255;
      final score = sat * (val * 1.4 < 1 ? val * 1.4 : 1.0); // saturated and not too dark
      if (score > bestScore) {
        bestScore = score;
        best = Color.fromARGB(a, pr, pg, pb);
      }
    }
    if (bestScore < 0.25) {
      // Nearly monochrome (a white logo): its average, lifted.
      final avg = HSVColor.fromColor(Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n));
      return avg.withValue(avg.value < 0.55 ? 0.55 : avg.value).toColor();
    }
    final hsv = HSVColor.fromColor(best.withAlpha(255));
    return hsv
        .withSaturation(hsv.saturation * 1.1 > 1 ? 1.0 : hsv.saturation * 1.1)
        .withValue(hsv.value < 0.5 ? 0.5 : hsv.value)
        .toColor();
  }

  /// The launcher's pick from a PNG (or any picture Flutter can decode): decoded straight at 12 x 12 on the engine's
  /// image threads, never inside a frame. Null when it won't decode.
  static Future<Color?> fromPicture(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: sampleSide, targetHeight: sampleSide);
      final frame = await codec.getNextFrame();
      codec.dispose();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      frame.image.dispose();
      return data == null ? null : vivid(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// #RRGGBB, as a theme writes it.
  static String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
