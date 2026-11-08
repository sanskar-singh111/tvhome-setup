// The Night Wave before and after the switch to pre-drawn layers: the old picture (everything drawn directly, every
// frame) and the new one (blurred parts pre-drawn at half resolution, dim built in) at the same loop position, side by
// side with a difference image (differences x8), and the numbers.
//
//   NIGHT_WAVE_OUT=folder flutter test tool/compare_night_wave_frames_test.dart
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/night_wave.dart';

Future<ui.Image> draw(Size s, double dpr, void Function(Canvas) paint) {
  final rec = ui.PictureRecorder();
  paint(Canvas(rec)..scale(dpr));
  return rec.endRecording().toImage((s.width * dpr).round(), (s.height * dpr).round());
}

void main() {
  test('before and after', () async {
    final out = Directory(Platform.environment['NIGHT_WAVE_OUT']!)..createSync(recursive: true);
    const s = Size(1440, 900), dpr = 2.0;
    final layers = await renderNightWaveLayers(s, dpr);
    for (final t in [0.0, 0.2, 0.55, 0.8]) {
      final before = await draw(s, dpr, (c) => paintNightWaveDirect(c, s, t));
      final after = await draw(s, dpr, (c) => paintNightWaveFrame(c, layers, t));
      final a = (await before.toByteData())!.buffer.asUint8List();
      final b = (await after.toByteData())!.buffer.asUint8List();
      final diffs = <int>[];
      final diffPx = Uint8List(a.length);
      for (var i = 0; i < a.length; i += 4) {
        final d = [for (var k = 0; k < 3; k++) (a[i + k] - b[i + k]).abs()].reduce(math.max);
        diffs.add(d);
        for (var k = 0; k < 3; k++) {
          diffPx[i + k] = math.min(255, d * 8);
        }
        diffPx[i + 3] = 255;
      }
      diffs.sort();
      final mean = diffs.reduce((x, y) => x + y) / diffs.length;
      print(
        't $t, pixels ${diffs.length}: mean difference ${mean.toStringAsFixed(2)}/255, 99th percentile '
        '${diffs[(diffs.length * 0.99).floor()]}, 99.9th ${diffs[(diffs.length * 0.999).floor()]}, max ${diffs.last}',
      );
      final buf = await ui.ImmutableBuffer.fromUint8List(diffPx);
      final diffImage = await (await ui.ImageDescriptor.raw(
        buf,
        width: before.width,
        height: before.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      ).instantiateCodec()).getNextFrame();
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      const gap = 24.0;
      final w = before.width.toDouble();
      c.drawRect(
        Rect.fromLTWH(0, 0, w * 3 + gap * 2, before.height.toDouble()),
        Paint()..color = const Color(0xFF000000),
      );
      c.drawImage(before, Offset.zero, Paint());
      c.drawImage(after, Offset(w + gap, 0), Paint());
      c.drawImage(diffImage.image, Offset((w + gap) * 2, 0), Paint());
      final side = await rec.endRecording().toImage((w * 3 + gap * 2).round(), before.height);
      final png = await side.toByteData(format: ui.ImageByteFormat.png);
      if (t != 0.2) continue;
      File('${out.path}/night-wave-before-after-diff.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
  });
}
