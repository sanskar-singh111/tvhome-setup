// What the reopen tests with a photo of the person's own look at: the mini TV as it's painted, on a fake TV
// (own_photo_reopen_test.dart) and on tv-preview (tool/emulator_own_photo_test.dart).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/editor/mini_tv.dart';

/// Lets real work (files, decoding, sockets) and the app's own timers go on until [done].
Future<void> pumpUntil(WidgetTester t, bool Function() done, {String Function()? why, int tries = 1200}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: why?.call());
}

Future<void> settleFrames(WidgetTester t, [int frames = 40]) async {
  for (var i = 0; i < frames; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// How bright the mini TV is painted (0 to 255) in the middle of the screen's right side, where Home shows nothing
/// but its wallpaper: the middle one of many pixels.
Future<double> miniTvWallpaper(WidgetTester t) async => (await t.runAsync(() async {
  final tv = t.renderObject<RenderBox>(find.byType(MiniTv));
  RenderObject boundary = tv;
  while (!boundary.isRepaintBoundary) {
    boundary = boundary.parent!;
  }
  final image = await captureImage(t.element(find.byType(MiniTv)));
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  final at = tv.localToGlobal(Offset.zero, ancestor: boundary);
  final origin = boundary.paintBounds.topLeft;
  final values = <double>[];
  for (var i = 0; i < 20; i++) {
    for (var j = 0; j < 10; j++) {
      final x = (at.dx - origin.dx + tv.size.width * (0.62 + 0.3 * i / 20)).round();
      final y = (at.dy - origin.dy + tv.size.height * (0.3 + 0.2 * j / 10)).round();
      final int row = math.min(y, image.height - 1), column = math.min(x, image.width - 1);
      final o = (row * image.width + column) * 4;
      values.add((data[o] + data[o + 1] + data[o + 2]) / 3);
    }
  }
  image.dispose();
  values.sort();
  return values[values.length ~/ 2];
}))!;

/// A picture of one colour, as a PNG.
Future<Uint8List> plainPicture(Color color, {int w = 192, int h = 108}) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawPaint(Paint()..color = color);
  final image = await rec.endRecording().toImage(w, h);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}
