// Draws a wallpaper from the JSON a tool/wallpapers/*.py script writes: a vertical sky gradient, a sun glow and filled
// ridges, at 1920x1080, with a light grain so the sky doesn't band on an 8-bit panel. Run through tool/wallpapers/make.sh
// (it's a test only so it can use Flutter's canvas):
//
//   WALLPAPER_JSON=in.json WALLPAPER_PNG=out.png flutter test tool/wallpapers/render_wallpaper_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

Color hex(String h) => Color(int.parse('FF${h.substring(1)}', radix: 16));

void main() {
  test('render', () async {
    final env = Platform.environment;
    final spec = jsonDecode(File(env['WALLPAPER_JSON']!).readAsStringSync()) as Map<String, dynamic>;
    const outW = 1920, outH = 1080;
    final k = outW / (spec['width'] as num);
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(k);
    final w = (spec['width'] as num).toDouble(), h = (spec['height'] as num).toDouble();

    final sky = (spec['sky'] as List).map((s) => (offset: (s[0] as num).toDouble(), color: hex(s[1] as String)));
    c.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          [for (final s in sky) s.color],
          [for (final s in sky) s.offset],
        ),
    );
    final sun = spec['sun'] as Map<String, dynamic>;
    final sc = hex(sun['color'] as String);
    final centre = Offset((sun['cx'] as num).toDouble(), (sun['cy'] as num).toDouble());
    final r = (sun['r'] as num).toDouble();
    c.drawCircle(
      centre,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          centre,
          r,
          [sc, sc.withValues(alpha: 0.35), sc.withValues(alpha: 0)],
          [0, 0.4, 1],
        ),
    );
    for (final ridge in spec['ridges'] as List) {
      final pts = [for (final p in ridge['points'] as List) Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())];
      c.drawPath(
        Path()..addPolygon(pts, true),
        Paint()
          ..isAntiAlias = true
          ..color = hex(ridge['color'] as String).withValues(alpha: (ridge['opacity'] as num).toDouble()),
      );
    }

    final image = await rec.endRecording().toImage(outW, outH);
    final px = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    // Grain: up to 2 levels either way, the same on all three channels, from a fixed seed so a render repeats.
    final rnd = Random(1);
    for (var i = 0; i < px.length; i += 4) {
      final n = rnd.nextInt(5) - 2;
      for (var j = 0; j < 3; j++) {
        px[i + j] = (px[i + j] + n).clamp(0, 255);
      }
    }
    final grained = await _fromPixels(px, outW, outH);
    final png = await grained.toByteData(format: ui.ImageByteFormat.png);
    File(env['WALLPAPER_PNG']!).writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<ui.Image> _fromPixels(List<int> px, int w, int h) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(Uint8List.fromList(px));
  final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await descriptor.instantiateCodec();
  return (await codec.getNextFrame()).image;
}
