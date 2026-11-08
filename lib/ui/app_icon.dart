// The app icon, drawn in code in the Night Wave style: a dark navy rounded square with one glowing blue wave, no text.
// tool/render_icon_test.dart renders it to PNG for the macOS and Windows icon files.
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'night_wave.dart' show NightWavePalette;

/// Paints the icon into a [size] square. With [macGrid], the rounded square sits inside Apple's icon grid (824 of 1024,
/// corner radius 185) with room for its shadow; without, it fills the square (Windows).
void paintAppIcon(Canvas c, double size, {bool macGrid = true}) {
  final k = size / 1024;
  final inset = macGrid ? 100 * k : 0.0;
  final box = Rect.fromLTWH(inset, inset, size - 2 * inset, size - 2 * inset);
  final shape = RRect.fromRectAndRadius(box, Radius.circular((macGrid ? 185 : 200) * k));
  if (macGrid) {
    c.drawRRect(
      shape.shift(Offset(0, 10 * k)),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 18 * k),
    );
  }
  c.save();
  c.clipRRect(shape);
  final w = box.width, h = box.height;
  Offset at(double x, double y) => Offset(box.left + x * w, box.top + y * h);
  c.drawRect(
    box,
    Paint()
      ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, [
        const Color(0xFF071230),
        NightWavePalette.baseTop,
      ]),
  );
  // A faint haze top left, as in the background.
  c.drawCircle(
    at(0.18, 0.05),
    w * 0.55,
    Paint()
      ..shader = ui.Gradient.radial(at(0.18, 0.05), w * 0.55, [
        NightWavePalette.bodyLit.withValues(alpha: 0.28),
        NightWavePalette.bodyLit.withValues(alpha: 0),
      ]),
  );
  // One wave: rising from lower left to upper right, its body below the edge.
  final edge = Path()
    ..moveTo(at(-0.05, 0.78).dx, at(-0.05, 0.78).dy)
    ..cubicTo(
      at(0.28, 0.80).dx,
      at(0.28, 0.80).dy,
      at(0.55, 0.58).dx,
      at(0.55, 0.58).dy,
      at(0.72, 0.45).dx,
      at(0.72, 0.45).dy,
    )
    ..cubicTo(
      at(0.84, 0.36).dx,
      at(0.84, 0.36).dy,
      at(0.95, 0.28).dx,
      at(0.95, 0.28).dy,
      at(1.05, 0.24).dx,
      at(1.05, 0.24).dy,
    );
  final body = Path.from(edge)
    ..lineTo(at(1.05, 1.05).dx, at(1.05, 1.05).dy)
    ..lineTo(at(-0.05, 1.05).dx, at(-0.05, 1.05).dy)
    ..close();
  c.drawPath(
    body,
    Paint()..shader = ui.Gradient.linear(at(0, 0.45), at(0, 1), [NightWavePalette.bodyDeep, const Color(0xFF020818)]),
  );
  ui.Gradient along(Color color, List<double> alphas) =>
      ui.Gradient.linear(at(0, 0), at(1, 0), [for (final a in alphas) color.withValues(alpha: a)], [0, 0.45, 0.8, 1]);
  c.save();
  c.clipPath(body);
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 170 * k
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 55 * k)
      ..shader = along(NightWavePalette.bodyLit, [0.25, 0.55, 0.75, 0.8]),
  );
  c.restore();
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 90 * k
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 36 * k)
      ..shader = along(NightWavePalette.edge, [0.25, 0.55, 0.8, 0.9]),
  );
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18 * k
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * k)
      ..shader = along(NightWavePalette.edge, [0.4, 0.8, 1, 1]),
  );
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6 * k
      ..strokeCap = StrokeCap.round
      ..shader = along(NightWavePalette.edgeBright, [0.35, 0.8, 1, 1]),
  );
  c.restore();
  // The glass edge: 1 px of white along the rounded square, as on the app's panels.
  c.drawRRect(
    shape.deflate(1.5 * k),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 * k
      ..color = const Color(0x2BFFFFFF),
  );
}
